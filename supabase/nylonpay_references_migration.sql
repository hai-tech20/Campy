-- Nylon Pay requires a UUID reference for provider-side idempotency.
-- Existing pending requests retain their original reference and must be
-- reconciled with their original provider before switching the gateway.

create or replace function public.wallet_begin_deposit(
  p_amount numeric, p_phone text, p_network text)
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
  update public.wallet_deposit_requests
  set status = 'failed', updated_at = now()
  where user_id = me
    and status = 'pending'
    and provider_request_started_at is null;

  if exists (
    select 1 from public.wallet_deposit_requests d
    where d.user_id = me and d.status = 'pending'
  ) then
    raise exception 'A deposit is already processing; check its status before starting another';
  end if;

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

create or replace function public.wallet_begin_withdrawal(
  p_amount numeric, p_phone text, p_network text, p_pin text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  me uuid := (select auth.uid());
  fee numeric(12, 2);
  total numeric(12, 2);
  balance numeric;
  reference text := gen_random_uuid()::text;
  request_id uuid;
begin
  if me is null then raise exception 'Sign in to withdraw'; end if;
  if p_amount is null or p_amount < 5000 or p_amount > 7000000
     or p_amount <> trunc(p_amount) then
    raise exception 'Withdraw between UGX 5,000 and UGX 7,000,000';
  end if;
  if length(regexp_replace(coalesce(p_phone, ''), '[^0-9]', '', 'g'))
      not between 9 and 12 then
    raise exception 'Enter a valid mobile money number';
  end if;
  if coalesce(btrim(p_network), '') not in ('MTN Mobile Money', 'Airtel Money') then
    raise exception 'Choose MTN or Airtel';
  end if;

  perform pg_advisory_xact_lock(hashtext(me::text), 8104);
  if exists (
    select 1 from public.wallet_withdrawal_requests w
    where w.user_id = me and w.status = 'pending'
  ) then
    raise exception 'A withdrawal is already processing; check its status before starting another';
  end if;

  perform public.campy_wallet_pin_check(me, p_pin);
  fee := round(p_amount * 0.035, 0);
  total := p_amount + fee;
  balance := public.campy_wallet_debit(
    me, 'withdrawal', total,
    'Withdrawal request for ' || public.format_ugx(p_amount)
      || ' (3.5% fee: ' || public.format_ugx(fee) || ')'
  );
  insert into public.wallet_withdrawal_requests (
    user_id, external_reference, amount_ugx, fee_ugx, phone, network
  ) values (
    me, reference, p_amount, fee, regexp_replace(p_phone, '[^0-9]', '', 'g'),
    p_network
  ) returning id into request_id;

  return jsonb_build_object(
    'id', request_id,
    'external_reference', reference,
    'amount_ugx', p_amount,
    'fee_ugx', fee,
    'total_debited_ugx', total,
    'balance_ugx', balance
  );
end;
$$;
revoke all on function public.wallet_begin_withdrawal(numeric, text, text, text)
  from public;
grant execute on function public.wallet_begin_withdrawal(numeric, text, text, text)
  to authenticated;

create or replace function public.admin_begin_platform_payout(
  p_amount numeric, p_phone text, p_network text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  actor uuid := (select auth.uid());
  available numeric(14, 2);
  payout_id uuid := gen_random_uuid();
  reference text := gen_random_uuid()::text;
begin
  if actor is null or not (select public.is_campy_admin()) then
    raise exception 'Only Campy admins can withdraw platform revenue';
  end if;
  if p_amount is null or p_amount < 5000 or p_amount > 7000000
     or p_amount <> trunc(p_amount) then
    raise exception 'Withdraw between UGX 5,000 and UGX 7,000,000';
  end if;
  if length(regexp_replace(coalesce(p_phone, ''), '[^0-9]', '', 'g'))
      not between 9 and 12 then
    raise exception 'Enter a valid mobile money number';
  end if;
  if coalesce(btrim(p_network), '') not in ('MTN Mobile Money', 'Airtel Money') then
    raise exception 'Choose MTN or Airtel';
  end if;

  perform pg_advisory_xact_lock(881043, 1);
  select coalesce((select sum(l.amount_ugx)
      from public.platform_revenue_ledger l), 0)
    - coalesce((select sum(p.amount_ugx)
      from public.platform_revenue_payouts p where p.status = 'pending'), 0)
  into available;
  if available < p_amount then
    raise exception 'Platform revenue balance is too low for this payout';
  end if;

  insert into public.platform_revenue_payouts (
    id, actor_id, external_reference, amount_ugx, phone, network
  ) values (
    payout_id, actor, reference, p_amount,
    regexp_replace(p_phone, '[^0-9]', '', 'g'), p_network
  );
  return jsonb_build_object(
    'id', payout_id,
    'external_reference', reference,
    'amount_ugx', p_amount
  );
end;
$$;
revoke all on function public.admin_begin_platform_payout(numeric, text, text)
  from public;
grant execute on function public.admin_begin_platform_payout(numeric, text, text)
  to authenticated;
