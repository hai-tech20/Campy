// Campy — Supabase Edge Function: push-notify
//
// Delivers native push notifications through Firebase Cloud Messaging (FCM)
// HTTP v1. It is designed to be wired up as a Supabase Database Webhook on
// INSERT into public.notifications. The webhook POSTs a JSON payload shaped
// approximately like:
//
// {
//   "type": "INSERT",
//   "table": "notifications",
//   "schema": "public",
//   "record": {
//     "id": "...",
//     "recipient_id": "...",
//     "sender_id": "...",
//     "kind": "new_listing",
//     "title": "New listing near you",
//     "body": "...",
//     "listing_id": "...",
//     "conversation_id": "...",
//     "data": { "wanted_post_id": "..." }
//   },
//   "old_record": null
// }
//
// It responds with 200 { "sent": n } on success, or a non-2xx JSON error.
//
// Secrets (set with `supabase secrets set ...`):
//   SUPABASE_URL               — auto-injected in Edge Functions.
//   SUPABASE_SERVICE_ROLE_KEY  — auto-injected in Edge Functions; used to read
//                                push_tokens with the RLS bypass.
//   FCM_SERVICE_ACCOUNT        — the Firebase service-account JSON (as a
//                                string) used to sign the FCM OAuth2 token.
//   PUSH_WEBHOOK_SECRET        — shared with the database Vault secret used by
//                                push_webhook_migration.sql.

import "jsr:@supabase/functions-js/edge-runtime.d.ts";

// Some editors can't resolve the `jsr:` types above, which leaves the Deno
// runtime flagged as an unknown name. This module-scoped declaration only feeds
// IntelliSense: `declare` is erased at runtime, so Deno still uses its real
// global. It is intentionally module-scoped so it can never clash with Deno's
// own global typings.
declare const Deno: {
  serve: (
    handler: (request: Request) => Response | Promise<Response>,
  ) => void;
  env: { get: (key: string) => string | undefined };
};

const GOOGLE_TOKEN_ENDPOINT = "https://oauth2.googleapis.com/token";
const FCM_SCOPE = "https://www.googleapis.com/auth/firebase.messaging";

const CORS_HEADERS: Record<string, string> = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type, x-campy-webhook, x-campy-broadcast",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

type Row = Record<string, unknown>;

function asObject(value: unknown): Row {
  return value !== null && typeof value === "object" ? (value as Row) : {};
}

function asString(value: unknown): string | undefined {
  return typeof value === "string" && value.length > 0 ? value : undefined;
}

interface ServiceAccount {
  project_id: string;
  client_email: string;
  private_key: string;
  token_uri?: string;
}

function parseServiceAccount(raw: string): ServiceAccount {
  const parsed = JSON.parse(raw) as ServiceAccount;
  if (!parsed.project_id || !parsed.client_email || !parsed.private_key) {
    throw new Error("FCM_SERVICE_ACCOUNT is missing required fields");
  }
  return parsed;
}

/** base64url (no padding) of a UTF-8 string or raw bytes. */
function base64UrlEncode(input: string | Uint8Array): string {
  const bytes = typeof input === "string"
    ? new TextEncoder().encode(input)
    : input;
  let binary = "";
  for (let i = 0; i < bytes.length; i++) {
    binary += String.fromCharCode(bytes[i]);
  }
  return btoa(binary).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

/** Decode a PEM PKCS#8 private key into its DER bytes. */
function pemToBytes(pem: string): Uint8Array {
  const body = pem
    .replace(/-----BEGIN PRIVATE KEY-----/, "")
    .replace(/-----END PRIVATE KEY-----/, "")
    .replace(/\s+/g, "");
  const binary = atob(body);
  const bytes = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i++) {
    bytes[i] = binary.charCodeAt(i);
  }
  return bytes;
}

async function importPrivateKey(pem: string): Promise<CryptoKey> {
  return await crypto.subtle.importKey(
    "pkcs8",
    pemToBytes(pem),
    { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" },
    false,
    ["sign"],
  );
}

/** Exchange a signed RS256 JWT for an OAuth2 access token. */
async function getAccessToken(sa: ServiceAccount): Promise<string> {
  const now = Math.floor(Date.now() / 1000);
  const tokenUri = sa.token_uri ?? GOOGLE_TOKEN_ENDPOINT;

  const header = base64UrlEncode(JSON.stringify({ alg: "RS256", typ: "JWT" }));
  const claims = base64UrlEncode(JSON.stringify({
    iss: sa.client_email,
    scope: FCM_SCOPE,
    aud: tokenUri,
    iat: now,
    exp: now + 3600,
  }));
  const unsigned = `${header}.${claims}`;

  const key = await importPrivateKey(sa.private_key);
  const signature = await crypto.subtle.sign(
    { name: "RSASSA-PKCS1-v1_5" },
    key,
    new TextEncoder().encode(unsigned),
  );
  const jwt = `${unsigned}.${base64UrlEncode(new Uint8Array(signature))}`;

  const res = await fetch(tokenUri, {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({
      grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer",
      assertion: jwt,
    }),
  });

  if (!res.ok) {
    const detail = await res.text();
    throw new Error(`OAuth2 token exchange failed (${res.status}): ${detail}`);
  }

  const json = await res.json() as { access_token?: string };
  if (!json.access_token) {
    throw new Error("OAuth2 response did not include an access_token");
  }
  return json.access_token;
}

/** Fetch the push tokens belonging to a recipient via the Supabase REST API. */
async function fetchPushTokens(
  supabaseUrl: string,
  serviceRoleKey: string,
  recipientId: string,
): Promise<string[]> {
  const url =
    `${supabaseUrl}/rest/v1/push_tokens?user_id=eq.${encodeURIComponent(recipientId)}&select=token`;
  const res = await fetch(url, {
    headers: {
      apikey: serviceRoleKey,
      Authorization: `Bearer ${serviceRoleKey}`,
    },
  });

  if (!res.ok) {
    const detail = await res.text();
    throw new Error(`push_tokens lookup failed (${res.status}): ${detail}`);
  }

  const rows = await res.json() as Array<{ token?: string }>;
  return rows
    .map((row) => asString(row.token))
    .filter((token): token is string => Boolean(token));
}

/** Compute the in-app deep-link path for a notification record. */
function deepLinkPath(record: Row): string {
  const data = asObject(record.data);
  const explicitPath = asString(data.path);
  if (explicitPath) return explicitPath;

  const kind = asString(record.kind);
  if (kind === "campy_announcement") return "alerts";
  const conversationId = asString(record.conversation_id);
  if (
    conversationId &&
    (
      kind === "gig_application" ||
      kind === "purchase_request" ||
      kind === "order_accepted" ||
      kind === "order_rejected"
    )
  ) {
    return `chat/${conversationId}`;
  }
  if (kind === "purchase_request") return "orders";
  if (kind === "event_ticket" || kind === "event_reminder") return "tickets";
  if (kind === "event_sold") return "events";
  if (
    kind === "order_completed" ||
    kind === "order_rejected" ||
    kind === "review_received"
  ) {
    return "alerts";
  }
  if (
    kind === "wallet_deposit" ||
    kind === "wallet_withdrawal" ||
    kind === "wallet_transfer" ||
    kind === "wallet_received" ||
    kind === "wallet_payment"
  ) {
    return "wallet";
  }

  const listingId = asString(record.listing_id);
  if (listingId) return `listing/${listingId}`;

  const wantedId = asString(data.wanted_post_id) ?? asString(data.post_id);
  if (wantedId) return `wanted/${wantedId}`;

  if (conversationId) return `chat/${conversationId}`;

  const senderId = asString(record.sender_id);
  if (senderId) return `profile/${senderId}`;

  return "";
}

/** Send one FCM HTTP v1 message to a device token or a topic. */
async function sendFcm(
  projectId: string,
  accessToken: string,
  target: { token?: string; topic?: string },
  title: string,
  body: string,
  data: Record<string, string>,
): Promise<boolean> {
  const res = await fetch(
    `https://fcm.googleapis.com/v1/projects/${projectId}/messages:send`,
    {
      method: "POST",
      headers: {
        Authorization: `Bearer ${accessToken}`,
        "Content-Type": "application/json",
      },
      body: JSON.stringify({
        message: {
          ...target,
          notification: { title, body },
          data: { ...data, title, body },
          android: {
            priority: "HIGH",
            notification: {
              channel_id: "campy_alerts",
              notification_priority: "PRIORITY_MAX",
              visibility: "PUBLIC",
              default_sound: true,
            },
          },
          apns: {
            headers: { "apns-priority": "10" },
            payload: { aps: { sound: "default" } },
          },
        },
      }),
    },
  );

  if (!res.ok) {
    console.error("FCM send failed", res.status, await res.text());
    return false;
  }
  return true;
}

/** Send one FCM HTTP v1 message to a single device token. */
async function sendToToken(
  projectId: string,
  accessToken: string,
  token: string,
  title: string,
  body: string,
  data: Record<string, string>,
): Promise<boolean> {
  return sendFcm(
    projectId,
    accessToken,
    { token },
    title,
    body,
    data,
  );
}

function json(status: number, payload: unknown): Response {
  return new Response(JSON.stringify(payload), {
    status,
    headers: { ...CORS_HEADERS, "Content-Type": "application/json" },
  });
}

Deno.serve(async (req: Request): Promise<Response> => {
  if (req.method === "OPTIONS") {
    return new Response(null, { status: 200, headers: CORS_HEADERS });
  }
  if (req.method !== "POST") {
    return json(405, { error: "Method not allowed" });
  }

  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  const serviceAccountRaw = Deno.env.get("FCM_SERVICE_ACCOUNT");

  if (!supabaseUrl || !serviceRoleKey) {
    console.error("Missing SUPABASE_URL or SUPABASE_SERVICE_ROLE_KEY");
    return json(500, { error: "Supabase environment is not configured" });
  }
  if (!serviceAccountRaw) {
    console.error("Missing FCM_SERVICE_ACCOUNT secret");
    return json(500, { error: "Push service is not configured" });
  }

  let body: Row;
  try {
    body = asObject(await req.json());
  } catch (_err) {
    return json(400, { error: "Invalid JSON body" });
  }

  if (asString(body.topic) === "campy_updates") {
    const secret = Deno.env.get("UPDATE_BROADCAST_SECRET");
    const provided = req.headers.get("x-campy-broadcast");
    if (!secret || provided !== secret) {
      return json(401, { error: "Broadcast is not authorized" });
    }
    try {
      const serviceAccount = parseServiceAccount(serviceAccountRaw);
      const accessToken = await getAccessToken(serviceAccount);
      const title = asString(body.title) ?? "Campy update ready";
      const notificationBody = asString(body.body) ??
        "A new version of Campy is ready. Open the notification to install it.";
      const ok = await sendFcm(
        serviceAccount.project_id,
        accessToken,
        { topic: "campy_updates" },
        title,
        notificationBody,
        { path: "app-update", kind: "app_update" },
      );
      return json(ok ? 200 : 502, { sent: ok ? 1 : 0 });
    } catch (err) {
      console.error("Update broadcast failed", err);
      return json(500, { error: "Update broadcast failed" });
    }
  }

  const webhookSecret = Deno.env.get("PUSH_WEBHOOK_SECRET");
  if (
    !webhookSecret ||
    req.headers.get("x-campy-webhook") !== webhookSecret
  ) {
    return json(401, { error: "Webhook is not authorized" });
  }

  const record = asObject(body.record);
  const recordData = asObject(record.data);
  const recipientId = asString(record.recipient_id);
  const title = asString(record.title);
  const notificationBody = asString(record.body) ?? "";

  if (!recipientId || !title) {
    return json(400, { error: "Payload is missing recipient_id or title" });
  }

  try {
    const tokens = await fetchPushTokens(supabaseUrl, serviceRoleKey, recipientId);
    if (tokens.length === 0) {
      return json(200, { sent: 0 });
    }

    const serviceAccount = parseServiceAccount(serviceAccountRaw);
    const accessToken = await getAccessToken(serviceAccount);

    const data: Record<string, string> = {
      notification_id: asString(record.id) ?? "",
      kind: asString(record.kind) ?? "",
      path: deepLinkPath(record),
    };
    if (asString(record.listing_id)) {
      data.listing_id = String(record.listing_id);
    }
    if (asString(record.conversation_id)) {
      data.conversation_id = String(record.conversation_id);
    }
    for (const key of [
      "message_id",
      "wanted_post_id",
      "comment_id",
      "official_message_id",
    ]) {
      const value = asString(recordData[key]);
      if (value) data[key] = value;
    }

    let sent = 0;
    for (const token of tokens) {
      const ok = await sendToToken(
        serviceAccount.project_id,
        accessToken,
        token,
        title,
        notificationBody,
        data,
      );
      if (ok) sent += 1;
    }

    return json(200, { sent });
  } catch (err) {
    console.error("Unexpected error delivering push", err);
    return json(500, { error: "Unexpected error delivering push" });
  }
});
