import assert from 'node:assert/strict';
import { once } from 'node:events';
import { test } from 'node:test';

import { createRelayServer } from './server.js';

const configuredEnv = {
  RELAY_SHARED_SECRET: 'test-relay-secret',
};
const testProviderAuthorization = 'Basic dGVzdC1hcGktdXNlcjp0ZXN0LWFwaS1rZXk=';

const withServer = async (options, run) => {
  const server = createRelayServer(options);
  server.listen(0, '127.0.0.1');
  await once(server, 'listening');
  const address = server.address();
  try {
    await run(`http://127.0.0.1:${address.port}`);
  } finally {
    server.close();
    await once(server, 'close');
  }
};

test('health reports whether relay configuration is complete', async () => {
  await withServer({ env: configuredEnv }, async (baseUrl) => {
    const response = await fetch(`${baseUrl}/health`);
    assert.equal(response.status, 200);
    assert.deepEqual(await response.json(), { status: 'ok' });
  });

  await withServer({ env: {} }, async (baseUrl) => {
    const response = await fetch(`${baseUrl}/health`);
    assert.equal(response.status, 503);
    assert.deepEqual(await response.json(), { status: 'not_configured' });
  });
});

test('relay rejects requests without its shared token', async () => {
  let providerCalled = false;
  await withServer(
    {
      env: configuredEnv,
      fetchImpl: async () => {
        providerCalled = true;
        throw new Error('unexpected provider call');
      },
    },
    async (baseUrl) => {
      const response = await fetch(`${baseUrl}/relay`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ action: 'balance' }),
      });
      assert.equal(response.status, 401);
      assert.equal(providerCalled, false);
    },
  );
});

test('deposit requests use the provider API and preserve its response shape', async () => {
  let capturedUrl;
  let capturedOptions;
  await withServer(
    {
      env: configuredEnv,
      fetchImpl: async (url, options) => {
        capturedUrl = url;
        capturedOptions = options;
        return new Response(
          JSON.stringify({ response: 'OK', data: { transactionStatus: 'PENDING' } }),
          { status: 202 },
        );
      },
    },
    async (baseUrl) => {
      const response = await fetch(`${baseUrl}/relay`, {
        method: 'POST',
        headers: {
          Authorization: 'Bearer test-relay-secret',
          'X-Ssentezo-Authorization': testProviderAuthorization,
          'Content-Type': 'application/json',
        },
        body: JSON.stringify({
          action: 'deposit',
          externalReference: 'test-ref',
          amount: 1000,
          msisdn: '256700000000',
        }),
      });

      assert.equal(response.status, 200);
      assert.deepEqual(await response.json(), {
        providerStatus: 202,
        result: { response: 'OK', data: { transactionStatus: 'PENDING' } },
      });
      assert.equal(capturedUrl, 'https://wallet.ssentezo.com/api/deposit');
      assert.equal(
        capturedOptions.headers.Authorization,
        testProviderAuthorization,
      );
      assert.deepEqual(JSON.parse(capturedOptions.body), {
        externalReference: 'test-ref',
        amount: 1000,
        msisdn: '256700000000',
        reason: 'Campy payment',
        currency: 'UGX',
      });
    },
  );
});

test('status actions require an external reference', async () => {
  await withServer({ env: configuredEnv }, async (baseUrl) => {
    const response = await fetch(`${baseUrl}/relay`, {
      method: 'POST',
      headers: {
        Authorization: 'Bearer test-relay-secret',
        'X-Ssentezo-Authorization': testProviderAuthorization,
        'Content-Type': 'application/json',
      },
      body: JSON.stringify({ action: 'status' }),
    });
    assert.equal(response.status, 400);
    assert.deepEqual(await response.json(), {
      error: 'externalReference is required',
    });
  });
});
