# Ssentezo relay

The relay sends Ssentezo API calls from the Azure VM, giving them its public
outbound IP. Verify the Azure public-IP allocation is static before allowlisting
it. API credentials remain in Supabase Edge secrets and are forwarded only over
HTTPS. The relay exposes an authenticated server-to-server endpoint and binds
to `127.0.0.1:3000`; use Caddy or Nginx for public HTTPS. Do not open TCP 3000
to the Internet.

## Required environment

Store these in `/etc/ssentezo-relay.env`, owned by `root:azureuser` with mode
`0640`:

```dotenv
HOST=127.0.0.1
PORT=3000
RELAY_SHARED_SECRET=
```

Generate a strong relay secret on the VM with `openssl rand -base64 32`. Set
that same secret as the Supabase Edge secret `SSENTEZO_RELAY_TOKEN`. Keep
`SSENTEZO_API_USER` and `SSENTEZO_API_KEY` as Supabase Edge secrets; the Edge
Function forwards provider authorization to the relay over HTTPS. The relay
does not persist those API credentials.

## PM2

From `/opt/ssentezo-relay`, start and persist the process as `azureuser`:

```bash
pm2 start ecosystem.config.cjs
pm2 save
pm2 startup systemd -u azureuser --hp /home/azureuser
```

Run the privileged command printed by `pm2 startup`, then run `pm2 save` again.
The HTTPS reverse proxy should forward `/relay` to `127.0.0.1:3000/relay` and
`/health` to `127.0.0.1:3000/health`.

The Supabase Edge secret `SSENTEZO_RELAY_URL` is the HTTPS origin, without a
path. For the configured Azure public IP DNS label, use
`https://campy-ssentezo-relay-9-205-253-52.denmarkeast.cloudapp.azure.com`.
Flutter continues calling the existing Supabase Edge Function.
