-- Pass ObPay provider fees completely to the user on both deposits and
-- withdrawals, and set the minimum withdrawal to UGX 2,000.
--
-- Deposits:
--   wallet_settle_deposit credits ONLY the verified net_amount from ObPay
--   (gross amount minus ObPay's collection fee). Never credits more than
--   request_row.amount_ugx, and records provider_fee_ugx + net_amount_ugx.
--
-- Withdrawals:
--   Minimum is UGX 2,000 (max UGX 7,000,000).
--   wallet_begin_withdrawal reserves:
--     amount_ugx + fee_ugx (Campy 3.5%) + provider_fee_ugx (ObPay payout fee)
--   from the member's wallet atomically.
--   On SUCCEEDED: only Campy's 3.5% fee_ugx goes to platform_revenue_ledger.
--     If ObPay actually charged less than reserved (or fee_mode = 'amount'),
--     the unused provider_fee_ugx difference is refunded to the member's wallet.
--   On FAILED: the full amount_ugx + fee_ugx + provider_fee_ugx is refunded.
--
-- Safe to run more than once.

alter table public.wallet_deposit_requests
  add column if not exists provider_fee_ugx numeric(12, 2) not null default 0
    check (provider_fee_ugx >= 0),
  add column if not exists net_amount_ugx numeric(12, 2)
    check (net_amount_ugx is null or net_amount_ugx >= 0);

alter table public.wallet_withdrawal_requests
  add column if not exists provider_fee_ugx numeric(12, 2) not null default 0
    check (provider_fee_ugx >= 0),
  add column if not exists actual_provider_fee_ugx numeric(12, 2)
    check (actual_provider_fee_ugx is null or actual_provider_fee_ugx >= 0);

-- Update deposit settlement to credit only ObPay's net amount after its fee.
drop function if exists public.wallet_settle_deposit(uuid, text, text, text);

create or replace function public.wallet_settle_deposit(
  p_user_id uuid,
  p_external_reference text,
  p_status text,
  p_provider_reference text default null,
  p_net_amount_ugx numeric default null,
  p_provider_fee_ugx numeric default null
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  request_row public.wallet_deposit_requests%rowtype;
  credited_amount numeric(12, 2);
  provider_fee numeric(12, 2);
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'Only the payment service can settle a deposit';
  end if;
  if p_status not in ('SUCCEEDED', 'FAILED') then
    raise exception 'Unsupported deposit status';
  end if;

  select * into request_row
  from public.wallet_deposit_requests
  where user_id = p_user_id
    and external_reference = p_external_reference
  for update;
  if not found then raise exception 'Deposit request not found'; end if;
  if request_row.status = lower(p_status) then return; end if;
  if request_row.status <> 'pending' then
    raise exception 'Deposit request is already settled';
  end if;

  if p_status = 'SUCCEEDED' then
    if p_net_amount_ugx is not null then
      credited_amount := round(p_net_amount_ugx, 2);
    elsif p_provider_fee_ugx is not null then
      credited_amount := round(request_row.amount_ugx - p_provider_fee_ugx, 2);
    else
      credited_amount := request_row.amount_ugx;
    end if;

    if credited_amount < 0 or credited_amount > request_row.amount_ugx then
      raise exception 'Verified deposit net amount is out of range';
    end if;

    provider_fee := round(request_row.amount_ugx - credited_amount, 2);

    if credited_amount > 0 then
      perform public.campy_wallet_credit(
        p_user_id,
        'deposit',
        credited_amount,
        case
          when provider_fee > 0
            then 'Deposit from ' || request_row.network
              || ' (' || public.format_ugx(request_row.amount_ugx)
              || ', ObPay fee: ' || public.format_ugx(provider_fee) || ')'
          else 'Deposit from ' || request_row.network
        end
      );
    end if;

    insert into public.notifications (
      recipient_id, sender_id, kind, title, body, data
    ) values (
      p_user_id, p_user_id, 'wallet_deposit', 'Deposit received',
      case
        when provider_fee > 0
          then public.format_ugx(credited_amount)
            || ' was added to your Campy wallet (ObPay fee: '
            || public.format_ugx(provider_fee) || ')'
        else public.format_ugx(credited_amount)
          || ' was added to your Campy wallet'
      end,
      jsonb_build_object(
        'provider_ref', coalesce(p_provider_reference, ''),
        'phone', request_row.phone,
        'gross_amount_ugx', request_row.amount_ugx,
        'provider_fee_ugx', provider_fee,
        'net_amount_ugx', credited_amount
      )
    );

    update public.wallet_deposit_requests
    set status = 'succeeded',
        provider_reference = p_provider_reference,
        provider_fee_ugx = provider_fee,
        net_amount_ugx = credited_amount,
        updated_at = now()
    where id = request_row.id;
  else
    update public.wallet_deposit_requests
    set status = 'failed',
        provider_reference = p_provider_reference,
        updated_at = now()
    where id = request_row.id;
  end if;
end;
$$;
revoke all on function public.wallet_settle_deposit(uuid, text, text, text, numeric, numeric)
  from public, anon, authenticated;
grant execute on function public.wallet_settle_deposit(uuid, text, text, text, numeric, numeric)
  to service_role;

-- Update withdrawal initiation: min UGX 2,000 and reserve amount + Campy 3.5% + ObPay fee.
drop function if exists public.wallet_begin_withdrawal(numeric, text, text, text);

create or replace function public.wallet_begin_withdrawal(
  p_amount numeric,
  p_phone text,
  p_network text,
  p_pin text,
  p_provider_fee_ugx numeric default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  me uuid := (select auth.uid());
  fee numeric(12, 2);
  provider_fee numeric(12, 2);
  total numeric(12, 2);
  balance numeric;
  reference text := gen_random_uuid()::text;
  request_id uuid;
begin
  if me is null then raise exception 'Sign in to withdraw'; end if;
  if p_amount is null or p_amount < 2000 or p_amount > 7000000
     or p_amount <> trunc(p_amount) then
    raise exception 'Withdraw between UGX 2,000 and UGX 7,000,000';
  end if;
  if length(regexp_replace(coalesce(p_phone, ''), '[^0-9]', '', 'g'))
      not between 9 and 12 then
    raise exception 'Enter a valid mobile money number';
  end if;
  if coalesce(btrim(p_network), '') not in ('MTN Mobile Money', 'Airtel Money') then
    raise exception 'Choose MTN or Airtel';
  end if;
  if p_provider_fee_ugx is not null
     and (p_provider_fee_ugx < 0 or p_provider_fee_ugx <> trunc(p_provider_fee_ugx)) then
    raise exception 'Invalid provider withdrawal fee';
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
  provider_fee := coalesce(
    p_provider_fee_ugx,
    greatest(round(p_amount * 0.045, 0), 1000)
  );
  total := p_amount + fee + provider_fee;
  balance := public.campy_wallet_debit(
    me, 'withdrawal', total,
    'Withdrawal request for ' || public.format_ugx(p_amount)
      || ' (ObPay fee: ' || public.format_ugx(provider_fee)
      || ', 3.5% Campy fee: ' || public.format_ugx(fee) || ')'
  );
  insert into public.wallet_withdrawal_requests (
    user_id, external_reference, amount_ugx, fee_ugx, provider_fee_ugx,
    phone, network
  ) values (
    me, reference, p_amount, fee, provider_fee,
    regexp_replace(p_phone, '[^0-9]', '', 'g'),
    p_network
  ) returning id into request_id;

  return jsonb_build_object(
    'id', request_id,
    'external_reference', reference,
    'amount_ugx', p_amount,
    'fee_ugx', fee,
    'provider_fee_ugx', provider_fee,
    'total_debited_ugx', total,
    'balance_ugx', balance
  );
end;
$$;
revoke all on function public.wallet_begin_withdrawal(numeric, text, text, text, numeric)
  from public;
grant execute on function public.wallet_begin_withdrawal(numeric, text, text, text, numeric)
  to authenticated;

-- Include provider_fee_ugx when checking/reading pending withdrawals.
drop function if exists public.wallet_is_pending_withdrawal(uuid, uuid);

create or replace function public.wallet_is_pending_withdrawal(
  p_withdrawal_id uuid, p_user_id uuid)
returns table (
  external_reference text,
  amount_ugx numeric,
  fee_ugx numeric,
  provider_fee_ugx numeric,
  phone text,
  network text
)
language plpgsql
security definer
set search_path = ''
as $$
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'Only the payment service can read withdrawal requests';
  end if;
  return query
  select
    w.external_reference,
    w.amount_ugx,
    w.fee_ugx,
    w.provider_fee_ugx,
    w.phone,
    w.network
  from public.wallet_withdrawal_requests w
  where w.id = p_withdrawal_id
    and w.user_id = p_user_id
    and w.status = 'pending';
end;
$$;
revoke all on function public.wallet_is_pending_withdrawal(uuid, uuid)
  from public, anon, authenticated;
grant execute on function public.wallet_is_pending_withdrawal(uuid, uuid)
  to service_role;

-- Refund full reserved total (amount + Campy fee + ObPay fee) when an
-- unsubmitted withdrawal is cancelled.
create or replace function public.wallet_release_unsubmitted_withdrawal()
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  me uuid := (select auth.uid());
  request_row public.wallet_withdrawal_requests%rowtype;
begin
  if me is null then raise exception 'Sign in to withdraw'; end if;
  select * into request_row
  from public.wallet_withdrawal_requests
  where user_id = me
    and status = 'pending'
    and provider_request_started_at is null
  order by created_at
  limit 1
  for update;
  if not found then return false; end if;

  update public.wallet_withdrawal_requests
  set status = 'failed', updated_at = now()
  where id = request_row.id;
  perform public.campy_wallet_credit(
    me,
    'adjustment',
    request_row.amount_ugx + request_row.fee_ugx + request_row.provider_fee_ugx,
    'Unsubmitted withdrawal cancelled; amount and fees returned'
  );
  return true;
end;
$$;
revoke all on function public.wallet_release_unsubmitted_withdrawal()
  from public;
grant execute on function public.wallet_release_unsubmitted_withdrawal()
  to authenticated;

-- Settle withdrawal: record only Campy's 3.5% fee as platform revenue,
-- reconcile actual ObPay fee (refunding any over-reserve), and refund
-- amount + both fees on failure.
drop function if exists public.wallet_settle_withdrawal(uuid, text, text, text);

create or replace function public.wallet_settle_withdrawal(
  p_user_id uuid,
  p_external_reference text,
  p_status text,
  p_provider_reference text default null,
  p_actual_provider_fee_ugx numeric default null
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  request_row public.wallet_withdrawal_requests%rowtype;
  actual_provider_fee numeric(12, 2);
  refund_diff numeric(12, 2);
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'Only the payment service can settle a withdrawal';
  end if;
  if p_status not in ('SUCCEEDED', 'FAILED') then
    raise exception 'Unsupported withdrawal status';
  end if;

  select * into request_row
  from public.wallet_withdrawal_requests
  where user_id = p_user_id and external_reference = p_external_reference
  for update;
  if not found then raise exception 'Withdrawal request not found'; end if;
  if request_row.status = lower(p_status) then return; end if;
  if request_row.status <> 'pending' then
    raise exception 'Withdrawal request is already settled';
  end if;

  if p_status = 'SUCCEEDED' then
    actual_provider_fee := coalesce(
      round(greatest(p_actual_provider_fee_ugx, 0), 2),
      request_row.provider_fee_ugx
    );
    refund_diff := request_row.provider_fee_ugx - actual_provider_fee;
    if refund_diff > 0 then
      perform public.campy_wallet_credit(
        p_user_id,
        'adjustment',
        refund_diff,
        'Unused ObPay withdrawal fee returned'
      );
    end if;
    if request_row.fee_ugx > 0 then
      insert into public.platform_revenue_ledger (
        entry_type, amount_ugx, reference, actor_id, member_id, description
      ) values (
        'wallet_withdrawal_fee', request_row.fee_ugx,
        'wallet-withdrawal-fee:' || request_row.external_reference,
        p_user_id, p_user_id, '3.5% fee on mobile money withdrawal'
      ) on conflict (reference) do nothing;
    end if;
    update public.wallet_withdrawal_requests
    set status = 'succeeded',
        provider_reference = p_provider_reference,
        actual_provider_fee_ugx = actual_provider_fee,
        updated_at = now()
    where id = request_row.id;
  else
    perform public.campy_wallet_credit(
      p_user_id,
      'adjustment',
      request_row.amount_ugx + request_row.fee_ugx + request_row.provider_fee_ugx,
      'Withdrawal failed; amount and fees returned'
    );
    update public.wallet_withdrawal_requests
    set status = 'failed',
        provider_reference = p_provider_reference,
        updated_at = now()
    where id = request_row.id;
  end if;
end;
$$;
revoke all on function public.wallet_settle_withdrawal(uuid, text, text, text, numeric)
  from public, anon, authenticated;
grant execute on function public.wallet_settle_withdrawal(uuid, text, text, text, numeric)
  to service_role;
