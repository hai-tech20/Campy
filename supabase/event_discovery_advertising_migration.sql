-- Event ratings and paid event ads.
-- Run after event_management_migration.sql, final_marketplace_rules_migration.sql,
-- product_advertising_mobile_money_migration.sql and platform_revenue_migration.sql.

alter table public.events
  add column if not exists rating_avg numeric(3, 2) not null default 0
    check (rating_avg between 0 and 5),
  add column if not exists rating_count integer not null default 0
    check (rating_count >= 0);
create index if not exists events_home_discovery_idx
  on public.events (rating_avg desc, rating_count desc, starts_at)
  where status = 'active';

create table if not exists public.event_reviews (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null references public.events(id) on delete cascade,
  reviewer_id uuid not null references public.profiles(id) on delete cascade,
  stars smallint not null check (stars between 1 and 5),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (event_id, reviewer_id)
);
alter table public.event_reviews enable row level security;
revoke all on public.event_reviews from public, anon, authenticated;

create or replace function public.my_event_rating(p_event_id uuid)
returns smallint
language sql
stable
security definer
set search_path = ''
as $$
  select r.stars
  from public.event_reviews r
  where r.event_id = p_event_id
    and r.reviewer_id = (select auth.uid());
$$;
revoke all on function public.my_event_rating(uuid) from public, anon;
grant execute on function public.my_event_rating(uuid) to authenticated;

create or replace function public.rate_event(p_event_id uuid, p_stars integer)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  actor uuid := (select auth.uid());
  event_status text;
  rating_average numeric(3, 2);
  rating_total integer;
begin
  if actor is null then raise exception 'Sign in to rate an event'; end if;
  if p_stars is null or p_stars not between 1 and 5 then
    raise exception 'Choose a rating from 1 to 5 stars';
  end if;

  select e.status
    into event_status
    from public.events e
   where e.id = p_event_id
   for update;
  if not found or event_status = 'cancelled' then
    raise exception 'This event cannot be rated';
  end if;
  insert into public.event_reviews (event_id, reviewer_id, stars)
  values (p_event_id, actor, p_stars::smallint)
  on conflict (event_id, reviewer_id) do update
    set stars = excluded.stars,
        updated_at = now();

  select round(avg(r.stars)::numeric, 2), count(*)::integer
    into rating_average, rating_total
    from public.event_reviews r
   where r.event_id = p_event_id;

  update public.events
     set rating_avg = rating_average,
         rating_count = rating_total,
         updated_at = now()
   where id = p_event_id;

  return jsonb_build_object(
    'rating_avg', rating_average,
    'rating_count', rating_total
  );
end;
$$;
revoke all on function public.rate_event(uuid, integer) from public, anon;
grant execute on function public.rate_event(uuid, integer) to authenticated;

alter table public.ad_campaigns alter column vendor_id drop not null;
alter table public.ad_campaigns
  add column if not exists event_id uuid references public.events(id) on delete cascade;
alter table public.ad_campaigns
  drop constraint if exists ad_campaigns_single_destination_check;
alter table public.ad_campaigns
  add constraint ad_campaigns_single_destination_check
  check (not (listing_id is not null and event_id is not null));
create index if not exists ad_campaigns_event_idx
  on public.ad_campaigns (event_id) where event_id is not null;

drop policy if exists "Owners read their campaigns" on public.ad_campaigns;
create policy "Owners read their campaigns" on public.ad_campaigns
  for select to authenticated using (
    vendor_id in (
      select s.id from public.vendor_shops s
      where s.owner_id = (select auth.uid())
    )
    or event_id in (
      select e.id from public.events e
      where e.host_id = (select auth.uid())
    )
  );

create table if not exists public.event_advertising_mobile_payments (
  external_reference text primary key,
  user_id uuid not null references public.profiles(id),
  event_id uuid not null references public.events(id),
  include_spotlight boolean not null,
  include_popup boolean not null,
  tier_ugx integer,
  amount_ugx integer not null,
  campaign_id uuid not null references public.ad_campaigns(id),
  created_at timestamptz not null default now()
);
alter table public.event_advertising_mobile_payments enable row level security;
revoke all on public.event_advertising_mobile_payments
  from public, anon, authenticated;
grant all on public.event_advertising_mobile_payments to service_role;

do $$
begin
  if to_regclass('public.platform_revenue_ledger') is not null then
    alter table public.platform_revenue_ledger
      drop constraint if exists platform_revenue_ledger_entry_type_check;
    alter table public.platform_revenue_ledger
      add constraint platform_revenue_ledger_entry_type_check
      check (entry_type in (
        'product_ad', 'event_ad', 'wallet_transfer_fee',
        'wallet_withdrawal_fee', 'admin_wallet_transfer', 'admin_payout'
      ));
  end if;
end
$$;

create or replace function public.quote_event_advertising(
  p_event_id uuid,
  p_tier_ugx integer,
  p_include_spotlight boolean,
  p_include_popup boolean
)
returns table(amount_ugx integer)
language plpgsql
security definer
set search_path = ''
as $$
declare
  actor uuid := (select auth.uid());
  event_row public.events%rowtype;
  spotlight_price integer := 0;
  popup_price integer := 0;
  total_price integer;
begin
  if actor is null then raise exception 'Sign in before promoting an event'; end if;
  if not coalesce(p_include_spotlight, false)
     and not coalesce(p_include_popup, false) then
    raise exception 'Choose a home top ad, a popup, or both';
  end if;
  if p_include_spotlight then
    if p_tier_ugx is null or p_tier_ugx not in (1000, 1500, 2000) then
      raise exception 'Choose a home top ad price of UGX 1000, 1500 or 2000';
    end if;
    spotlight_price := p_tier_ugx;
  end if;
  if p_include_popup then popup_price := 4000; end if;

  select * into event_row from public.events where id = p_event_id;
  if not found then raise exception 'Event not found'; end if;
  if event_row.host_id <> actor then raise exception 'You can only promote your own events'; end if;
  if event_row.status <> 'active' or event_row.sales_close_at <= now() then
    raise exception 'This event is no longer selling tickets';
  end if;
  if event_row.max_tickets is not null
     and event_row.seats_sold >= event_row.max_tickets then
    raise exception 'Sold-out events cannot be promoted';
  end if;

  if p_include_spotlight and (
    select count(*)
    from public.ad_campaigns c
    left join public.vendor_shops s on s.id = c.vendor_id
    left join public.listings l on l.id = c.listing_id
    left join public.events e on e.id = c.event_id
    where c.surface = 'spotlight'
      and c.status = 'active'
      and now() between coalesce(c.start_at, now())
        and coalesce(c.end_at, 'infinity'::timestamptz)
      and (
        (c.event_id is not null and e.status = 'active'
          and e.sales_close_at > now()
          and (e.max_tickets is null or e.seats_sold < e.max_tickets))
        or (c.event_id is null and s.status <> 'suspended'
          and (c.listing_id is null
            or (l.status = 'active' and l.quantity_available > 0)))
      )
  ) >= 4 then
    raise exception 'The home top ad already has 4 advertisers';
  end if;
  if p_include_popup and (
    select count(*)
    from public.ad_campaigns c
    left join public.vendor_shops s on s.id = c.vendor_id
    left join public.listings l on l.id = c.listing_id
    left join public.events e on e.id = c.event_id
    where c.surface = 'popup'
      and c.status = 'active'
      and now() between coalesce(c.start_at, now())
        and coalesce(c.end_at, 'infinity'::timestamptz)
      and (
        (c.event_id is not null and e.status = 'active'
          and e.sales_close_at > now()
          and (e.max_tickets is null or e.seats_sold < e.max_tickets))
        or (c.event_id is null and s.status <> 'suspended'
          and (c.listing_id is null
            or (l.status = 'active' and l.quantity_available > 0)))
      )
  ) >= 4 then
    raise exception 'There are already 4 active popup ads';
  end if;
  if exists (
    select 1 from public.ad_campaigns c
    where c.event_id = p_event_id
      and c.status = 'active'
      and now() between coalesce(c.start_at, now())
        and coalesce(c.end_at, 'infinity'::timestamptz)
      and ((c.surface = 'spotlight' and p_include_spotlight)
        or (c.surface = 'popup' and p_include_popup))
  ) then
    raise exception 'This event already has an active ad in a selected placement';
  end if;

  total_price := spotlight_price + popup_price;
  if p_include_spotlight and p_include_popup then
    total_price := round(total_price * 0.95)::integer;
  end if;
  return query select total_price;
end;
$$;
revoke all on function public.quote_event_advertising(uuid, integer, boolean, boolean)
  from public, anon;
grant execute on function public.quote_event_advertising(uuid, integer, boolean, boolean)
  to authenticated;

create or replace function public.advertise_event(
  p_event_id uuid,
  p_tier_ugx integer,
  p_include_spotlight boolean,
  p_include_popup boolean,
  p_pin text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  actor uuid := (select auth.uid());
  event_row public.events%rowtype;
  spotlight_price integer := 0;
  popup_price integer := 0;
  total_price integer;
  first_campaign uuid;
  ends_at timestamptz := now() + interval '72 hours';
begin
  if actor is null then raise exception 'Sign in before promoting an event'; end if;
  select * into event_row from public.events where id = p_event_id for update;
  if not found or event_row.host_id <> actor then
    raise exception 'You can only promote your own events';
  end if;
  perform public.campy_wallet_pin_check(actor, p_pin);
  if p_include_spotlight then
    spotlight_price := p_tier_ugx;
  end if;
  if p_include_popup then popup_price := 4000; end if;
  if p_include_spotlight then perform pg_advisory_xact_lock(4826101, 0); end if;
  if p_include_popup then perform pg_advisory_xact_lock(4826102, 0); end if;
  select q.amount_ugx into total_price
    from public.quote_event_advertising(
      p_event_id, p_tier_ugx, p_include_spotlight, p_include_popup
    ) q;
  perform public.campy_wallet_debit(
    actor, 'advertising', total_price,
    '72-hour event advertising · ' || event_row.title
  );

  if p_include_spotlight then
    insert into public.ad_campaigns (
      vendor_id, event_id, surface, status, target_university_id,
      title, body, cta_label, image_path, start_at, end_at, budget_ugx,
      priority, campaign_tier
    ) values (
      null, event_row.id, 'spotlight', 'active', event_row.university_id,
      event_row.title, 'Sponsored event', 'Buy ticket', event_row.poster_path,
      now(), ends_at, spotlight_price,
      case spotlight_price when 2000 then 300 when 1500 then 200 else 100 end,
      'event-' || spotlight_price::text || '-ugx'
    ) returning id into first_campaign;
  end if;

  if p_include_popup then
    insert into public.ad_campaigns (
      vendor_id, event_id, surface, status, target_university_id,
      title, body, cta_label, image_path, start_at, end_at, budget_ugx,
      priority, campaign_tier
    ) values (
      null, event_row.id, 'popup', 'active', event_row.university_id,
      event_row.title, 'Sponsored event', 'Buy ticket', event_row.poster_path,
      now(), ends_at, popup_price, 1, 'event-4000-ugx'
    ) returning id into first_campaign;
  end if;

  if to_regclass('public.platform_revenue_ledger') is not null then
    execute
      'insert into public.platform_revenue_ledger '
      || '(entry_type, amount_ugx, reference, actor_id, member_id, description) '
      || 'values (''event_ad'', $1, $2, $3, $3, $4) '
      || 'on conflict (reference) do nothing'
    using total_price, 'event-ad-wallet:' || first_campaign::text,
      actor, '72-hour event advertisements';
  end if;
  return first_campaign;
end;
$$;
revoke all on function public.advertise_event(uuid, integer, boolean, boolean, text)
  from public, anon;
grant execute on function public.advertise_event(uuid, integer, boolean, boolean, text)
  to authenticated;

create or replace function public.complete_event_advertising_mobile_payment(
  p_user_id uuid,
  p_event_id uuid,
  p_tier_ugx integer,
  p_include_spotlight boolean,
  p_include_popup boolean,
  p_amount_ugx integer,
  p_external_reference text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  event_row public.events%rowtype;
  existing_payment public.event_advertising_mobile_payments%rowtype;
  spotlight_price integer := 0;
  popup_price integer := 0;
  total_price integer;
  first_campaign uuid;
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'Only the payment service can complete event ad payments';
  end if;
  if p_user_id is null or p_event_id is null
     or nullif(btrim(p_external_reference), '') is null then
    raise exception 'The event ad payment details are incomplete';
  end if;

  select * into existing_payment
    from public.event_advertising_mobile_payments
   where external_reference = p_external_reference;
  if found then
    if existing_payment.user_id = p_user_id
       and existing_payment.event_id = p_event_id
       and existing_payment.include_spotlight = p_include_spotlight
       and existing_payment.include_popup = p_include_popup
       and existing_payment.tier_ugx is not distinct from p_tier_ugx
       and existing_payment.amount_ugx = p_amount_ugx then
      return existing_payment.campaign_id;
    end if;
    raise exception 'This payment reference has already been used';
  end if;

  if p_include_spotlight then
    if p_tier_ugx not in (1000, 1500, 2000) then
      raise exception 'Choose a valid event spotlight price';
    end if;
    spotlight_price := p_tier_ugx;
  end if;
  if p_include_popup then popup_price := 4000; end if;
  total_price := spotlight_price + popup_price;
  if p_include_spotlight and p_include_popup then
    total_price := round(total_price * 0.95)::integer;
  end if;
  if p_amount_ugx <> total_price then
    raise exception 'The mobile-money payment amount does not match the event ad price';
  end if;

  select * into event_row from public.events where id = p_event_id for update;
  if not found or event_row.host_id <> p_user_id
     or event_row.status <> 'active'
     or event_row.sales_close_at <= now()
     or (event_row.max_tickets is not null
       and event_row.seats_sold >= event_row.max_tickets) then
    raise exception 'This event is no longer eligible for advertising';
  end if;
  if p_include_spotlight then perform pg_advisory_xact_lock(4826101, 0); end if;
  if p_include_popup then perform pg_advisory_xact_lock(4826102, 0); end if;

  if p_include_spotlight and (
    select count(*)
    from public.ad_campaigns c
    left join public.vendor_shops s on s.id = c.vendor_id
    left join public.listings l on l.id = c.listing_id
    left join public.events e on e.id = c.event_id
    where c.surface = 'spotlight'
      and c.status = 'active'
      and now() between coalesce(c.start_at, now())
        and coalesce(c.end_at, 'infinity'::timestamptz)
      and (
        (c.event_id is not null and e.status = 'active'
          and e.sales_close_at > now()
          and (e.max_tickets is null or e.seats_sold < e.max_tickets))
        or (c.event_id is null and s.status <> 'suspended'
          and (c.listing_id is null
            or (l.status = 'active' and l.quantity_available > 0)))
      )
  ) >= 4 then
    raise exception 'The home top ad already has 4 advertisers';
  end if;
  if p_include_popup and (
    select count(*)
    from public.ad_campaigns c
    left join public.vendor_shops s on s.id = c.vendor_id
    left join public.listings l on l.id = c.listing_id
    left join public.events e on e.id = c.event_id
    where c.surface = 'popup'
      and c.status = 'active'
      and now() between coalesce(c.start_at, now())
        and coalesce(c.end_at, 'infinity'::timestamptz)
      and (
        (c.event_id is not null and e.status = 'active'
          and e.sales_close_at > now()
          and (e.max_tickets is null or e.seats_sold < e.max_tickets))
        or (c.event_id is null and s.status <> 'suspended'
          and (c.listing_id is null
            or (l.status = 'active' and l.quantity_available > 0)))
      )
  ) >= 4 then
    raise exception 'There are already 4 active popup ads';
  end if;
  if exists (
    select 1 from public.ad_campaigns c
    where c.event_id = p_event_id
      and c.status = 'active'
      and now() between coalesce(c.start_at, now())
        and coalesce(c.end_at, 'infinity'::timestamptz)
      and ((c.surface = 'spotlight' and p_include_spotlight)
        or (c.surface = 'popup' and p_include_popup))
  ) then
    raise exception 'This event already has an active ad in a selected placement';
  end if;

  if p_include_spotlight then
    insert into public.ad_campaigns (
      vendor_id, event_id, surface, status, target_university_id,
      title, body, cta_label, image_path, start_at, end_at, budget_ugx,
      priority, campaign_tier
    ) values (
      null, event_row.id, 'spotlight', 'active', event_row.university_id,
      event_row.title, 'Sponsored event', 'Buy ticket', event_row.poster_path,
      now(), now() + interval '72 hours', spotlight_price,
      case spotlight_price when 2000 then 300 when 1500 then 200 else 100 end,
      'event-' || spotlight_price::text || '-ugx'
    ) returning id into first_campaign;
  end if;
  if p_include_popup then
    insert into public.ad_campaigns (
      vendor_id, event_id, surface, status, target_university_id,
      title, body, cta_label, image_path, start_at, end_at, budget_ugx,
      priority, campaign_tier
    ) values (
      null, event_row.id, 'popup', 'active', event_row.university_id,
      event_row.title, 'Sponsored event', 'Buy ticket', event_row.poster_path,
      now(), now() + interval '72 hours', popup_price, 1, 'event-4000-ugx'
    ) returning id into first_campaign;
  end if;

  insert into public.event_advertising_mobile_payments (
    external_reference, user_id, event_id, include_spotlight,
    include_popup, tier_ugx, amount_ugx, campaign_id
  ) values (
    p_external_reference, p_user_id, p_event_id, p_include_spotlight,
    p_include_popup, p_tier_ugx, total_price, first_campaign
  );

  if to_regclass('public.platform_revenue_ledger') is not null then
    execute
      'insert into public.platform_revenue_ledger '
      || '(entry_type, amount_ugx, reference, actor_id, member_id, description) '
      || 'values (''event_ad'', $1, $2, $3, $3, $4) '
      || 'on conflict (reference) do nothing'
    using total_price, 'event-ad-momo:' || p_external_reference,
      p_user_id, '72-hour event advertisements';
  end if;

  return first_campaign;
end;
$$;
revoke all on function public.complete_event_advertising_mobile_payment(
  uuid, uuid, integer, boolean, boolean, integer, text
) from public, anon, authenticated;
grant execute on function public.complete_event_advertising_mobile_payment(
  uuid, uuid, integer, boolean, boolean, integer, text
) to service_role;

drop function if exists public.campy_active_ads(text, uuid, uuid, integer);
create function public.campy_active_ads(
  p_surface text,
  p_university_id uuid default null,
  p_category_id uuid default null,
  p_limit integer default 20
)
returns table (
  campaign_id uuid,
  vendor_id uuid,
  shop_name text,
  shop_verified boolean,
  title text,
  body text,
  cta_label text,
  image_path text,
  listing_id uuid,
  priority integer,
  event_id uuid
)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  effective_limit integer := greatest(p_limit, 1);
begin
  if p_surface in ('spotlight', 'popup') then
    effective_limit := least(effective_limit, 4);
  end if;
  return query
  select c.id, c.vendor_id, coalesce(s.name, e.title, 'Campy Events'),
         coalesce(s.status = 'verified', false), c.title, c.body,
         c.cta_label, c.image_path, c.listing_id, c.priority, c.event_id
    from public.ad_campaigns c
    left join public.vendor_shops s on s.id = c.vendor_id
    left join public.events e on e.id = c.event_id
   where c.status = 'active'
     and now() between coalesce(c.start_at, now())
       and coalesce(c.end_at, 'infinity'::timestamptz)
     and c.surface = p_surface
     and (c.target_university_id is null
       or c.target_university_id = p_university_id)
     and (c.target_category_id is null
       or c.target_category_id = p_category_id)
     and (
       (c.event_id is null and s.id is not null and s.status <> 'suspended')
       or (c.event_id is not null and e.status = 'active'
         and e.sales_close_at > now()
         and (e.max_tickets is null or e.seats_sold < e.max_tickets))
     )
   order by c.priority desc, c.created_at desc
   limit effective_limit;
end;
$$;
revoke all on function public.campy_active_ads(text, uuid, uuid, integer)
  from public;
grant execute on function public.campy_active_ads(text, uuid, uuid, integer)
  to anon, authenticated;
