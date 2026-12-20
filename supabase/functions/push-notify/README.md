# `push-notify` Edge Function

Delivers native push notifications for **Campy** through **Firebase Cloud
Messaging (FCM) HTTP v1**. It is intended to be used as a Supabase **Database
Webhook** on `INSERT` into `public.notifications`.

- Runtime: Deno (Supabase Edge Functions)
- Env secrets: `SUPABASE_URL`, `SUPABASE_SERVICE_ROLE_KEY` (auto-injected in
  Edge Functions), and `FCM_SERVICE_ACCOUNT` (the Firebase service-account JSON,
  as a string), plus `PUSH_WEBHOOK_SECRET` (shared with Supabase Vault)
- Response contract: `200 { "sent": n }` on success; non-2xx with a JSON error
  otherwise
- Dependencies: none beyond Deno built-ins, `fetch`, and Web Crypto

## What it does

On each call it:

1. Reads the `record` from the Database Webhook payload (the new row in
   `public.notifications`).
2. Looks up every `push_tokens` row for `record.recipient_id` through the
   Supabase REST API (using the service-role key so RLS is bypassed).
3. Builds an FCM HTTP v1 message and sends it to each device token, using an
   OAuth2 access token minted by signing an RS256 JWT with the service-account
   JSON and exchanging it at `https://oauth2.googleapis.com/token`.
4. Computes the in-app deep-link `path` from the record:
   - `listing_id` → `listing/<id>`
   - `data.wanted_post_id` → `wanted/<id>`
   - `conversation_id` → `chat/<id>`
   - `sender_id` → `profile/<sender_id>`

The notification `title` / `body` and the `data` block are all sent as strings,
as required by FCM.

## Setup

1. **Create a Firebase project and a service account.**
   In the [Firebase console](https://console.firebase.google.com) create a
   project (or reuse one), add an Android / iOS app, and download the FCM
   credentials. Then create a **service account** with the *Firebase Cloud
   Messaging API* enabled
   (**Project settings → Service accounts → Generate new private key**) and
   download the JSON key file.

2. **Enable the FCM HTTP v1 API.**
   In [Google Cloud Console](https://console.cloud.google.com), enable
   **Firebase Cloud Messaging API** for the project.

3. **Set the function secret with the service-account JSON.**
   The whole JSON file is stored as a single secret value:
   ```bash
   supabase secrets set FCM_SERVICE_ACCOUNT="$(cat path/to/service-account.json)"
   ```
   `SUPABASE_URL` and `SUPABASE_SERVICE_ROLE_KEY` are injected automatically by
   the Edge Functions runtime — do not set them yourself.

4. **Deploy the function.**
   ```bash
   supabase functions deploy push-notify --no-verify-jwt
   ```
   The Database Webhook does not carry a user JWT, so gateway JWT verification
   must be disabled. The function itself rejects requests unless they include
   the shared `x-campy-webhook` secret.

5. **Configure the private webhook secret.**
   Generate a random secret with a password manager. Store that same value in
   both places:

   - Supabase Edge Function secret `PUSH_WEBHOOK_SECRET`
   - Supabase **Database → Vault**, with the name
     `campy_push_webhook_secret`

   Never add the secret to source control or share it in chat.

6. **Install the SQL notification trigger.**
   Run `supabase/push_webhook_migration.sql` in the Supabase SQL Editor. It
   forwards each `public.notifications` insert to `push-notify` using the Vault
   secret. Do not also create a Dashboard webhook, or each notification will be
   delivered twice.

   If you use a Dashboard Database Webhook instead, configure the same
   `x-campy-webhook` header with the Vault secret and do not install the SQL
   trigger.

7. **Register device tokens from the app.**
   Call the `public.register_push_token(p_token, p_platform)` RPC (defined in
   `supabase/push_welcome_wanted_migration.sql`) after the client obtains an FCM
   registration token, with `p_platform` being `ios`, `android`, or `web`.

## Notes

- Delivery is best-effort per token; a single failed token does not abort the
  batch, and the endpoint reports how many messages FCM accepted as `sent`.
- If a recipient has no stored tokens the function returns `200 { "sent": 0 }`.
- The deep-link `path` plus `notification_id` / `kind` are included in the FCM
  `data` block (always as strings) so the client can route the tap. Mention
  notifications include the specific chat message id for in-chat navigation.
