-- Secure mobile-money checkout for product ads.
-- Run after product_advertising_options_migration.sql.

create table if not exists public.product_advertising_mobile_payments (
  external_reference text primary key,
  user_id uuid not null references public.profiles(id),
  listing_id uuid not null references public.listings(id),
  include_spotlight boolean not null,
  include_popup boolean not null,
  tier_ugx integer,
  amount_ugx integer not null,
  campaign_id uuid not null references public.ad_campaigns(id),
  created_at timestamptz not null default now()
);
alter table public.product_advertising_mobile_payments enable row level security;
revoke all on public.product_advertising_mobile_payments
  from public, anon, authenticated;
grant all on public.product_advertising_mobile_payments to service_role;

create or replace function public.quote_product_advertising(
  p_listing_id uuid,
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
  listing_row public.listings%rowtype;
  spotlight_price integer := 0;
  popup_price integer := 0;
  total_price integer;
begin
  if actor is null then raise exception 'Sign in before advertising a product'; end if;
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

  select * into listing_row
  from public.listings
  where id = p_listing_id;
  if not found then raise exception 'Product not found'; end if;
  if listing_row.seller_id <> actor then
    raise exception 'You can only advertise your own products';
  end if;
  if listing_row.status <> 'active' or listing_row.quantity_available <= 0 then
    raise exception 'Out-of-stock products cannot be advertised';
  end if;
  if not exists (
    select 1 from public.vendor_shops where owner_id = actor
  ) then
    raise exception 'Create your vendor shop first';
  end if;

  if p_include_spotlight and (
    select count(*)
    from public.ad_campaigns c
    join public.vendor_shops s on s.id = c.vendor_id
    left join public.listings l on l.id = c.listing_id
    where c.surface = 'spotlight'
      and c.status = 'active'
      and now() between coalesce(c.start_at, now())
        and coalesce(c.end_at, 'infinity'::timestamptz)
      and s.status <> 'suspended'
      and (c.listing_id is null or (l.status = 'active' and l.quantity_available > 0))
  ) >= 4 then
    raise exception 'The home top ad already has 4 advertisers';
  end if;
  if p_include_popup and (
    select count(*)
    from public.ad_campaigns c
    join public.vendor_shops s on s.id = c.vendor_id
    left join public.listings l on l.id = c.listing_id
    where c.surface = 'popup'
      and c.status = 'active'
      and now() between coalesce(c.start_at, now())
        and coalesce(c.end_at, 'infinity'::timestamptz)
      and s.status <> 'suspended'
      and (c.listing_id is null or (l.status = 'active' and l.quantity_available > 0))
  ) >= 4 then
    raise exception 'There are already 4 active popup ads';
  end if;
  if exists (
    select 1 from public.ad_campaigns
    where listing_id = p_listing_id
      and status = 'active'
      and now() between coalesce(start_at, now())
        and coalesce(end_at, 'infinity'::timestamptz)
      and ((surface = 'spotlight' and p_include_spotlight)
        or (surface = 'popup' and p_include_popup))
  ) then
    raise exception 'This product already has an active ad in a selected placement';
  end if;

  total_price := spotlight_price + popup_price;
  if p_include_spotlight and p_include_popup then
    total_price := round(total_price * 0.95)::integer;
  end if;
  return query select total_price;
end;
$$;
revoke all on function public.quote_product_advertising(uuid, int, boolean, boolean)
  from public, anon;
grant execute on function public.quote_product_advertising(uuid, int, boolean, boolean)
  to authenticated;

create or replace function public.complete_product_advertising_mobile_payment(
  p_user_id uuid,
  p_listing_id uuid,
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
  listing_row public.listings%rowtype;
  shop_uuid uuid;
  spotlight_campaign uuid;
  popup_campaign uuid;
  first_campaign uuid;
  spotlight_price integer := 0;
  popup_price integer := 0;
  total_price integer;
  image_path_value text;
  existing_payment public.product_advertising_mobile_payments%rowtype;
  starts_at timestamptz := now();
  ends_at timestamptz := now() + interval '72 hours';
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'Only the payment service can complete mobile-money ad payments';
  end if;
  if p_user_id is null or p_listing_id is null
     or nullif(btrim(p_external_reference), '') is null then
    raise exception 'The mobile-money ad payment details are incomplete';
  end if;

  select * into existing_payment
  from public.product_advertising_mobile_payments
  where external_reference = p_external_reference;
  if found then
    if existing_payment.user_id = p_user_id
       and existing_payment.listing_id = p_listing_id
       and existing_payment.include_spotlight = p_include_spotlight
       and existing_payment.include_popup = p_include_popup
       and existing_payment.tier_ugx is not distinct from p_tier_ugx
       and existing_payment.amount_ugx = p_amount_ugx then
      return existing_payment.campaign_id;
    end if;
    raise exception 'This payment reference has already been used';
  end if;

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
  total_price := spotlight_price + popup_price;
  if p_include_spotlight and p_include_popup then
    total_price := round(total_price * 0.95)::integer;
  end if;
  if p_amount_ugx <> total_price then
    raise exception 'The mobile-money payment amount does not match the ad price';
  end if;

  select * into listing_row
  from public.listings
  where id = p_listing_id
  for update;
  if not found then raise exception 'Product not found'; end if;
  if listing_row.seller_id <> p_user_id then
    raise exception 'You can only advertise your own products';
  end if;
  if listing_row.status <> 'active' or listing_row.quantity_available <= 0 then
    raise exception 'Out-of-stock products cannot be advertised';
  end if;
  select id into shop_uuid from public.vendor_shops where owner_id = p_user_id;
  if shop_uuid is null then raise exception 'Create your vendor shop first'; end if;

  if p_include_spotlight then perform pg_advisory_xact_lock(4826101, 0); end if;
  if p_include_popup then perform pg_advisory_xact_lock(4826102, 0); end if;

  if p_include_spotlight and (
    select count(*)
    from public.ad_campaigns c
    join public.vendor_shops s on s.id = c.vendor_id
    left join public.listings l on l.id = c.listing_id
    where c.surface = 'spotlight'
      and c.status = 'active'
      and now() between coalesce(c.start_at, now())
        and coalesce(c.end_at, 'infinity'::timestamptz)
      and s.status <> 'suspended'
      and (c.listing_id is null or (l.status = 'active' and l.quantity_available > 0))
  ) >= 4 then
    raise exception 'The home top ad already has 4 advertisers';
  end if;
  if p_include_popup and (
    select count(*)
    from public.ad_campaigns c
    join public.vendor_shops s on s.id = c.vendor_id
    left join public.listings l on l.id = c.listing_id
    where c.surface = 'popup'
      and c.status = 'active'
      and now() between coalesce(c.start_at, now())
        and coalesce(c.end_at, 'infinity'::timestamptz)
      and s.status <> 'suspended'
      and (c.listing_id is null or (l.status = 'active' and l.quantity_available > 0))
  ) >= 4 then
    raise exception 'There are already 4 active popup ads';
  end if;
  if exists (
    select 1 from public.ad_campaigns
    where listing_id = p_listing_id
      and status = 'active'
      and now() between coalesce(start_at, now())
        and coalesce(end_at, 'infinity'::timestamptz)
      and ((surface = 'spotlight' and p_include_spotlight)
        or (surface = 'popup' and p_include_popup))
  ) then
    raise exception 'This product already has an active ad in a selected placement';
  end if;

  select lp.storage_path into image_path_value
  from public.listing_photos lp
  where lp.listing_id = p_listing_id
  order by lp.sort_order, lp.created_at
  limit 1;

  if p_include_spotlight then
    insert into public.ad_campaigns (
      vendor_id, surface, status, title, body, cta_label, listing_id,
      image_path, start_at, end_at, budget_ugx, priority, campaign_tier
    ) values (
      shop_uuid, 'spotlight', 'active', listing_row.title,
      'Sponsored product', 'Shop now', p_listing_id,
      image_path_value, starts_at, ends_at, spotlight_price,
      case spotlight_price when 2000 then 300 when 1500 then 200 else 100 end,
      spotlight_price::text || '-ugx'
    )
    returning id into spotlight_campaign;
    first_campaign := spotlight_campaign;
    update public.listings set boosted_until = ends_at where id = p_listing_id;
  end if;

  if p_include_popup then
    insert into public.ad_campaigns (
      vendor_id, surface, status, title, body, cta_label, listing_id,
      image_path, start_at, end_at, budget_ugx, priority, campaign_tier
    ) values (
      shop_uuid, 'popup', 'active', listing_row.title,
      'Sponsored product', 'Shop now', p_listing_id,
      image_path_value, starts_at, ends_at, popup_price,
      1, '4000-ugx'
    )
    returning id into popup_campaign;
    first_campaign := coalesce(first_campaign, popup_campaign);
  end if;

  insert into public.product_advertising_mobile_payments (
    external_reference, user_id, listing_id, include_spotlight,
    include_popup, tier_ugx, amount_ugx, campaign_id
  ) values (
    p_external_reference, p_user_id, p_listing_id, p_include_spotlight,
    p_include_popup, p_tier_ugx, total_price, first_campaign
  );

  if to_regclass('public.platform_revenue_ledger') is not null then
    execute
      'insert into public.platform_revenue_ledger '
      || '(entry_type, amount_ugx, reference, actor_id, member_id, description) '
      || 'values (''product_ad'', $1, $2, $3, $3, $4) '
      || 'on conflict (reference) do nothing'
    using total_price, 'product-ad-momo:' || p_external_reference,
      p_user_id, '72-hour product advertisements';
  end if;

  return first_campaign;
end;
$$;
revoke all on function public.complete_product_advertising_mobile_payment(
  uuid, uuid, int, boolean, boolean, int, text
) from public, anon, authenticated;
grant execute on function public.complete_product_advertising_mobile_payment(
  uuid, uuid, int, boolean, boolean, int, text
) to service_role;
