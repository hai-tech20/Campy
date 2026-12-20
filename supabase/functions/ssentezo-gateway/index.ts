import { createClient } from 'npm:@supabase/supabase-js@2';

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers':
    'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
};

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, 'Content-Type': 'application/json' },
  });

const isRecord = (value: unknown): value is Record<string, unknown> =>
  value !== null && typeof value === 'object' && !Array.isArray(value);

const firstRow = (value: unknown): Record<string, unknown> | null =>
  Array.isArray(value) && isRecord(value[0]) ? value[0] : null;

const phoneDigits = (value: unknown) =>
  String(value ?? '').replace(/\D/g, '');

const ugandanPhone = (value: unknown) => {
  let digits = phoneDigits(value);
  if (digits.startsWith('256')) return digits;
  if (digits.startsWith('0')) digits = digits.slice(1);
  return digits.length === 9 ? `256${digits}` : digits;
};

const transactionStatus = (result: unknown) => {
  if (!isRecord(result) || !isRecord(result.data)) return null;
  const status = result.data.transactionStatus;
  return typeof status === 'string' ? status : null;
};

const providerReference = (result: unknown) => {
  if (!isRecord(result) || !isRecord(result.data)) return null;
  const reference =
    result.data.ssentezoWalletReference ??
    result.data.financialTransactionId ??
    null;
  return typeof reference === 'string' ? reference : null;
};

const providerHttpStatus = (relayBody: unknown): number | null => {
  if (!isRecord(relayBody)) return null;
  const status = relayBody.providerStatus;
  return typeof status === 'number' ? status : null;
};

const relayResponseCategory = (
  relayStatus: number,
  relayBody: unknown,
): string => {
  if (!isRecord(relayBody)) return 'invalid_relay_response';

  const relayError =
    typeof relayBody.error === 'string' ? relayBody.error.toLowerCase() : '';
  if (relayStatus === 401 && relayError === 'unauthorized') {
    return 'relay_shared_secret_rejected';
  }
  if (
    relayStatus === 401 &&
    relayError === 'provider authentication is required'
  ) {
    return 'provider_auth_header_missing';
  }

  const upstreamStatus = providerHttpStatus(relayBody);
  if (upstreamStatus === 401 || upstreamStatus === 403) {
    return 'ssentezo_credentials_rejected';
  }
  if (upstreamStatus !== null && upstreamStatus >= 500) {
    return 'ssentezo_upstream_failure';
  }
  if (upstreamStatus !== null && upstreamStatus >= 400) {
    return 'ssentezo_rejected_request';
  }
  if (relayStatus >= 500) return 'relay_failure';
  if (relayStatus >= 400) return 'relay_rejected_request';

  const upstreamResult = isRecord(relayBody.result) ? relayBody.result : null;
  const status = transactionStatus(upstreamResult);
  return status === 'FAILED' ? 'ssentezo_transaction_failed' : 'response_received';
};

Deno.serve(async (request) => {
  if (request.method === 'OPTIONS') return json({}, 204);
  if (request.method !== 'POST') return json({ error: 'Method not allowed' }, 405);

  const supabaseUrl = Deno.env.get('SUPABASE_URL');
  const serviceRoleKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
  const apiUser = Deno.env.get('SSENTEZO_API_USER');
  const apiKey = Deno.env.get('SSENTEZO_API_KEY');
  const relayBaseUrl = Deno.env
    .get('SSENTEZO_RELAY_URL')
    ?.replace(/\/+$/, '');
  const relayToken = Deno.env.get('SSENTEZO_RELAY_TOKEN');

  const missingConfiguration = [
    !supabaseUrl ? 'SUPABASE_URL' : null,
    !serviceRoleKey ? 'SUPABASE_SERVICE_ROLE_KEY' : null,
    !apiUser ? 'SSENTEZO_API_USER' : null,
    !apiKey ? 'SSENTEZO_API_KEY' : null,
    !relayBaseUrl ? 'SSENTEZO_RELAY_URL' : null,
    !relayToken ? 'SSENTEZO_RELAY_TOKEN' : null,
  ].filter((name): name is string => name !== null);
  if (missingConfiguration.length > 0) {
    console.error(JSON.stringify({
      event: 'ssentezo_gateway_configuration_incomplete',
      missing: missingConfiguration,
    }));
    return json({ error: 'Ssentezo relay configuration is incomplete' }, 503);
  }

  let relayUrl: string;
  try {
    const relayBase = new URL(relayBaseUrl);
    if (relayBase.protocol !== 'https:' || relayBase.pathname !== '/') {
      return json({ error: 'Ssentezo relay URL must be an HTTPS origin' }, 503);
    }
    relayUrl = new URL('/relay', relayBase).toString();
  } catch {
    return json({ error: 'Ssentezo relay URL is invalid' }, 503);
  }

  let payload: Record<string, unknown>;
  try {
    const parsed: unknown = await request.json();
    if (!isRecord(parsed)) return json({ error: 'Invalid request body' }, 400);
    payload = parsed;
  } catch {
    return json({ error: 'Invalid JSON' }, 400);
  }

  const action = String(payload.action ?? '');
  if (
    ![
      'deposit',
      'wallet_deposit',
      'withdraw',
      'admin_payout',
      'advertise',
      'advertise_event',
      'status',
      'callback',
    ].includes(action)
  ) {
    return json({ error: 'Unknown action' }, 400);
  }

  const authorization = request.headers.get('Authorization') ?? '';
  const userClient = createClient(supabaseUrl, serviceRoleKey, {
    global: { headers: { Authorization: authorization } },
  });
  const serviceClient = createClient(supabaseUrl, serviceRoleKey, {
    auth: { autoRefreshToken: false, persistSession: false },
  });

  let userId: string | null = null;
  if (action !== 'callback') {
    const {
      data: { user },
    } = await userClient.auth.getUser();
    if (!user) return json({ error: 'Authentication required' }, 401);
    userId = user.id;
  }

  let pendingKind:
    | 'wallet_deposit'
    | 'wallet_withdrawal'
    | 'platform_payout'
    | null = null;
  let operationId: string | null = null;
  let settlementActorId: string | null = null;
  const externalReference = String(payload.externalReference ?? '');
  let advertisingPayment: {
    listingId: string;
    tierUgx: number | null;
    includeSpotlight: boolean;
    includePopup: boolean;
    amountUgx: number;
  } | null = null;
  let eventAdvertisingPayment: {
    eventId: string;
    tierUgx: number | null;
    includeSpotlight: boolean;
    includePopup: boolean;
    amountUgx: number;
  } | null = null;

  if (action === 'advertise') {
    const listingId =
      typeof payload.listingId === 'string' ? payload.listingId : '';
    const includeSpotlight = payload.includeSpotlight === true;
    const includePopup = payload.includePopup === true;
    const tierUgx =
      typeof payload.tierUgx === 'number' ? payload.tierUgx : null;
    if (
      !userId ||
      !listingId ||
      !externalReference.trim() ||
      !payload.msisdn ||
      (!includeSpotlight && !includePopup)
    ) {
      return json({ error: 'Product ad payment details are incomplete' }, 400);
    }

    const { data: quoteData, error: quoteError } = await userClient.rpc(
      'quote_product_advertising',
      {
        p_listing_id: listingId,
        p_tier_ugx: tierUgx,
        p_include_spotlight: includeSpotlight,
        p_include_popup: includePopup,
      },
    );
    if (quoteError) {
      return json({ error: quoteError.message }, 400);
    }
    const quote = firstRow(quoteData);
    const amountUgx = Number(quote?.amount_ugx);
    if (!Number.isSafeInteger(amountUgx) || amountUgx <= 0) {
      return json({ error: 'Could not verify the product ad price' }, 500);
    }
    advertisingPayment = {
      listingId,
      tierUgx,
      includeSpotlight,
      includePopup,
      amountUgx,
    };
  }

  if (action === 'advertise_event') {
    const eventId = typeof payload.eventId === 'string' ? payload.eventId : '';
    const includeSpotlight = payload.includeSpotlight === true;
    const includePopup = payload.includePopup === true;
    const tierUgx =
      typeof payload.tierUgx === 'number' ? payload.tierUgx : null;
    if (
      !userId ||
      !eventId ||
      !externalReference.trim() ||
      !payload.msisdn ||
      (!includeSpotlight && !includePopup)
    ) {
      return json({ error: 'Event ad payment details are incomplete' }, 400);
    }

    const { data: quoteData, error: quoteError } = await userClient.rpc(
      'quote_event_advertising',
      {
        p_event_id: eventId,
        p_tier_ugx: tierUgx,
        p_include_spotlight: includeSpotlight,
        p_include_popup: includePopup,
      },
    );
    if (quoteError) {
      return json({ error: quoteError.message }, 400);
    }
    const quote = firstRow(quoteData);
    const amountUgx = Number(quote?.amount_ugx);
    if (!Number.isSafeInteger(amountUgx) || amountUgx <= 0) {
      return json({ error: 'Could not verify the event ad price' }, 500);
    }
    eventAdvertisingPayment = {
      eventId,
      tierUgx,
      includeSpotlight,
      includePopup,
      amountUgx,
    };
  }

  if (
    action === 'wallet_deposit' ||
    action === 'withdraw' ||
    action === 'admin_payout'
  ) {
    operationId =
      typeof payload.operationId === 'string' ? payload.operationId : null;
    if (!operationId || !userId) {
      return json({ error: 'Payment request is missing or expired' }, 400);
    }

    const rpcName =
      action === 'wallet_deposit'
        ? 'wallet_is_pending_deposit'
        : action === 'withdraw'
        ? 'wallet_is_pending_withdrawal'
        : 'admin_is_pending_platform_payout';
    const rpcParams =
      action === 'wallet_deposit'
        ? { p_deposit_id: operationId, p_user_id: userId }
        : action === 'withdraw'
        ? { p_withdrawal_id: operationId, p_user_id: userId }
        : { p_payout_id: operationId, p_actor_id: userId };
    const { data, error } = await serviceClient.rpc(rpcName, rpcParams);
    if (error) return json({ error: 'Could not verify the payment request' }, 500);

    const operation = firstRow(data);
    if (!operation) {
      return json({ error: 'Payment request was already settled or not found' }, 409);
    }
    if (
      operation.external_reference !== externalReference ||
      Number(operation.amount_ugx) !== Number(payload.amount) ||
      ugandanPhone(operation.phone) !== ugandanPhone(payload.msisdn)
    ) {
      return json({ error: 'Payment details do not match the saved request' }, 400);
    }
    pendingKind =
      action === 'wallet_deposit'
        ? 'wallet_deposit'
        : action === 'withdraw'
        ? 'wallet_withdrawal'
        : 'platform_payout';
    if (action === 'admin_payout') settlementActorId = userId;
  } else if (action === 'status') {
    if (!userId || !externalReference) {
      return json({ error: 'A transaction reference is required' }, 400);
    }
    const { data: withdrawalData, error: withdrawalError } =
      await serviceClient.rpc('wallet_pending_withdrawal_for_reference', {
        p_external_reference: externalReference,
        p_user_id: userId,
      });
    if (withdrawalError) {
      return json({ error: 'Could not verify the payment request' }, 500);
    }
    const withdrawal = firstRow(withdrawalData);
    if (withdrawal) {
      pendingKind = 'wallet_withdrawal';
      operationId = String(withdrawal.id);
    } else {
      const { data: depositData, error: depositError } =
        await serviceClient.rpc('wallet_pending_deposit_for_reference', {
          p_external_reference: externalReference,
          p_user_id: userId,
        });
      if (depositError) {
        return json({ error: 'Could not verify the deposit request' }, 500);
      }
      const deposit = firstRow(depositData);
      if (deposit) {
        pendingKind = 'wallet_deposit';
        operationId = String(deposit.id);
      }
    }
    if (!pendingKind) {
      const { data: isAdmin, error: adminCheckError } =
        await userClient.rpc('is_campy_admin');
      if (adminCheckError) {
        return json({ error: 'Could not verify admin access' }, 500);
      }
      if (isAdmin !== true) {
        return json({ error: 'No pending transaction matches that reference' }, 404);
      }
      const { data: payoutData, error: payoutError } =
        await serviceClient.rpc('admin_pending_platform_payout_for_reference', {
          p_external_reference: externalReference,
        });
      if (payoutError) {
        return json({ error: 'Could not verify the platform payout' }, 500);
      }
      const payout = firstRow(payoutData);
      if (payout) {
        pendingKind = 'platform_payout';
        operationId = String(payout.id);
        settlementActorId = String(payout.actor_id);
      }
    }
    if (!pendingKind) {
      return json({ error: 'No pending transaction matches that reference' }, 404);
    }
  }

  if (
    (action === 'wallet_deposit' ||
      action === 'withdraw' ||
      action === 'admin_payout') &&
    operationId &&
    userId
  ) {
    const claimName =
      action === 'wallet_deposit'
        ? 'wallet_mark_deposit_submitted'
        : action === 'withdraw'
        ? 'wallet_mark_withdrawal_submitted'
        : 'admin_mark_platform_payout_submitted';
    const claimParams =
      action === 'wallet_deposit'
        ? { p_deposit_id: operationId, p_user_id: userId }
        : action === 'withdraw'
        ? { p_withdrawal_id: operationId, p_user_id: userId }
        : { p_payout_id: operationId, p_actor_id: userId };
    const { data: claimed, error: claimError } = await serviceClient.rpc(
      claimName,
      claimParams,
    );
    if (claimError) {
      return json({ error: 'Could not safely start the payment' }, 500);
    }
    if (claimed !== true) {
      return json(
        { error: 'This request was already sent. Check its status before retrying.' },
        409,
      );
    }
  }

  let relayPayload = payload;
  if (action === 'admin_payout') {
    relayPayload = {
      ...payload,
      action: 'withdraw',
      msisdn: ugandanPhone(payload.msisdn),
    };
  } else if (action === 'wallet_deposit') {
    relayPayload = {
      action: 'deposit',
      externalReference,
      amount: payload.amount,
      msisdn: ugandanPhone(payload.msisdn),
      name: payload.name,
      reason: payload.reason,
    };
  } else if (advertisingPayment) {
    relayPayload = {
      action: 'deposit',
      externalReference,
      amount: advertisingPayment.amountUgx,
      msisdn: ugandanPhone(payload.msisdn),
      name: typeof payload.name === 'string' ? payload.name : '',
      reason: 'Campy product advertising',
    };
  } else if (eventAdvertisingPayment) {
    relayPayload = {
      action: 'deposit',
      externalReference,
      amount: eventAdvertisingPayment.amountUgx,
      msisdn: ugandanPhone(payload.msisdn),
      name: typeof payload.name === 'string' ? payload.name : '',
      reason: 'Campy event advertising',
    };
  } else if (action === 'deposit' || action === 'withdraw') {
    relayPayload = { ...payload, msisdn: ugandanPhone(payload.msisdn) };
  }

  try {
    const response = await fetch(relayUrl, {
      method: 'POST',
      headers: {
        Authorization: `Bearer ${relayToken}`,
        'X-Ssentezo-Authorization': `Basic ${btoa(`${apiUser}:${apiKey}`)}`,
        'Content-Type': 'application/json',
      },
      body: JSON.stringify(relayPayload),
    });
    const text = await response.text();
    let result: unknown;
    try {
      result = text ? JSON.parse(text) : {};
    } catch {
      console.error(JSON.stringify({
        event: 'ssentezo_relay_response_invalid_json',
        action,
        relayHttpStatus: response.status,
      }));
      return json({ error: 'Ssentezo relay returned an invalid response' }, 502);
    }

    const status = transactionStatus(result);
    const terminalStatus = status === 'SUCCEEDED' || status === 'FAILED';
    const responseCategory = relayResponseCategory(response.status, result);
    const diagnostic = {
      event: 'ssentezo_relay_response',
      action,
      relayHttpStatus: response.status,
      ssentezoHttpStatus: providerHttpStatus(result),
      transactionStatus: status,
      category: responseCategory,
    };
    if (responseCategory === 'response_received') {
      console.info(JSON.stringify(diagnostic));
    } else {
      console.warn(JSON.stringify(diagnostic));
    }

    if (
      action === 'advertise' &&
      status === 'SUCCEEDED' &&
      advertisingPayment &&
      userId
    ) {
      const { error: completionError } = await serviceClient.rpc(
        'complete_product_advertising_mobile_payment',
        {
          p_user_id: userId,
          p_listing_id: advertisingPayment.listingId,
          p_tier_ugx: advertisingPayment.tierUgx,
          p_include_spotlight: advertisingPayment.includeSpotlight,
          p_include_popup: advertisingPayment.includePopup,
          p_amount_ugx: advertisingPayment.amountUgx,
          p_external_reference: externalReference,
        },
      );
      if (completionError) {
        return json(
          {
            error: 'Payment was received but the advertisement could not be activated',
            externalReference,
          },
          503,
        );
      }
    }
    if (
      action === 'advertise_event' &&
      status === 'SUCCEEDED' &&
      eventAdvertisingPayment &&
      userId
    ) {
      const { error: completionError } = await serviceClient.rpc(
        'complete_event_advertising_mobile_payment',
        {
          p_user_id: userId,
          p_event_id: eventAdvertisingPayment.eventId,
          p_tier_ugx: eventAdvertisingPayment.tierUgx,
          p_include_spotlight: eventAdvertisingPayment.includeSpotlight,
          p_include_popup: eventAdvertisingPayment.includePopup,
          p_amount_ugx: eventAdvertisingPayment.amountUgx,
          p_external_reference: externalReference,
        },
      );
      if (completionError) {
        return json(
          {
            error: 'Payment was received but event advertising could not be activated',
            externalReference,
          },
          503,
        );
      }
    }
    if (
      pendingKind &&
      userId &&
      terminalStatus
    ) {
      const finishName =
        pendingKind === 'wallet_deposit'
          ? 'wallet_settle_deposit'
          : pendingKind === 'wallet_withdrawal'
          ? 'wallet_settle_withdrawal'
          : 'admin_settle_platform_payout';
      const finishParams =
        pendingKind === 'wallet_deposit'
          ? {
              p_user_id: userId,
              p_external_reference: externalReference,
              p_status: status,
              p_provider_reference: providerReference(result),
            }
          : pendingKind === 'wallet_withdrawal'
          ? {
              p_user_id: userId,
              p_external_reference: externalReference,
              p_status: status,
              p_provider_reference: providerReference(result),
            }
          : {
              p_payout_id: operationId,
              p_actor_id: settlementActorId,
              p_status: status,
              p_provider_reference: providerReference(result),
            };
      const { error: settleError } = await serviceClient.rpc(
        finishName,
        finishParams,
      );
      if (settleError) {
        return json({ error: 'Payment status received but account update failed' }, 503);
      }
    }

    return json(
      { providerStatus: response.status, result },
      response.ok || terminalStatus ? 200 : 502,
    );
  } catch {
    console.error(JSON.stringify({
      event: 'ssentezo_gateway_request_failed',
      action,
    }));
    return json({ error: 'Could not connect to the Ssentezo relay' }, 502);
  }
});
