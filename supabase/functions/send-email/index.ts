// Campy — Supabase Edge Function: send-email
//
// Sends Supabase Auth emails (recovery / signup / magiclink / invite /
// email_change) through the Resend REST API.
//
// This function is designed to be wired up as a Supabase Auth "Send Email
// Hook". The hook POSTs a JSON payload shaped approximately like:
//
// {
//   "user": { "email": "user@example.com", "user_metadata": { "name": "..." } },
//   "email_data": {
//     "token": "123456",
//     "token_hash": "...",
//     "redirect_to": "https://...",
//     "email_action_type": "recovery",
//     "site_url": "https://...",
//     "token_new": "...",
//     "token_hash_new": "..."
//   }
// }
//
// It must respond with a 2xx (JSON { "ok": true }) on success.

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

const RESEND_ENDPOINT = "https://api.resend.com/emails";
const DEFAULT_FROM = "Campy <no-reply@campy.app>";
const BRAND_ACCENT = "#F36B21";

const CORS_HEADERS: Record<string, string> = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

type Agent = Record<string, unknown>;

function asObject(value: unknown): Agent {
  return value !== null && typeof value === "object"
    ? (value as Agent)
    : {};
}

function asString(value: unknown): string | undefined {
  return typeof value === "string" && value.length > 0 ? value : undefined;
}

interface NormalizedPayload {
  to?: string;
  name?: string;
  token?: string;
  actionType: string;
  redirectTo?: string;
  siteUrl?: string;
}

/**
 * Read the hook payload defensively:
 * - prefer the documented `email_data` object, but also tolerate a flat body
 *   where keys like `token` / `email_action_type` live at the root;
 * - tolerate `user.email` being missing by reading `email` at the root.
 */
function normalizePayload(body: Agent): NormalizedPayload {
  const emailData = asObject(body.email_data);
  const user = asObject(body.user);
  const userMetadata = asObject(user.user_metadata);

  const to =
    asString(user.email) ??
    asString(emailData.email) ??
    asString(body.email);
  const name =
    asString(userMetadata.name) ??
    asString(userMetadata.full_name) ??
    asString(body.name);

  const token = asString(emailData.token) ?? asString(body.token);
  const actionType =
    asString(emailData.email_action_type) ??
    asString(body.email_action_type) ??
    "signup";
  const redirectTo =
    asString(emailData.redirect_to) ?? asString(body.redirect_to);
  const siteUrl = asString(emailData.site_url) ?? asString(body.site_url);

  return { to, name, token, actionType, redirectTo, siteUrl };
}

interface EmailContent {
  subject: string;
  heading: string;
  intro: string;
  cta: string;
}

function buildContent(
  actionType: string,
  name: string | undefined,
  redirectTo: string | undefined,
): EmailContent {
  const greeting = name ? `Hi ${name},` : "Hi there,";
  const link = redirectTo
    ? `<p style="margin: 0 0 16px 0; font-size: 14px; color: #6b7280;">
         If you prefer, you can also continue by clicking
         <a href="${escapeHtml(redirectTo)}" style="color: ${BRAND_ACCENT}; word-break: break-all;">this link</a>.
       </p>`
    : "";

  switch (actionType) {
    case "recovery":
      return {
        subject: "Your Campy verification code",
        heading: "Reset your Campy password",
        intro:
          `${greeting} use the code below to reset your Campy password. ` +
          `Enter it in the app to choose a new password.`,
        cta: link,
      };
    case "magiclink":
      return {
        subject: "Your Campy sign-in code",
        heading: "Sign in to Campy",
        intro:
          `${greeting} use the code below to securely sign in to your Campy account.`,
        cta: link,
      };
    case "invite":
      return {
        subject: "You're invited to Campy",
        heading: "Welcome to Campy",
        intro:
          `${greeting} you've been invited to Campy. Use the code below to ` +
          `accept your invitation and set up your account.`,
        cta: link,
      };
    case "email_change":
      return {
        subject: "Confirm your new Campy email",
        heading: "Confirm your email change",
        intro:
          `${greeting} use the code below to confirm this email address for your Campy account.`,
        cta: link,
      };
    case "signup":
    default:
      return {
        subject: "Confirm your Campy account",
        heading: "Confirm your Campy account",
        intro:
          `${greeting} welcome to Campy! Use the code below to confirm your ` +
          `email address and activate your account.`,
        cta: link,
      };
  }
}

function escapeHtml(input: string): string {
  return input
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;")
    .replace(/"/g, "&quot;")
    .replace(/'/g, "&#39;");
}

function buildHtml(content: EmailContent, token: string | undefined): string {
  const tokenBlock = token
    ? `
      <p style="margin: 0 0 8px 0; font-size: 13px; letter-spacing: 0.08em; text-transform: uppercase; color: #9ca3af;">
        Your code
      </p>
      <div style="margin: 0 0 24px 0; padding: 18px 12px; text-align: center; background: #fff7f0; border: 1px solid #f6d5be; border-radius: 12px;">
        <span style="font-size: 34px; font-weight: 700; letter-spacing: 10px; color: ${BRAND_ACCENT}; font-family: 'Courier New', Courier, monospace;">${escapeHtml(token)}</span>
      </div>`
    : "";

  return `<!DOCTYPE html>
<html lang="en">
  <head>
    <meta charset="utf-8" />
    <meta name="viewport" content="width=device-width, initial-scale=1" />
    <title>${escapeHtml(content.subject)}</title>
  </head>
  <body style="margin: 0; padding: 0; background: #f4f5f7; font-family: -apple-system, BlinkMacSystemFont, 'Segoe UI', Roboto, Helvetica, Arial, sans-serif;">
    <table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="background: #f4f5f7; padding: 24px 0;">
      <tr>
        <td align="center">
          <table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="max-width: 520px; background: #ffffff; border-radius: 16px; overflow: hidden; box-shadow: 0 1px 3px rgba(0,0,0,0.06);">
            <tr>
              <td style="background: ${BRAND_ACCENT}; padding: 20px 28px;">
                <span style="font-size: 20px; font-weight: 700; color: #ffffff; letter-spacing: 0.02em;">Campy</span>
              </td>
            </tr>
            <tr>
              <td style="padding: 28px;">
                <h1 style="margin: 0 0 16px 0; font-size: 22px; line-height: 1.3; color: #111827;">${escapeHtml(content.heading)}</h1>
                <p style="margin: 0 0 20px 0; font-size: 15px; line-height: 1.6; color: #374151;">${escapeHtml(content.intro)}</p>
                ${tokenBlock}
                ${content.cta}
                <p style="margin: 0; font-size: 13px; line-height: 1.6; color: #9ca3af;">
                  This code expires soon. If you didn't request this, you can safely ignore this email — no changes will be made to your account.
                </p>
              </td>
            </tr>
            <tr>
              <td style="padding: 18px 28px; background: #fafafa; border-top: 1px solid #f0f0f0;">
                <p style="margin: 0; font-size: 12px; color: #9ca3af;">© Campy — student living, simplified.</p>
              </td>
            </tr>
          </table>
        </td>
      </tr>
    </table>
  </body>
</html>`;
}

function json(status: number, payload: unknown): Response {
  return new Response(JSON.stringify(payload), {
    status,
    headers: { ...CORS_HEADERS, "Content-Type": "application/json" },
  });
}

Deno.serve(async (req: Request): Promise<Response> => {
  // CORS preflight.
  if (req.method === "OPTIONS") {
    return new Response(null, { status: 200, headers: CORS_HEADERS });
  }

  if (req.method !== "POST") {
    return json(405, { ok: false, error: "Method not allowed" });
  }

  const apiKey = Deno.env.get("RESEND_API_KEY");
  const from = Deno.env.get("RESEND_FROM") ?? DEFAULT_FROM;

  if (!apiKey) {
    console.error("Missing RESEND_API_KEY secret");
    return json(500, { ok: false, error: "Email service is not configured" });
  }

  let body: Agent;
  try {
    body = asObject(await req.json());
  } catch (_err) {
    return json(400, { ok: false, error: "Invalid JSON body" });
  }

  const { to, name, token, actionType, redirectTo } = normalizePayload(body);

  if (!to) {
    return json(400, { ok: false, error: "Missing recipient email" });
  }

  const content = buildContent(actionType, name, redirectTo);
  const html = buildHtml(content, token);

  try {
    const resendRes = await fetch(RESEND_ENDPOINT, {
      method: "POST",
      headers: {
        Authorization: `Bearer ${apiKey}`,
        "Content-Type": "application/json",
      },
      body: JSON.stringify({
        from,
        to,
        subject: content.subject,
        html,
      }),
    });

    if (!resendRes.ok) {
      const detail = await resendRes.text();
      console.error("Resend API error", resendRes.status, detail);
      return json(502, {
        ok: false,
        error: "Failed to send email via Resend",
        status: resendRes.status,
      });
    }

    return json(200, { ok: true });
  } catch (err) {
    console.error("Unexpected error sending email", err);
    return json(500, { ok: false, error: "Unexpected error sending email" });
  }
});
