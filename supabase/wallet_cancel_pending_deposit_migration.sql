-- Allow a signed-in member to cancel their own pending deposit request so it
-- is recorded as 'failed' immediately when they tap Cancel in the app.
-- Also allows cancelling an unsubmitted withdrawal (already handled by
-- wallet_release_unsubmitted_withdrawal). Never auto-refunds a withdrawal
-- that was already submitted to ObPay, preventing double payouts.

create or replace function public.wallet_cancel_pending_deposit(
  p_external_reference text default null
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  me uuid := (select auth.uid());
  cancelled_count integer := 0;
begin
  if me is null then
    raise exception 'Sign in to cancel a deposit';
  end if;

  if nullif(btrim(coalesce(p_external_reference, '')), '') is not null then
    update public.wallet_deposit_requests
    set status = 'failed',
        updated_at = now()
    where user_id = me
      and status = 'pending'
      and external_reference = btrim(p_external_reference);
  else
    update public.wallet_deposit_requests
    set status = 'failed',
        updated_at = now()
    where user_id = me
      and status = 'pending';
  end if;

  get diagnostics cancelled_count = row_count;
  return cancelled_count > 0;
end;
$$;

revoke all on function public.wallet_cancel_pending_deposit(text) from public;
grant execute on function public.wallet_cancel_pending_deposit(text)
  to authenticated;
