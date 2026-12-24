import { createClient } from "npm:@supabase/supabase-js@2";
import {
  AdIntent,
  firstRow,
  isRecord,
  parseObpayTransaction,
  settleObpayTransaction,
  UUID_RE,
} from "../_shared/obpay_settle.ts";

const OBPAY_BASE_URL = "https://obpay.online/api/public/v1";
const PROVIDER_TIMEOUT_MS = 25_000;
const PAYMENT_POLL_TIMEOUT_MS = 90_000;
const PAYMENT_POLL_INTERVAL_MS = 2_000;

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });

const ugandanPhone = (value: unknown) => {
  let digits = String(value ?? "").replace(/\D/g, "");
  if (digits.startsWith("256")) return digits;
  if (digits.startsWith("0")) digits = digits.slice(1);
  return digits.length === 9 ? `256${digits}` : "";
};

type ApiReply = {
  ok: boolean;
  status: number;
  data: Record<string, unknown> | null;
  body: Record<string, unknown> | null;
  uncertain: boolean;
};

const obpayRequest = async (
  method: "GET" | "POST",
  path: string,
  secretKey: string,
  payload?: Record<string, unknown>,
): Promise<ApiReply> => {
  const response = await fetch(`${OBPAY_BASE_URL}${path}`, {
    method,
    headers: {
      Authorization: `Bearer ${secretKey}`,
      ...(payload ? { "Content-Type": "application/json" } : {}),
    },
    ...(payload ? { body: JSON.stringify(payload) } : {}),
    signal: AbortSignal.timeout(PROVIDER_TIMEOUT_MS),
  });
  let body: unknown;
  try {
    body = await response.json();
  } catch {
    return {
      ok: false,
      status: response.status,
      data: null,
      body: null,
      uncertain: response.status === 202,
    };
  }
  const record = isRecord(body) ? body : null;
  return {
    ok: response.ok && record?.success === true,
    status: response.status,
    data: isRecord(record?.data) ? record.data : null,
    body: record,
    uncertain: response.status === 202 &&
      record?.submission_state === "uncertain",
  };
};

/// Server-side lookup before any fulfillment. Never trust a creation response,
/// redirect or callback on its own.
const verifyObpayTransaction = async (
  reference: string,
  secretKey: string,
  expected: { amount?: number; type?: "collection" | "payout" },
) => {
  const result = await obpayRequest(
    "GET",
    `/transactions/${encodeURIComponent(reference)}`,
    secretKey,
  );
  if (!result.ok || !result.data) return null;
  const transaction = parseObpayTransaction(result.data);
  if (
    !transaction ||
    transaction.reference !== reference ||
    transaction.currency !== "UGX" ||
    (expected.type && transaction.type !== expected.type) ||
    (expected.amount !== undefined && transaction.amount !== expected.amount)
  ) {
    return null;
  }
  return transaction;
};

Deno.serve(async (request) => {
  if (request.method === "OPTIONS") return json({}, 204);
  if (request.method !== "POST") {
    return json({ error: "Method not allowed" }, 405);
  }

  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  const secretKey = Deno.env.get("OBPAY_SECRET_KEY")?.trim();
  const missing = [
    !supabaseUrl ? "SUPABASE_URL" : null,
    !serviceRoleKey ? "SUPABASE_SERVICE_ROLE_KEY" : null,
    !secretKey ? "OBPAY_SECRET_KEY" : null,
  ].filter((value): value is string => value !== null);
  if (missing.length || !supabaseUrl || !serviceRoleKey || !secretKey) {
    console.error(JSON.stringify({
      event: "obpay_gateway_configuration_incomplete",
      missing,
    }));
    return json({ error: "ObPay configuration is incomplete" }, 503);
  }

  let payload: Record<string, unknown>;
  try {
    const body: unknown = await request.json();
    if (!isRecord(body)) return json({ error: "Invalid request body" }, 400);
    payload = body;
  } catch {
    return json({ error: "Invalid JSON" }, 400);
  }

  const action = String(payload.action ?? "");
  if (
    ![
      "deposit",
      "wallet_deposit",
      "withdraw",
      "admin_payout",
      "advertise",
      "advertise_event",
      "status",
    ].includes(action)
  ) {
    return json({ error: "Unknown action" }, 400);
  }

  const authorization = request.headers.get("Authorization") ?? "";
  const userClient = createClient(supabaseUrl, serviceRoleKey, {
    global: { headers: { Authorization: authorization } },
  });
  const serviceClient = createClient(supabaseUrl, serviceRoleKey, {
    auth: { autoRefreshToken: false, persistSession: false },
  });
  const {
    data: { user },
  } = await userClient.auth.getUser();
  if (!user) return json({ error: "Authentication required" }, 401);

  const reference = String(payload.externalReference ?? "");
  const amount = Number(payload.amount);
  // References are either plain UUIDs (product/ticket/ad payments) or
  // prefixed UUIDs generated by the database for wallet operations:
  //   CAMPY-DP-<uuid>  — wallet deposit
  //   CAMPY-WD-<uuid>  — wallet withdrawal
  //   CAMPY-PLATFORM-<uuid> — platform payout
  const CAMPY_REF_RE =
    /^(?:CAMPY-[A-Z]+-)?[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
  if (action !== "status" && !CAMPY_REF_RE.test(reference)) {
    return json({ error: "A unique UUID payment reference is required" }, 400);
  }

  let operationKind:
    | "wallet_deposit"
    | "wallet_withdrawal"
    | "platform_payout"
    | null = null;
  let operationId: string | null = null;
  let operationAmount: number | null = null;
  let adIntent: AdIntent | null = null;

  if (action === "advertise" || action === "advertise_event") {
    const isEvent = action === "advertise_event";
    const entityId = String(
      isEvent ? payload.eventId ?? "" : payload.listingId ?? "",
    );
    const includeSpotlight = payload.includeSpotlight === true;
    const includePopup = payload.includePopup === true;
    const tierUgx = typeof payload.tierUgx === "number"
      ? payload.tierUgx
      : null;
    if (!entityId || !payload.msisdn || (!includeSpotlight && !includePopup)) {
      return json({ error: "Advertising payment details are incomplete" }, 400);
    }
    const { data: quoteData, error: quoteError } = await userClient.rpc(
      isEvent ? "quote_event_advertising" : "quote_product_advertising",
      {
        [isEvent ? "p_event_id" : "p_listing_id"]: entityId,
        p_tier_ugx: tierUgx,
        p_include_spotlight: includeSpotlight,
        p_include_popup: includePopup,
      },
    );
    if (quoteError) return json({ error: quoteError.message }, 400);
    const amountUgx = Number(firstRow(quoteData)?.amount_ugx);
    if (!Number.isSafeInteger(amountUgx) || amountUgx <= 0) {
      return json({ error: "Could not verify the advertising price" }, 500);
    }
    adIntent = {
      kind: isEvent ? "advertise_event" : "advertise",
      userId: user.id,
      entityId,
      tierUgx,
      includeSpotlight,
      includePopup,
      amountUgx,
    };
  }

  if (
    action === "wallet_deposit" ||
    action === "withdraw" ||
    action === "admin_payout"
  ) {
    operationId = typeof payload.operationId === "string"
      ? payload.operationId
      : null;
    if (!operationId) {
      return json({ error: "Payment request is missing or expired" }, 400);
    }
    const isDeposit = action === "wallet_deposit";
    const isWithdrawal = action === "withdraw";
    const rpcName = isDeposit
      ? "wallet_is_pending_deposit"
      : isWithdrawal
      ? "wallet_is_pending_withdrawal"
      : "admin_is_pending_platform_payout";
    const rpcParams = isDeposit
      ? { p_deposit_id: operationId, p_user_id: user.id }
      : isWithdrawal
      ? { p_withdrawal_id: operationId, p_user_id: user.id }
      : { p_payout_id: operationId, p_actor_id: user.id };
    const { data, error } = await serviceClient.rpc(rpcName, rpcParams);
    if (error) {
      return json({ error: "Could not verify the payment request" }, 500);
    }
    const operation = firstRow(data);
    if (!operation) {
      return json(
        { error: "Payment request was already settled or not found" },
        409,
      );
    }
    const savedPhone = ugandanPhone(operation.phone);
    const requestPhone = ugandanPhone(payload.msisdn);
    if (
      operation.external_reference !== reference ||
      Number(operation.amount_ugx) !== amount ||
      !savedPhone ||
      savedPhone !== requestPhone
    ) {
      return json(
        { error: "Payment details do not match the saved request" },
        400,
      );
    }
    operationAmount = Number(operation.amount_ugx);
    operationKind = isDeposit
      ? "wallet_deposit"
      : isWithdrawal
      ? "wallet_withdrawal"
      : "platform_payout";
  }

  if (action === "status") {
    if (!CAMPY_REF_RE.test(reference)) {
      return json({ error: "A valid transaction reference is required" }, 400);
    }
    const { data: withdrawalData, error: withdrawalError } = await serviceClient
      .rpc("wallet_pending_withdrawal_for_reference", {
        p_external_reference: reference,
        p_user_id: user.id,
      });
    if (withdrawalError) {
      return json({ error: "Could not verify the payment request" }, 500);
    }
    const withdrawal = firstRow(withdrawalData);
    if (withdrawal) {
      operationKind = "wallet_withdrawal";
      operationId = String(withdrawal.id);
      operationAmount = Number(withdrawal.amount_ugx);
    } else {
      const { data: depositData, error: depositError } = await serviceClient
        .rpc("wallet_pending_deposit_for_reference", {
          p_external_reference: reference,
          p_user_id: user.id,
        });
      if (depositError) {
        return json({ error: "Could not verify the deposit request" }, 500);
      }
      const deposit = firstRow(depositData);
      if (deposit) {
        operationKind = "wallet_deposit";
        operationId = String(deposit.id);
        operationAmount = Number(deposit.amount_ugx);
      }
    }
    if (!operationKind) {
      const { data: isAdmin, error: adminError } = await userClient.rpc(
        "is_campy_admin",
      );
      if (adminError) {
        return json({ error: "Could not verify admin access" }, 500);
      }
      if (isAdmin === true) {
        const { data: payoutData, error: payoutError } = await serviceClient
          .rpc("admin_pending_platform_payout_for_reference", {
            p_external_reference: reference,
          });
        if (payoutError) {
          return json({ error: "Could not verify the platform payout" }, 500);
        }
        const payout = firstRow(payoutData);
        if (payout) {
          operationKind = "platform_payout";
          operationId = String(payout.id);
          operationAmount = Number(payout.amount_ugx);
        }
      }
    }
    if (!operationKind || operationAmount === null) {
      return json(
        { error: "No pending transaction matches that reference" },
        404,
      );
    }
  }

  let customerName = String(payload.name ?? "").trim();
  let phone = ugandanPhone(payload.msisdn);
  if (action !== "status") {
    const { data: profile, error: profileError } = await serviceClient
      .from("profiles")
      .select("name")
      .eq("id", user.id)
      .maybeSingle();
    if (profileError) {
      return json({ error: "Could not read the payment profile" }, 500);
    }
    customerName = customerName || String(profile?.name ?? "").trim();
    if (!phone || !customerName) {
      return json({
        error: "A valid mobile number and customer name are required",
      }, 400);
    }
  }
  const isPayout = action === "withdraw" || action === "admin_payout";
  const paymentAmount = action === "status"
    ? 0
    : adIntent?.amountUgx ?? amount;
  if (
    action !== "status" &&
    (!Number.isSafeInteger(paymentAmount) || paymentAmount <= 0)
  ) {
    return json({ error: "A valid whole-UGX amount is required" }, 400);
  }

  const callbackUrl = `${supabaseUrl}/functions/v1/obpay-webhook`;
  const resultResponse = (
    status: "SUCCEEDED" | "FAILED" | "PENDING",
    options: {
      transactionId?: string | null;
      rawStatus?: string | null;
      promptSent?: boolean;
      checkoutUrl?: string | null;
      message?: string | null;
    } = {},
  ) =>
    json({
      providerStatus: 200,
      result: {
        response: "OK",
        data: {
          transactionStatus: status,
          reference,
          transactionId: options.transactionId ?? null,
          status: options.rawStatus ?? status.toLowerCase(),
          failureReason: options.message ?? null,
          promptSent: options.promptSent ?? false,
          checkoutUrl: options.checkoutUrl ?? null,
        },
      },
    });

  if (action === "status") {
    const expectedType = operationKind === "wallet_deposit"
      ? "collection"
      : "payout";
    try {
      const verified = await verifyObpayTransaction(reference, secretKey, {
        amount: operationAmount ?? undefined,
        type: expectedType,
      });
      if (!verified) {
        return json({ error: "ObPay transaction details did not match" }, 502);
      }
      const settlement = await settleObpayTransaction(
        serviceClient,
        verified,
      );
      if (!settlement.ok) {
        return json({ error: settlement.error }, settlement.status);
      }
      return resultResponse(verified.status, {
        transactionId: verified.providerReference,
        rawStatus: verified.status.toLowerCase(),
      });
    } catch (error) {
      console.error(JSON.stringify({
        event: "obpay_status_lookup_failed",
        errorName: error instanceof Error ? error.name : "Error",
      }));
      return json(
        {
          error:
            "Could not check the ObPay transaction. Keep this reference and check again.",
        },
        502,
      );
    }
  }

  if (
    action === "wallet_deposit" ||
    action === "withdraw" ||
    action === "admin_payout"
  ) {
    const claimRpc = action === "wallet_deposit"
      ? "wallet_mark_deposit_submitted"
      : action === "withdraw"
      ? "wallet_mark_withdrawal_submitted"
      : "admin_mark_platform_payout_submitted";
    const claimParams = action === "wallet_deposit"
      ? { p_deposit_id: operationId, p_user_id: user.id }
      : action === "withdraw"
      ? { p_withdrawal_id: operationId, p_user_id: user.id }
      : { p_payout_id: operationId, p_actor_id: user.id };
    const { data: claimed, error: claimError } = await serviceClient.rpc(
      claimRpc,
      claimParams,
    );
    if (claimError) {
      return json({ error: "Could not safely start the payment" }, 500);
    }
    if (claimed !== true) {
      return json({
        error:
          "This request was already sent. Check its status before retrying.",
      }, 409);
    }
  }

  const description = isPayout
    ? String(payload.reason ?? "Campy wallet withdrawal")
    : String(
      payload.reason ??
        (action === "advertise"
          ? "Campy product advertising"
          : action === "advertise_event"
          ? "Campy event advertising"
          : "Campy payment"),
    );
  const path = isPayout ? "/payouts" : "/collect";
  const requestBody: Record<string, unknown> = {
    reference,
    amount: paymentAmount,
    currency: "UGX",
    phone_number: phone,
    customer_name: customerName,
    description,
    callback_url: callbackUrl,
    metadata: { campyAction: action, userId: user.id },
  };

  if (adIntent) {
    const { error: intentError } = await serviceClient
      .from("obpay_payment_intents")
      .upsert(
        {
          external_reference: reference,
          kind: adIntent.kind,
          user_id: adIntent.userId,
          entity_id: adIntent.entityId,
          tier_ugx: adIntent.tierUgx,
          include_spotlight: adIntent.includeSpotlight,
          include_popup: adIntent.includePopup,
          amount_ugx: adIntent.amountUgx,
        },
        { onConflict: "external_reference", ignoreDuplicates: true },
      );
    if (intentError) {
      console.error(JSON.stringify({
        event: "obpay_ad_intent_save_failed",
        action,
      }));
      return json({ error: "Could not safely start the payment" }, 500);
    }
  }

  let created: ApiReply;
  try {
    created = await obpayRequest("POST", path, secretKey, requestBody);
  } catch (error) {
    console.error(JSON.stringify({
      event: "obpay_provider_request_failed",
      action,
      errorName: error instanceof Error ? error.name : "Error",
    }));
    return json(
      {
        error:
          "Could not confirm the ObPay request. Check this reference before retrying; do not pay twice.",
      },
      502,
    );
  }

  const expectedType = isPayout ? "payout" : "collection";
  const creationData = created.data;
  if (created.uncertain || (!created.ok && created.status === 202)) {
    return resultResponse("PENDING", {
      message: created.body?.error ??
        "The payment request could not be confirmed. Check this reference before retrying.",
    });
  }
  if (!created.ok || !creationData) {
    return json(
      {
        error: created.body?.error ??
          "ObPay rejected the payment request. Check this reference before retrying.",
      },
      created.status >= 400 && created.status < 500 ? 400 : 502,
    );
  }
  if (
    String(creationData.reference ?? "") !== reference ||
    Number(creationData.amount ?? paymentAmount) !== paymentAmount ||
    String(creationData.currency ?? "UGX").toUpperCase() !== "UGX"
  ) {
    return json(
      { error: "ObPay transaction details did not match the request" },
      502,
    );
  }

  // A successful creation is NOT delivery confirmation. Only a verified lookup
  // with status "success" and matching amount/type permits settlement.
  const promptSent = creationData.prompt_sent === true;
  const checkoutCandidate = creationData.checkout_url;
  const checkoutUrl = typeof checkoutCandidate === "string" &&
      checkoutCandidate.startsWith("https://")
    ? checkoutCandidate
    : null;
  const creationStatus = String(creationData.status ?? "pending");
  let finalStatus: "SUCCEEDED" | "FAILED" | "PENDING" = "PENDING";
  let verifiedProviderRef: string | null = null;
  let verifiedRawStatus: string | null = creationStatus;
  let verifiedMessage: string | null = typeof creationData.message === "string"
    ? creationData.message
    : null;

  // MoMo collections can be created as "pending" while the customer approves
  // the PIN on their phone. Poll until a terminal status (or timeout), then
  // settle from the live lookup so product, ticket and wallet purchases finish
  // in one request just like they did with the previous aggregator.
  const pollDeadline = Date.now() + PAYMENT_POLL_TIMEOUT_MS;
  let attempts = 0;
  while (finalStatus === "PENDING" && Date.now() < pollDeadline) {
    if (attempts > 0) {
      await new Promise((resolve) =>
        setTimeout(resolve, PAYMENT_POLL_INTERVAL_MS)
      );
    }
    attempts++;
    try {
      const verified = await verifyObpayTransaction(reference, secretKey, {
        amount: paymentAmount,
        type: expectedType,
      });
      if (!verified || verified.status === "PENDING") continue;
      const settlement = await settleObpayTransaction(
        serviceClient,
        verified,
        adIntent,
      );
      if (!settlement.ok) {
        return json({ error: settlement.error }, settlement.status);
      }
      finalStatus = verified.status;
      verifiedProviderRef = verified.providerReference;
      verifiedRawStatus = verified.status.toLowerCase();
      verifiedMessage = null;
    } catch (error) {
      console.error(JSON.stringify({
        event: "obpay_verification_poll_failed",
        action,
        attempt: attempts,
        errorName: error instanceof Error ? error.name : "Error",
      }));
    }
  }

  if (finalStatus === "PENDING") {
    verifiedMessage = promptSent
      ? "Approve the payment on your phone."
      : checkoutUrl
      ? "Complete the payment in the secure checkout."
      : verifiedMessage ??
        "Your payment is processing. Check this reference before retrying.";
  }
  return resultResponse(finalStatus, {
    transactionId: verifiedProviderRef,
    rawStatus: verifiedRawStatus,
    promptSent,
    checkoutUrl: finalStatus === "PENDING" ? checkoutUrl : null,
    message: verifiedMessage,
  });
});
