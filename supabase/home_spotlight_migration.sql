-- Run after vendor_ads_migration.sql.
--
-- Adds a dedicated `spotlight` ad surface for the home promo tile (the block
-- that used to read "Good finds, closer to home"). Vendors and students who
-- have a shop can create banners / special offers for this slot from the
-- promotion wizard; they show up in the home feed after admin approval.

-- ---------------------------------------------------------------------------
-- Allow the new surface on ad_campaigns.
-- ---------------------------------------------------------------------------
alter table public.ad_campaigns drop constraint if exists ad_campaigns_surface_check;
alter table public.ad_campaigns add constraint ad_campaigns_surface_check
  check (surface in (
    'boost', 'banner', 'popup', 'featured_vendor', 'category_pin',
    'promo_notification', 'spotlight'
  ));

-- ---------------------------------------------------------------------------
-- create_ad_campaign: accept the spotlight surface too.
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
    'boost', 'banner', 'popup', 'featured_vendor', 'category_pin',
    'promo_notification', 'spotlight'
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
