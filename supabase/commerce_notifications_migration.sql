-- Run after schema.sql and university_directory_migration.sql.
-- Creates in-app notifications. Native push delivery needs FCM/APNs credentials.

alter table public.profiles
  add column if not exists is_verified boolean not null default false,
  add column if not exists is_system_account boolean not null default false,
  add column if not exists listing_alerts_enabled boolean not null default true,
  add column if not exists nearby_radius_km smallint not null default 25
    check (nearby_radius_km between 1 and 100);

alter table public.listings
  add column if not exists quantity_available integer not null default 1
    check (quantity_available >= 0),
  add column if not exists price_currency text not null default 'UGX'
    check (price_currency = 'UGX'),
  add column if not exists sold_at timestamptz,
  add column if not exists archive_after timestamptz;

alter table public.deals
  add column if not exists quantity integer not null default 1 check (quantity > 0),
  add column if not exists unit_price_ugx numeric(12, 2)
    check (unit_price_ugx is null or unit_price_ugx >= 0),
  add column if not exists seller_responded_at timestamptz;
alter table public.deals drop constraint if exists deals_status_check;
alter table public.deals add constraint deals_status_check
  check (status in ('pending', 'accepted', 'rejected', 'cancelled', 'completed'));

alter table public.conversations
  add column if not exists deal_id uuid references public.deals(id) on delete set null;
create unique index if not exists conversations_deal_id_unique_idx
  on public.conversations (deal_id) where deal_id is not null;
create unique index if not exists deals_one_pending_per_buyer_listing_idx
  on public.deals (listing_id, buyer_id) where status in ('pending', 'accepted');

create table if not exists public.notifications (
  id uuid primary key default gen_random_uuid(),
  recipient_id uuid not null references public.profiles(id) on delete cascade,
  sender_id uuid references public.profiles(id) on delete set null,
  kind text not null check (kind in (
    'new_listing', 'purchase_request', 'order_accepted', 'order_rejected',
    'new_message', 'campy_announcement'
  )),
  title text not null check (char_length(title) between 1 and 160),
  body text not null default '' check (char_length(body) <= 1000),
  listing_id uuid references public.listings(id) on delete set null,
  deal_id uuid references public.deals(id) on delete set null,
  conversation_id uuid references public.conversations(id) on delete cascade,
  announcement_id uuid,
  data jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  read_at timestamptz
);

create table if not exists public.campy_announcements (
  id uuid primary key default gen_random_uuid(),
  sender_id uuid not null references public.profiles(id) on delete restrict,
  title text not null check (char_length(title) between 1 and 160),
  body text not null check (char_length(body) between 1 and 5000),
  created_at timestamptz not null default now()
);

create index if not exists notifications_inbox_idx
  on public.notifications (recipient_id, created_at desc);
create index if not exists notifications_unread_idx
  on public.notifications (recipient_id) where read_at is null;
create index if not exists listings_active_stock_idx
  on public.listings (university_id, created_at desc)
  where status = 'active' and quantity_available > 0;
create index if not exists listings_sold_archive_idx
  on public.listings (archive_after) where status = 'sold';

create or replace view public.public_profiles with (security_invoker = false) as
  select id, name, photo_url, university_id, faculty, year_of_study,
         rating_avg, rating_count, created_at, is_verified, is_system_account
  from public.profiles;
revoke all on public.public_profiles from public;
grant select on public.public_profiles to authenticated;

alter table public.notifications enable row level security;
alter table public.campy_announcements enable row level security;
revoke insert, update, delete on public.notifications from authenticated;
grant select on public.notifications to authenticated;
grant update (read_at) on public.notifications to authenticated;
revoke insert, update, delete on public.campy_announcements from authenticated;
grant select on public.campy_announcements to authenticated;
revoke insert, update on public.deals from authenticated;
grant select on public.deals to authenticated;
revoke insert, update, delete on public.conversations from authenticated;
grant select on public.conversations to authenticated;

drop policy if exists "Users read their notifications" on public.notifications;
create policy "Users read their notifications" on public.notifications
  for select to authenticated using (recipient_id = (select auth.uid()));
drop policy if exists "Users mark their notifications read" on public.notifications;
create policy "Users mark their notifications read" on public.notifications
  for update to authenticated using (recipient_id = (select auth.uid()))
  with check (recipient_id = (select auth.uid()));
drop policy if exists "Published Campy announcements are readable" on public.campy_announcements;
create policy "Published Campy announcements are readable" on public.campy_announcements
  for select to authenticated using (true);

create or replace function public.format_ugx(amount numeric)
returns text language sql immutable strict parallel safe set search_path = ''
as $$ select 'UGX ' || to_char(round(amount), 'FM999,999,999,999,990'); $$;
revoke all on function public.format_ugx(numeric) from public;
grant execute on function public.format_ugx(numeric) to authenticated;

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
  p_quantity integer
)
returns uuid language plpgsql security definer set search_path = ''
as $$
declare
  seller uuid := (select auth.uid());
  listing_uuid uuid;
begin
  if seller is null then raise exception 'Sign in before publishing'; end if;
  if p_quantity is null or p_quantity < 1 then raise exception 'Quantity must be at least one'; end if;
  if length(trim(coalesce(p_title, ''))) < 2 then raise exception 'Add a listing title'; end if;
  if not coalesce(p_is_free, false) and coalesce(p_price, -1) < 0 then
    raise exception 'Enter a valid UGX price or choose Free';
  end if;

  insert into public.listings (
    seller_id, university_id, category_id, title, description, price,
    is_free, is_negotiable, item_condition, pickup_location,
    pickup_latitude, pickup_longitude, pickup_place_id,
    price_currency, quantity_available, status
  ) values (
    seller, p_university_id, p_category_id, trim(p_title),
    coalesce(p_description, ''), case when p_is_free then 0 else p_price end,
    coalesce(p_is_free, false), coalesce(p_is_negotiable, false),
    p_item_condition, p_pickup_location, p_pickup_latitude, p_pickup_longitude,
    p_pickup_place_id, 'UGX', p_quantity, 'active'
  ) returning id into listing_uuid;

  return listing_uuid;
end;
$$;
revoke all on function public.create_listing(
  uuid, uuid, text, text, numeric, boolean, boolean, text, text,
  double precision, double precision, text, integer
) from public;
grant execute on function public.create_listing(
  uuid, uuid, text, text, numeric, boolean, boolean, text, text,
  double precision, double precision, text, integer
) to authenticated;

create or replace function public.notify_audience_of_new_listing()
returns trigger language plpgsql security definer set search_path = ''
as $$
declare price_label text;
begin
  if new.status <> 'active' or new.quantity_available < 1 then return new; end if;
  price_label := case when new.is_free or coalesce(new.price, 0) = 0
    then 'Free' else public.format_ugx(new.price) end;
  insert into public.notifications
    (recipient_id, sender_id, kind, title, body, listing_id, data)
  select p.id, new.seller_id, 'new_listing', 'New listing near you',
    new.title || ' · ' || price_label, new.id,
    jsonb_build_object('listing_id', new.id,
      'price_ugx', case when new.is_free then 0 else new.price end,
      'currency', 'UGX', 'seller_id', new.seller_id,
      'university_id', new.university_id, 'pickup_location', new.pickup_location)
  from public.profiles p
  left join public.universities u on u.id = p.university_id
  where p.id <> new.seller_id and p.listing_alerts_enabled
    and not public.is_blocked_between(p.id, new.seller_id)
    and (
      (new.university_id is not null and p.university_id = new.university_id)
      or (new.pickup_location is not null and p.campus_area is not null
          and lower(trim(p.campus_area)) = lower(trim(new.pickup_location)))
      or (new.pickup_latitude is not null and new.pickup_longitude is not null
          and u.latitude is not null and u.longitude is not null
          and public.distance_km(u.latitude, u.longitude,
            new.pickup_latitude, new.pickup_longitude) <= p.nearby_radius_km)
    );
  return new;
end;
$$;
revoke all on function public.notify_audience_of_new_listing() from public;
drop trigger if exists listings_notify_nearby_users on public.listings;
create trigger listings_notify_nearby_users after insert on public.listings
  for each row execute function public.notify_audience_of_new_listing();

create or replace function public.create_purchase_request(
  p_listing_id uuid, p_quantity integer default 1
)
returns uuid language plpgsql security definer set search_path = ''
as $$
declare
  buyer uuid := (select auth.uid());
  listing_row public.listings%rowtype;
  deal_uuid uuid;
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

  update public.listings
  set quantity_available = quantity_available - p_quantity,
      status = case when quantity_available - p_quantity = 0 then 'sold' else status end,
      sold_at = case when quantity_available - p_quantity = 0 then now() else sold_at end,
      archive_after = case when quantity_available - p_quantity = 0
        then now() + interval '24 hours' else archive_after end
  where id = p_listing_id;

  insert into public.deals
    (listing_id, buyer_id, seller_id, quantity, unit_price_ugx, status, buyer_confirmed_at)
  values (listing_row.id, buyer, listing_row.seller_id, p_quantity,
    case when listing_row.is_free then 0 else listing_row.price end, 'pending', now())
  returning id into deal_uuid;

  insert into public.notifications
    (recipient_id, sender_id, kind, title, body, listing_id, deal_id, data)
  values (listing_row.seller_id, buyer, 'purchase_request', 'New purchase request',
    p_quantity::text || ' × ' || listing_row.title || ' · ' ||
      case when listing_row.is_free then 'Free' else public.format_ugx(listing_row.price) end,
    listing_row.id, deal_uuid,
    jsonb_build_object('deal_id', deal_uuid, 'listing_id', listing_row.id,
      'quantity', p_quantity, 'price_ugx', case when listing_row.is_free then 0 else listing_row.price end,
      'currency', 'UGX'));
  return deal_uuid;
end;
$$;
revoke all on function public.create_purchase_request(uuid, integer) from public;
grant execute on function public.create_purchase_request(uuid, integer) to authenticated;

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
    update public.deals set status = 'accepted', seller_responded_at = now() where id = p_deal_id;
    insert into public.conversations (participant_a, participant_b, listing_id, deal_id)
    values (deal_row.buyer_id, deal_row.seller_id, deal_row.listing_id, p_deal_id)
    returning id into conversation_uuid;
    insert into public.notifications
      (recipient_id, sender_id, kind, title, body, listing_id, deal_id, conversation_id, data)
    values (deal_row.buyer_id, actor, 'order_accepted', 'Seller accepted your request',
      listing_row.title || ' · Chat is ready', listing_row.id, p_deal_id, conversation_uuid,
      jsonb_build_object('deal_id', p_deal_id, 'conversation_id', conversation_uuid));
  else
    update public.deals set status = 'rejected', seller_responded_at = now() where id = p_deal_id;
    update public.listings
    set quantity_available = quantity_available + deal_row.quantity,
        status = case when status = 'sold' then 'active' else status end,
        sold_at = null, archive_after = null
    where id = deal_row.listing_id;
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
begin
  select * into deal_row from public.deals where id = p_deal_id for update;
  if not found or deal_row.buyer_id <> actor or deal_row.status <> 'pending' then
    raise exception 'Only a pending request can be cancelled by its buyer';
  end if;
  update public.deals set status = 'cancelled' where id = p_deal_id;
  update public.listings
  set quantity_available = quantity_available + deal_row.quantity,
      status = case when status = 'sold' then 'active' else status end,
      sold_at = null, archive_after = null
  where id = deal_row.listing_id;
end;
$$;
revoke all on function public.cancel_purchase_request(uuid) from public;
grant execute on function public.cancel_purchase_request(uuid) to authenticated;

create or replace function public.archive_expired_sold_listings()
returns integer language plpgsql security definer set search_path = ''
as $$
declare archived_count integer;
begin
  update public.listings set status = 'deleted', updated_at = now()
  where status = 'sold' and archive_after is not null and archive_after <= now();
  get diagnostics archived_count = row_count;
  return archived_count;
end;
$$;
revoke all on function public.archive_expired_sold_listings() from public;

do $$
begin
  execute $schedule$
    select cron.schedule('campy-archive-sold-listings', '*/15 * * * *',
      'select public.archive_expired_sold_listings()')
  $schedule$;
exception
  when undefined_function or invalid_schema_name then
    raise notice 'Enable pg_cron or schedule public.archive_expired_sold_listings() in Supabase Cron.';
end;
$$;

create or replace function public.notify_conversation_peer()
returns trigger language plpgsql security definer set search_path = ''
as $$
declare
  peer_id uuid;
  conversation_row public.conversations%rowtype;
begin
  select * into conversation_row from public.conversations where id = new.conversation_id;
  if not found then return new; end if;
  peer_id := case when new.sender_id = conversation_row.participant_a
    then conversation_row.participant_b else conversation_row.participant_a end;
  insert into public.notifications
    (recipient_id, sender_id, kind, title, body, conversation_id, data)
  values (peer_id, new.sender_id, 'new_message', 'New message',
    coalesce(nullif(new.body, ''), 'Photo message'), conversation_row.id,
    jsonb_build_object('conversation_id', conversation_row.id, 'message_id', new.id));
  return new;
end;
$$;
revoke all on function public.notify_conversation_peer() from public;
drop trigger if exists messages_notify_conversation_peer on public.messages;
create trigger messages_notify_conversation_peer after insert on public.messages
  for each row execute function public.notify_conversation_peer();

create or replace function public.publish_campy_announcement(p_title text, p_body text)
returns uuid language plpgsql security definer set search_path = ''
as $$
declare
  actor uuid := (select auth.uid());
  announcement_uuid uuid;
begin
  if not exists (select 1 from public.profiles
    where id = actor and is_system_account and is_verified) then
    raise exception 'Only verified Campy Support can publish announcements';
  end if;
  insert into public.campy_announcements (sender_id, title, body)
  values (actor, p_title, p_body) returning id into announcement_uuid;
  insert into public.notifications
    (recipient_id, sender_id, kind, title, body, announcement_id, data)
  select p.id, actor, 'campy_announcement', p_title, p_body, announcement_uuid,
    jsonb_build_object('verified', true, 'system_account', true)
  from public.profiles p where p.id <> actor;
  return announcement_uuid;
end;
$$;
revoke all on function public.publish_campy_announcement(text, text) from public;
grant execute on function public.publish_campy_announcement(text, text) to authenticated;

create or replace function public.set_profile_trust_flags(
  target_user_id uuid, verified boolean, system_account boolean default false
)
returns void language plpgsql security definer set search_path = ''
as $$
begin
  if not (select public.is_campy_admin()) then
    raise exception 'Only Campy admins can change verification flags';
  end if;
  update public.profiles set is_verified = verified, is_system_account = system_account
  where id = target_user_id;
end;
$$;
revoke all on function public.set_profile_trust_flags(uuid, boolean, boolean) from public;
grant execute on function public.set_profile_trust_flags(uuid, boolean, boolean) to authenticated;

do $$
declare table_name text;
begin
  foreach table_name in array array['notifications', 'messages', 'conversations', 'deals', 'listings']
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