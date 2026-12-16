-- Campy events, ticketing and wallets.
-- Run after notifications_extra_migration.sql, rent_listings_migration.sql and
-- push_welcome_wanted_migration.sql.
--
-- Adds everything needed for members to advertise events, sell tickets and get
-- paid, plus a wallet that records money earned from every Campy service
-- (products, events and tutoring).
--
-- Everything here is safe to run more than once.

-- ===========================================================================
-- 1. Tables
-- ===========================================================================

create table if not exists public.events (
  id uuid primary key default gen_random_uuid(),
  host_id uuid not null references public.profiles(id) on delete cascade,
  university_id uuid references public.universities(id) on delete set null,
  title text not null check (char_length(title) between 2 and 140),
  description text not null default '' check (char_length(description) <= 5000),
  event_type text not null default 'other' check (event_type in (
    'party', 'road_trip', 'festival', 'concert', 'sports', 'conference', 'other'
  )),
  location text,
  pickup_location text,
  starts_at timestamptz not null,
  -- Ticket sales close at midnight after the event day: an event on the 5th
  -- can be bought until the 5th ends and stops the moment the 6th begins.
  sales_close_at timestamptz not null,
  poster_path text,
  ticket_price_ugx numeric(12, 2) not null default 0 check (ticket_price_ugx >= 0),
  early_bird_price_ugx numeric(12, 2)
    check (early_bird_price_ugx is null or early_bird_price_ugx >= 0),
  early_bird_until timestamptz,
  couples_price_ugx numeric(12, 2)
    check (couples_price_ugx is null or couples_price_ugx >= 0),
  max_tickets integer check (max_tickets is null or max_tickets >= 1),
  seats_sold integer not null default 0 check (seats_sold >= 0),
  status text not null default 'active' check (status in ('active', 'ended', 'cancelled')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.event_tickets (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null references public.events(id) on delete cascade,
  host_id uuid not null references public.profiles(id) on delete cascade,
  buyer_id uuid not null references public.profiles(id) on delete cascade,
  ticket_type text not null check (ticket_type in ('individual', 'early_bird', 'couple')),
  seats smallint not null default 1 check (seats in (1, 2)),
  unit_price_ugx numeric(12, 2) not null default 0 check (unit_price_ugx >= 0),
  total_ugx numeric(12, 2) not null default 0 check (total_ugx >= 0),
  buyer_name text not null check (char_length(btrim(buyer_name)) between 2 and 120),
  buyer_phone text not null check (char_length(btrim(buyer_phone)) between 7 and 24),
  payment_ref text,
  qr_code text not null unique,
  status text not null default 'valid' check (status in ('valid', 'redeemed', 'refunded')),
  redeemed_at timestamptz,
  redeemed_by uuid references public.profiles(id) on delete set null,
  reminder_sent boolean not null default false,
  created_at timestamptz not null default now()
);

create table if not exists public.wallets (
  user_id uuid primary key references public.profiles(id) on delete cascade,
  balance_ugx numeric(14, 2) not null default 0 check (balance_ugx >= 0),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.wallet_transactions (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  direction text not null default 'credit' check (direction in ('credit', 'debit')),
  source text not null check (source in (
    'product', 'event', 'tutoring', 'rent', 'withdrawal', 'adjustment'
  )),
  amount_ugx numeric(12, 2) not null check (amount_ugx >= 0),
  description text not null default '' check (char_length(description) <= 300),
  reference_id uuid,
  created_at timestamptz not null default now()
);

create index if not exists events_active_idx
  on public.events (starts_at) where status = 'active';
create index if not exists events_host_idx
  on public.events (host_id, created_at desc);
create index if not exists event_tickets_event_idx
  on public.event_tickets (event_id, created_at desc);
create index if not exists event_tickets_buyer_idx
  on public.event_tickets (buyer_id, created_at desc);
create index if not exists event_tickets_qr_idx
  on public.event_tickets (qr_code);
create index if not exists wallet_transactions_user_idx
  on public.wallet_transactions (user_id, created_at desc);

-- ===========================================================================
-- 2. Allow the new notification kinds
-- ===========================================================================

alter table public.notifications drop constraint if exists notifications_kind_check;
alter table public.notifications add constraint notifications_kind_check
  check (kind in (
    'new_listing', 'purchase_request', 'order_accepted', 'order_rejected',
    'new_message', 'campy_announcement', 'tutor_available',
    'order_completed', 'review_received',
    'new_wanted', 'welcome', 'campy_official_message',
    'event_sold', 'event_ticket', 'event_reminder'
  ));

-- ===========================================================================
-- 3. Wallet helpers
-- ===========================================================================

-- Creates the wallet row on first use (and on every new profile, see trigger).
create or replace function public.ensure_wallet(p_user_id uuid)
returns void language plpgsql security definer set search_path = ''
as $$
begin
  insert into public.wallets (user_id) values (p_user_id)
  on conflict (user_id) do nothing;
end;
$$;
revoke all on function public.ensure_wallet(uuid) from public;

-- Moves money into a member's wallet and records the ledger line. Internal
-- helper only: never granted to clients.
create or replace function public.credit_wallet(
  p_user_id uuid,
  p_amount numeric,
  p_source text,
  p_description text default '',
  p_reference_id uuid default null
)
returns void language plpgsql security definer set search_path = ''
as $$
begin
  if p_user_id is null or coalesce(p_amount, 0) <= 0 then return; end if;
  insert into public.wallets (user_id, balance_ugx, updated_at)
  values (p_user_id, round(p_amount, 2), now())
  on conflict (user_id) do update
    set balance_ugx = public.wallets.balance_ugx + round(p_amount, 2),
        updated_at = now();

  insert into public.wallet_transactions
    (user_id, direction, source, amount_ugx, description, reference_id)
  values (p_user_id, 'credit', p_source, round(p_amount, 2),
    coalesce(p_description, ''), p_reference_id);
end;
$$;
revoke all on function public.credit_wallet(uuid, numeric, text, text, uuid) from public;

-- Every profile gets a wallet the moment it is created.
create or replace function public.create_wallet_for_profile()
returns trigger language plpgsql security definer set search_path = ''
as $$
begin
  perform public.ensure_wallet(new.id);
  return new;
end;
$$;
revoke all on function public.create_wallet_for_profile() from public;
drop trigger if exists profiles_create_wallet on public.profiles;
create trigger profiles_create_wallet after insert on public.profiles
  for each row execute function public.create_wallet_for_profile();

-- Backfill existing members.
insert into public.wallets (user_id)
select id from public.profiles
on conflict (user_id) do nothing;

-- ===========================================================================
-- 4. Credit wallets when a normal listing deal is completed
--    (products, rentals and tutoring all flow through deals/confirm_deal)
-- ===========================================================================

create or replace function public.credit_wallet_on_deal_completed()
returns trigger language plpgsql security definer set search_path = ''
as $$
declare
  amount numeric;
  src text;
  title_text text;
begin
  if new.status <> 'completed' or old.status = 'completed' then return new; end if;
  amount := coalesce(new.unit_price_ugx, 0) * coalesce(new.quantity, 1);
  if amount <= 0 then return new; end if;

  select
    case
      when l.is_rent then 'rent'
      when lower(coalesce(c.slug, '')) = 'tutoring' then 'tutoring'
      else 'product'
    end,
    l.title
    into src, title_text
  from public.listings l
  left join public.categories c on c.id = l.category_id
  where l.id = new.listing_id;

  perform public.credit_wallet(
    new.seller_id,
    amount,
    coalesce(src, 'product'),
    case coalesce(src, 'product')
      when 'tutoring' then 'Tutoring · ' || coalesce(title_text, 'session')
      when 'rent' then 'Rental · ' || coalesce(title_text, 'item')
      else 'Sale · ' || coalesce(title_text, 'item')
    end,
    new.id
  );
  return new;
end;
$$;
revoke all on function public.credit_wallet_on_deal_completed() from public;
drop trigger if exists deals_credit_wallet on public.deals;
create trigger deals_credit_wallet after update on public.deals
  for each row execute function public.credit_wallet_on_deal_completed();

-- ===========================================================================
-- 5. Events: create, poster and ticket purchase
-- ===========================================================================

create or replace function public.create_event(
  p_title text,
  p_description text,
  p_event_type text,
  p_location text,
  p_pickup_location text,
  p_starts_at timestamptz,
  p_ticket_price numeric,
  p_early_bird_price numeric default null,
  p_early_bird_until timestamptz default null,
  p_couples_price numeric default null,
  p_max_tickets integer default null,
  p_university_id uuid default null
)
returns uuid language plpgsql security definer set search_path = ''
as $$
declare
  host uuid := (select auth.uid());
  event_uuid uuid;
  event_type_value text := coalesce(nullif(btrim(coalesce(p_event_type, '')), ''), 'other');
begin
  if host is null then raise exception 'Sign in before posting an event'; end if;
  if char_length(btrim(coalesce(p_title, ''))) < 2 then
    raise exception 'Add an event name';
  end if;
  if p_starts_at is null then raise exception 'Pick the event date'; end if;
  if p_starts_at <= now() then raise exception 'The event date must be in the future'; end if;
  if event_type_value not in (
    'party', 'road_trip', 'festival', 'concert', 'sports', 'conference', 'other'
  ) then
    raise exception 'Choose a valid event type';
  end if;
  if coalesce(p_ticket_price, -1) < 0 then
    raise exception 'Enter a valid ticket price';
  end if;
  if p_early_bird_price is not null then
    if p_early_bird_price < 0 then raise exception 'Enter a valid early bird price'; end if;
    if p_early_bird_until is null then
      raise exception 'Set when the early bird price ends';
    end if;
    if p_early_bird_until >= p_starts_at then
      raise exception 'The early bird price must end before the event';
    end if;
    if p_early_bird_price > p_ticket_price then
      raise exception 'The early bird price cannot exceed the normal price';
    end if;
  end if;
  if p_couples_price is not null and p_couples_price < 0 then
    raise exception 'Enter a valid couples price';
  end if;
  if p_max_tickets is not null and p_max_tickets < 1 then
    raise exception 'Offer at least one ticket, or choose unlimited';
  end if;

  insert into public.events (
    host_id, university_id, title, description, event_type, location,
    pickup_location, starts_at, sales_close_at, ticket_price_ugx,
    early_bird_price_ugx, early_bird_until, couples_price_ugx, max_tickets,
    status
  ) values (
    host, p_university_id, btrim(p_title), coalesce(p_description, ''),
    event_type_value, nullif(btrim(coalesce(p_location, '')), ''),
    nullif(btrim(coalesce(p_pickup_location, '')), ''),
    p_starts_at,
    date_trunc('day', p_starts_at) + interval '1 day',
    coalesce(p_ticket_price, 0),
    p_early_bird_price, p_early_bird_until, p_couples_price, p_max_tickets,
    'active'
  ) returning id into event_uuid;

  return event_uuid;
end;
$$;
revoke all on function public.create_event(
  text, text, text, text, text, timestamptz, numeric, numeric, timestamptz,
  numeric, integer, uuid
) from public;
grant execute on function public.create_event(
  text, text, text, text, text, timestamptz, numeric, numeric, timestamptz,
  numeric, integer, uuid
) to authenticated;

create or replace function public.set_event_poster(p_event_id uuid, p_poster_path text)
returns void language plpgsql security definer set search_path = ''
as $$
declare
  actor uuid := (select auth.uid());
begin
  if actor is null then raise exception 'Sign in first'; end if;
  update public.events
  set poster_path = nullif(btrim(coalesce(p_poster_path, '')), ''),
      updated_at = now()
  where id = p_event_id and host_id = actor;
  if not found then raise exception 'That event is not yours to edit'; end if;
end;
$$;
revoke all on function public.set_event_poster(uuid, text) from public;
grant execute on function public.set_event_poster(uuid, text) to authenticated;

-- Returns the money a given ticket type costs right now, and how many seats it
-- covers. Used by the client to preview and enforced again on purchase.
create or replace function public.event_ticket_quote(p_event_id uuid, p_ticket_type text)
returns jsonb language plpgsql security definer set search_path = ''
as $$
declare
  ev public.events%rowtype;
  kind text := lower(btrim(coalesce(p_ticket_type, 'individual')));
  unit numeric;
  seats smallint;
  remaining integer;
begin
  select * into ev from public.events where id = p_event_id;
  if not found then raise exception 'That event no longer exists'; end if;

  if kind = 'early_bird' then
    unit := ev.early_bird_price_ugx;
    seats := 1;
    if unit is null or ev.early_bird_until is null or now() >= ev.early_bird_until then
      raise exception 'The early bird price has ended';
    end if;
  elsif kind = 'couple' then
    unit := coalesce(ev.couples_price_ugx, ev.ticket_price_ugx * 2);
    seats := 2;
  else
    kind := 'individual';
    unit := ev.ticket_price_ugx;
    seats := 1;
  end if;

  remaining := case
    when ev.max_tickets is null then null
    else greatest(ev.max_tickets - ev.seats_sold, 0)
  end;

  return jsonb_build_object(
    'ticket_type', kind,
    'unit_price_ugx', unit,
    'seats', seats,
    'remaining', remaining,
    'sales_closed', now() >= ev.sales_close_at,
    'sold_out', remaining is not null and remaining < seats
  );
end;
$$;
revoke all on function public.event_ticket_quote(uuid, text) from public;
grant execute on function public.event_ticket_quote(uuid, text) to authenticated;

-- Buys a ticket and (on success) credits the host's wallet. Returns the ticket
-- the client renders: its id, type, total and unique QR token.
create or replace function public.purchase_event_ticket(
  p_event_id uuid,
  p_ticket_type text,
  p_buyer_name text,
  p_buyer_phone text,
  p_payment_ref text default null
)
returns jsonb language plpgsql security definer set search_path = ''
as $$
declare
  buyer uuid := (select auth.uid());
  ev public.events%rowtype;
  kind text;
  unit numeric;
  seats smallint;
  total numeric;
  qr text;
  ticket_uuid uuid;
  quote jsonb;
  conversation_uuid uuid;
  event_label text;
begin
  if buyer is null then raise exception 'Sign in before buying a ticket'; end if;
  if char_length(btrim(coalesce(p_buyer_name, ''))) < 2 then
    raise exception 'Enter the name on the ticket';
  end if;
  if char_length(btrim(coalesce(p_buyer_phone, ''))) < 7 then
    raise exception 'Enter a valid mobile money number';
  end if;

  select * into ev from public.events where id = p_event_id for update;
  if not found then raise exception 'That event no longer exists'; end if;
  if ev.host_id = buyer then raise exception 'You cannot buy a ticket to your own event'; end if;
  if ev.status <> 'active' then raise exception 'This event has ended'; end if;
  if now() >= ev.sales_close_at then raise exception 'Ticket sales have closed for this event'; end if;
  if ev.max_tickets is not null and ev.seats_sold >= ev.max_tickets then
    raise exception 'This event is sold out';
  end if;

  quote := public.event_ticket_quote(p_event_id, p_ticket_type);
  if (quote ->> 'sales_closed')::boolean then
    raise exception 'Ticket sales have closed for this event';
  end if;
  kind := quote ->> 'ticket_type';
  unit := (quote ->> 'unit_price_ugx')::numeric;
  seats := (quote ->> 'seats')::int;
  if (quote ->> 'sold_out')::boolean then
    raise exception 'Not enough tickets remain';
  end if;
  total := coalesce(unit, 0);

  qr := 'CAMPY-' || upper(replace(gen_random_uuid()::text, '-', ''));

  insert into public.event_tickets (
    event_id, host_id, buyer_id, ticket_type, seats, unit_price_ugx, total_ugx,
    buyer_name, buyer_phone, payment_ref, qr_code, status
  ) values (
    ev.id, ev.host_id, buyer, kind, seats, unit, total,
    btrim(p_buyer_name), btrim(p_buyer_phone),
    nullif(btrim(coalesce(p_payment_ref, '')), ''), qr, 'valid'
  ) returning id into ticket_uuid;

  update public.events
  set seats_sold = seats_sold + seats, updated_at = now()
  where id = ev.id;

  -- The host is paid for the ticket.
  perform public.credit_wallet(
    ev.host_id, total, 'event',
    'Event ticket · ' || ev.title, ticket_uuid
  );

  event_label := to_char(ev.starts_at at time zone 'Africa/Kampala', 'DD Mon YYYY');

  -- Tell the host a ticket sold.
  insert into public.notifications
    (recipient_id, sender_id, kind, title, body, data)
  values (
    ev.host_id, buyer, 'event_sold', 'Ticket sold',
    btrim(p_buyer_name) || ' bought a ' || replace(kind, '_', ' ') ||
      ' ticket · ' || public.format_ugx(total),
    jsonb_build_object('event_id', ev.id, 'ticket_id', ticket_uuid,
      'ticket_type', kind, 'total_ugx', total, 'role', 'host')
  );

  -- Tell the buyer their ticket is ready and where to find it.
  insert into public.notifications
    (recipient_id, sender_id, kind, title, body, data)
  values (
    buyer, ev.host_id, 'event_ticket', 'Your ticket is ready',
    ev.title || ' · ' || event_label || ' · Open Upcoming events to view it.',
    jsonb_build_object('event_id', ev.id, 'ticket_id', ticket_uuid,
      'ticket_type', kind, 'total_ugx', total, 'role', 'buyer')
  );

  -- A thank-you message from the host lands in the buyer's chats.
  select id into conversation_uuid
  from public.conversations
  where listing_id is null and wanted_post_id is null
    and least(participant_a, participant_b) = least(ev.host_id, buyer)
    and greatest(participant_a, participant_b) = greatest(ev.host_id, buyer)
  limit 1;
  if conversation_uuid is null then
    insert into public.conversations (participant_a, participant_b)
    values (ev.host_id, buyer)
    on conflict do nothing
    returning id into conversation_uuid;
    if conversation_uuid is null then
      select id into conversation_uuid
      from public.conversations
      where listing_id is null and wanted_post_id is null
        and least(participant_a, participant_b) = least(ev.host_id, buyer)
        and greatest(participant_a, participant_b) = greatest(ev.host_id, buyer)
      limit 1;
    end if;
  end if;
  if conversation_uuid is not null then
    insert into public.messages (conversation_id, sender_id, body)
    values (
      conversation_uuid, ev.host_id,
      'Thank you for buying a ticket to ' || ev.title || ' on ' || event_label ||
        '! Your ticket is saved under Upcoming events — just show the QR code at the gate.'
    );
  end if;

  return jsonb_build_object(
    'ticket_id', ticket_uuid,
    'event_id', ev.id,
    'event_title', ev.title,
    'ticket_type', kind,
    'seats', seats,
    'unit_price_ugx', unit,
    'total_ugx', total,
    'qr_code', qr,
    'buyer_name', btrim(p_buyer_name),
    'starts_at', ev.starts_at
  );
end;
$$;
revoke all on function public.purchase_event_ticket(uuid, text, text, text, text) from public;
grant execute on function public.purchase_event_ticket(uuid, text, text, text, text) to authenticated;

-- Host-side gate check. Marks a valid ticket as redeemed and reports back; a
-- second scan reports it as already redeemed.
create or replace function public.scan_event_ticket(p_qr_code text)
returns jsonb language plpgsql security definer set search_path = ''
as $$
declare
  actor uuid := (select auth.uid());
  ticket public.event_tickets%rowtype;
  ev public.events%rowtype;
begin
  if actor is null then raise exception 'Sign in to verify tickets'; end if;
  if char_length(btrim(coalesce(p_qr_code, ''))) < 4 then
    raise exception 'That code is not a Campy ticket';
  end if;

  select * into ticket
  from public.event_tickets
  where qr_code = btrim(p_qr_code)
  limit 1;

  if not found then
    return jsonb_build_object('status', 'invalid',
      'message', 'This ticket was not found');
  end if;

  if ticket.host_id <> actor then
    return jsonb_build_object('status', 'invalid',
      'message', 'This ticket belongs to another host');
  end if;

  select * into ev from public.events where id = ticket.event_id;

  if ticket.status = 'redeemed' then
    return jsonb_build_object(
      'status', 'redeemed',
      'message', 'Ticket already redeemed',
      'buyer_name', ticket.buyer_name,
      'ticket_type', ticket.ticket_type,
      'seats', ticket.seats,
      'event_title', ev.title,
      'redeemed_at', ticket.redeemed_at
    );
  end if;

  update public.event_tickets
  set status = 'redeemed', redeemed_at = now(), redeemed_by = actor
  where id = ticket.id;

  return jsonb_build_object(
    'status', 'ok',
    'message', 'Verified',
    'buyer_name', ticket.buyer_name,
    'ticket_type', ticket.ticket_type,
    'seats', ticket.seats,
    'event_title', ev.title,
    'redeemed_at', now()
  );
end;
$$;
revoke all on function public.scan_event_ticket(text) from public;
grant execute on function public.scan_event_ticket(text) to authenticated;

-- ===========================================================================
-- 6. Event housekeeping: close sales the day after and remind ticket holders
-- ===========================================================================

create or replace function public.close_expired_events()
returns integer language plpgsql security definer set search_path = ''
as $$
declare closed integer;
begin
  update public.events
  set status = 'ended', updated_at = now()
  where status = 'active' and now() >= sales_close_at;
  get diagnostics closed = row_count;
  return closed;
end;
$$;
revoke all on function public.close_expired_events() from public;

create or replace function public.notify_event_reminders()
returns integer language plpgsql security definer set search_path = ''
as $$
declare sent integer;
begin
  with due as (
    select t.id, t.event_id, t.buyer_id, t.host_id, t.ticket_type,
           e.title, e.starts_at
    from public.event_tickets t
    join public.events e on e.id = t.event_id
    where not t.reminder_sent
      and t.status in ('valid', 'redeemed')
      and e.status = 'active'
      and e.starts_at > now()
      and e.starts_at <= now() + interval '24 hours'
    for update of t skip locked
  ), marked as (
    update public.event_tickets t
    set reminder_sent = true
    from due d
    where t.id = d.id
    returning t.id
  )
  insert into public.notifications
    (recipient_id, sender_id, kind, title, body, data)
  select d.buyer_id, d.host_id, 'event_reminder', 'Your event is coming up',
    d.title || ' starts ' ||
      to_char(d.starts_at at time zone 'Africa/Kampala', 'DD Mon, HH24:MI') ||
      '. Show your QR code at the gate.',
    jsonb_build_object('event_id', d.event_id, 'ticket_id', d.id,
      'ticket_type', d.ticket_type)
  from due d;
  get diagnostics sent = row_count;
  return sent;
end;
$$;
revoke all on function public.notify_event_reminders() from public;

do $$
begin
  execute $schedule$
    select cron.schedule('campy-close-expired-events', '*/15 * * * *',
      'select public.close_expired_events()')
  $schedule$;
  execute $schedule$
    select cron.schedule('campy-event-reminders', '0 * * * *',
      'select public.notify_event_reminders()')
  $schedule$;
exception
  when undefined_function or invalid_schema_name then
    raise notice 'Enable pg_cron or schedule close_expired_events / notify_event_reminders in Supabase Cron.';
end;
$$;

-- ===========================================================================
-- 7. Row level security and grants
-- ===========================================================================

alter table public.events enable row level security;
alter table public.event_tickets enable row level security;
alter table public.wallets enable row level security;
alter table public.wallet_transactions enable row level security;

-- Events: everyone signed in can browse live events; hosts see their own even
-- when ended or cancelled.
drop policy if exists "Events are readable when live or owned" on public.events;
create policy "Events are readable when live or owned" on public.events
  for select to authenticated using (
    status in ('active', 'ended') or host_id = (select auth.uid())
  );
drop policy if exists "Hosts manage their events" on public.events;
create policy "Hosts manage their events" on public.events
  for delete to authenticated using (host_id = (select auth.uid()));

-- Tickets: only the buyer and the host can read them.
drop policy if exists "Tickets readable by buyer or host" on public.event_tickets;
create policy "Tickets readable by buyer or host" on public.event_tickets
  for select to authenticated using (
    buyer_id = (select auth.uid()) or host_id = (select auth.uid())
  );

-- Wallets and ledger lines belong to their owner alone.
drop policy if exists "Members read their own wallet" on public.wallets;
create policy "Members read their own wallet" on public.wallets
  for select to authenticated using (user_id = (select auth.uid()));
drop policy if exists "Members read their own ledger" on public.wallet_transactions;
create policy "Members read their own ledger" on public.wallet_transactions
  for select to authenticated using (user_id = (select auth.uid()));

-- Reads only: every write goes through the security-definer functions above.
revoke all on public.events, public.event_tickets, public.wallets,
  public.wallet_transactions from authenticated;
grant select on public.events, public.event_tickets, public.wallets,
  public.wallet_transactions to authenticated;
grant delete on public.events to authenticated;

-- ===========================================================================
-- 8. Keep events and tickets streaming over realtime (idempotent)
-- ===========================================================================

do $$
declare table_name text;
begin
  foreach table_name in array array['events', 'event_tickets']
  loop
    if not exists (
      select 1 from pg_publication_tables
      where pubname = 'supabase_realtime'
        and schemaname = 'public'
        and tablename = table_name
    ) then
      execute format('alter publication supabase_realtime add table public.%I', table_name);
    end if;
  end loop;
exception when undefined_object then
  raise notice 'Enable the supabase_realtime publication in Supabase.';
end;
$$;
