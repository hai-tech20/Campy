-- Remove the current device token before its user signs out.
-- Run after push_welcome_wanted_migration.sql.

create or replace function public.unregister_push_token(p_token text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  actor uuid := (select auth.uid());
begin
  if actor is null then
    raise exception 'Sign in to unregister a push token';
  end if;
  if p_token is null or btrim(p_token) = '' then
    raise exception 'Missing push token';
  end if;

  delete from public.push_tokens
  where user_id = actor and token = p_token;
end;
$$;
revoke all on function public.unregister_push_token(text) from public, anon;
grant execute on function public.unregister_push_token(text) to authenticated;
