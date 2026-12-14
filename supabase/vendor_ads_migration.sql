-- Campy vendor shops + advertising. Run after registration_profiles_migration.sql.
--
-- Vendor storefronts (one per owner) plus the ad campaign engine that powers
-- listing boosts, banners, popups, featured vendors, category pins and promo
-- notifications. All writes go through security-definer RPCs; direct table
-- access is limited to reads via RLS.

-- ---------------------------------------------------------------------------
-- Tables
-- ---------------------------------------------------------------------------
create table if not exists public.vendor_shops (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references public.profiles(id) on delete cascade,
  university_id uuid references public.universities(id) on delete set null,
  name text not null check (char_length(name) between 2 and 80),
  about text not null default '' check (char_length(about) <= 1000),
  logo_path text,
  banner_path text,
  phone text,
  whatsapp text,
  hours text,
  status text not null default 'unverified'
    check (status in ('unverified', 'pending', 'verified', 'suspended')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (owner_id)
);

create index if not exists vendor_shops_university_idx
  on public.vendor_shops (university_id);

create table if not exists public.ad_campaigns (
  id uuid primary key default gen_random_uuid(),
  vendor_id uuid not null references public.vendor_shops(id) on delete cascade,
  surface text not null check (surface in (
    'boost', 'banner', 'popup', 'featured_vendor', 'category_pin', 'promo_notification'
  )),
  status text not null default 'draft' check (status in (
    'draft', 'pending_review', 'active', 'paused', 'completed', 'rejected'
  )),
  target_university_id uuid references public.universities(id) on delete set null,
  target_category_id uuid references public.categories(id) on delete set null,
  title text,
  body text not null default '' check (char_length(body) <= 500),
  cta_label text,
  listing_id uuid references public.listings(id) on delete set null,
  image_path text,
  start_at timestamptz,
  end_at timestamptz,
  budget_ugx numeric(12, 2) not null default 0 check (budget_ugx >= 0),
  spent_ugx numeric(12, 2) not null default 0 check (spent_ugx >= 0),
  daily_cap_ugx numeric(12, 2) check (daily_cap_ugx is null or daily_cap_ugx >= 0),
  priority integer not null default 0,
  review_note text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index if not exists ad_campaigns_delivery_idx
  on public.ad_campaigns (surface, status, start_at, end_at);
create index if not exists ad_campaigns_vendor_idx
  on public.ad_campaigns (vendor_id);
create index if not exists ad_campaigns_listing_idx
  on public.ad_campaigns (listing_id) where listing_id is not null;

create table if not exists public.ad_events (
  id uuid primary key default gen_random_uuid(),
  campaign_id uuid not null references public.ad_campaigns(id) on delete cascade,
  kind text not null check (kind in ('impression', 'click')),
  user_id uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now()
);

create index if not exists ad_events_campaign_idx
  on public.ad_events (campaign_id, kind);
create index if not exists ad_events_created_idx
  on public.ad_events (created_at);

-- ---------------------------------------------------------------------------
-- updated_at triggers (reuse the shared helper from schema.sql)
-- ---------------------------------------------------------------------------
drop trigger if exists vendor_shops_set_updated_at on public.vendor_shops;
create trigger vendor_shops_set_updated_at before update on public.vendor_shops
  for each row execute function public.set_updated_at();
drop trigger if exists ad_campaigns_set_updated_at on public.ad_campaigns;
create trigger ad_campaigns_set_updated_at before update on public.ad_campaigns
  for each row execute function public.set_updated_at();

-- ---------------------------------------------------------------------------
-- RLS + grants
-- ---------------------------------------------------------------------------
alter table public.vendor_shops enable row level security;
alter table public.ad_campaigns enable row level security;
alter table public.ad_events enable row level security;

grant select on public.vendor_shops to anon, authenticated;
grant insert, update, delete on public.vendor_shops to authenticated;
grant select on public.ad_campaigns to authenticated;
grant select on public.ad_events to authenticated;

drop policy if exists "Shops are publicly readable" on public.vendor_shops;
create policy "Shops are publicly readable" on public.vendor_shops
  for select to anon, authenticated using (status <> 'suspended');
drop policy if exists "Owners manage their shop" on public.vendor_shops;
create policy "Owners manage their shop" on public.vendor_shops
  for all to authenticated using (owner_id = (select auth.uid()))
  with check (owner_id = (select auth.uid()));

drop policy if exists "Owners read their campaigns" on public.ad_campaigns;
create policy "Owners read their campaigns" on public.ad_campaigns
  for select to authenticated using (
    vendor_id in (
      select id from public.vendor_shops where owner_id = (select auth.uid())
    )
  );

drop policy if exists "Owners read events for their campaigns" on public.ad_events;
create policy "Owners read events for their campaigns" on public.ad_events
  for select to authenticated using (
    campaign_id in (
      select c.id from public.ad_campaigns c
      join public.vendor_shops s on s.id = c.vendor_id
      where s.owner_id = (select auth.uid())
    )
  );

-- ---------------------------------------------------------------------------
-- upsert_vendor_shop: create or update the caller's storefront.
-- ---------------------------------------------------------------------------
create or replace function public.upsert_vendor_shop(
  p_name text,
  p_about text default '',
  p_phone text default null,
  p_whatsapp text default null,
  p_hours text default null,
  p_university_id uuid default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  actor uuid := (select auth.uid());
  shop_uuid uuid;
begin
  if actor is null then raise exception 'Sign in before creating a shop'; end if;
  if p_name is null or char_length(btrim(p_name)) not between 2 and 80 then
    raise exception 'Shop name must be between 2 and 80 characters';
  end if;

  insert into public.vendor_shops
    (owner_id, name, about, phone, whatsapp, hours, university_id)
  values (
    actor, btrim(p_name), coalesce(p_about, ''), p_phone, p_whatsapp, p_hours, p_university_id
  )
  on conflict (owner_id) do update
    set name = excluded.name,
        about = excluded.about,
        phone = excluded.phone,
        whatsapp = excluded.whatsapp,
        hours = excluded.hours,
        university_id = excluded.university_id,
        updated_at = now()
  returning id into shop_uuid;

  return shop_uuid;
end;
$$;
revoke all on function public.upsert_vendor_shop(text, text, text, text, text, uuid) from public;
grant execute on function public.upsert_vendor_shop(text, text, text, text, text, uuid) to authenticated;

-- ---------------------------------------------------------------------------
-- submit_vendor_verification: move the caller's shop into the review queue.
-- ---------------------------------------------------------------------------
create or replace function public.submit_vendor_verification()
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  actor uuid := (select auth.uid());
begin
  if actor is null then raise exception 'Sign in first'; end if;

  update public.vendor_shops
  set status = 'pending',
      updated_at = now()
  where owner_id = actor;

  if not found then
    raise exception 'Create your vendor shop first';
  end if;
end;
$$;
revoke all on function public.submit_vendor_verification() from public;
grant execute on function public.submit_vendor_verification() to authenticated;

-- ---------------------------------------------------------------------------
-- boost_listing: extend a listing's boost window and log an active boost ad.
-- ---------------------------------------------------------------------------
create or replace function public.boost_listing(p_listing_id uuid, p_days int default 3)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  actor uuid := (select auth.uid());
  listing_row public.listings%rowtype;
  shop_uuid uuid;
  new_end timestamptz;
  campaign_uuid uuid;
begin
  if actor is null then raise exception 'Sign in before boosting a listing'; end if;
  if p_days is null or p_days not between 1 and 30 then
    raise exception 'Boost duration must be between 1 and 30 days';
  end if;

  select * into listing_row from public.listings where id = p_listing_id;
  if not found then raise exception 'Listing not found'; end if;
  if listing_row.seller_id <> actor then
    raise exception 'You can only boost your own listings';
  end if;

  select id into shop_uuid from public.vendor_shops where owner_id = actor;
  if shop_uuid is null then
    raise exception 'Create your vendor shop first';
  end if;

  update public.listings
  set boosted_until = greatest(coalesce(boosted_until, now()), now())
    + (p_days || ' days')::interval
  where id = p_listing_id
  returning boosted_until into new_end;

  insert into public.ad_campaigns
    (vendor_id, surface, status, listing_id, title, start_at, end_at, budget_ugx)
  values
    (shop_uuid, 'boost', 'active', p_listing_id, listing_row.title, now(), new_end, 0)
  returning id into campaign_uuid;

  return campaign_uuid;
end;
$$;
revoke all on function public.boost_listing(uuid, integer) from public;
grant execute on function public.boost_listing(uuid, integer) to authenticated;

-- ---------------------------------------------------------------------------
-- create_ad_campaign: queue a new campaign for admin review.
-- ---------------------------------------------------------------------------
create or replace function public.create_ad_campaign(
  p_surface text,
  p_title text default null,
  p_body text default '',
  p_cta_label text default null,
  p_listing_id uuid default null,
  p_image_path text default null,
  p_target_university_id uuid default null,
  p_target_category_id uuid default null,
  p_start_at timestamptz default null,
  p_end_at timestamptz default null,
  p_budget_ugx numeric default 0,
  p_daily_cap_ugx numeric default null,
  p_priority int default 0
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  actor uuid := (select auth.uid());
  shop_uuid uuid;
  campaign_uuid uuid;
begin
  if actor is null then raise exception 'Sign in before creating a campaign'; end if;
  if p_surface is null or p_surface not in (
    'boost', 'banner', 'popup', 'featured_vendor', 'category_pin', 'promo_notification'
  ) then
    raise exception 'Unknown ad surface: %', p_surface;
  end if;
  if p_start_at is not null and p_end_at is not null and p_end_at <= p_start_at then
    raise exception 'The campaign must end after it starts';
  end if;

  select id into shop_uuid from public.vendor_shops where owner_id = actor;
  if shop_uuid is null then
    raise exception 'Create your vendor shop first';
  end if;

  insert into public.ad_campaigns (
    vendor_id, surface, status, target_university_id, target_category_id,
    title, body, cta_label, listing_id, image_path,
    start_at, end_at, budget_ugx, daily_cap_ugx, priority
  ) values (
    shop_uuid, p_surface, 'pending_review', p_target_university_id, p_target_category_id,
    p_title, coalesce(p_body, ''), p_cta_label, p_listing_id, p_image_path,
    p_start_at, p_end_at, coalesce(p_budget_ugx, 0), p_daily_cap_ugx, coalesce(p_priority, 0)
  )
  returning id into campaign_uuid;

  return campaign_uuid;
end;
$$;
revoke all on function public.create_ad_campaign(
  text, text, text, text, uuid, text, uuid, uuid, timestamptz, timestamptz, numeric, numeric, integer
) from public;
grant execute on function public.create_ad_campaign(
  text, text, text, text, uuid, text, uuid, uuid, timestamptz, timestamptz, numeric, numeric, integer
) to authenticated;

-- ---------------------------------------------------------------------------
-- set_campaign_status: owner or admin status transition.
-- ---------------------------------------------------------------------------
create or replace function public.set_campaign_status(p_campaign_id uuid, p_status text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  actor uuid := (select auth.uid());
  campaign_row public.ad_campaigns%rowtype;
  is_owner boolean;
begin
  if actor is null then raise exception 'Sign in first'; end if;

  select * into campaign_row from public.ad_campaigns where id = p_campaign_id;
  if not found then raise exception 'Campaign not found'; end if;

  if (select public.is_campy_admin()) then
    if p_status not in ('active', 'rejected', 'completed', 'paused') then
      raise exception 'Unknown campaign status: %', p_status;
    end if;
  else
    select exists (
      select 1 from public.vendor_shops s
      where s.id = campaign_row.vendor_id and s.owner_id = actor
    ) into is_owner;

    if not coalesce(is_owner, false) then
      raise exception 'You cannot change this campaign';
    end if;

    if p_status in ('paused', 'active') then
      if campaign_row.status not in ('active', 'paused') then
        raise exception 'Only an active or paused campaign can be %', p_status;
      end if;
    elsif p_status <> 'draft' then
      raise exception 'Owners cannot set status %', p_status;
    end if;
  end if;

  update public.ad_campaigns
  set status = p_status,
      updated_at = now()
  where id = p_campaign_id;
end;
$$;
revoke all on function public.set_campaign_status(uuid, text) from public;
grant execute on function public.set_campaign_status(uuid, text) to authenticated;

-- ---------------------------------------------------------------------------
-- record_ad_event: log an impression or click.
-- ---------------------------------------------------------------------------
create or replace function public.record_ad_event(p_campaign_id uuid, p_kind text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if p_kind not in ('impression', 'click') then
    raise exception 'Unknown ad event kind: %', p_kind;
  end if;

  insert into public.ad_events (campaign_id, kind, user_id)
  values (p_campaign_id, p_kind, (select auth.uid()));
end;
$$;
revoke all on function public.record_ad_event(uuid, text) from public;
grant execute on function public.record_ad_event(uuid, text) to anon, authenticated;

-- ---------------------------------------------------------------------------
-- campy_active_ads: deliverable, live campaigns for a surface + audience.
-- ---------------------------------------------------------------------------
create or replace function public.campy_active_ads(
  p_surface text,
  p_university_id uuid default null,
  p_category_id uuid default null,
  p_limit int default 20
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
  priority int
)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  return query
  select
    c.id,
    c.vendor_id,
    s.name,
    (s.status = 'verified'),
    c.title,
    c.body,
    c.cta_label,
    c.image_path,
    c.listing_id,
    c.priority
  from public.ad_campaigns c
  join public.vendor_shops s on s.id = c.vendor_id
  where c.status = 'active'
    and now() between coalesce(c.start_at, now())
                  and coalesce(c.end_at, 'infinity'::timestamptz)
    and c.surface = p_surface
    and (c.target_university_id is null or c.target_university_id = p_university_id)
    and (c.target_category_id is null or c.target_category_id = p_category_id)
    and s.status <> 'suspended'
  order by c.priority desc, c.created_at desc
  limit greatest(p_limit, 1);
end;
$$;
revoke all on function public.campy_active_ads(text, uuid, uuid, integer) from public;
grant execute on function public.campy_active_ads(text, uuid, uuid, integer) to anon, authenticated;

-- ---------------------------------------------------------------------------
-- vendor_campaign_stats: per-campaign impression / click counts for the owner.
-- ---------------------------------------------------------------------------
create or replace function public.vendor_campaign_stats()
returns table (
  campaign_id uuid,
  status text,
  surface text,
  title text,
  impressions bigint,
  clicks bigint
)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  actor uuid := (select auth.uid());
begin
  return query
  select
    c.id,
    c.status,
    c.surface,
    c.title,
    count(*) filter (where e.kind = 'impression')::bigint,
    count(*) filter (where e.kind = 'click')::bigint
  from public.ad_campaigns c
  join public.vendor_shops s on s.id = c.vendor_id
  left join public.ad_events e on e.campaign_id = c.id
  where s.owner_id = actor
  group by c.id, c.status, c.surface, c.title, c.created_at
  order by c.created_at desc;
end;
$$;
revoke all on function public.vendor_campaign_stats() from public;
grant execute on function public.vendor_campaign_stats() to authenticated;

-- ---------------------------------------------------------------------------
-- admin_ad_queue: campaigns awaiting review.
-- ---------------------------------------------------------------------------
create or replace function public.admin_ad_queue(p_limit int default 100)
returns table (
  campaign_id uuid,
  shop_name text,
  vendor_id uuid,
  surface text,
  status text,
  title text,
  body text,
  image_path text,
  budget_ugx numeric,
  created_at timestamptz
)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  perform public.assert_campy_admin();

  return query
  select
    c.id,
    s.name,
    c.vendor_id,
    c.surface,
    c.status,
    c.title,
    c.body,
    c.image_path,
    c.budget_ugx,
    c.created_at
  from public.ad_campaigns c
  join public.vendor_shops s on s.id = c.vendor_id
  where c.status = 'pending_review'
  order by c.created_at desc
  limit greatest(p_limit, 1);
end;
$$;
revoke all on function public.admin_ad_queue(integer) from public;
grant execute on function public.admin_ad_queue(integer) to authenticated;

-- ---------------------------------------------------------------------------
-- admin_review_ad: approve or reject a pending campaign.
-- ---------------------------------------------------------------------------
create or replace function public.admin_review_ad(
  p_campaign_id uuid,
  p_approve boolean,
  p_note text default null
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform public.assert_campy_admin();

  update public.ad_campaigns
  set status = case when p_approve then 'active' else 'rejected' end,
      review_note = p_note,
      updated_at = now()
  where id = p_campaign_id;

  if not found then
    raise exception 'Campaign not found';
  end if;
end;
$$;
revoke all on function public.admin_review_ad(uuid, boolean, text) from public;
grant execute on function public.admin_review_ad(uuid, boolean, text) to authenticated;
