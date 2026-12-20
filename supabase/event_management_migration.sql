-- Host event editing, reschedule-safe reminders, and ticket expiry enforcement.
-- Run after events_tickets_wallet_migration.sql and community_social_migration.sql.

create or replace function public.update_event(
  p_event_id uuid,
  p_title text,
  p_description text,
  p_event_type text,
  p_location text,
  p_pickup_location text,
  p_starts_at timestamptz,
  p_ticket_price numeric,
  p_early_bird_price numeric,
  p_early_bird_until timestamptz,
  p_couples_price numeric,
  p_max_tickets integer
)
returns void language plpgsql security definer set search_path = ''
as $$
declare
  actor uuid := (select auth.uid());
  event_row public.events%rowtype;
  event_type_value text := coalesce(
    nullif(btrim(coalesce(p_event_type, '')), ''),
    'other'
  );
begin
  if actor is null then raise exception 'Sign in before editing an event'; end if;
  if char_length(btrim(coalesce(p_title, ''))) < 2 then
    raise exception 'Add an event name';
  end if;
  if p_starts_at is null or p_starts_at <= now() then
    raise exception 'The event date must be in the future';
  end if;
  if event_type_value not in (
    'party', 'road_trip', 'festival', 'concert', 'sports', 'conference', 'other'
  ) then
    raise exception 'Choose a valid event type';
  end if;
  if coalesce(p_ticket_price, -1) < 0 then
    raise exception 'Enter a valid ticket price';
  end if;
  if p_early_bird_price is not null then
    if p_early_bird_price < 0 then
      raise exception 'Enter a valid early bird price';
    end if;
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

  select * into event_row
  from public.events
  where id = p_event_id and host_id = actor
  for update;
  if not found then raise exception 'That event is not yours to edit'; end if;
  if p_max_tickets is not null and p_max_tickets < event_row.seats_sold then
    raise exception 'The ticket limit cannot be lower than tickets already sold';
  end if;

  update public.events
  set title = btrim(p_title),
      description = coalesce(p_description, ''),
      event_type = event_type_value,
      location = nullif(btrim(coalesce(p_location, '')), ''),
      pickup_location = nullif(btrim(coalesce(p_pickup_location, '')), ''),
      starts_at = p_starts_at,
      sales_close_at = date_trunc('day', p_starts_at) + interval '1 day',
      ticket_price_ugx = p_ticket_price,
      early_bird_price_ugx = p_early_bird_price,
      early_bird_until = p_early_bird_until,
      couples_price_ugx = p_couples_price,
      max_tickets = p_max_tickets,
      status = 'active',
      updated_at = now()
  where id = p_event_id;

  if event_row.starts_at is distinct from p_starts_at then
    update public.event_tickets
    set reminder_sent = false
    where event_id = p_event_id and status <> 'refunded';
  end if;
end;
$$;
revoke all on function public.update_event(
  uuid, text, text, text, text, text, timestamptz, numeric, numeric,
  timestamptz, numeric, integer
) from public;
grant execute on function public.update_event(
  uuid, text, text, text, text, text, timestamptz, numeric, numeric,
  timestamptz, numeric, integer
) to authenticated;

-- Events are deliberately not physically deleted; the host's UI offers edit
-- and scan actions only. Preserve tickets and payment history if the event ends.
drop policy if exists "Hosts manage their events" on public.events;
revoke delete on public.events from public, anon, authenticated;

-- Replace the broad hourly reminder window with a one-minute window around the
-- 24-hour mark. Rescheduling resets reminder_sent in update_event.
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
      and e.starts_at > now() + interval '23 hours 59 minutes'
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
    jsonb_build_object('path', 'tickets', 'event_id', d.event_id, 'ticket_id', d.id,
      'ticket_type', d.ticket_type)
  from due d;
  get diagnostics sent = row_count;
  return sent;
end;
$$;
revoke all on function public.notify_event_reminders() from public;

do $$
declare job record;
begin
  for job in
    select jobid from cron.job where jobname = 'campy-event-reminders'
  loop
    perform cron.unschedule(job.jobid);
  end loop;
  perform cron.schedule(
    'campy-event-reminders',
    '* * * * *',
    'select public.notify_event_reminders()'
  );
exception
  when undefined_table or undefined_function or invalid_schema_name then
    raise notice 'Enable pg_cron or schedule notify_event_reminders() every minute in Supabase Cron.';
end;
$$;

-- Enforce the QR validity window on the server, including scans made directly
-- through RPC. The event date is read live so an edited/rescheduled event gives
-- its existing unredeemed tickets the updated validity window.
create or replace function public.scan_event_ticket(
  p_qr_code text,
  p_event_id uuid default null
)
returns jsonb language plpgsql security definer set search_path = ''
as $$
declare
  actor uuid := (select auth.uid());
  ticket public.event_tickets%rowtype;
  ev public.events%rowtype;
  new_scans integer;
  remaining integer;
  fully boolean;
begin
  if actor is null then raise exception 'Sign in to verify tickets'; end if;
  if char_length(btrim(coalesce(p_qr_code, ''))) < 4 then
    raise exception 'That code is not a Campy ticket';
  end if;

  select * into ticket
  from public.event_tickets
  where qr_code = btrim(p_qr_code)
  limit 1
  for update;

  if not found then
    return jsonb_build_object(
      'ok', false, 'status', 'invalid',
      'message', 'This ticket was not found');
  end if;

  if ticket.host_id <> actor then
    return jsonb_build_object(
      'ok', false, 'status', 'invalid',
      'message', 'This ticket belongs to another host');
  end if;

  if p_event_id is not null and ticket.event_id <> p_event_id then
    return jsonb_build_object(
      'ok', false, 'status', 'invalid',
      'message', 'This ticket is for a different event',
      'ticket_id', ticket.id,
      'buyer_name', ticket.buyer_name,
      'ticket_type', ticket.ticket_type,
      'seats', ticket.seats,
      'event_title', (select title from public.events where id = ticket.event_id));
  end if;

  select * into ev from public.events where id = ticket.event_id;
  if not found then
    return jsonb_build_object(
      'ok', false, 'status', 'invalid',
      'message', 'This event no longer exists');
  end if;

  if now() >= ev.starts_at + interval '24 hours' then
    return jsonb_build_object(
      'ok', false, 'status', 'expired',
      'message', 'This ticket expired 24 hours after the event started',
      'ticket_id', ticket.id,
      'buyer_name', ticket.buyer_name,
      'ticket_type', ticket.ticket_type,
      'seats', ticket.seats,
      'event_title', ev.title);
  end if;

  if ticket.status = 'refunded' then
    return jsonb_build_object(
      'ok', false, 'status', 'refunded',
      'message', 'This ticket was refunded',
      'ticket_id', ticket.id,
      'buyer_name', ticket.buyer_name,
      'ticket_type', ticket.ticket_type,
      'seats', ticket.seats,
      'scans_used', ticket.scans_used,
      'remaining', greatest(ticket.seats - ticket.scans_used, 0),
      'fully_redeemed', false,
      'event_title', ev.title,
      'redeemed_at', ticket.redeemed_at);
  end if;

  if ticket.status = 'redeemed' then
    return jsonb_build_object(
      'ok', false, 'status', 'redeemed',
      'message', 'Ticket already redeemed',
      'ticket_id', ticket.id,
      'buyer_name', ticket.buyer_name,
      'ticket_type', ticket.ticket_type,
      'seats', ticket.seats,
      'scans_used', ticket.scans_used,
      'remaining', greatest(ticket.seats - ticket.scans_used, 0),
      'fully_redeemed', true,
      'event_title', ev.title,
      'redeemed_at', ticket.redeemed_at);
  end if;

  new_scans := coalesce(ticket.scans_used, 0) + 1;
  remaining := greatest(ticket.seats - new_scans, 0);
  fully := new_scans >= ticket.seats;

  update public.event_tickets
  set scans_used = new_scans,
      status = case when fully then 'redeemed' else status end,
      redeemed_at = case when fully then now() else redeemed_at end,
      redeemed_by = case when fully then actor else redeemed_by end
  where id = ticket.id;

  return jsonb_build_object(
    'ok', true,
    'status', case when fully then 'redeemed' else 'ok' end,
    'message', case
      when fully then 'Verified · ticket fully redeemed'
      when remaining = 1 then 'Verified · 1 more scan needed'
      else 'Verified · ' || remaining || ' more scans needed'
    end,
    'ticket_id', ticket.id,
    'buyer_name', ticket.buyer_name,
    'ticket_type', ticket.ticket_type,
    'seats', ticket.seats,
    'scans_used', new_scans,
    'remaining', remaining,
    'fully_redeemed', fully,
    'event_title', ev.title,
    'redeemed_at', case when fully then now() else ticket.redeemed_at end);
end;
$$;
revoke all on function public.scan_event_ticket(text, uuid) from public;
grant execute on function public.scan_event_ticket(text, uuid) to authenticated;
