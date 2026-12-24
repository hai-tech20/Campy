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
const PAYMENT_POLL_TIMEOUT_MS = 70_000;
const PAYMENT_POLL_INTERVAL_MS = 30_000;
const MIN_WITHDRAWAL_UGX = 2_000;

/// Computes the ObPay UGX payout fee from GET /payout-methods?currency=UGX.
/// Includes a safe fallback matching ObPay's documented UGX rule when the
/// live fee object cannot be read.
const computeObpayPayoutFee = async (
  amountUgx: number,
  secretKey: string,
): Promise<{
  minimumUgx: number;
  providerFeeUgx: number;
  source: "live" | "fallback";
}> => {
  const fallbackFee = Math.max(Math.ceil(amountUgx * 0.045), 1_000);
  try {
    const reply = await obpayRequest(
      "GET",
      "/payout-methods?currency=UGX",
      secretKey,
    );
    if (!reply.ok || !reply.data) {
      return {
        minimumUgx: MIN_WITHDRAWAL_UGX,
        providerFeeUgx: fallbackFee,
        source: "fallback",
      };
    }
    const rawMin = Number(reply.data.minimum ?? MIN_WITHDRAWAL_UGX);
    const minimumUgx = Math.max(
      MIN_WITHDRAWAL_UGX,
      Number.isFinite(rawMin) ? Math.ceil(rawMin) : MIN_WITHDRAWAL_UGX,
    );
    const feeObj = isRecord(reply.data.fee) ? reply.data.fee : null;
    if (!feeObj) {
      return { minimumUgx, providerFeeUgx: fallbackFee, source: "fallback" };
    }
    const feeType = String(feeObj.type ?? "percent").toLowerCase();
    const fixedFee = Number(feeObj.amount ?? feeObj.fixed ?? 0);
    const percent = Number(feeObj.percent ?? 0);
    const floor = Number(feeObj.floor ?? 0);
    let computed = fallbackFee;
    if (feeType === "fixed" || feeType === "flat") {
      computed = Number.isFinite(fixedFee) && fixedFee >= 0
        ? Math.ceil(fixedFee)
        : fallbackFee;
    } else if (Number.isFinite(percent) && percent >= 0) {
      computed = Math.max(
        Math.ceil((amountUgx * percent) / 100),
        Number.isFinite(floor) && floor >= 0 ? Math.ceil(floor) : 0,
      );
    }
    return { minimumUgx, providerFeeUgx: computed, source: "live" };
  } catch {
    return {
      minimumUgx: MIN_WITHDRAWAL_UGX,
      providerFeeUgx: fallbackFee,
      source: "fallback",
    };
  }
};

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

const preSubmitError = (error: string, status: number) =>
  json({ error, submitted: false }, status);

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
): Promise<
  | { kind: "ok"; transaction: NonNullable<ReturnType<typeof parseObpayTransaction>> }
  | { kind: "not_found" }
  | { kind: "mismatch" }
> => {
  const result = await obpayRequest(
    "GET",
    `/transactions/${encodeURIComponent(reference)}`,
    secretKey,
  );
  if (result.status === 404) return { kind: "not_found" };
  if (!result.ok || !result.data) return { kind: "mismatch" };
  const transaction = parseObpayTransaction(result.data);
  if (
    !transaction ||
    transaction.reference !== reference ||
    transaction.currency !== "UGX" ||
    (expected.type && transaction.type !== expected.type) ||
    (expected.amount !== undefined && transaction.amount !== expected.amount)
  ) {
    return { kind: "mismatch" };
  }
  return { kind: "ok", transaction };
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
    return preSubmitError("ObPay configuration is incomplete", 503);
  }

  let payload: Record<string, unknown>;
  try {
    const body: unknown = await request.json();
    if (!isRecord(body)) return preSubmitError("Invalid request body", 400);
    payload = body;
  } catch {
    return preSubmitError("Invalid JSON", 400);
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
      "payout_quote",
    ].includes(action)
  ) {
    return preSubmitError("Unknown action", 400);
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
  if (!user) return preSubmitError("Authentication required", 401);

  const reference = String(payload.externalReference ?? "");
  const amount = Number(payload.amount);

  if (action === "payout_quote") {
    if (!Number.isSafeInteger(amount) || amount <= 0) {
      return preSubmitError("Enter a valid whole-UGX withdrawal amount", 400);
    }
    const quote = await computeObpayPayoutFee(amount, secretKey);
    const platformFeeUgx = Math.round(amount * 0.035);
    const totalDebitUgx = amount + quote.providerFeeUgx + platformFeeUgx;
    return json({
      amountUgx: amount,
      minimumUgx: quote.minimumUgx,
      providerFeeUgx: quote.providerFeeUgx,
      platformFeeUgx,
      totalDebitUgx,
      source: quote.source,
    });
  }

  // References are either plain 36-char UUIDs (preferred — ObPay caps
  // references at 40 characters and truncates longer values) or legacy
  // prefixed UUIDs if an older migration generated one.
  const CAMPY_REF_RE =
    /^(?:CAMPY-[A-Z]+-)?[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
  if (action !== "status" && !CAMPY_REF_RE.test(reference)) {
    return preSubmitError("A unique UUID payment reference is required", 400);
  }
  if (action !== "status" && reference.length > 40) {
    return preSubmitError("Payment reference must be 40 characters or fewer", 400);
  }

  let operationKind:
    | "wallet_deposit"
    | "wallet_withdrawal"
    | "platform_payout"
    | null = null;
  let operationId: string | null = null;
  let operationAmount: number | null = null;
  let reservedProviderFeeUgx = 0;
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
    if (quoteError) return preSubmitError(quoteError.message, 400);
    const amountUgx = Number(firstRow(quoteData)?.amount_ugx);
    if (!Number.isSafeInteger(amountUgx) || amountUgx <= 0) {
      return preSubmitError("Could not verify the advertising price", 500);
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

  if (action === "withdraw") {
    const liveQuote = await computeObpayPayoutFee(paymentAmount, secretKey);
    if (paymentAmount < liveQuote.minimumUgx) {
      await serviceClient.rpc("wallet_settle_withdrawal", {
        p_user_id: user.id,
        p_external_reference: reference,
        p_status: "FAILED",
        p_provider_reference: null,
      });
      return preSubmitError(
        `Minimum withdrawal is UGX ${liveQuote.minimumUgx.toLocaleString("en-US")}.`,
        400,
      );
    }
    if (reservedProviderFeeUgx < liveQuote.providerFeeUgx) {
      await serviceClient.rpc("wallet_settle_withdrawal", {
        p_user_id: user.id,
        p_external_reference: reference,
        p_status: "FAILED",
        p_provider_reference: null,
      });
      return preSubmitError(
        `ObPay withdrawal fee is UGX ${liveQuote.providerFeeUgx.toLocaleString("en-US")}. Please review the updated total and try again.`,
        400,
      );
    }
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
      return preSubmitError("Payment request is missing or expired", 400);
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
      console.error(JSON.stringify({
        event: "obpay_verify_pending_rpc_failed",
        rpcName,
        code: error.code ?? null,
      }));
      return preSubmitError("Could not verify the payment request", 500);
    }
    const operation = firstRow(data);
    if (!operation) {
      return preSubmitError(
        "Payment request was already settled or not found",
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
      return preSubmitError(
        "Payment details do not match the saved request",
        400,
      );
    }
    operationAmount = Number(operation.amount_ugx);
    reservedProviderFeeUgx = isWithdrawal
      ? Math.max(0, Number(operation.provider_fee_ugx ?? 0))
      : 0;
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
      console.error(JSON.stringify({
        event: "obpay_profile_read_failed",
        action,
        code: profileError.code ?? null,
      }));
      return preSubmitError("Could not read the payment profile", 500);
    }
    customerName = customerName || String(profile?.name ?? "").trim();
    if (!phone || !customerName) {
      return preSubmitError(
        "A valid mobile number and customer name are required",
        400,
      );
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
    return preSubmitError("A valid whole-UGX amount is required", 400);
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
      const lookup = await verifyObpayTransaction(reference, secretKey, {
        amount: operationAmount ?? undefined,
        type: expectedType,
      });
      if (lookup.kind === "not_found") {
        return json(
          { error: "ObPay has no record of that transaction yet" },
          404,
        );
      }
      if (lookup.kind !== "ok") {
        return json({ error: "ObPay transaction details did not match" }, 502);
      }
      const verified = lookup.transaction;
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

  if (action === "withdraw") {
    const liveQuote = await computeObpayPayoutFee(paymentAmount, secretKey);
    if (paymentAmount < liveQuote.minimumUgx) {
      await serviceClient.rpc("wallet_settle_withdrawal", {
        p_user_id: user.id,
        p_external_reference: reference,
        p_status: "FAILED",
        p_provider_reference: null,
      });
      return preSubmitError(
        `Minimum withdrawal is UGX ${liveQuote.minimumUgx.toLocaleString("en-US")}.`,
        400,
      );
    }
    if (reservedProviderFeeUgx < liveQuote.providerFeeUgx) {
      await serviceClient.rpc("wallet_settle_withdrawal", {
        p_user_id: user.id,
        p_external_reference: reference,
        p_status: "FAILED",
        p_provider_reference: null,
      });
      return preSubmitError(
        `ObPay withdrawal fee is UGX ${liveQuote.providerFeeUgx.toLocaleString("en-US")}. Please review the updated total and try again.`,
        400,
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
      console.error(JSON.stringify({
        event: "obpay_claim_rpc_failed",
        claimRpc,
        code: claimError.code ?? null,
      }));
      return preSubmitError("Could not safely start the payment", 500);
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
        code: intentError.code ?? null,
      }));
      return preSubmitError("Could not safely start the payment", 500);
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
    const providerCode = typeof created.body?.code === "string"
      ? created.body.code
      : null;
    const providerError = typeof created.body?.error === "string"
      ? created.body.error.trim()
      : null;
    console.error(JSON.stringify({
      event: "obpay_provider_rejected",
      action,
      status: created.status,
      code: providerCode,
      error: providerError ? providerError.slice(0, 200) : null,
    }));

    // ObPay explicitly did NOT submit or create a transaction on 429
    // (e.g. collection_cooldown / rate limit) or 400/422 validation failures
    // (except duplicate/conflict 409, uncertain 202, or 5xx). Release the
    // local pending row right away so the user isn't forced to check status
    // on a payment that was never sent, and refund reserved withdrawals.
    const definitelyNotSent = created.status === 429 ||
      created.status === 400 ||
      created.status === 422;
    if (definitelyNotSent && operationKind) {
      const releaseRpc = operationKind === "wallet_deposit"
        ? "wallet_settle_deposit"
        : operationKind === "wallet_withdrawal"
        ? "wallet_settle_withdrawal"
        : "admin_settle_platform_payout";
      const releaseParams = operationKind === "platform_payout"
        ? {
          p_payout_id: operationId,
          p_actor_id: user.id,
          p_status: "FAILED",
          p_provider_reference: null,
        }
        : {
          p_user_id: user.id,
          p_external_reference: reference,
          p_status: "FAILED",
          p_provider_reference: null,
        };
      const { error: releaseError } = await serviceClient.rpc(
        releaseRpc,
        releaseParams,
      );
      if (releaseError) {
        console.error(JSON.stringify({
          event: "obpay_release_unstarted_failed",
          releaseRpc,
          code: releaseError.code ?? null,
        }));
      }
    }

    const clientMessage = providerCode === "collection_cooldown"
      ? (providerError ??
        "Collections to this number are temporarily blocked for 24 hours after two failed or cancelled attempts. Please try another mobile-money number.")
      : providerError ??
        "ObPay could not start this payment. Nothing was charged — please try again.";

    return json(
      {
        error: clientMessage,
        code: providerCode,
        retryAfter: created.body?.retry_after ?? null,
        blockedUntil: created.body?.blocked_until ?? null,
        submitted: !definitelyNotSent,
      },
      created.status === 429
        ? 429
        : created.status >= 400 && created.status < 500
        ? 400
        : 502,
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
  const isDuplicate = creationData.duplicate === true;
  const promptSent = !isDuplicate && creationData.prompt_sent === true;
  const checkoutCandidate = creationData.checkout_url;
  const checkoutUrl = typeof checkoutCandidate === "string" &&
      checkoutCandidate.startsWith("https://")
    ? checkoutCandidate
    : null;
  const creationStatus = String(creationData.status ?? "pending").toLowerCase();
  let finalStatus: "SUCCEEDED" | "FAILED" | "PENDING" = "PENDING";
  let verifiedProviderRef: string | null = null;
  let verifiedRawStatus: string | null = creationStatus;
  let verifiedMessage: string | null = typeof creationData.message === "string"
    ? creationData.message
    : null;

  // MoMo collections are created as "pending" while the customer approves the
  // PIN on their phone. ObPay docs ask merchants to poll pending references no
  // faster than every 30 seconds, so wait 30s between checks for pending items
  // (terminal creation responses verify immediately). Anything still pending
  // after timeout settles via obpay-webhook or the app's status check.
  const creationLooksTerminal = [
    "success",
    "successful",
    "failed",
    "cancelled",
    "canceled",
    "declined",
  ].includes(creationStatus);
  const pollDeadline = Date.now() + PAYMENT_POLL_TIMEOUT_MS;
  let attempts = 0;
  while (finalStatus === "PENDING") {
    if (attempts > 0 || !creationLooksTerminal) {
      if (Date.now() + PAYMENT_POLL_INTERVAL_MS > pollDeadline) break;
      await new Promise((resolve) =>
        setTimeout(resolve, PAYMENT_POLL_INTERVAL_MS)
      );
    } else if (Date.now() >= pollDeadline) {
      break;
    }
    attempts++;
    try {
      const lookup = await verifyObpayTransaction(reference, secretKey, {
        amount: paymentAmount,
        type: expectedType,
      });
      if (lookup.kind !== "ok" || lookup.transaction.status === "PENDING") {
        continue;
      }
      const verified = lookup.transaction;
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

  if (finalStatus === "FAILED" && !verifiedMessage) {
    verifiedMessage = isPayout
      ? "The withdrawal was not completed and the funds have been returned to your wallet."
      : verifiedRawStatus?.includes("cancel")
      ? "Payment was cancelled. Nothing was charged — you can try again."
      : "Payment was not completed. Nothing was charged — you can try again.";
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
