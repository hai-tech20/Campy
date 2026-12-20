import { timingSafeEqual } from 'node:crypto';
import { createServer } from 'node:http';

const PROVIDER_BASE_URL = 'https://wallet.ssentezo.com/api';
const MAX_BODY_BYTES = 64 * 1024;
const REQUEST_TIMEOUT_MS = 30_000;

const json = (response, body, status = 200) => {
  response.writeHead(status, {
    'Cache-Control': 'no-store',
    'Content-Type': 'application/json; charset=utf-8',
    'X-Content-Type-Options': 'nosniff',
  });
  response.end(JSON.stringify(body));
};

const isConfigured = (env) =>
  Boolean(env.RELAY_SHARED_SECRET);

const hasValidToken = (authorization, expectedToken) => {
  const prefix = 'Bearer ';
  if (!authorization?.startsWith(prefix)) return false;
  const supplied = Buffer.from(authorization.slice(prefix.length));
  const expected = Buffer.from(expectedToken);
  return supplied.length === expected.length && timingSafeEqual(supplied, expected);
};

const readJsonBody = async (request) => {
  const chunks = [];
  let size = 0;
  for await (const chunk of request) {
    size += chunk.length;
    if (size > MAX_BODY_BYTES) {
      const error = new Error('Request body too large');
      error.statusCode = 413;
      throw error;
    }
    chunks.push(chunk);
  }
  try {
    return JSON.parse(Buffer.concat(chunks).toString('utf8'));
  } catch {
    const error = new Error('Invalid JSON');
    error.statusCode = 400;
    throw error;
  }
};

const providerRequest = (payload) => {
  const action = String(payload.action ?? '');
  let endpoint;
  let body;

  if (action === 'deposit') {
    endpoint = `${PROVIDER_BASE_URL}/deposit`;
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
    endpoint = `${PROVIDER_BASE_URL}/withdraw`;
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
  } else if (action === 'status' || action === 'callback') {
    const callbackData = payload.data;
    const reference = action === 'callback' && callbackData &&
        typeof callbackData === 'object'
      ? String(
          callbackData.externalReference ?? payload.externalReference ?? '',
        )
      : String(payload.externalReference ?? '');
    if (!reference.trim()) {
      const error = new Error('externalReference is required');
      error.statusCode = 400;
      throw error;
    }
    endpoint = `${PROVIDER_BASE_URL}/get_status/${encodeURIComponent(reference)}`;
  } else if (action === 'balance') {
    endpoint = `${PROVIDER_BASE_URL}/acc_balance`;
    body = { currency: 'UGX' };
  } else {
    const error = new Error('Unknown action');
    error.statusCode = 400;
    throw error;
  }

  return { action, endpoint, body };
};

export function createRelayServer({
  env = process.env,
  fetchImpl = fetch,
  logger = console,
} = {}) {
  return createServer(async (request, response) => {
    const url = new URL(request.url ?? '/', 'http://127.0.0.1');

    if (request.method === 'GET' && url.pathname === '/health') {
      return json(
        response,
        { status: isConfigured(env) ? 'ok' : 'not_configured' },
        isConfigured(env) ? 200 : 503,
      );
    }

    if (request.method !== 'POST' || url.pathname !== '/relay') {
      return json(response, { error: 'Not found' }, 404);
    }

    if (!isConfigured(env)) {
      return json(response, { error: 'Relay configuration is incomplete' }, 503);
    }
    if (!hasValidToken(request.headers.authorization, env.RELAY_SHARED_SECRET)) {
      return json(response, { error: 'Unauthorized' }, 401);
    }
    const providerAuthorization =
      request.headers['x-ssentezo-authorization'];
    if (
      typeof providerAuthorization !== 'string' ||
      !providerAuthorization.startsWith('Basic ')
    ) {
      return json(response, { error: 'Provider authentication is required' }, 401);
    }

    let payload;
    let provider;
    try {
      payload = await readJsonBody(request);
      provider = providerRequest(payload);
    } catch (error) {
      return json(
        response,
        { error: error.message },
        error.statusCode ?? 400,
      );
    }

    try {
      const providerResponse = await fetchImpl(provider.endpoint, {
        method: 'POST',
        headers: {
          Authorization: providerAuthorization,
          'Content-Type': 'application/json',
        },
        body:
          provider.action === 'status'
            ? undefined
            : JSON.stringify(provider.body),
        signal: AbortSignal.timeout(REQUEST_TIMEOUT_MS),
      });

      const text = await providerResponse.text();
      let result;
      try {
        result = text
          ? JSON.parse(text)
          : { response: 'ERROR', error: { message: 'Empty provider response' } };
      } catch {
        result = {
          response: 'ERROR',
          error: { message: 'Invalid provider response' },
        };
      }

      return json(
        response,
        { providerStatus: providerResponse.status, result },
        providerResponse.ok ? 200 : 502,
      );
    } catch (error) {
      logger.error?.('Ssentezo request failed:', error.name ?? 'Error');
      return json(response, { error: 'Ssentezo request failed' }, 502);
    }
  });
}
