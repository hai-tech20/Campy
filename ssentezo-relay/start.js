import { createRelayServer } from './server.js';

const env = process.env;
const port = Number(env.PORT ?? 3000);
const host = env.HOST ?? '127.0.0.1';

if (!Number.isInteger(port) || port < 1 || port > 65535) {
  console.error('PORT must be a valid TCP port');
  process.exit(1);
}

const missing = ['RELAY_SHARED_SECRET'].filter((name) => !env[name]);
if (missing.length) {
  console.error(`Missing required environment variables: ${missing.join(', ')}`);
}

const server = createRelayServer({ env });
server.listen(port, host, () => {
  console.log(`Ssentezo relay listening on ${host}:${port}`);
});
