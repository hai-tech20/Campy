-- Allow members to start a new wallet deposit even if an earlier deposit
-- request is still marked pending (e.g. cancelled on the phone while ObPay
-- waits to mark the old attempt failed/expired).
--
-- Each deposit gets its own unique UUID external_reference and is settled
-- idempotently by wallet_settle_deposit / obpay-webhook using that exact
-- reference, so multiple pending attempts cannot double-credit a wallet.

create or replace function public.wallet_begin_deposit(
  p_amount numeric,
  p_phone text,
  p_network text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  me uuid := (select auth.uid());
  reference text := gen_random_uuid()::text;
  request_id uuid;
begin
  if me is null then raise exception 'Sign in to deposit'; end if;
  if p_amount is null or p_amount < 500 or p_amount <> trunc(p_amount) then
    raise exception 'Deposit at least UGX 500 in whole shillings';
  end if;
  if length(regexp_replace(coalesce(p_phone, ''), '[^0-9]', '', 'g'))
      not between 9 and 12 then
    raise exception 'Enter a valid mobile money number';
  end if;
  if coalesce(btrim(p_network), '') not in (
      'MTN Mobile Money', 'Airtel Money') then
    raise exception 'Choose MTN or Airtel';
  end if;

  perform pg_advisory_xact_lock(hashtext(me::text), 8105);

  -- Clean up any abandoned requests that were never sent to ObPay.
  -- Requests already sent (provider_request_started_at is not null) stay
  -- pending so ObPay webhooks/status checks can still settle them accurately.
  update public.wallet_deposit_requests
  set status = 'failed', updated_at = now()
  where user_id = me
    and status = 'pending'
    and provider_request_started_at is null;

  insert into public.wallet_deposit_requests (
    user_id, external_reference, amount_ugx, phone, network
  ) values (
    me, reference, p_amount,
    regexp_replace(p_phone, '[^0-9]', '', 'g'), p_network
  ) returning id into request_id;

  return jsonb_build_object(
    'id', request_id,
    'external_reference', reference,
    'amount_ugx', p_amount
  );
end;
$$;

revoke all on function public.wallet_begin_deposit(numeric, text, text)
  from public;
grant execute on function public.wallet_begin_deposit(numeric, text, text)
  to authenticated;
