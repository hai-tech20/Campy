-- Campy push delivery webhook (automatic).
-- Run after push_welcome_wanted_migration.sql (i.e. after the full migration set).
--
-- What this does
-- --------------
-- Native push is delivered by the push-notify Edge Function
-- (supabase/functions/push-notify), which expects a Database Webhook payload on
-- INSERT into public.notifications. Previously that webhook had to be created by
-- hand in the Supabase Dashboard. This migration creates it in SQL instead, so
-- notifications reach phones even when the app is closed: an AFTER INSERT trigger
-- on public.notifications POSTs each new row to the Edge Function over pg_net.
--
-- The payload matches supabase/functions/push-notify/README.md:
--   { "type": "INSERT", "table": "notifications", "schema": "public",
--     "record": <new row>, "old_record": null }
--
-- Alternative (do NOT do both, or every notification is delivered twice)
-- --------------------------------------------------------------------
-- Instead of running this file you can create the webhook in the Dashboard:
--   Database -> Webhooks -> Create a new hook
--     Table   : public.notifications
--     Events  : INSERT
--     Type    : Supabase Edge Function
--     Function: push-notify
--     Method  : POST
--     Header  : x-campy-webhook: <same value as PUSH_WEBHOOK_SECRET>
--
-- Everything here is safe to run more than once.

-- --- 1. Enable pg_net (the asynchronous HTTP client) -----------------------
-- On Supabase, extensions live in the `extensions` schema. Fall back to a plain
-- install (local/dev setups without that schema) and, if neither works, keep the
-- migration going — the trigger below already guards its HTTP call.
create schema if not exists vault;

do $do$
begin
  create extension if not exists pg_net with schema extensions;
exception when others then
  begin
    create extension if not exists pg_net;
  exception when others then
    raise notice 'pg_net unavailable; the push webhook will stay inactive until it is enabled';
  end;
end $do$;

do $do$
begin
  create extension if not exists supabase_vault with schema vault;
exception when others then
  raise notice 'Supabase Vault was not enabled; enable it before configuring push delivery';
end $do$;

-- Store the shared webhook secret in Supabase Vault as
-- `campy_push_webhook_secret`, and set the same value as the Edge Function
-- secret `PUSH_WEBHOOK_SECRET`. Never put the secret directly in this file.

-- --- 2. Forward each new notification to the Edge Function -----------------
-- `net.http_post` is fire-and-forget: it only queues the request, so it never
-- adds latency to (or blocks) the INSERT. The call is wrapped in an exception
-- block so a missing pg_net, a wrong schema, or an enqueue failure can never stop
-- a notification from being written.
create or replace function public.deliver_push_on_notification()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  request_id bigint;
  webhook_secret text;
begin
  begin
    select decrypted_secret into webhook_secret
    from vault.decrypted_secrets
    where name = 'campy_push_webhook_secret'
    limit 1;

    if webhook_secret is null or webhook_secret = '' then
      raise warning 'Push webhook secret is missing from Supabase Vault; no push was queued';
      return new;
    end if;

    select net.http_post(
      url := 'https://kjgkvhvbabzgdladsqci.supabase.co/functions/v1/push-notify',
      headers := jsonb_build_object(
        'Content-Type', 'application/json',
        'x-campy-webhook', webhook_secret
      ),
      body := jsonb_build_object(
        'type', 'INSERT',
        'table', 'notifications',
        'schema', 'public',
        'record', to_jsonb(new),
        'old_record', null
      )
    ) into request_id;
  exception when others then
    raise warning 'deliver_push_on_notification could not enqueue HTTP request: %', sqlerrm;
  end;

  return new;
end;
$$;
revoke all on function public.deliver_push_on_notification() from public;

-- --- 3. Attach the trigger -------------------------------------------------
drop trigger if exists notifications_deliver_push on public.notifications;
create trigger notifications_deliver_push
  after insert on public.notifications
  for each row execute function public.deliver_push_on_notification();
