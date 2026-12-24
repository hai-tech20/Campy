-- Charge a 2% platform revenue fee on every paid event ticket purchase.
-- Example: a UGX 1,000 ticket records UGX 20 in public.platform_revenue_ledger
-- ('event_ticket_fee') and credits UGX 980 to the event host's wallet.
--
-- Covers both ticket purchase paths:
--   1. public.purchase_event_ticket        (mobile money)
--   2. public.purchase_event_ticket_wallet (Campy wallet)
--
-- Safe to run more than once.

alter table public.platform_revenue_ledger
  drop constraint if exists platform_revenue_ledger_entry_type_check;

alter table public.platform_revenue_ledger
  add constraint platform_revenue_ledger_entry_type_check
  check (entry_type in (
    'product_ad',
    'event_ad',
    'event_ticket_fee',
    'wallet_transfer_fee',
    'wallet_withdrawal_fee',
    'admin_wallet_transfer',
    'admin_payout'
  ));

create or replace function public.purchase_event_ticket(
  p_event_id uuid,
  p_ticket_type text,
  p_buyer_name text,
  p_buyer_phone text,
  p_payment_ref text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  buyer uuid := (select auth.uid());
  ev public.events%rowtype;
  kind text;
  unit numeric;
  seats smallint;
  total numeric;
  platform_fee numeric(14, 2);
  host_amount numeric(14, 2);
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
  platform_fee := case when total > 0 then round(total * 0.02, 0) else 0 end;
  host_amount := total - platform_fee;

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

  -- Host receives the ticket price minus the 2% Campy platform fee.
  if host_amount > 0 then
    perform public.credit_wallet(
      ev.host_id,
      host_amount,
      'event',
      case
        when platform_fee > 0
          then 'Event ticket · ' || ev.title || ' (net of 2% fee)'
        else 'Event ticket · ' || ev.title
      end,
      ticket_uuid
    );
  end if;

  -- Record the 2% platform fee in the platform revenue ledger.
  if platform_fee > 0 then
    insert into public.platform_revenue_ledger (
      entry_type, amount_ugx, reference, actor_id, member_id, description
    ) values (
      'event_ticket_fee',
      platform_fee,
      'event-ticket-fee:' || ticket_uuid::text,
      buyer,
      ev.host_id,
      '2% fee on ticket · ' || ev.title
    ) on conflict (reference) do nothing;
  end if;

  event_label := to_char(ev.starts_at at time zone 'Africa/Kampala', 'DD Mon YYYY');

  -- Tell the host a ticket sold.
  insert into public.notifications
    (recipient_id, sender_id, kind, title, body, data)
  values (
    ev.host_id, buyer, 'event_sold', 'Ticket sold',
    btrim(p_buyer_name) || ' bought a ' || replace(kind, '_', ' ') ||
      ' ticket · ' || public.format_ugx(host_amount) ||
      case
        when platform_fee > 0
          then ' added (2% fee: ' || public.format_ugx(platform_fee) || ')'
        else ''
      end,
    jsonb_build_object(
      'event_id', ev.id,
      'ticket_id', ticket_uuid,
      'ticket_type', kind,
      'total_ugx', total,
      'platform_fee_ugx', platform_fee,
      'host_amount_ugx', host_amount,
      'role', 'host'
    )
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
    'platform_fee_ugx', platform_fee,
    'host_amount_ugx', host_amount,
    'qr_code', qr,
    'buyer_name', btrim(p_buyer_name),
    'starts_at', ev.starts_at
  );
end;
$$;
revoke all on function public.purchase_event_ticket(uuid, text, text, text, text) from public;
grant execute on function public.purchase_event_ticket(uuid, text, text, text, text) to authenticated;

create or replace function public.purchase_event_ticket_wallet(
  p_event_id uuid,
  p_ticket_type text,
  p_buyer_name text,
  p_buyer_phone text,
  p_pin text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  buyer uuid := (select auth.uid());
  ev public.events%rowtype;
  price numeric;
  platform_fee numeric(14, 2);
  host_amount numeric(14, 2);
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

  price := coalesce(price, 0);
  platform_fee := case when price > 0 then round(price * 0.02, 0) else 0 end;
  host_amount := price - platform_fee;

  if price > 0 then
    perform public.campy_wallet_debit(buyer, 'event', price, 'Ticket · ' || ev.title);
  end if;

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

  -- Host receives the ticket price minus the 2% Campy platform fee.
  if host_amount > 0 then
    perform public.campy_wallet_credit(
      ev.host_id,
      'event',
      host_amount,
      case
        when platform_fee > 0
          then 'Ticket sale · ' || ev.title || ' (net of 2% fee)'
        else 'Ticket sale · ' || ev.title
      end
    );
  end if;

  -- Record the 2% platform fee in the platform revenue ledger.
  if platform_fee > 0 then
    insert into public.platform_revenue_ledger (
      entry_type, amount_ugx, reference, actor_id, member_id, description
    ) values (
      'event_ticket_fee',
      platform_fee,
      'event-ticket-fee:' || ticket_uuid::text,
      buyer,
      ev.host_id,
      '2% fee on ticket · ' || ev.title
    ) on conflict (reference) do nothing;
  end if;

  return jsonb_build_object(
    'ticket_id', ticket_uuid,
    'qr_code', qr,
    'platform_fee_ugx', platform_fee,
    'host_amount_ugx', host_amount
  );
end;
$$;
revoke all on function public.purchase_event_ticket_wallet(uuid, text, text, text, text) from public;
grant execute on function public.purchase_event_ticket_wallet(uuid, text, text, text, text) to authenticated;
