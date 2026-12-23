import { createClient } from "npm:@supabase/supabase-js@2";
import {
  isRecord,
  parseObpayTransaction,
  settleObpayTransaction,
  UUID_RE,
} from "../_shared/obpay_settle.ts";

const OBPAY_BASE_URL = "https://obpay.online/api/public/v1";
const PROVIDER_TIMEOUT_MS = 7_000;

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { "Content-Type": "application/json" },
  });

const statusForEvent = (event: unknown) => {
  if (event === "collection.success" || event === "payout.success") {
    return "SUCCEEDED";
  }
  if (event === "collection.failed" || event === "payout.failed") {
    return "FAILED";
  }
  return null;
};

const verifySignature = async (
  rawBody: string,
  signature: string,
  secret: string,
) => {
  if (!/^[0-9a-f]{64}$/i.test(signature)) return false;
  const key = await crypto.subtle.importKey(
    "raw",
    new TextEncoder().encode(secret),
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["sign"],
  );
  const digest = new Uint8Array(
    await crypto.subtle.sign("HMAC", key, new TextEncoder().encode(rawBody)),
  );
  const expected = Array.from(
    digest,
    (byte) => byte.toString(16).padStart(2, "0"),
  ).join("");
  let mismatch = 0;
  for (let index = 0; index < expected.length; index += 1) {
    mismatch |= expected.charCodeAt(index) ^ signature.charCodeAt(index);
  }
  return mismatch === 0;
};

Deno.serve(async (request) => {
  if (request.method !== "POST") {
    return json({ error: "Method not allowed" }, 405);
  }

  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  const webhookSecret = Deno.env.get("OBPAY_WEBHOOK_SECRET")?.trim();
  const secretKey = Deno.env.get("OBPAY_SECRET_KEY")?.trim();
  if (!supabaseUrl || !serviceRoleKey || !webhookSecret || !secretKey) {
    console.error(JSON.stringify({
      event: "obpay_webhook_configuration_incomplete",
    }));
    return json({ error: "ObPay webhook configuration is incomplete" }, 503);
  }

  const rawBody = await request.text();
  if (rawBody.length > 64 * 1024) {
    return json({ error: "Webhook payload is too large" }, 413);
  }
  const signature = (request.headers.get("x-obpay-signature") ?? "")
    .trim()
    .toLowerCase();
  if (!await verifySignature(rawBody, signature, webhookSecret)) {
    return json({ error: "Invalid ObPay webhook signature" }, 401);
  }

  let eventBody: unknown;
  try {
    eventBody = JSON.parse(rawBody);
  } catch {
    return json({ error: "Invalid webhook JSON" }, 400);
  }
  if (!isRecord(eventBody)) {
    return json({ error: "Invalid webhook payload" }, 400);
  }
  if (eventBody.event === "test.ping") return json({ ok: true }, 204);

  const finalStatus = statusForEvent(eventBody.event);
  if (!finalStatus) return json({ ok: true, ignored: true }, 204);

  const eventData = isRecord(eventBody.data) ? eventBody.data : null;
  const reference = String(eventData?.reference ?? "");
  if (!UUID_RE.test(reference)) {
    return json({ error: "Invalid webhook transaction reference" }, 400);
  }
  const claimed = parseObpayTransaction(eventData);
  if (!claimed || claimed.reference !== reference) {
    return json({ error: "Webhook transaction details are invalid" }, 400);
  }
  const expectedType = String(eventBody.event).startsWith("payout.")
    ? "payout"
    : "collection";
  if (claimed.type !== expectedType) {
    return json({ error: "Webhook transaction type is invalid" }, 400);
  }

  // Never rely on the callback alone: re-verify the transaction with ObPay.
  let verified = claimed;
  try {
    const response = await fetch(
      `${OBPAY_BASE_URL}/transactions/${encodeURIComponent(reference)}`,
      {
        headers: { Authorization: `Bearer ${secretKey}` },
        signal: AbortSignal.timeout(PROVIDER_TIMEOUT_MS),
      },
    );
    const body: unknown = await response.json();
    if (!response.ok || !isRecord(body) || body.success !== true) {
      return json(
        { error: "Could not verify the ObPay transaction" },
        503,
      );
    }
    const fresh = parseObpayTransaction(body.data);
    if (
      !fresh ||
      fresh.reference !== reference ||
      fresh.type !== expectedType ||
      fresh.currency !== "UGX" ||
      fresh.amount !== claimed.amount
    ) {
      return json(
        { error: "ObPay transaction details did not match the callback" },
        409,
      );
    }
    verified = fresh;
  } catch (error) {
    console.error(JSON.stringify({
      event: "obpay_webhook_verification_failed",
      errorName: error instanceof Error ? error.name : "Error",
    }));
    return json({ error: "Could not verify the ObPay transaction" }, 503);
  }

  if (verified.status === "PENDING") {
    return json({ ok: true, ignored: true, reason: "pending_verification" });
  }
  if (verified.status !== finalStatus) {
    return json({ ok: true, ignored: true, reason: "status_changed" });
  }

  const serviceClient = createClient(supabaseUrl, serviceRoleKey, {
    auth: { autoRefreshToken: false, persistSession: false },
  });
  const settlement = await settleObpayTransaction(serviceClient, verified);
  if (!settlement.ok) {
    console.error(JSON.stringify({
      event: "obpay_webhook_settlement_failed",
      kind: settlement.kind,
      status: verified.status,
    }));
    return json({ error: settlement.error }, settlement.status);
  }
  return json({ ok: true, settled: settlement.settled, kind: settlement.kind });
});
