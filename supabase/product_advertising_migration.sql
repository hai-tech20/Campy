-- Paid 72-hour product ads for the home spotlight.
-- Run after wallet_payments_migration.sql and final_marketplace_rules_migration.sql.

alter table public.ad_campaigns
  add column if not exists campaign_tier text;

alter table public.ad_campaigns drop constraint if exists ad_campaigns_surface_check;
alter table public.ad_campaigns add constraint ad_campaigns_surface_check
  check (surface in (
    'boost', 'banner', 'popup', 'featured_vendor', 'category_pin',
    'promo_notification', 'spotlight'
  ));

alter table public.wallet_transactions drop constraint if exists wallet_transactions_source_check;
alter table public.wallet_transactions add constraint wallet_transactions_source_check
  check (source in (
    'product', 'event', 'tutoring', 'rent',
    'withdrawal', 'adjustment', 'deposit', 'transfer',
    'advertising'
  ));

create or replace function public.advertise_listing(
  p_listing_id uuid,
  p_tier_ugx int,
  p_pin text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  actor uuid := (select auth.uid());
  listing_row public.listings%rowtype;
  shop_uuid uuid;
  campaign_uuid uuid;
  priority_value int;
begin
  if actor is null then raise exception 'Sign in before advertising a product'; end if;

  select * into listing_row
  from public.listings
  where id = p_listing_id;

  if not found then raise exception 'Product not found'; end if;
  if listing_row.seller_id <> actor then raise exception 'You can only advertise your own products'; end if;
  if listing_row.status <> 'active' or listing_row.quantity_available <= 0 then
    raise exception 'Out-of-stock products cannot be advertised';
  end if;

  if p_tier_ugx = 2000 then priority_value := 300;
  elsif p_tier_ugx = 1500 then priority_value := 200;
  elsif p_tier_ugx = 1000 then priority_value := 100;
  else raise exception 'Choose an ad price of UGX 1000, 1500 or 2000'; end if;

  perform public.campy_wallet_pin_check(actor, p_pin);

  select id into shop_uuid
  from public.vendor_shops
  where owner_id = actor;
  if shop_uuid is null then raise exception 'Create your vendor shop first'; end if;

  if (
    select count(*)
    from public.ad_campaigns
    where surface = 'spotlight'
      and status = 'active'
      and now() between coalesce(start_at, now()) and coalesce(end_at, 'infinity'::timestamptz)
  ) >= 4 then
    raise exception 'The home spotlight already has 4 advertisers';
  end if;

  if exists (
    select 1
    from public.ad_campaigns
    where surface = 'spotlight'
      and listing_id = p_listing_id
      and status = 'active'
      and now() between coalesce(start_at, now()) and coalesce(end_at, 'infinity'::timestamptz)
  ) then
    raise exception 'This product is already advertised';
  end if;

  perform public.campy_wallet_debit(
    actor,
    'advertising',
    p_tier_ugx,
    '72-hour home spotlight ad for ' || listing_row.title
  );

  insert into public.ad_campaigns (
    vendor_id, surface, status, title, body, cta_label, listing_id,
    start_at, end_at, budget_ugx, priority, campaign_tier
  ) values (
    shop_uuid, 'spotlight', 'active', listing_row.title,
    'Sponsored product', 'View product', p_listing_id,
    now(), now() + interval '72 hours', p_tier_ugx,
    priority_value, p_tier_ugx::text || '-ugx'
  )
  returning id into campaign_uuid;

  update public.listings
  set boosted_until = now() + interval '72 hours'
  where id = p_listing_id;

  return campaign_uuid;
end;
$$;
revoke all on function public.advertise_listing(uuid, int, text) from public;
grant execute on function public.advertise_listing(uuid, int, text) to authenticated;

-- Remove an ad immediately when its product becomes unavailable.
create or replace function public.stop_listing_advertisements()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.status <> 'active' or new.quantity_available <= 0 then
    update public.ad_campaigns
    set status = 'completed',
        end_at = now(),
        updated_at = now()
    where listing_id = new.id
      and status = 'active'
      and surface in ('boost', 'spotlight');

    update public.listings
    set boosted_until = null
    where id = new.id;
  end if;
  return new;
end;
$$;

drop trigger if exists listings_stop_advertisements on public.listings;
create trigger listings_stop_advertisements
  after update of status, quantity_available on public.listings
  for each row execute function public.stop_listing_advertisements();

-- Expired campaigns stay out of delivery even before a scheduled cleanup runs.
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
declare
  effective_limit int := greatest(p_limit, 1);
begin
  if p_surface in ('spotlight','popup') then
    effective_limit := least(effective_limit, 4);
  end if;
  return query
  select c.id,c.vendor_id,s.name,(s.status='verified'),c.title,c.body,c.cta_label,c.image_path,c.listing_id,c.priority
  from public.ad_campaigns c
  join public.vendor_shops s on s.id=c.vendor_id
  left join public.listings l on l.id=c.listing_id
  where c.status='active'
    and now() between coalesce(c.start_at,now()) and coalesce(c.end_at,'infinity'::timestamptz)
    and c.surface=p_surface
    and (c.target_university_id is null or c.target_university_id=p_university_id)
    and (c.target_category_id is null or c.target_category_id=p_category_id)
    and s.status <> 'suspended'
    and (
      c.listing_id is null
      or (l.status='active' and l.quantity_available > 0)
    )
  order by c.priority desc,c.created_at desc
  limit effective_limit;
end;
$$;
revoke all on function public.campy_active_ads(text,uuid,uuid,integer) from public;
grant execute on function public.campy_active_ads(text,uuid,uuid,integer) to anon, authenticated;
