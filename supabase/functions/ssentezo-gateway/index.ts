import { createClient } from 'npm:@supabase/supabase-js@2';

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
};

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, 'Content-Type': 'application/json' },
  });

Deno.serve(async (request) => {
  if (request.method === 'OPTIONS') return json({}, 204);
  if (request.method !== 'POST') return json({ error: 'Method not allowed' }, 405);

  const supabaseUrl = Deno.env.get('SUPABASE_URL');
  const serviceRoleKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
  const apiUser = Deno.env.get('SSENTEZO_API_USER');
  const apiKey = Deno.env.get('SSENTEZO_API_KEY');

  if (!supabaseUrl || !serviceRoleKey || !apiUser || !apiKey) {
    return json({ error: 'Ssentezo server configuration is incomplete' }, 503);
  }

  let payload: Record<string, unknown>;
  try {
    payload = await request.json();
  } catch {
    return json({ error: 'Invalid JSON' }, 400);
  }

  const action = String(payload.action ?? '');

  if (action !== 'callback') {
    const authHeader = request.headers.get('Authorization') ?? '';
    const supabase = createClient(supabaseUrl, serviceRoleKey, {
      global: { headers: { Authorization: authHeader } },
    });
    const { data: { user } } = await supabase.auth.getUser();
    if (!user) return json({ error: 'Authentication required' }, 401);
  }

  const baseUrl = 'https://wallet.ssentezo.com/api';
  const basic = btoa(`${apiUser}:${apiKey}`);

  let endpoint = '';
  let body: Record<string, unknown> = {};
  if (action === 'deposit') {
    endpoint = `${baseUrl}/deposit`;
    body = {
      externalReference: payload.externalReference,
      amount: payload.amount,
      msisdn: payload.msisdn,
      reason: payload.reason ?? 'Campy payment',
      currency: 'UGX',
      name: payload.name,
      success_callback: payload.successCallback,
      failure_callback: payload.failureCallback,
    };
  } else if (action === 'withdraw') {
    endpoint = `${baseUrl}/withdraw`;
    body = {
      externalReference: payload.externalReference,
      msisdn: payload.msisdn,
      amount: payload.amount,
      currency: 'UGX',
      reason: payload.reason ?? 'Campy wallet withdrawal',
      name: payload.name,
      success_callback: payload.successCallback,
      failure_callback: payload.failureCallback,
    };
  } else if (action === 'status') {
    const reference = encodeURIComponent(String(payload.externalReference ?? ''));
    if (!reference) return json({ error: 'externalReference is required' }, 400);
    endpoint = `${baseUrl}/get_status/${reference}`;
  } else if (action === 'balance') {
    endpoint = `${baseUrl}/acc_balance`;
    body = { currency: 'UGX' };
  } else if (action === 'callback') {
    const callbackData = payload.data;
    const externalReference = callbackData && typeof callbackData === 'object'
      ? String((callbackData as Record<string, unknown>).externalReference ?? payload.externalReference ?? '')
      : String(payload.externalReference ?? '');
    if (!externalReference) return json({ error: 'externalReference is required' }, 400);
    endpoint = `${baseUrl}/get_status/${encodeURIComponent(externalReference)}`;
  } else {
    return json({ error: 'Unknown action' }, 400);
  }

  const response = await fetch(endpoint, {
    method: 'POST',
    headers: {
      Authorization: `Basic ${basic}`,
      'Content-Type': 'application/json',
    },
    body: action === 'status' ? undefined : JSON.stringify(body),
  });

  const text = await response.text();
  let result: unknown;
  try {
    result = text ? JSON.parse(text) : {};
  } catch {
    result = { response: 'ERROR', error: { message: 'Invalid provider response' } };
  }

  return json({ providerStatus: response.status, result }, response.ok ? 200 : 502);
});
