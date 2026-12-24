// Shared ObPay verification and idempotent settlement for gateway + webhook.
// Every fulfillment must be backed by a live GET /transactions/{reference}
// reply whose reference, type, currency and amount match our stored record.

// Plain UUID (product/ticket/ad payments) or prefixed wallet references:
//   CAMPY-DP-<uuid>  — wallet deposit
//   CAMPY-WD-<uuid>  — wallet withdrawal
//   CAMPY-PLATFORM-<uuid> — platform payout
const UUID_RE =
  /^(?:CAMPY-[A-Z]+-)?[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

export const isRecord = (value: unknown): value is Record<string, unknown> =>
  value !== null && typeof value === "object" && !Array.isArray(value);

export const firstRow = (
  value: unknown,
): Record<string, unknown> | null =>
  Array.isArray(value) && isRecord(value[0]) ? value[0] : null;

export const obpayStatus = (status: unknown) => {
  switch (String(status ?? "").toLowerCase()) {
    case "success":
    case "successful":
      return "SUCCEEDED";
    case "failed":
    case "cancelled":
    case "canceled":
    case "declined":
      return "FAILED";
    case "pending":
    case "processing":
      return "PENDING";
    default:
      return null;
  }
};

export type ObpayTransaction = {
  reference: string;
  type: "collection" | "payout";
  status: "SUCCEEDED" | "FAILED" | "PENDING";
  amount: number;
  currency: "UGX";
  providerReference: string | null;
  feeAmount: number | null;
  netAmount: number | null;
  totalDebit: number | null;
  feeMode: string | null;
};

const readNonNegativeNumber = (value: unknown): number | null => {
  if (value === null || value === undefined || value === "") return null;
  const parsed = Number(value);
  return Number.isFinite(parsed) && parsed >= 0 ? parsed : null;
};

/// Validates one ObPay API transaction or webhook `data` object.
export const parseObpayTransaction = (
  value: unknown,
): ObpayTransaction | null => {
  if (!isRecord(value)) return null;
  const reference = String(value.reference ?? "");
  if (!UUID_RE.test(reference)) return null;
  const type = value.type;
  if (type !== "collection" && type !== "payout") return null;
  const status = obpayStatus(value.status);
  if (!status) return null;
  const amount = Number(value.amount);
  if (!Number.isSafeInteger(amount) || amount <= 0) return null;
  if (String(value.currency ?? "").toUpperCase() !== "UGX") return null;
  const feeAmount = readNonNegativeNumber(value.fee_amount ?? value.fee);
  const netAmount = readNonNegativeNumber(value.net_amount);
  const totalDebit = readNonNegativeNumber(value.total_debit);
  const feeMode = typeof value.fee_mode === "string" ? value.fee_mode : null;
  return {
    reference,
    type,
    status,
    amount,
    currency: "UGX",
    providerReference: typeof value.id === "string" ? value.id : null,
    feeAmount,
    netAmount,
    totalDebit,
    feeMode,
  };
};

export type AdIntent = {
  kind: "advertise" | "advertise_event";
  userId: string;
  entityId: string;
  tierUgx: number | null;
  includeSpotlight: boolean;
  includePopup: boolean;
  amountUgx: number;
};

export type SettlementOutcome =
  | { ok: true; settled: boolean; kind: string }
  | { ok: false; error: string; status: number };

type SupabaseServiceClient = {
  rpc: (
    fn: string,
    params?: Record<string, unknown>,
  ) => Promise<{ data: unknown; error: { message: string } | null }>;
  from: (table: string) => any;
};

const settleAd = async (
  serviceClient: SupabaseServiceClient,
  intent: AdIntent,
  verified: ObpayTransaction,
): Promise<SettlementOutcome> => {
  if (verified.type !== "collection") {
    return {
      ok: false,
      error: "ObPay transaction type does not match the saved advertisement",
      status: 409,
    };
  }
  if (verified.amount !== intent.amountUgx) {
    return {
      ok: false,
      error: "ObPay amount does not match the saved advertisement",
      status: 409,
    };
  }
  const isEvent = intent.kind === "advertise_event";
  const { error } = await serviceClient.rpc(
    isEvent
      ? "complete_event_advertising_mobile_payment"
      : "complete_product_advertising_mobile_payment",
    {
      p_user_id: intent.userId,
      [isEvent ? "p_event_id" : "p_listing_id"]: intent.entityId,
      p_tier_ugx: intent.tierUgx,
      p_include_spotlight: intent.includeSpotlight,
      p_include_popup: intent.includePopup,
      p_amount_ugx: intent.amountUgx,
      p_external_reference: verified.reference,
    },
  );
  if (error) {
    return {
      ok: false,
      error: isEvent
        ? "Payment succeeded but the event advertisement could not be activated"
        : "Payment succeeded but the product advertisement could not be activated",
      status: 503,
    };
  }
  return { ok: true, settled: true, kind: intent.kind };
};

/// Settles a verified ObPay transaction exactly once, using our own database
/// records for the authoritative amount and direction. `serviceClient` must be
/// authenticated with the service-role key.
export const settleObpayTransaction = async (
  serviceClient: SupabaseServiceClient,
  verified: ObpayTransaction,
  explicitAdIntent?: AdIntent | null,
): Promise<SettlementOutcome> => {
  const finalStatus = verified.status;
  if (finalStatus !== "SUCCEEDED" && finalStatus !== "FAILED") {
    return { ok: true, settled: false, kind: "pending" };
  }

  const reference = verified.reference;
  const [depositResult, withdrawalResult, payoutResult] = await Promise.all([
    serviceClient
      .from("wallet_deposit_requests")
      .select("user_id, amount_ugx, status")
      .eq("external_reference", reference)
      .maybeSingle(),
    serviceClient
      .from("wallet_withdrawal_requests")
      .select("id, user_id, amount_ugx, status")
      .eq("external_reference", reference)
      .maybeSingle(),
    serviceClient
      .from("platform_revenue_payouts")
      .select("id, actor_id, amount_ugx, status")
      .eq("external_reference", reference)
      .maybeSingle(),
  ]);
  if (depositResult.error || withdrawalResult.error || payoutResult.error) {
    return {
      ok: false,
      error: "Could not verify the payment request",
      status: 500,
    };
  }

  const deposit = depositResult.data;
  const withdrawal = withdrawalResult.data;
  const payout = payoutResult.data;
  const pendingOps = [
    deposit?.status === "pending" ? "deposit" : null,
    withdrawal?.status === "pending" ? "withdrawal" : null,
    payout?.status === "pending" ? "payout" : null,
  ].filter((kind): kind is string => kind !== null);

  let adIntent = explicitAdIntent ?? null;
  if (finalStatus === "SUCCEEDED" && !adIntent) {
    // Optional intents table (created by obpay_payment_intents_migration.sql)
    // lets signed webhooks settle advertising even if the app is closed.
    const { data: intentRow, error: intentError } = await serviceClient
      .from("obpay_payment_intents")
      .select("kind, user_id, entity_id, tier_ugx, include_spotlight, include_popup, amount_ugx")
      .eq("external_reference", reference)
      .maybeSingle();
    if (!intentError && isRecord(intentRow)) {
      adIntent = {
        kind: intentRow.kind === "advertise_event"
          ? "advertise_event"
          : "advertise",
        userId: String(intentRow.user_id),
        entityId: String(intentRow.entity_id),
        tierUgx: intentRow.tier_ugx == null ? null : Number(intentRow.tier_ugx),
        includeSpotlight: intentRow.include_spotlight === true,
        includePopup: intentRow.include_popup === true,
        amountUgx: Number(intentRow.amount_ugx),
      };
    }
  }

  const matches = pendingOps.length + Number(adIntent !== null);
  if (matches === 0) {
    return { ok: true, settled: false, kind: "already_settled" };
  }
  if (matches !== 1 || pendingOps.length > 1) {
    return {
      ok: false,
      error: "Payment reference is not unique across operations",
      status: 409,
    };
  }

  if (adIntent) return settleAd(serviceClient, adIntent, verified);

  const expectedType = pendingOps[0] === "deposit" ? "collection" : "payout";
  if (verified.type !== expectedType) {
    return {
      ok: false,
      error: "ObPay transaction type does not match the saved request",
      status: 409,
    };
  }
  let settledAmount = 0;
  let rpcName = "";
  let params: Record<string, unknown> = {};
  if (pendingOps[0] === "deposit") {
    settledAmount = Number(deposit!.amount_ugx);
    if (finalStatus === "SUCCEEDED") {
      // Never credit gross amount when ObPay takes a collection fee: require
      // net_amount or fee_amount so the user absorbs 100% of ObPay's fee.
      const net = verified.netAmount !== null
        ? verified.netAmount
        : verified.feeAmount !== null
        ? verified.amount - verified.feeAmount
        : null;
      if (net === null || !Number.isFinite(net) || net < 0 || net > verified.amount) {
        return {
          ok: false,
          error: "Could not confirm ObPay's deposit fee/net amount",
          status: 502,
        };
      }
      const fee = Math.round((verified.amount - net) * 100) / 100;
      rpcName = "wallet_settle_deposit";
      params = {
        p_user_id: deposit!.user_id,
        p_external_reference: reference,
        p_status: finalStatus,
        p_provider_reference: verified.providerReference,
        p_net_amount_ugx: Math.round(net * 100) / 100,
        p_provider_fee_ugx: fee,
      };
    } else {
      rpcName = "wallet_settle_deposit";
      params = {
        p_user_id: deposit!.user_id,
        p_external_reference: reference,
        p_status: finalStatus,
        p_provider_reference: verified.providerReference,
      };
    }
  } else if (pendingOps[0] === "withdrawal") {
    settledAmount = Number(withdrawal!.amount_ugx);
    rpcName = "wallet_settle_withdrawal";
    // Compute the actual extra ObPay fee charged on top of the payout amount.
    // When fee_mode is "amount", ObPay took its fee from the recipient instead
    // of charging Campy's wallet on top, so extra cost is 0.
    let actualProviderFee: number | null = null;
    if (finalStatus === "SUCCEEDED") {
      if (verified.feeMode === "amount") {
        actualProviderFee = 0;
      } else if (verified.totalDebit !== null) {
        actualProviderFee = Math.max(0, verified.totalDebit - verified.amount);
      } else if (verified.feeAmount !== null) {
        actualProviderFee = Math.max(0, verified.feeAmount);
      }
    }
    params = {
      p_user_id: withdrawal!.user_id,
      p_external_reference: reference,
      p_status: finalStatus,
      p_provider_reference: verified.providerReference,
      ...(actualProviderFee !== null
        ? { p_actual_provider_fee_ugx: actualProviderFee }
        : {}),
    };
  } else {
    settledAmount = Number(payout!.amount_ugx);
    rpcName = "admin_settle_platform_payout";
    params = {
      p_payout_id: payout!.id,
      p_actor_id: payout!.actor_id,
      p_status: finalStatus,
      p_provider_reference: verified.providerReference,
    };
  }
  if (settledAmount !== verified.amount) {
    return {
      ok: false,
      error: "ObPay amount does not match the saved request",
      status: 409,
    };
  }
  const { error } = await serviceClient.rpc(rpcName, params);
  if (error) {
    return {
      ok: false,
      error: "Payment status received but account update failed",
      status: 503,
    };
  }
  return { ok: true, settled: true, kind: pendingOps[0] };
};

export { UUID_RE };
