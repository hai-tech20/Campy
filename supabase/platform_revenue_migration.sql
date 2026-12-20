-- Platform revenue from paid product ads, wallet transfer fees and withdrawals.
-- Apply after schema.sql, events_tickets_wallet_migration.sql,
-- commerce_notifications_migration.sql, wallet_payments_migration.sql,
-- product_advertising_migration.sql and product_advertising_options_migration.sql.

create table if not exists public.platform_revenue_ledger (
  id uuid primary key default gen_random_uuid(),
  entry_type text not null check (entry_type in (
    'product_ad', 'wallet_transfer_fee', 'wallet_withdrawal_fee',
    'admin_wallet_transfer', 'admin_payout'
  )),
  amount_ugx numeric(14, 2) not null check (amount_ugx <> 0),
  reference text not null unique,
  actor_id uuid references public.profiles(id) on delete set null,
  member_id uuid references public.profiles(id) on delete set null,
  description text not null default '',
  created_at timestamptz not null default now()
);

create index if not exists platform_revenue_ledger_created_idx
  on public.platform_revenue_ledger (created_at desc);

create table if not exists public.wallet_withdrawal_requests (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  external_reference text not null unique,
  amount_ugx numeric(12, 2) not null check (amount_ugx between 500 and 7000000),
  fee_ugx numeric(12, 2) not null check (fee_ugx >= 0),
  phone text not null,
  network text not null,
  provider_request_started_at timestamptz,
  provider_reference text,
  status text not null default 'pending'
    check (status in ('pending', 'succeeded', 'failed')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index if not exists wallet_withdrawal_requests_user_pending_idx
  on public.wallet_withdrawal_requests (user_id, created_at desc)
  where status = 'pending';

create table if not exists public.platform_revenue_payouts (
  id uuid primary key default gen_random_uuid(),
  actor_id uuid not null references public.profiles(id) on delete restrict,
  external_reference text not null unique,
  amount_ugx numeric(12, 2) not null check (amount_ugx between 500 and 7000000),
  phone text not null,
  network text not null,
  provider_request_started_at timestamptz,
  provider_reference text,
  status text not null default 'pending'
    check (status in ('pending', 'succeeded', 'failed')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

alter table public.wallet_withdrawal_requests
  add column if not exists provider_request_started_at timestamptz;
alter table public.platform_revenue_payouts
  add column if not exists provider_request_started_at timestamptz;

create index if not exists platform_revenue_payouts_pending_idx
  on public.platform_revenue_payouts (created_at desc)
  where status = 'pending';

alter table public.platform_revenue_ledger enable row level security;
alter table public.wallet_withdrawal_requests enable row level security;
alter table public.platform_revenue_payouts enable row level security;

revoke all on public.platform_revenue_ledger from anon, authenticated;
revoke all on public.wallet_withdrawal_requests from anon, authenticated;
revoke all on public.platform_revenue_payouts from anon, authenticated;
grant select on public.wallet_withdrawal_requests to service_role;
grant select on public.platform_revenue_payouts to service_role;
grant update on public.wallet_withdrawal_requests to service_role;
grant update on public.platform_revenue_payouts to service_role;

create or replace function public.record_platform_product_ad_revenue()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.direction = 'debit' and new.source = 'advertising' then
    insert into public.platform_revenue_ledger (
      entry_type, amount_ugx, reference, actor_id, member_id, description
    ) values (
      'product_ad', new.amount_ugx, 'product-ad:' || new.id::text,
      new.user_id, new.user_id, coalesce(new.description, 'Product advertising')
    ) on conflict (reference) do nothing;
  end if;
  return new;
end;
$$;
revoke all on function public.record_platform_product_ad_revenue() from public;

drop trigger if exists wallet_transactions_platform_ad_revenue
  on public.wallet_transactions;
create trigger wallet_transactions_platform_ad_revenue
after insert on public.wallet_transactions
for each row execute function public.record_platform_product_ad_revenue();

create or replace function public.wallet_transfer(
  p_to_account text, p_amount numeric, p_pin text, p_note text default null)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  me uuid := (select auth.uid());
  target public.wallets%rowtype;
  sender_name text;
  recipient_name text;
  fee numeric(12, 2);
  total numeric(12, 2);
  bal numeric;
  note_text text;
  transfer_ref uuid := gen_random_uuid();
begin
  if me is null then raise exception 'Sign in to send money'; end if;
  if p_amount is null or p_amount < 1 or p_amount <> trunc(p_amount) then
    raise exception 'Enter a whole-UGX amount to send';
  end if;

  select * into target
  from public.wallets
  where account_number = btrim(coalesce(p_to_account, ''))
  for update;
  if not found then raise exception 'No Campy account matches that number'; end if;
  if target.user_id = me then raise exception 'You cannot send money to yourself'; end if;

  perform public.campy_wallet_pin_check(me, p_pin);
  fee := round(p_amount * 0.035, 0);
  total := p_amount + fee;
  select name into sender_name from public.profiles where id = me;
  select name into recipient_name from public.profiles where id = target.user_id;
  note_text := left(btrim(coalesce(p_note, '')), 120);

  bal := public.campy_wallet_debit(
    me,
    'transfer',
    total,
    left(
      'Sent ' || public.format_ugx(p_amount) || ' to '
        || coalesce(recipient_name, 'Campy member')
        || ' (3.5% fee: ' || public.format_ugx(fee) || ')'
        || coalesce(' · ' || nullif(note_text, ''), ''),
      300
    )
  );
  perform public.campy_wallet_credit(
    target.user_id,
    'transfer',
    p_amount,
    left(
      'From ' || coalesce(sender_name, 'Campy member')
        || coalesce(' · ' || nullif(note_text, ''), ''),
      300
    )
  );

  if fee > 0 then
    insert into public.platform_revenue_ledger (
      entry_type, amount_ugx, reference, actor_id, member_id, description
    ) values (
      'wallet_transfer_fee', fee, 'wallet-transfer-fee:' || transfer_ref::text,
      me, me, '3.5% fee on wallet transfer'
    );
  end if;

  insert into public.notifications (recipient_id, sender_id, kind, title, body, data)
  values (
    target.user_id, me, 'wallet_received', 'Money received',
    'You received ' || public.format_ugx(p_amount) || ' from '
      || coalesce(sender_name, 'a Campy member'),
    jsonb_build_object('amount_ugx', p_amount)
  );
  return jsonb_build_object(
    'balance_ugx', bal,
    'recipient_name', recipient_name,
    'account_number', target.account_number,
    'amount_ugx', p_amount,
    'fee_ugx', fee,
    'total_debited_ugx', total
  );
end;
$$;
revoke all on function public.wallet_transfer(text, numeric, text, text) from public;
grant execute on function public.wallet_transfer(text, numeric, text, text)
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
  reference text := 'CAMPY-WD-' || gen_random_uuid()::text;
  request_id uuid;
begin
  if me is null then raise exception 'Sign in to withdraw'; end if;
  if p_amount is null or p_amount < 500 or p_amount > 7000000
     or p_amount <> trunc(p_amount) then
    raise exception 'Withdraw between UGX 500 and UGX 7,000,000';
  end if;
  if length(regexp_replace(coalesce(p_phone, ''), '[^0-9]', '', 'g')) not between 9 and 12 then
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

create or replace function public.wallet_pending_withdrawals()
returns table (external_reference text)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare me uuid := (select auth.uid());
begin
  if me is null then raise exception 'Sign in to check withdrawals'; end if;
  return query
  select w.external_reference
  from public.wallet_withdrawal_requests w
  where w.user_id = me and w.status = 'pending'
  order by w.created_at;
end;
$$;
revoke all on function public.wallet_pending_withdrawals() from public;
grant execute on function public.wallet_pending_withdrawals() to authenticated;

create or replace function public.wallet_settle_withdrawal(
  p_user_id uuid,
  p_external_reference text,
  p_status text,
  p_provider_reference text default null)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  request_row public.wallet_withdrawal_requests%rowtype;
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
        updated_at = now()
    where id = request_row.id;
  else
    perform public.campy_wallet_credit(
      p_user_id, 'adjustment', request_row.amount_ugx + request_row.fee_ugx,
      'Withdrawal failed; amount and fee returned'
    );
    update public.wallet_withdrawal_requests
    set status = 'failed',
        provider_reference = p_provider_reference,
        updated_at = now()
    where id = request_row.id;
  end if;
end;
$$;
revoke all on function public.wallet_settle_withdrawal(uuid, text, text, text)
  from public, anon, authenticated;
grant execute on function public.wallet_settle_withdrawal(uuid, text, text, text)
  to service_role;

revoke all on function public.wallet_withdraw(numeric, text, text, text)
  from public, anon, authenticated;

create or replace function public.admin_platform_revenue_stats()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  revenue_balance numeric(14, 2);
  revenue_total numeric(14, 2);
  daily jsonb;
begin
  if not (select public.is_campy_admin()) then
    raise exception 'Only Campy admins can view platform revenue';
  end if;

  select
    coalesce((select sum(l.amount_ugx)
      from public.platform_revenue_ledger l), 0)
    - coalesce((select sum(p.amount_ugx)
      from public.platform_revenue_payouts p where p.status = 'pending'), 0),
    coalesce((select sum(l.amount_ugx)
      from public.platform_revenue_ledger l where l.amount_ugx > 0), 0)
  into revenue_balance, revenue_total;

  select coalesce(jsonb_agg(
    jsonb_build_object(
      'day', to_char(day, 'YYYY-MM-DD'),
      'amount_ugx', amount_ugx
    ) order by day
  ), '[]'::jsonb)
  into daily
  from (
    select days.day::date as day,
      coalesce(sum(l.amount_ugx), 0)::numeric(14, 2) as amount_ugx
    from generate_series(
      current_date - 13, current_date, interval '1 day'
    ) as days(day)
    left join public.platform_revenue_ledger l
      on l.amount_ugx > 0
      and l.created_at >= days.day
      and l.created_at < days.day + interval '1 day'
    group by days.day
  ) revenue_by_day;

  return jsonb_build_object(
    'available_ugx', revenue_balance,
    'total_revenue_ugx', revenue_total,
    'daily', daily
  );
end;
$$;
revoke all on function public.admin_platform_revenue_stats() from public;
grant execute on function public.admin_platform_revenue_stats() to authenticated;

create or replace function public.admin_pending_platform_payouts()
returns table (
  id uuid, external_reference text, amount_ugx numeric, phone text,
  network text, created_at timestamptz
)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if not (select public.is_campy_admin()) then
    raise exception 'Only Campy admins can view platform payouts';
  end if;
  return query
  select p.id, p.external_reference, p.amount_ugx, p.phone, p.network, p.created_at
  from public.platform_revenue_payouts p
  where p.status = 'pending'
  order by p.created_at desc;
end;
$$;
revoke all on function public.admin_pending_platform_payouts() from public;
grant execute on function public.admin_pending_platform_payouts() to authenticated;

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
  reference text := 'CAMPY-PLATFORM-' || gen_random_uuid()::text;
begin
  if actor is null or not (select public.is_campy_admin()) then
    raise exception 'Only Campy admins can withdraw platform revenue';
  end if;
  if p_amount is null or p_amount < 500 or p_amount > 7000000
     or p_amount <> trunc(p_amount) then
    raise exception 'Withdraw between UGX 500 and UGX 7,000,000';
  end if;
  if length(regexp_replace(coalesce(p_phone, ''), '[^0-9]', '', 'g')) not between 9 and 12 then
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

create or replace function public.admin_settle_platform_payout(
  p_payout_id uuid, p_actor_id uuid, p_status text,
  p_provider_reference text default null)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  payout_row public.platform_revenue_payouts%rowtype;
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'Only the payment service can settle a platform payout';
  end if;
  if p_status not in ('SUCCEEDED', 'FAILED') then
    raise exception 'Unsupported payout status';
  end if;

  select * into payout_row
  from public.platform_revenue_payouts
  where id = p_payout_id and actor_id = p_actor_id
  for update;
  if not found then raise exception 'Platform payout not found'; end if;
  if payout_row.status = lower(p_status) then return; end if;
  if payout_row.status <> 'pending' then
    raise exception 'Platform payout is already settled';
  end if;

  if p_status = 'SUCCEEDED' then
    insert into public.platform_revenue_ledger (
      entry_type, amount_ugx, reference, actor_id, description
    ) values (
      'admin_payout', -payout_row.amount_ugx,
      'platform-payout:' || payout_row.external_reference,
      p_actor_id, 'Platform revenue payout to mobile money'
    ) on conflict (reference) do nothing;
  end if;
  update public.platform_revenue_payouts
  set status = lower(p_status),
      provider_reference = p_provider_reference,
      updated_at = now()
  where id = p_payout_id;
end;
$$;
revoke all on function public.admin_settle_platform_payout(uuid, uuid, text, text)
  from public, anon, authenticated;
grant execute on function public.admin_settle_platform_payout(uuid, uuid, text, text)
  to service_role;

create or replace function public.admin_platform_transfer(
  p_account text, p_amount numeric, p_note text default null)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  actor uuid := (select auth.uid());
  target public.wallets%rowtype;
  available numeric(14, 2);
  recipient_name text;
  note_text text;
  transfer_ref uuid := gen_random_uuid();
  new_balance numeric;
begin
  if actor is null or not (select public.is_campy_admin()) then
    raise exception 'Only Campy admins can send platform funds';
  end if;
  if p_amount is null or p_amount < 1 or p_amount <> trunc(p_amount) then
    raise exception 'Enter a whole-UGX amount to send';
  end if;

  perform pg_advisory_xact_lock(881043, 1);
  select * into target
  from public.wallets
  where account_number = btrim(coalesce(p_account, ''))
  for update;
  if not found then raise exception 'No Campy account matches that number'; end if;
  if target.user_id = actor then
    raise exception 'Choose another member account';
  end if;

  select coalesce((select sum(l.amount_ugx)
      from public.platform_revenue_ledger l), 0)
    - coalesce((select sum(p.amount_ugx)
      from public.platform_revenue_payouts p where p.status = 'pending'), 0)
  into available;
  if available < p_amount then
    raise exception 'Platform revenue balance is too low for this transfer';
  end if;

  select name into recipient_name
  from public.profiles where id = target.user_id;
  note_text := left(btrim(coalesce(p_note, '')), 120);
  new_balance := public.campy_wallet_credit(
    target.user_id, 'transfer', p_amount,
    left(
      'From Campy Platform'
        || coalesce(' · ' || nullif(note_text, ''), ''),
      300
    )
  );
  insert into public.platform_revenue_ledger (
    entry_type, amount_ugx, reference, actor_id, member_id, description
  ) values (
    'admin_wallet_transfer', -p_amount,
    'platform-transfer:' || transfer_ref::text,
    actor, target.user_id, 'Admin transfer to ' || coalesce(recipient_name, 'member')
  );
  insert into public.notifications (recipient_id, sender_id, kind, title, body, data)
  values (
    target.user_id, actor, 'wallet_received', 'Money received from Campy',
    'You received ' || public.format_ugx(p_amount) || ' from Campy',
    jsonb_build_object('amount_ugx', p_amount, 'source', 'platform')
  );
  return jsonb_build_object(
    'balance_ugx', new_balance,
    'recipient_name', recipient_name,
    'account_number', target.account_number,
    'amount_ugx', p_amount
  );
end;
$$;
revoke all on function public.admin_platform_transfer(text, numeric, text)
  from public;
grant execute on function public.admin_platform_transfer(text, numeric, text)
  to authenticated;

create or replace function public.admin_is_pending_platform_payout(
  p_payout_id uuid, p_actor_id uuid)
returns table (external_reference text, amount_ugx numeric, phone text, network text)
language plpgsql
security definer
set search_path = ''
as $$
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'Only the payment service can read payout requests';
  end if;
  return query
  select p.external_reference, p.amount_ugx, p.phone, p.network
  from public.platform_revenue_payouts p
  where p.id = p_payout_id
    and p.actor_id = p_actor_id
    and p.status = 'pending';
end;
$$;
revoke all on function public.admin_is_pending_platform_payout(uuid, uuid)
  from public, anon, authenticated;
grant execute on function public.admin_is_pending_platform_payout(uuid, uuid)
  to service_role;

create or replace function public.admin_mark_platform_payout_submitted(
  p_payout_id uuid, p_actor_id uuid)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'Only the payment service can submit a platform payout';
  end if;
  update public.platform_revenue_payouts
  set provider_request_started_at = now(), updated_at = now()
  where id = p_payout_id
    and actor_id = p_actor_id
    and status = 'pending'
    and provider_request_started_at is null;
  return found;
end;
$$;
revoke all on function public.admin_mark_platform_payout_submitted(uuid, uuid)
  from public, anon, authenticated;
grant execute on function public.admin_mark_platform_payout_submitted(uuid, uuid)
  to service_role;

create or replace function public.wallet_is_pending_withdrawal(
  p_withdrawal_id uuid, p_user_id uuid)
returns table (external_reference text, amount_ugx numeric, phone text, network text)
language plpgsql
security definer
set search_path = ''
as $$
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'Only the payment service can read withdrawal requests';
  end if;
  return query
  select w.external_reference, w.amount_ugx, w.phone, w.network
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

create or replace function public.wallet_mark_withdrawal_submitted(
  p_withdrawal_id uuid, p_user_id uuid)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'Only the payment service can submit a withdrawal';
  end if;
  update public.wallet_withdrawal_requests
  set provider_request_started_at = now(), updated_at = now()
  where id = p_withdrawal_id
    and user_id = p_user_id
    and status = 'pending'
    and provider_request_started_at is null;
  return found;
end;
$$;
revoke all on function public.wallet_mark_withdrawal_submitted(uuid, uuid)
  from public, anon, authenticated;
grant execute on function public.wallet_mark_withdrawal_submitted(uuid, uuid)
  to service_role;

drop function if exists public.admin_pending_platform_payout_for_reference(text, uuid);
create or replace function public.admin_pending_platform_payout_for_reference(
  p_external_reference text)
returns table (
  id uuid, actor_id uuid, amount_ugx numeric, phone text, network text
)
language plpgsql
security definer
set search_path = ''
as $$
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'Only the payment service can read payout requests';
  end if;
  return query
  select p.id, p.actor_id, p.amount_ugx, p.phone, p.network
  from public.platform_revenue_payouts p
  where p.external_reference = p_external_reference
    and p.status = 'pending';
end;
$$;
revoke all on function public.admin_pending_platform_payout_for_reference(text)
  from public, anon, authenticated;
grant execute on function public.admin_pending_platform_payout_for_reference(text)
  to service_role;

create or replace function public.wallet_pending_withdrawal_for_reference(
  p_external_reference text, p_user_id uuid)
returns table (id uuid, amount_ugx numeric, phone text, network text)
language plpgsql
security definer
set search_path = ''
as $$
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'Only the payment service can read withdrawal requests';
  end if;
  return query
  select w.id, w.amount_ugx, w.phone, w.network
  from public.wallet_withdrawal_requests w
  where w.external_reference = p_external_reference
    and w.user_id = p_user_id
    and w.status = 'pending';
end;
$$;
revoke all on function public.wallet_pending_withdrawal_for_reference(text, uuid)
  from public, anon, authenticated;
grant execute on function public.wallet_pending_withdrawal_for_reference(text, uuid)
  to service_role;
