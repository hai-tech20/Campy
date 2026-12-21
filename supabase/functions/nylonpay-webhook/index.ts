import { createClient } from "npm:@supabase/supabase-js@2";
import { modeForApiKey } from "../_shared/nylonpay_mode.ts";

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { "Content-Type": "application/json" },
  });

const isRecord = (value: unknown): value is Record<string, unknown> =>
  value !== null && typeof value === "object" && !Array.isArray(value);

const statusForEvent = (event: unknown) => {
  if (event === "transaction.successful") return "SUCCEEDED";
  if (event === "transaction.failed" || event === "transaction.cancelled") {
    return "FAILED";
  }
  return null;
};

const verifySignature = async (
  rawBody: string,
  signature: string,
  secret: string,
) => {
  if (signature !== signature.toLowerCase()) return false;
  const hash = signature.length === 128
    ? "SHA-512"
    : signature.length === 64
    ? "SHA-256"
    : null;
  if (!hash || !/^[0-9a-f]+$/.test(signature)) return false;
  const key = await crypto.subtle.importKey(
    "raw",
    new TextEncoder().encode(secret),
    { name: "HMAC", hash },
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
  if (expected.length !== signature.length) return false;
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
  const webhookSecret = Deno.env.get("NYLONPAY_WEBHOOK_SECRET")?.trim();
  const apiKey = Deno.env.get("NYLONPAY_API_KEY")?.trim();
  const expectedMode = apiKey ? modeForApiKey(apiKey) : null;
  if (!supabaseUrl || !serviceRoleKey || !webhookSecret) {
    console.error(JSON.stringify({
      event: "nylonpay_webhook_configuration_incomplete",
    }));
    return json(
      { error: "Nylon Pay webhook configuration is incomplete" },
      503,
    );
  }
  if (!expectedMode) {
    console.error(JSON.stringify({
      event: "nylonpay_api_key_prefix_invalid",
    }));
    return json({
      error: "Nylon Pay API key must use the documented test or live prefix",
    }, 503);
  }
  const rawBody = await request.text();
  if (rawBody.length > 64 * 1024) {
    return json({ error: "Webhook payload is too large" }, 413);
  }
  const signature = request.headers.get("x-nylon-signature-v2") ??
    request.headers.get("x-nylon-signature") ??
    "";
  if (!await verifySignature(rawBody, signature, webhookSecret)) {
    return json({ error: "Invalid Nylon Pay webhook signature" }, 401);
  }

  let eventBody: unknown;
  try {
    eventBody = JSON.parse(rawBody);
  } catch {
    return json({ error: "Invalid webhook JSON" }, 400);
  }
  if (!isRecord(eventBody) || !isRecord(eventBody.payload)) {
    return json({ error: "Invalid webhook payload" }, 400);
  }
  const timestamp = Date.parse(String(eventBody.timestamp ?? ""));
  if (
    Number.isNaN(timestamp) ||
    Math.abs(Date.now() - timestamp) > 300_000
  ) {
    return json({ error: "Stale Nylon Pay webhook" }, 401);
  }

  const finalStatus = statusForEvent(eventBody.event);
  if (!finalStatus) return json({ ok: true, ignored: true });

  const transaction = eventBody.payload;
  const reference = transaction.reference;
  const amount = Number(transaction.amount);
  const expectedStatus = transaction.status === "successful"
    ? "SUCCEEDED"
    : transaction.status === "failed" || transaction.status === "cancelled"
    ? "FAILED"
    : null;
  if (
    typeof reference !== "string" ||
    !/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i
      .test(reference) ||
    transaction.currency !== "UGX" ||
    transaction.mode !== expectedMode ||
    expectedStatus !== finalStatus ||
    !Number.isSafeInteger(amount) ||
    amount <= 0
  ) {
    return json({ error: "Webhook transaction details are invalid" }, 400);
  }

  const serviceClient = createClient(supabaseUrl, serviceRoleKey, {
    auth: { autoRefreshToken: false, persistSession: false },
  });
  const [depositResult, withdrawalResult, payoutResult] = await Promise.all([
    serviceClient
      .from("wallet_deposit_requests")
      .select("user_id, amount_ugx, status")
      .eq("external_reference", reference)
      .eq("status", "pending")
      .maybeSingle(),
    serviceClient
      .from("wallet_withdrawal_requests")
      .select("id, user_id, amount_ugx, status")
      .eq("external_reference", reference)
      .eq("status", "pending")
      .maybeSingle(),
    serviceClient
      .from("platform_revenue_payouts")
      .select("id, actor_id, amount_ugx, status")
      .eq("external_reference", reference)
      .eq("status", "pending")
      .maybeSingle(),
  ]);
  if (depositResult.error || withdrawalResult.error || payoutResult.error) {
    console.error(JSON.stringify({
      event: "nylonpay_webhook_operation_lookup_failed",
    }));
    return json({ error: "Could not verify the payment request" }, 500);
  }

  const matchCount = Number(depositResult.data !== null) +
    Number(withdrawalResult.data !== null) +
    Number(payoutResult.data !== null);
  if (matchCount === 0) {
    console.info(JSON.stringify({
      event: "nylonpay_webhook_no_pending_wallet_operation",
    }));
    return json({ ok: true, ignored: true });
  }
  if (matchCount !== 1) {
    return json(
      { error: "Payment reference is not unique across operations" },
      409,
    );
  }

  const providerReference = typeof transaction.transactionId === "string"
    ? transaction.transactionId
    : null;
  let settlementError: string | null = null;
  let operationKind = "";
  if (depositResult.data) {
    operationKind = "deposit";
    if (transaction.type !== "collection" && transaction.type !== "charge") {
      return json({
        error: "Webhook transaction type does not match the saved request",
      }, 409);
    }
    if (Number(depositResult.data.amount_ugx) !== amount) {
      return json(
        { error: "Webhook amount does not match the saved request" },
        409,
      );
    }
    const result = await serviceClient.rpc("wallet_settle_deposit", {
      p_user_id: depositResult.data.user_id,
      p_external_reference: reference,
      p_status: finalStatus,
      p_provider_reference: providerReference,
    });
    settlementError = result.error?.message ?? null;
  } else if (withdrawalResult.data) {
    operationKind = "withdrawal";
    if (transaction.type !== "payout") {
      return json({
        error: "Webhook transaction type does not match the saved request",
      }, 409);
    }
    if (Number(withdrawalResult.data.amount_ugx) !== amount) {
      return json(
        { error: "Webhook amount does not match the saved request" },
        409,
      );
    }
    const result = await serviceClient.rpc("wallet_settle_withdrawal", {
      p_user_id: withdrawalResult.data.user_id,
      p_external_reference: reference,
      p_status: finalStatus,
      p_provider_reference: providerReference,
    });
    settlementError = result.error?.message ?? null;
  } else if (payoutResult.data) {
    operationKind = "platform_payout";
    if (transaction.type !== "payout") {
      return json({
        error: "Webhook transaction type does not match the saved request",
      }, 409);
    }
    if (Number(payoutResult.data.amount_ugx) !== amount) {
      return json(
        { error: "Webhook amount does not match the saved request" },
        409,
      );
    }
    const result = await serviceClient.rpc("admin_settle_platform_payout", {
      p_payout_id: payoutResult.data.id,
      p_actor_id: payoutResult.data.actor_id,
      p_status: finalStatus,
      p_provider_reference: providerReference,
    });
    settlementError = result.error?.message ?? null;
  } else {
    return json({ error: "Payment request lookup failed" }, 500);
  }
  if (settlementError) {
    console.error(JSON.stringify({
      event: "nylonpay_webhook_settlement_failed",
      kind: operationKind,
      status: finalStatus,
    }));
    return json(
      { error: "Payment status received but account update failed" },
      503,
    );
  }
  return json({ ok: true });
});
