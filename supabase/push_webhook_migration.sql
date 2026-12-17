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
--
-- Everything here is safe to run more than once.

-- --- 1. Enable pg_net (the asynchronous HTTP client) -----------------------
-- On Supabase, extensions live in the `extensions` schema. Fall back to a plain
-- install (local/dev setups without that schema) and, if neither works, keep the
-- migration going — the trigger below already guards its HTTP call.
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
begin
  begin
    select net.http_post(
      url := 'https://kjgkvhvbabzgdladsqci.supabase.co/functions/v1/push-notify',
      headers := jsonb_build_object(
        'Content-Type', 'application/json'
        -- If the Edge Function keeps JWT verification enabled (i.e. it is NOT
        -- deployed with --no-verify-jwt), also send an auth header:
        --   'Authorization', 'Bearer <anon-or-service-role-key>'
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
