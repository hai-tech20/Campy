-- Server-verified, idempotent wallet deposits.
-- Run after wallet_payments_migration.sql and platform_revenue_migration.sql.

create table if not exists public.wallet_deposit_requests (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  external_reference text not null unique,
  amount_ugx numeric(12, 2) not null check (amount_ugx >= 500),
  phone text not null,
  network text not null,
  provider_request_started_at timestamptz,
  provider_reference text,
  status text not null default 'pending'
    check (status in ('pending', 'succeeded', 'failed')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index if not exists wallet_deposit_requests_user_pending_idx
  on public.wallet_deposit_requests (user_id, created_at desc)
  where status = 'pending';

alter table public.wallet_deposit_requests enable row level security;
revoke all on public.wallet_deposit_requests from anon, authenticated;
grant select, update on public.wallet_deposit_requests to service_role;

-- Deposits can only be credited after the payment service verifies the provider.
revoke all on function public.wallet_deposit(numeric, text, text, text)
  from public, anon, authenticated;

create or replace function public.wallet_begin_deposit(
  p_amount numeric, p_phone text, p_network text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  me uuid := (select auth.uid());
  reference text := 'CAMPY-DP-' || gen_random_uuid()::text;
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

create or replace function public.wallet_pending_deposits()
returns table (external_reference text)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare me uuid := (select auth.uid());
begin
  if me is null then raise exception 'Sign in to check deposits'; end if;
  return query
  select d.external_reference
  from public.wallet_deposit_requests d
  where d.user_id = me and d.status = 'pending'
  order by d.created_at;
end;
$$;
revoke all on function public.wallet_pending_deposits() from public;
grant execute on function public.wallet_pending_deposits() to authenticated;

create or replace function public.wallet_deposit_status(
  p_external_reference text)
returns text
language plpgsql
stable
security definer
set search_path = ''
as $$
declare me uuid := (select auth.uid()); request_status text;
begin
  if me is null then raise exception 'Sign in to check deposits'; end if;
  select d.status into request_status
  from public.wallet_deposit_requests d
  where d.user_id = me
    and d.external_reference = p_external_reference;
  return request_status;
end;
$$;
revoke all on function public.wallet_deposit_status(text) from public;
grant execute on function public.wallet_deposit_status(text) to authenticated;

create or replace function public.wallet_is_pending_deposit(
  p_deposit_id uuid, p_user_id uuid)
returns table (external_reference text, amount_ugx numeric, phone text, network text)
language plpgsql
security definer
set search_path = ''
as $$
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'Only the payment service can read deposit requests';
  end if;
  return query
  select d.external_reference, d.amount_ugx, d.phone, d.network
  from public.wallet_deposit_requests d
  where d.id = p_deposit_id
    and d.user_id = p_user_id
    and d.status = 'pending';
end;
$$;
revoke all on function public.wallet_is_pending_deposit(uuid, uuid)
  from public, anon, authenticated;
grant execute on function public.wallet_is_pending_deposit(uuid, uuid)
  to service_role;

create or replace function public.wallet_mark_deposit_submitted(
  p_deposit_id uuid, p_user_id uuid)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'Only the payment service can submit a deposit';
  end if;
  update public.wallet_deposit_requests
  set provider_request_started_at = now(), updated_at = now()
  where id = p_deposit_id
    and user_id = p_user_id
    and status = 'pending'
    and provider_request_started_at is null;
  return found;
end;
$$;
revoke all on function public.wallet_mark_deposit_submitted(uuid, uuid)
  from public, anon, authenticated;
grant execute on function public.wallet_mark_deposit_submitted(uuid, uuid)
  to service_role;

create or replace function public.wallet_pending_deposit_for_reference(
  p_external_reference text, p_user_id uuid)
returns table (id uuid, amount_ugx numeric, phone text, network text)
language plpgsql
security definer
set search_path = ''
as $$
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'Only the payment service can read deposit requests';
  end if;
  return query
  select d.id, d.amount_ugx, d.phone, d.network
  from public.wallet_deposit_requests d
  where d.external_reference = p_external_reference
    and d.user_id = p_user_id
    and d.status = 'pending';
end;
$$;
revoke all on function public.wallet_pending_deposit_for_reference(text, uuid)
  from public, anon, authenticated;
grant execute on function public.wallet_pending_deposit_for_reference(text, uuid)
  to service_role;

create or replace function public.wallet_settle_deposit(
  p_user_id uuid,
  p_external_reference text,
  p_status text,
  p_provider_reference text default null)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare request_row public.wallet_deposit_requests%rowtype;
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
    perform public.campy_wallet_credit(
      p_user_id,
      'deposit',
      request_row.amount_ugx,
      'Deposit from ' || request_row.network
    );
    insert into public.notifications (
      recipient_id, sender_id, kind, title, body, data
    ) values (
      p_user_id, p_user_id, 'wallet_deposit', 'Deposit received',
      public.format_ugx(request_row.amount_ugx)
        || ' was added to your Campy wallet',
      jsonb_build_object(
        'provider_ref', coalesce(p_provider_reference, ''),
        'phone', request_row.phone
      )
    );
  end if;
  update public.wallet_deposit_requests
  set status = lower(p_status),
      provider_reference = p_provider_reference,
      updated_at = now()
  where id = request_row.id;
end;
$$;
revoke all on function public.wallet_settle_deposit(uuid, text, text, text)
  from public, anon, authenticated;
grant execute on function public.wallet_settle_deposit(uuid, text, text, text)
  to service_role;

-- A withdrawal can be released only when no request was claimed by the gateway.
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
    request_row.amount_ugx + request_row.fee_ugx,
    'Unsubmitted withdrawal cancelled; amount and fee returned'
  );
  return true;
end;
$$;
revoke all on function public.wallet_release_unsubmitted_withdrawal()
  from public;
grant execute on function public.wallet_release_unsubmitted_withdrawal()
  to authenticated;
