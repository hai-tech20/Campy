-- Add popup and discounted bundle options to 72-hour product ads.
-- Run after product_advertising_migration.sql.

drop function if exists public.advertise_listing(uuid, integer, text);

create or replace function public.advertise_listing(
  p_listing_id uuid,
  p_tier_ugx int,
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
  listing_row public.listings%rowtype;
  shop_uuid uuid;
  spotlight_campaign uuid;
  popup_campaign uuid;
  first_campaign uuid;
  spotlight_price int := 0;
  popup_price int := 0;
  total_price int;
  image_path_value text;
  starts_at timestamptz := now();
  ends_at timestamptz := now() + interval '72 hours';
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
  where id = p_listing_id
  for update;
  if not found then raise exception 'Product not found'; end if;
  if listing_row.seller_id <> actor then raise exception 'You can only advertise your own products'; end if;
  if listing_row.status <> 'active' or listing_row.quantity_available <= 0 then
    raise exception 'Out-of-stock products cannot be advertised';
  end if;

  perform public.campy_wallet_pin_check(actor, p_pin);

  select id into shop_uuid
  from public.vendor_shops
  where owner_id = actor;
  if shop_uuid is null then raise exception 'Create your vendor shop first'; end if;

  -- Serialize slot checks so concurrent purchases cannot overbook either
  -- four-ad home surface.
  if p_include_spotlight then
    perform pg_advisory_xact_lock(4826101, 0);
  end if;
  if p_include_popup then
    perform pg_advisory_xact_lock(4826102, 0);
  end if;

  if p_include_spotlight and (
    select count(*)
    from public.ad_campaigns c
    join public.vendor_shops s on s.id = c.vendor_id
    left join public.listings l on l.id = c.listing_id
    where c.surface = 'spotlight'
      and c.status = 'active'
      and now() between coalesce(c.start_at, now()) and coalesce(c.end_at, 'infinity'::timestamptz)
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
      and now() between coalesce(c.start_at, now()) and coalesce(c.end_at, 'infinity'::timestamptz)
      and s.status <> 'suspended'
      and (c.listing_id is null or (l.status = 'active' and l.quantity_available > 0))
  ) >= 4 then
    raise exception 'There are already 4 active popup ads';
  end if;

  if exists (
    select 1
    from public.ad_campaigns
    where listing_id = p_listing_id
      and status = 'active'
      and now() between coalesce(start_at, now()) and coalesce(end_at, 'infinity'::timestamptz)
      and ((surface = 'spotlight' and p_include_spotlight)
        or (surface = 'popup' and p_include_popup))
  ) then
    raise exception 'This product already has an active ad in a selected placement';
  end if;

  total_price := spotlight_price + popup_price;
  if p_include_spotlight and p_include_popup then
    total_price := round(total_price * 0.95)::int;
  end if;

  perform public.campy_wallet_debit(
    actor,
    'advertising',
    total_price,
    case
      when p_include_spotlight and p_include_popup then
        '72-hour home top and popup product ads (5% bundle discount)'
      when p_include_popup then '72-hour popup product ad'
      else '72-hour home top product ad'
    end
  );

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
      'Sponsored product', 'View product', p_listing_id,
      image_path_value, starts_at, ends_at, spotlight_price,
      case spotlight_price
        when 2000 then 300
        when 1500 then 200
        else 100
      end,
      spotlight_price::text || '-ugx'
    )
    returning id into spotlight_campaign;
    first_campaign := spotlight_campaign;

    update public.listings
    set boosted_until = ends_at
    where id = p_listing_id;
  end if;

  if p_include_popup then
    insert into public.ad_campaigns (
      vendor_id, surface, status, title, body, cta_label, listing_id,
      image_path, start_at, end_at, budget_ugx, priority, campaign_tier
    ) values (
      shop_uuid, 'popup', 'active', listing_row.title,
      'Sponsored product', 'View product', p_listing_id,
      image_path_value, starts_at, ends_at, popup_price,
      1, '4000-ugx'
    )
    returning id into popup_campaign;
    first_campaign := coalesce(first_campaign, popup_campaign);
  end if;

  return first_campaign;
end;
$$;
revoke all on function public.advertise_listing(uuid, int, boolean, boolean, text) from public;
grant execute on function public.advertise_listing(uuid, int, boolean, boolean, text) to authenticated;
