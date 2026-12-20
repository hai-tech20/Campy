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

  if (
    !supabaseUrl ||
    !serviceRoleKey ||
    !apiUser ||
    !apiKey ||
    !relayBaseUrl ||
    !relayToken
  ) {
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
      'withdraw',
      'admin_payout',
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

  let pendingKind: 'wallet_withdrawal' | 'platform_payout' | null = null;
  let operationId: string | null = null;
  let settlementActorId: string | null = null;
  const externalReference = String(payload.externalReference ?? '');

  if (action === 'withdraw' || action === 'admin_payout') {
    operationId =
      typeof payload.operationId === 'string' ? payload.operationId : null;
    if (!operationId || !userId) {
      return json({ error: 'Withdrawal request is missing or expired' }, 400);
    }

    const rpcName =
      action === 'withdraw'
        ? 'wallet_is_pending_withdrawal'
        : 'admin_is_pending_platform_payout';
    const rpcParams =
      action === 'withdraw'
        ? { p_withdrawal_id: operationId, p_user_id: userId }
        : { p_payout_id: operationId, p_actor_id: userId };
    const { data, error } = await serviceClient.rpc(rpcName, rpcParams);
    if (error) return json({ error: 'Could not verify the withdrawal request' }, 500);

    const operation = firstRow(data);
    if (!operation) {
      return json({ error: 'Withdrawal request was already settled or not found' }, 409);
    }
    if (
      operation.external_reference !== externalReference ||
      Number(operation.amount_ugx) !== Number(payload.amount) ||
      operation.phone !== phoneDigits(payload.msisdn)
    ) {
      return json({ error: 'Withdrawal details do not match the saved request' }, 400);
    }
    pendingKind =
      action === 'withdraw' ? 'wallet_withdrawal' : 'platform_payout';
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
      return json({ error: 'Could not verify the withdrawal request' }, 500);
    }
    const withdrawal = firstRow(withdrawalData);
    if (withdrawal) {
      pendingKind = 'wallet_withdrawal';
      operationId = String(withdrawal.id);
    } else {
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
    (action === 'withdraw' || action === 'admin_payout') &&
    operationId &&
    userId
  ) {
    const claimName =
      action === 'withdraw'
        ? 'wallet_mark_withdrawal_submitted'
        : 'admin_mark_platform_payout_submitted';
    const claimParams =
      action === 'withdraw'
        ? { p_withdrawal_id: operationId, p_user_id: userId }
        : { p_payout_id: operationId, p_actor_id: userId };
    const { data: claimed, error: claimError } = await serviceClient.rpc(
      claimName,
      claimParams,
    );
    if (claimError) {
      return json({ error: 'Could not safely start the withdrawal' }, 500);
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
    relayPayload = { ...payload, action: 'withdraw' };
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
      return json({ error: 'Ssentezo relay returned an invalid response' }, 502);
    }

    const status = transactionStatus(result);
    const terminalStatus = status === 'SUCCEEDED' || status === 'FAILED';
    if (
      pendingKind &&
      userId &&
      terminalStatus
    ) {
      const finishName =
        pendingKind === 'wallet_withdrawal'
          ? 'wallet_settle_withdrawal'
          : 'admin_settle_platform_payout';
      const finishParams =
        pendingKind === 'wallet_withdrawal'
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
    return json({ error: 'Could not connect to the Ssentezo relay' }, 502);
  }
});
