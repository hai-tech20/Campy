-- Campy wallet payments.
-- Run after events_tickets_wallet_migration.sql.
--
-- Adds everything needed to pay with mobile money or the Campy wallet:
--   * a scannable account number + security PIN on every wallet
--   * deposit from mobile money, withdraw to mobile money
--   * wallet-to-wallet transfers (scan an account number, see the owner's name)
--   * wallet-funded purchases for listings and event tickets
--   * a seller-chosen payment timing on listings (pay now or pay on delivery)
--
-- Safe to run more than once.

-- ===========================================================================
-- 0. Extensions + extra notification kinds
-- ===========================================================================

create schema if not exists extensions;
create extension if not exists pgcrypto with schema extensions;

alter table public.notifications drop constraint if exists notifications_kind_check;
alter table public.notifications add constraint notifications_kind_check
  check (kind in (
    'new_listing', 'purchase_request', 'order_accepted', 'order_rejected',
    'new_message', 'campy_announcement', 'tutor_available',
    'order_completed', 'review_received',
    'wallet_deposit', 'wallet_withdrawal', 'wallet_transfer', 'wallet_received',
    'wallet_payment'
  ));

-- ===========================================================================
-- 1. Wallet: account numbers + PIN
-- ===========================================================================

alter table public.wallets add column if not exists account_number text;
alter table public.wallets add column if not exists pin_hash text;

create unique index if not exists wallets_account_number_key
  on public.wallets (account_number);

-- Nine random digits behind a leading 3, so it reads like a phone-free account
-- number and is easy to scan.
create or replace function public.campy_new_account_number()
returns text language plpgsql security definer set search_path = ''
as $$
declare
  candidate text;
begin
  loop
    candidate := '3' || lpad(
      (floor(random() * 1000000000))::bigint::text, 9, '0');
    exit when not exists (
      select 1 from public.wallets w where w.account_number = candidate);
  end loop;
  return candidate;
end;
$$;
revoke all on function public.campy_new_account_number() from public;

-- Every wallet gets an account number the moment it is created.
create or replace function public.campy_wallet_defaults()
returns trigger language plpgsql security definer set search_path = ''
as $$
begin
  if new.account_number is null then
    new.account_number := public.campy_new_account_number();
  end if;
  return new;
end;
$$;

drop trigger if exists wallets_defaults on public.wallets;
create trigger wallets_defaults before insert on public.wallets
  for each row execute function public.campy_wallet_defaults();

-- Backfill any wallet created before account numbers existed.
do $$
declare r record;
begin
  for r in select user_id from public.wallets where account_number is null loop
    update public.wallets
    set account_number = public.campy_new_account_number()
    where user_id = r.user_id;
  end loop;
end;
$$;

-- ===========================================================================
-- 2. Wallet ledger: deposits and transfers
-- ===========================================================================

alter table public.wallet_transactions drop constraint if exists wallet_transactions_source_check;
alter table public.wallet_transactions add constraint wallet_transactions_source_check
  check (source in (
    'product', 'event', 'tutoring', 'rent',
    'withdrawal', 'adjustment', 'deposit', 'transfer'
  ));

-- ===========================================================================
-- 3. Deals: how was it paid
-- ===========================================================================

alter table public.deals add column if not exists payment_method text;
alter table public.deals add column if not exists paid_amount_ugx numeric;
alter table public.deals add column if not exists paid_at timestamptz;
alter table public.deals add column if not exists refunded_at timestamptz;

alter table public.deals drop constraint if exists deals_payment_method_check;
alter table public.deals add constraint deals_payment_method_check
  check (payment_method is null
    or payment_method in ('mobile_money', 'wallet', 'on_delivery'));

-- ===========================================================================
-- 4. Listings: seller chooses how buyers pay
-- ===========================================================================

alter table public.listings add column if not exists payment_timing text;
update public.listings set payment_timing = 'on_delivery' where payment_timing is null;
alter table public.listings alter column payment_timing set default 'on_delivery';
alter table public.listings alter column payment_timing set not null;

alter table public.listings add column if not exists item_format text;

alter table public.listings drop constraint if exists listings_payment_timing_check;
alter table public.listings add constraint listings_payment_timing_check
  check (payment_timing in ('on_purchase', 'on_delivery'));

-- ===========================================================================
-- 5. Wallet helpers
-- ===========================================================================

create or replace function public.campy_ensure_wallet(p_user uuid)
returns void language plpgsql security definer set search_path = ''
as $$
begin
  if p_user is null then raise exception 'No member wallet'; end if;
  insert into public.wallets (user_id, account_number)
  values (p_user, public.campy_new_account_number())
  on conflict (user_id) do nothing;
  update public.wallets set account_number = public.campy_new_account_number()
  where user_id = p_user and account_number is null;
end;
$$;
revoke all on function public.campy_ensure_wallet(uuid) from public;

create or replace function public.campy_wallet_credit(
  p_user uuid, p_source text, p_amount numeric, p_description text)
returns numeric language plpgsql security definer set search_path = ''
as $$
declare bal numeric;
begin
  if p_amount is null or p_amount < 0 then raise exception 'Enter a valid amount'; end if;
  perform public.campy_ensure_wallet(p_user);
  update public.wallets
  set balance_ugx = balance_ugx + p_amount, updated_at = now()
  where user_id = p_user
  returning balance_ugx into bal;
  insert into public.wallet_transactions
    (user_id, direction, source, amount_ugx, description)
  values (p_user, 'credit', p_source, p_amount, coalesce(p_description, ''));
  return bal;
end;
$$;
revoke all on function public.campy_wallet_credit(uuid, text, numeric, text) from public;

create or replace function public.campy_wallet_debit(
  p_user uuid, p_source text, p_amount numeric, p_description text)
returns numeric language plpgsql security definer set search_path = ''
as $$
declare bal numeric;
begin
  if p_amount is null or p_amount < 0 then raise exception 'Enter a valid amount'; end if;
  perform public.campy_ensure_wallet(p_user);
  update public.wallets
  set balance_ugx = balance_ugx - p_amount, updated_at = now()
  where user_id = p_user and balance_ugx >= p_amount
  returning balance_ugx into bal;
  if bal is null then raise exception 'Your wallet balance is too low'; end if;
  insert into public.wallet_transactions
    (user_id, direction, source, amount_ugx, description)
  values (p_user, 'debit', p_source, p_amount, coalesce(p_description, ''));
  return bal;
end;
$$;
revoke all on function public.campy_wallet_debit(uuid, text, numeric, text) from public;

-- Checks a four-digit PIN against the stored bcrypt hash.
create or replace function public.campy_wallet_pin_check(p_user uuid, p_pin text)
returns void language plpgsql security definer set search_path = ''
as $$
declare stored text;
begin
  select pin_hash into stored from public.wallets where user_id = p_user;
  if stored is null then
    raise exception 'Set a wallet PIN before paying from your wallet';
  end if;
  if p_pin is null or p_pin !~ '^[0-9]{4}$'
    or extensions.crypt(p_pin, stored) <> stored then
    raise exception 'That wallet PIN is not correct';
  end if;
end;
$$;
revoke all on function public.campy_wallet_pin_check(uuid, text) from public;

-- ===========================================================================
-- 6. Wallet RPCs used by the app
-- ===========================================================================

-- The signed-in member's own account card.
create or replace function public.wallet_my_account()
returns jsonb language plpgsql security definer set search_path = ''
as $$
declare me uuid := (select auth.uid()); w public.wallets%rowtype; nm text;
begin
  if me is null then raise exception 'Sign in to use your wallet'; end if;
  perform public.campy_ensure_wallet(me);
  select * into w from public.wallets where user_id = me;
  select name into nm from public.profiles where id = me;
  return jsonb_build_object(
    'account_number', w.account_number,
    'balance_ugx', w.balance_ugx,
    'has_pin', w.pin_hash is not null,
    'name', nm
  );
end;
$$;
revoke all on function public.wallet_my_account() from public;
grant execute on function public.wallet_my_account() to authenticated;

-- Look up who owns an account number, so a transfer can be verified by name.
create or replace function public.wallet_resolve_account(p_account text)
returns jsonb language plpgsql security definer set search_path = ''
as $$
declare clean text := btrim(coalesce(p_account, '')); w public.wallets%rowtype; nm text;
begin
  if (select auth.uid()) is null then raise exception 'Sign in to send money'; end if;
  if clean !~ '^[0-9]{6,14}$' then raise exception 'Enter a valid Campy account number'; end if;
  select * into w from public.wallets where account_number = clean;
  if not found then raise exception 'No Campy account matches that number'; end if;
  select name into nm from public.profiles where id = w.user_id;
  return jsonb_build_object(
    'user_id', w.user_id,
    'account_number', w.account_number,
    'name', nm,
    'is_self', w.user_id = (select auth.uid())
  );
end;
$$;
revoke all on function public.wallet_resolve_account(text) from public;
grant execute on function public.wallet_resolve_account(text) to authenticated;

-- Sets (or replaces) the four-digit wallet PIN.
create or replace function public.wallet_set_pin(p_pin text, p_current text default null)
returns void language plpgsql security definer set search_path = ''
as $$
declare me uuid := (select auth.uid()); stored text;
begin
  if me is null then raise exception 'Sign in to set your PIN'; end if;
  if p_pin is null or p_pin !~ '^[0-9]{4}$' then
    raise exception 'Choose a 4-digit PIN';
  end if;
  perform public.campy_ensure_wallet(me);
  select pin_hash into stored from public.wallets where user_id = me;
  if stored is not null then
    perform public.campy_wallet_pin_check(me, p_current);
  end if;
  update public.wallets
  set pin_hash = extensions.crypt(p_pin, extensions.gen_salt('bf', 8)),
      updated_at = now()
  where user_id = me;
end;
$$;
revoke all on function public.wallet_set_pin(text, text) from public;
grant execute on function public.wallet_set_pin(text, text) to authenticated;

-- Confirms a PIN without moving money (used by the PIN prompt).
create or replace function public.wallet_check_pin(p_pin text)
returns boolean language plpgsql security definer set search_path = ''
as $$
declare me uuid := (select auth.uid());
begin
  if me is null then return false; end if;
  perform public.campy_wallet_pin_check(me, p_pin);
  return true;
end;
$$;
revoke all on function public.wallet_check_pin(text) from public;
grant execute on function public.wallet_check_pin(text) to authenticated;

-- Deposit from mobile money. The gateway is charged in the app first; the
-- provider reference is recorded here.
create or replace function public.wallet_deposit(
  p_amount numeric, p_phone text, p_network text, p_ref text)
returns numeric language plpgsql security definer set search_path = ''
as $$
declare me uuid := (select auth.uid()); bal numeric;
begin
  if me is null then raise exception 'Sign in to deposit'; end if;
  if p_amount is null or p_amount < 500 then raise exception 'Deposit at least UGX 500'; end if;
  bal := public.campy_wallet_credit(
    me, 'deposit', p_amount,
    'Deposit from ' || coalesce(nullif(btrim(coalesce(p_network, '')), ''), 'mobile money'));
  insert into public.notifications (recipient_id, sender_id, kind, title, body, data)
  values (me, me, 'wallet_deposit', 'Deposit received',
    public.format_ugx(p_amount) || ' was added to your Campy wallet',
    jsonb_build_object('provider_ref', coalesce(p_ref, ''), 'phone', coalesce(p_phone, '')));
  return bal;
end;
$$;
revoke all on function public.wallet_deposit(numeric, text, text, text) from public;
grant execute on function public.wallet_deposit(numeric, text, text, text) to authenticated;

-- Withdraw to mobile money.
create or replace function public.wallet_withdraw(
  p_amount numeric, p_phone text, p_network text, p_pin text)
returns numeric language plpgsql security definer set search_path = ''
as $$
declare me uuid := (select auth.uid()); bal numeric;
begin
  if me is null then raise exception 'Sign in to withdraw'; end if;
  if p_amount is null or p_amount < 500 then raise exception 'Withdraw at least UGX 500'; end if;
  if coalesce(btrim(p_phone), '') = '' then raise exception 'Add the number to withdraw to'; end if;
  perform public.campy_wallet_pin_check(me, p_pin);
  bal := public.campy_wallet_debit(
    me, 'withdrawal', p_amount,
    'Withdrawal to ' || coalesce(nullif(btrim(coalesce(p_network, '')), ''), 'mobile money')
      || ' · ' || btrim(p_phone));
  insert into public.notifications (recipient_id, sender_id, kind, title, body, data)
  values (me, me, 'wallet_withdrawal', 'Withdrawal sent',
    public.format_ugx(p_amount) || ' is on its way to ' || btrim(p_phone),
    jsonb_build_object('phone', btrim(p_phone), 'network', coalesce(p_network, '')));
  return bal;
end;
$$;
revoke all on function public.wallet_withdraw(numeric, text, text, text) from public;
grant execute on function public.wallet_withdraw(numeric, text, text, text) to authenticated;

-- Move money from one wallet to another by account number.
create or replace function public.wallet_transfer(
  p_to_account text, p_amount numeric, p_pin text, p_note text default null)
returns jsonb language plpgsql security definer set search_path = ''
as $$
declare
  me uuid := (select auth.uid());
  target public.wallets%rowtype;
  sender_name text;
  recipient_name text;
  bal numeric;
begin
  if me is null then raise exception 'Sign in to send money'; end if;
  if p_amount is null or p_amount < 1 then raise exception 'Enter an amount to send'; end if;
  select * into target from public.wallets
  where account_number = btrim(coalesce(p_to_account, ''));
  if not found then raise exception 'No Campy account matches that number'; end if;
  if target.user_id = me then raise exception 'You cannot send money to yourself'; end if;
  perform public.campy_wallet_pin_check(me, p_pin);
  select name into sender_name from public.profiles where id = me;
  select name into recipient_name from public.profiles where id = target.user_id;
  bal := public.campy_wallet_debit(
    me, 'transfer', p_amount,
    'Sent to ' || coalesce(recipient_name, 'Campy member')
      || coalesce(' · ' || nullif(btrim(coalesce(p_note, '')), ''), ''));
  perform public.campy_wallet_credit(
    target.user_id, 'transfer', p_amount,
    'From ' || coalesce(sender_name, 'Campy member')
      || coalesce(' · ' || nullif(btrim(coalesce(p_note, '')), ''), ''));
  insert into public.notifications (recipient_id, sender_id, kind, title, body, data)
  values (target.user_id, me, 'wallet_received', 'Money received',
    'You received ' || public.format_ugx(p_amount) || ' from '
      || coalesce(sender_name, 'a Campy member'),
    jsonb_build_object('amount_ugx', p_amount));
  return jsonb_build_object(
    'balance_ugx', bal,
    'recipient_name', recipient_name,
    'account_number', target.account_number
  );
end;
$$;
revoke all on function public.wallet_transfer(text, numeric, text, text) from public;
grant execute on function public.wallet_transfer(text, numeric, text, text) to authenticated;

-- ===========================================================================
-- 7. Buying with the wallet
-- ===========================================================================

-- Buy a listing and hold the money until the deal completes.
create or replace function public.purchase_listing_wallet(
  p_listing_id uuid, p_quantity integer, p_pin text)
returns uuid language plpgsql security definer set search_path = ''
as $$
declare
  buyer uuid := (select auth.uid());
  listing_row public.listings%rowtype;
  deal_uuid uuid;
  total numeric;
begin
  if buyer is null then raise exception 'Sign in before placing an order'; end if;
  if p_quantity is null or p_quantity < 1 then raise exception 'Quantity must be at least one'; end if;
  select * into listing_row from public.listings where id = p_listing_id for update;
  if not found or listing_row.status <> 'active' then raise exception 'This listing is no longer available'; end if;
  if listing_row.seller_id = buyer then raise exception 'You cannot order your own listing'; end if;
  if listing_row.quantity_available < p_quantity then
    raise exception 'Only % units remain', listing_row.quantity_available;
  end if;
  if public.is_blocked_between(buyer, listing_row.seller_id) then
    raise exception 'This transaction is unavailable';
  end if;
  perform public.campy_wallet_pin_check(buyer, p_pin);
  total := case when listing_row.is_free then 0 else listing_row.price * p_quantity end;
  if total > 0 then
    perform public.campy_wallet_debit(
      buyer, 'product', total, 'Payment · ' || listing_row.title);
  end if;

  update public.listings
  set quantity_available = quantity_available - p_quantity,
      status = case when quantity_available - p_quantity = 0 then 'sold' else status end,
      sold_at = case when quantity_available - p_quantity = 0 then now() else sold_at end,
      archive_after = case when quantity_available - p_quantity = 0
        then now() + interval '24 hours' else archive_after end
  where id = p_listing_id;

  insert into public.deals
    (listing_id, buyer_id, seller_id, quantity, unit_price_ugx, status,
     buyer_confirmed_at, payment_method, paid_amount_ugx, paid_at)
  values (listing_row.id, buyer, listing_row.seller_id, p_quantity,
    case when listing_row.is_free then 0 else listing_row.price end, 'pending',
    now(), 'wallet', total, now())
  returning id into deal_uuid;

  insert into public.notifications
    (recipient_id, sender_id, kind, title, body, listing_id, deal_id, data)
  values (listing_row.seller_id, buyer, 'purchase_request', 'New paid order',
    p_quantity::text || ' × ' || listing_row.title || ' · Paid '
      || public.format_ugx(total) || ' to Campy',
    listing_row.id, deal_uuid,
    jsonb_build_object('deal_id', deal_uuid, 'listing_id', listing_row.id,
      'quantity', p_quantity, 'price_ugx', total, 'paid', true, 'currency', 'UGX'));
  return deal_uuid;
end;
$$;
revoke all on function public.purchase_listing_wallet(uuid, integer, text) from public;
grant execute on function public.purchase_listing_wallet(uuid, integer, text) to authenticated;

-- Buy a listing after the mobile-money gateway was charged in the app.
create or replace function public.purchase_listing_momo(
  p_listing_id uuid, p_quantity integer, p_phone text, p_ref text)
returns uuid language plpgsql security definer set search_path = ''
as $$
declare
  buyer uuid := (select auth.uid());
  listing_row public.listings%rowtype;
  deal_uuid uuid;
  total numeric;
begin
  if buyer is null then raise exception 'Sign in before placing an order'; end if;
  if p_quantity is null or p_quantity < 1 then raise exception 'Quantity must be at least one'; end if;
  select * into listing_row from public.listings where id = p_listing_id for update;
  if not found or listing_row.status <> 'active' then raise exception 'This listing is no longer available'; end if;
  if listing_row.seller_id = buyer then raise exception 'You cannot order your own listing'; end if;
  if listing_row.quantity_available < p_quantity then
    raise exception 'Only % units remain', listing_row.quantity_available;
  end if;
  if public.is_blocked_between(buyer, listing_row.seller_id) then
    raise exception 'This transaction is unavailable';
  end if;
  total := case when listing_row.is_free then 0 else listing_row.price * p_quantity end;

  update public.listings
  set quantity_available = quantity_available - p_quantity,
      status = case when quantity_available - p_quantity = 0 then 'sold' else status end,
      sold_at = case when quantity_available - p_quantity = 0 then now() else sold_at end,
      archive_after = case when quantity_available - p_quantity = 0
        then now() + interval '24 hours' else archive_after end
  where id = p_listing_id;

  insert into public.deals
    (listing_id, buyer_id, seller_id, quantity, unit_price_ugx, status,
     buyer_confirmed_at, payment_method, paid_amount_ugx, paid_at)
  values (listing_row.id, buyer, listing_row.seller_id, p_quantity,
    case when listing_row.is_free then 0 else listing_row.price end, 'pending',
    now(), 'mobile_money', total, now())
  returning id into deal_uuid;

  insert into public.notifications
    (recipient_id, sender_id, kind, title, body, listing_id, deal_id, data)
  values (listing_row.seller_id, buyer, 'purchase_request', 'New paid order',
    p_quantity::text || ' × ' || listing_row.title || ' · Paid '
      || public.format_ugx(total) || ' by mobile money',
    listing_row.id, deal_uuid,
    jsonb_build_object('deal_id', deal_uuid, 'listing_id', listing_row.id,
      'quantity', p_quantity, 'price_ugx', total, 'paid', true,
      'phone', coalesce(p_phone, ''), 'currency', 'UGX'));
  return deal_uuid;
end;
$$;
revoke all on function public.purchase_listing_momo(uuid, integer, text, text) from public;
grant execute on function public.purchase_listing_momo(uuid, integer, text, text) to authenticated;

-- Buy an event ticket straight from the wallet.
create or replace function public.purchase_event_ticket_wallet(
  p_event_id uuid, p_ticket_type text, p_buyer_name text,
  p_buyer_phone text, p_pin text)
returns jsonb language plpgsql security definer set search_path = ''
as $$
declare
  buyer uuid := (select auth.uid());
  ev public.events%rowtype;
  price numeric;
  seats smallint := 1;
  ticket_uuid uuid;
  qr text;
begin
  if buyer is null then raise exception 'Sign in to buy a ticket'; end if;
  perform public.campy_wallet_pin_check(buyer, p_pin);
  if char_length(btrim(coalesce(p_buyer_name, ''))) < 2 then
    raise exception 'Enter the name on the ticket';
  end if;
  select * into ev from public.events where id = p_event_id for update;
  if not found or ev.status <> 'active' then
    raise exception 'This event is no longer selling tickets';
  end if;
  if now() >= ev.sales_close_at then
    raise exception 'Ticket sales have closed for this event';
  end if;
  if p_ticket_type = 'early_bird' then
    if ev.early_bird_price_ugx is null or ev.early_bird_until is null
      or now() >= ev.early_bird_until then
      raise exception 'Early bird tickets are no longer available';
    end if;
    price := ev.early_bird_price_ugx;
  elsif p_ticket_type = 'couple' then
    if ev.couples_price_ugx is null then
      raise exception 'Couples tickets are not available';
    end if;
    price := ev.couples_price_ugx;
    seats := 2;
  elsif p_ticket_type = 'individual' then
    price := ev.ticket_price_ugx;
  else
    raise exception 'Unknown ticket type';
  end if;
  if ev.max_tickets is not null and ev.seats_sold + seats > ev.max_tickets then
    raise exception 'This event is sold out';
  end if;

  perform public.campy_wallet_debit(buyer, 'event', price, 'Ticket · ' || ev.title);

  qr := 'CAMPY-' || upper(replace(gen_random_uuid()::text, '-', ''));
  insert into public.event_tickets
    (event_id, host_id, buyer_id, ticket_type, seats, unit_price_ugx, total_ugx,
     buyer_name, buyer_phone, payment_ref, qr_code)
  values (p_event_id, ev.host_id, buyer, p_ticket_type, seats, price, price,
    btrim(p_buyer_name), btrim(p_buyer_phone), 'WALLET', qr)
  returning id into ticket_uuid;

  update public.events
  set seats_sold = seats_sold + seats, updated_at = now()
  where id = p_event_id;

  perform public.campy_wallet_credit(
    ev.host_id, 'event', price, 'Ticket sale · ' || ev.title);

  return jsonb_build_object('ticket_id', ticket_uuid, 'qr_code', qr);
end;
$$;
revoke all on function public.purchase_event_ticket_wallet(uuid, text, text, text, text) from public;
grant execute on function public.purchase_event_ticket_wallet(uuid, text, text, text, text) to authenticated;

-- ===========================================================================
-- 8. Refund a paid order when the seller rejects or the buyer cancels
-- ===========================================================================

create or replace function public.respond_to_purchase_request(p_deal_id uuid, p_accept boolean)
returns void language plpgsql security definer set search_path = ''
as $$
declare
  actor uuid := (select auth.uid());
  deal_row public.deals%rowtype;
  listing_row public.listings%rowtype;
  conversation_uuid uuid;
begin
  select * into deal_row from public.deals where id = p_deal_id for update;
  if not found or deal_row.seller_id <> actor or deal_row.status <> 'pending' then
    raise exception 'This purchase request is not available';
  end if;
  select * into listing_row from public.listings where id = deal_row.listing_id for update;
  if p_accept then
    update public.deals
    set status = 'accepted', seller_responded_at = now()
    where id = p_deal_id;
    insert into public.conversations (participant_a, participant_b, listing_id, deal_id)
    values (deal_row.buyer_id, deal_row.seller_id, deal_row.listing_id, p_deal_id)
    returning id into conversation_uuid;
    insert into public.notifications
      (recipient_id, sender_id, kind, title, body, listing_id, deal_id, conversation_id, data)
    values (deal_row.buyer_id, actor, 'order_accepted', 'Seller accepted your request',
      listing_row.title || ' · Chat is ready', listing_row.id, p_deal_id, conversation_uuid,
      jsonb_build_object('deal_id', p_deal_id, 'conversation_id', conversation_uuid));
  else
    update public.deals
    set status = 'rejected', seller_responded_at = now()
    where id = p_deal_id;
    update public.listings
    set quantity_available = quantity_available + deal_row.quantity,
        status = case when status = 'sold' then 'active' else status end,
        sold_at = null, archive_after = null
    where id = deal_row.listing_id;
    -- Give a paid buyer their money back.
    if deal_row.paid_at is not null and coalesce(deal_row.paid_amount_ugx, 0) > 0
      and deal_row.refunded_at is null then
      perform public.campy_wallet_credit(
        deal_row.buyer_id, 'product', deal_row.paid_amount_ugx,
        'Refund · ' || listing_row.title);
      update public.deals set refunded_at = now() where id = p_deal_id;
      insert into public.notifications
        (recipient_id, sender_id, kind, title, body, listing_id, deal_id, data)
      values (deal_row.buyer_id, actor, 'wallet_received', 'Refund received',
        public.format_ugx(deal_row.paid_amount_ugx) || ' was returned to your wallet',
        listing_row.id, p_deal_id,
        jsonb_build_object('deal_id', p_deal_id, 'amount_ugx', deal_row.paid_amount_ugx));
    end if;
    insert into public.notifications
      (recipient_id, sender_id, kind, title, body, listing_id, deal_id, data)
    values (deal_row.buyer_id, actor, 'order_rejected', 'Seller could not accept',
      listing_row.title, listing_row.id, p_deal_id,
      jsonb_build_object('deal_id', p_deal_id, 'listing_id', listing_row.id));
  end if;
end;
$$;
revoke all on function public.respond_to_purchase_request(uuid, boolean) from public;
grant execute on function public.respond_to_purchase_request(uuid, boolean) to authenticated;

create or replace function public.cancel_purchase_request(p_deal_id uuid)
returns void language plpgsql security definer set search_path = ''
as $$
declare
  actor uuid := (select auth.uid());
  deal_row public.deals%rowtype;
  listing_row public.listings%rowtype;
begin
  select * into deal_row from public.deals where id = p_deal_id for update;
  if not found or deal_row.buyer_id <> actor or deal_row.status <> 'pending' then
    raise exception 'Only a pending request can be cancelled by its buyer';
  end if;
  select * into listing_row from public.listings where id = deal_row.listing_id for update;
  update public.deals set status = 'cancelled' where id = p_deal_id;
  update public.listings
  set quantity_available = quantity_available + deal_row.quantity,
      status = case when status = 'sold' then 'active' else status end,
      sold_at = null, archive_after = null
  where id = deal_row.listing_id;
  if deal_row.paid_at is not null and coalesce(deal_row.paid_amount_ugx, 0) > 0
    and deal_row.refunded_at is null then
    perform public.campy_wallet_credit(
      deal_row.buyer_id, 'product', deal_row.paid_amount_ugx,
      'Refund · ' || listing_row.title);
    update public.deals set refunded_at = now() where id = p_deal_id;
  end if;
end;
$$;
revoke all on function public.cancel_purchase_request(uuid) from public;
grant execute on function public.cancel_purchase_request(uuid) to authenticated;

-- ===========================================================================
-- 9. create_listing: seller picks how buyers pay (+ a PDF/hard-copy format)
-- ===========================================================================

drop function if exists public.create_listing(
  uuid, uuid, text, text, numeric, boolean, boolean, text, text,
  double precision, double precision, text, integer, uuid, text, text, text
);
-- Also drop the rental (18-argument) overload so only one create_listing stays.
drop function if exists public.create_listing(
  uuid, uuid, text, text, numeric, boolean, boolean, text, text,
  double precision, double precision, text, integer, uuid, text, text, text, boolean
);

create or replace function public.create_listing(
  p_university_id uuid,
  p_category_id uuid,
  p_title text,
  p_description text,
  p_price numeric,
  p_is_free boolean,
  p_is_negotiable boolean,
  p_item_condition text,
  p_pickup_location text,
  p_pickup_latitude double precision,
  p_pickup_longitude double precision,
  p_pickup_place_id text,
  p_quantity integer,
  p_place_id uuid default null,
  p_place_position text default null,
  p_place_note text default null,
  p_tutor_course text default null,
  p_is_rent boolean default false,
  p_payment_timing text default 'on_delivery',
  p_item_format text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  seller uuid := (select auth.uid());
  listing_uuid uuid;
  place_name text;
  place_lat double precision;
  place_lon double precision;
  label text;
  tutor_course_value text := nullif(btrim(coalesce(p_tutor_course, '')), '');
  timing text := coalesce(nullif(btrim(coalesce(p_payment_timing, '')), ''), 'on_delivery');
  item_format_value text := nullif(btrim(coalesce(p_item_format, '')), '');
begin
  if seller is null then raise exception 'Sign in before publishing'; end if;
  if p_quantity is null or p_quantity < 1 then raise exception 'Quantity must be at least one'; end if;
  if length(trim(coalesce(p_title, ''))) < 2 then raise exception 'Add a listing title'; end if;
  if not coalesce(p_is_free, false) and coalesce(p_price, -1) < 0 then
    raise exception 'Enter a valid UGX price or choose Free';
  end if;
  if tutor_course_value is not null and char_length(tutor_course_value) < 2 then
    raise exception 'Add the course you tutor';
  end if;
  if timing not in ('on_purchase', 'on_delivery') then
    raise exception 'Choose how buyers pay';
  end if;

  if p_place_id is not null then
    select pl.name, pl.latitude, pl.longitude
      into place_name, place_lat, place_lon
    from public.places pl
    where pl.id = p_place_id;
    if place_name is null then
      raise exception 'That meetup location no longer exists';
    end if;
    label := public.format_place_label(place_name, p_place_position, p_place_note);
  end if;

  insert into public.listings (
    seller_id, university_id, category_id, title, description, price,
    is_free, is_negotiable, item_condition, pickup_location,
    pickup_latitude, pickup_longitude, pickup_place_id,
    place_id, place_position, place_note,
    price_currency, quantity_available, status, tutor_course,
    is_rent, payment_timing, item_format
  ) values (
    seller, p_university_id, p_category_id, trim(p_title),
    coalesce(p_description, ''), case when p_is_free then 0 else p_price end,
    coalesce(p_is_free, false), coalesce(p_is_negotiable, false),
    p_item_condition,
    coalesce(label, p_pickup_location),
    coalesce(place_lat, p_pickup_latitude), coalesce(place_lon, p_pickup_longitude),
    p_pickup_place_id,
    p_place_id, coalesce(nullif(p_place_position, ''), 'at'),
    nullif(btrim(coalesce(p_place_note, '')), ''),
    'UGX', p_quantity, 'active', tutor_course_value,
    coalesce(p_is_rent, false), timing, item_format_value
  ) returning id into listing_uuid;

  if tutor_course_value is not null then
    insert into public.notifications (
      recipient_id, sender_id, kind, title, body, listing_id
    )
    select
      p.id, seller, 'tutor_available',
      'New tutor for ' || tutor_course_value,
      'A tutor for your course just listed on Campy. Tap to view the listing.',
      listing_uuid
    from public.profiles p
    where p.id <> seller
      and p.course is not null
      and lower(btrim(p.course)) = lower(tutor_course_value)
      and (p_university_id is null or p.university_id = p_university_id);
  end if;

  return listing_uuid;
end;
$$;
revoke all on function public.create_listing(
  uuid, uuid, text, text, numeric, boolean, boolean, text, text,
  double precision, double precision, text, integer, uuid, text, text, text, boolean, text, text
) from public;
grant execute on function public.create_listing(
  uuid, uuid, text, text, numeric, boolean, boolean, text, text,
  double precision, double precision, text, integer, uuid, text, text, text, boolean, text, text
) to authenticated;
