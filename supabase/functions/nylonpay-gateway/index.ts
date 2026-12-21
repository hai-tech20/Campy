import { createClient } from "npm:@supabase/supabase-js@2";
import {
  apiSecretMatchesMode,
  modeForApiKey,
} from "../_shared/nylonpay_mode.ts";

const NYLONPAY_API_URL = "https://api.nylonpay.com/api/services";
const PROVIDER_REQUEST_TIMEOUT_MS = 30_000;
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

const isRecord = (value: unknown): value is Record<string, unknown> =>
  value !== null && typeof value === "object" && !Array.isArray(value);

const firstRow = (value: unknown): Record<string, unknown> | null =>
  Array.isArray(value) && isRecord(value[0]) ? value[0] : null;

const isUuid = (value: string) =>
  /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i
    .test(value);

const ugandanPhone = (value: unknown) => {
  let digits = String(value ?? "").replace(/\D/g, "");
  if (digits.startsWith("256")) return `+${digits}`;
  if (digits.startsWith("0")) digits = digits.slice(1);
  return digits.length === 9 ? `+256${digits}` : "";
};

const nylonStatus = (status: unknown) => {
  switch (status) {
    case "successful":
      return "SUCCEEDED";
    case "failed":
    case "cancelled":
      return "FAILED";
    case "pending":
    case "processing":
    case "on_hold":
      return "PENDING";
    default:
      return null;
  }
};

type ProviderReply = {
  data: unknown;
  error: string | null;
  status: number;
};

const nylonPost = async (
  action: string,
  payload: Record<string, unknown>,
  accessToken?: string,
): Promise<ProviderReply> => {
  const headers: Record<string, string> = {
    "Content-Type": "application/json",
  };
  if (accessToken) headers.Authorization = `Bearer ${accessToken}`;
  const response = await fetch(NYLONPAY_API_URL, {
    method: "POST",
    headers,
    body: JSON.stringify({
      intent: "execute",
      service: "rest",
      action,
      payload,
    }),
    signal: AbortSignal.timeout(PROVIDER_REQUEST_TIMEOUT_MS),
  });
  let body: unknown;
  try {
    body = await response.json();
  } catch {
    return {
      data: null,
      error: "Nylon Pay returned an invalid response.",
      status: response.status,
    };
  }
  if (!response.ok || !isRecord(body) || body.status !== true) {
    return {
      data: null,
      error: isRecord(body) && typeof body.message === "string"
        ? body.message
        : "Nylon Pay rejected the request.",
      status: response.status,
    };
  }
  return { data: body.data, error: null, status: response.status };
};

const createNylonSession = (
  apiKey: string,
  apiSecret: string,
) => {
  let accessToken: string | null = null;
  let tokenExpiresAt = 0;
  const authenticate = async () => {
    if (accessToken && Date.now() < tokenExpiresAt) return;
    const response = await nylonPost("auth", { apiKey, apiSecret });
    if (response.error || !isRecord(response.data)) {
      throw new Error(response.error ?? "Nylon Pay authentication failed.");
    }
    const token = response.data.accessToken;
    if (typeof token !== "string" || !token) {
      throw new Error("Nylon Pay did not return an access token.");
    }
    const expiresIn = Number(response.data.expiresIn);
    accessToken = token;
    tokenExpiresAt = Date.now() +
      (Number.isFinite(expiresIn) && expiresIn > 60
        ? (expiresIn - 60) * 1000
        : 55 * 60 * 1000);
  };

  const request = async (action: string, payload: Record<string, unknown>) => {
    if (!accessToken || Date.now() >= tokenExpiresAt) await authenticate();
    let response = await nylonPost(action, payload, accessToken ?? undefined);
    if (response.status === 401) {
      accessToken = null;
      await authenticate();
      response = await nylonPost(action, payload, accessToken ?? undefined);
    }
    if (response.error) throw new Error(response.error);
    return response.data;
  };
  return { authenticate, request };
};

const nylonTransaction = async (
  action: "collect-payment" | "make-payout",
  payload: Record<string, unknown>,
  reference: string,
  request: ReturnType<typeof createNylonSession>["request"],
) => {
  const initialTransaction = await request(action, payload);
  if (!isRecord(initialTransaction)) {
    throw new Error("Nylon Pay returned no transaction details.");
  }
  let transaction: Record<string, unknown> = initialTransaction;

  const deadline = Date.now() + PAYMENT_POLL_TIMEOUT_MS;
  while (
    !["successful", "failed", "cancelled"].includes(
      String(transaction.status ?? ""),
    ) &&
    Date.now() < deadline
  ) {
    await new Promise((resolve) =>
      setTimeout(resolve, PAYMENT_POLL_INTERVAL_MS)
    );
    const status = await request("get-status", { reference });
    if (!isRecord(status)) {
      throw new Error("Nylon Pay returned an invalid transaction status.");
    }
    transaction = status;
  }

  const details = await request("get-transaction", { reference });
  if (!isRecord(details)) {
    throw new Error("Nylon Pay returned no transaction details.");
  }
  return details;
};

Deno.serve(async (request) => {
  if (request.method === "OPTIONS") return json({}, 204);
  if (request.method !== "POST") {
    return json({ error: "Method not allowed" }, 405);
  }

  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  const apiKey = Deno.env.get("NYLONPAY_API_KEY")?.trim();
  const apiSecret = Deno.env.get("NYLONPAY_API_SECRET")?.trim();
  const expectedMode = apiKey ? modeForApiKey(apiKey) : null;
  const missing = [
    !supabaseUrl ? "SUPABASE_URL" : null,
    !serviceRoleKey ? "SUPABASE_SERVICE_ROLE_KEY" : null,
    !apiKey ? "NYLONPAY_API_KEY" : null,
    !apiSecret ? "NYLONPAY_API_SECRET" : null,
  ].filter((value): value is string => value !== null);
  if (missing.length) {
    console.error(JSON.stringify({
      event: "nylonpay_gateway_configuration_incomplete",
      missing,
    }));
    return json({ error: "Nylon Pay configuration is incomplete" }, 503);
  }
  if (
    !supabaseUrl ||
    !serviceRoleKey ||
    !apiKey ||
    !apiSecret
  ) {
    return json({ error: "Nylon Pay configuration is incomplete" }, 503);
  }
  if (!expectedMode) {
    console.error(JSON.stringify({
      event: "nylonpay_api_key_prefix_invalid",
    }));
    return json({
      error: "Nylon Pay API key must use the documented test or live prefix",
    }, 503);
  }
  if (!apiSecretMatchesMode(apiSecret, expectedMode)) {
    console.error(JSON.stringify({
      event: "nylonpay_key_mode_mismatch",
      expectedMode,
    }));
    return json({
      error: `Nylon Pay ${expectedMode} keys are required in this environment`,
    }, 503);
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
  let operationKind:
    | "wallet_deposit"
    | "wallet_withdrawal"
    | "platform_payout"
    | null = null;
  let operationId: string | null = null;
  let actorId: string | null = null;
  let operationAmount: number | null = null;
  let adPayment: {
    listingId: string;
    tierUgx: number | null;
    includeSpotlight: boolean;
    includePopup: boolean;
    amountUgx: number;
  } | null = null;
  let eventAdPayment: {
    eventId: string;
    tierUgx: number | null;
    includeSpotlight: boolean;
    includePopup: boolean;
    amountUgx: number;
  } | null = null;

  if (action !== "status" && !isUuid(reference)) {
    return json({ error: "A unique UUID payment reference is required" }, 400);
  }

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
    if (isEvent) {
      eventAdPayment = {
        eventId: entityId,
        tierUgx,
        includeSpotlight,
        includePopup,
        amountUgx,
      };
    } else {
      adPayment = {
        listingId: entityId,
        tierUgx,
        includeSpotlight,
        includePopup,
        amountUgx,
      };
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
    if (operationKind === "platform_payout") actorId = user.id;
  }

  if (action === "status") {
    if (!reference) {
      return json({ error: "A transaction reference is required" }, 400);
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
          actorId = String(payout.actor_id);
          operationAmount = Number(payout.amount_ugx);
        }
      }
    }
    if (!operationKind) {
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
  const paymentAmount = action === "status"
    ? 0
    : adPayment?.amountUgx ?? eventAdPayment?.amountUgx ?? amount;
  if (
    action !== "status" &&
    (
      !Number.isSafeInteger(paymentAmount) ||
      paymentAmount < (
          action === "withdraw" || action === "admin_payout" ? 5000 : 500
        )
    )
  ) {
    return json({
      error: action === "withdraw" || action === "admin_payout"
        ? "Nylon Pay mobile-money payouts require at least UGX 5,000"
        : "Nylon Pay mobile-money payments require at least UGX 500",
    }, 400);
  }

  const nylonSession = createNylonSession(apiKey, apiSecret);
  try {
    await nylonSession.authenticate();
  } catch (error) {
    console.error(JSON.stringify({
      event: "nylonpay_authentication_failed",
      action,
      errorName: error instanceof Error ? error.name : "Error",
    }));
    return json({
      error:
        "Could not authenticate with Nylon Pay. Check the API key configuration.",
    }, 502);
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

  let transaction: {
    status?: unknown;
    mode?: unknown;
    id?: unknown;
    failureReason?: unknown;
    type?: unknown;
    amount?: unknown;
    currency?: unknown;
    reference?: unknown;
  };
  try {
    if (action === "status") {
      const result = await nylonSession.request("get-transaction", {
        reference,
      });
      if (!isRecord(result)) {
        return json({ error: "Transaction not found" }, 502);
      }
      transaction = result;
    } else if (action === "withdraw" || action === "admin_payout") {
      const result = await nylonTransaction(
        "make-payout",
        {
          amount: paymentAmount,
          currency: "UGX",
          customer: { name: customerName, phoneNumber: phone },
          destination: {
            accountHolderName: customerName,
            accountNumber: phone.replace(/\D/g, ""),
            phone,
          },
          description: String(payload.reason ?? "Campy wallet withdrawal"),
          reference,
          metadata: { campyAction: action },
          ...(expectedMode === "test"
            ? { testOutcome: "success" as const }
            : {}),
        },
        reference,
        nylonSession.request,
      );
      transaction = result;
    } else {
      const result = await nylonTransaction(
        "collect-payment",
        {
          amount: paymentAmount,
          currency: "UGX",
          customer: { name: customerName, phoneNumber: phone },
          description: String(
            payload.reason ??
              (action === "advertise"
                ? "Campy product advertising"
                : action === "advertise_event"
                ? "Campy event advertising"
                : "Campy payment"),
          ),
          method: "mobileMoney",
          reference,
          metadata: { campyAction: action },
          ...(expectedMode === "test"
            ? { testOutcome: "success" as const }
            : {}),
        },
        reference,
        nylonSession.request,
      );
      transaction = result;
    }
  } catch (error) {
    console.error(JSON.stringify({
      event: "nylonpay_provider_request_failed",
      action,
      errorName: error instanceof Error ? error.name : "Error",
    }));
    return json({
      error:
        "Could not confirm the Nylon Pay request. Check transaction status before retrying.",
    }, 502);
  }

  const status = nylonStatus(transaction.status);
  if (!status) {
    return json(
      { error: "Nylon Pay returned an unknown transaction status" },
      502,
    );
  }
  const expectedType = operationKind === "wallet_withdrawal" ||
      operationKind === "platform_payout" ||
      action === "withdraw" ||
      action === "admin_payout"
    ? "payout"
    : "collection";
  const expectedAmount = action === "status" ? operationAmount : paymentAmount;
  if (
    transaction.mode !== expectedMode ||
    transaction.type !== expectedType ||
    transaction.currency !== "UGX" ||
    transaction.reference !== reference ||
    Number(transaction.amount) !== expectedAmount
  ) {
    console.error(JSON.stringify({
      event: "nylonpay_transaction_mismatch",
      expectedMode,
      actualMode: transaction.mode ?? null,
      expectedType,
      actualType: transaction.type ?? null,
      action,
    }));
    return json({
      error: "Nylon Pay transaction details did not match the request",
    }, 502);
  }

  const providerReference = typeof transaction.id === "string"
    ? transaction.id
    : null;
  if (
    operationKind &&
    (status === "SUCCEEDED" || status === "FAILED")
  ) {
    let settleError: string | null = null;
    if (operationKind === "wallet_deposit") {
      const { error } = await serviceClient.rpc("wallet_settle_deposit", {
        p_user_id: user.id,
        p_external_reference: reference,
        p_status: status,
        p_provider_reference: providerReference,
      });
      settleError = error?.message ?? null;
    } else if (operationKind === "wallet_withdrawal") {
      const { error } = await serviceClient.rpc("wallet_settle_withdrawal", {
        p_user_id: user.id,
        p_external_reference: reference,
        p_status: status,
        p_provider_reference: providerReference,
      });
      settleError = error?.message ?? null;
    } else {
      const { error } = await serviceClient.rpc(
        "admin_settle_platform_payout",
        {
          p_payout_id: operationId,
          p_actor_id: actorId,
          p_status: status,
          p_provider_reference: providerReference,
        },
      );
      settleError = error?.message ?? null;
    }
    if (settleError) {
      console.error(JSON.stringify({
        event: "nylonpay_wallet_settlement_failed",
        action,
        kind: operationKind,
        status,
      }));
      return json({
        error: "Payment status received but account update failed",
      }, 503);
    }
  }

  if (status === "SUCCEEDED" && adPayment) {
    const { error } = await serviceClient.rpc(
      "complete_product_advertising_mobile_payment",
      {
        p_user_id: user.id,
        p_listing_id: adPayment.listingId,
        p_tier_ugx: adPayment.tierUgx,
        p_include_spotlight: adPayment.includeSpotlight,
        p_include_popup: adPayment.includePopup,
        p_amount_ugx: adPayment.amountUgx,
        p_external_reference: reference,
      },
    );
    if (error) {
      return json({
        error:
          "Payment succeeded but the product advertisement could not be activated",
      }, 503);
    }
  }
  if (status === "SUCCEEDED" && eventAdPayment) {
    const { error } = await serviceClient.rpc(
      "complete_event_advertising_mobile_payment",
      {
        p_user_id: user.id,
        p_event_id: eventAdPayment.eventId,
        p_tier_ugx: eventAdPayment.tierUgx,
        p_include_spotlight: eventAdPayment.includeSpotlight,
        p_include_popup: eventAdPayment.includePopup,
        p_amount_ugx: eventAdPayment.amountUgx,
        p_external_reference: reference,
      },
    );
    if (error) {
      return json({
        error:
          "Payment succeeded but the event advertisement could not be activated",
      }, 503);
    }
  }

  const responseStatus = status === "FAILED"
    ? "FAILED"
    : status === "SUCCEEDED"
    ? "SUCCEEDED"
    : "PENDING";
  console.info(JSON.stringify({
    event: "nylonpay_gateway_result",
    action,
    status: responseStatus,
    mode: transaction.mode ?? expectedMode,
  }));
  return json({
    providerStatus: 200,
    result: {
      response: "OK",
      data: {
        transactionStatus: responseStatus,
        reference,
        transactionId: providerReference,
        status: transaction.status,
        failureReason: transaction.failureReason ?? null,
      },
    },
  });
});
