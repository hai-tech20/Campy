-- Seller-controlled listing discounts and live promotion analytics.
-- Run after wallet_payments_migration.sql and chat_vendor_account_fixes_migration.sql.

alter table public.listings
  add column if not exists promo_discount_percent smallint;

alter table public.listings
  drop constraint if exists listings_promo_discount_percent_check;
alter table public.listings
  add constraint listings_promo_discount_percent_check
  check (
    promo_discount_percent is null
    or promo_discount_percent between 1 and 100
  );

create or replace function public.set_listing_promotion(
  p_listing_id uuid,
  p_discount_percent integer
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  actor uuid := (select auth.uid());
  listing_row public.listings%rowtype;
begin
  if actor is null then raise exception 'Sign in before changing a product promotion'; end if;
  if p_discount_percent is not null
     and p_discount_percent not between 1 and 100 then
    raise exception 'Discount must be between 1 and 100 percent';
  end if;

  select * into listing_row
  from public.listings
  where id = p_listing_id
  for update;
  if not found then raise exception 'Product not found'; end if;
  if listing_row.seller_id <> actor then
    raise exception 'You can only change promotions on your own products';
  end if;
  if p_discount_percent is not null and listing_row.is_free then
    raise exception 'Free products cannot have an additional discount';
  end if;

  update public.listings
  set promo_discount_percent = p_discount_percent
  where id = p_listing_id;
end;
$$;
revoke all on function public.set_listing_promotion(uuid, integer) from public;
grant execute on function public.set_listing_promotion(uuid, integer) to authenticated;

create or replace function public.campy_listing_unit_price(
  p_price numeric,
  p_is_free boolean,
  p_discount_percent integer
)
returns numeric
language sql
immutable
set search_path = ''
as $$
  select case
    when coalesce(p_is_free, false) then 0
    else round(
      coalesce(p_price, 0)
      * (100 - coalesce(p_discount_percent, 0))
      / 100,
      0
    )
  end;
$$;
revoke all on function public.campy_listing_unit_price(numeric, boolean, integer) from public;

-- Always buy at the stored sale price, not the regular price sent by a client.
create or replace function public.purchase_listing_wallet(
  p_listing_id uuid,
  p_quantity integer,
  p_pin text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  buyer uuid := (select auth.uid());
  listing_row public.listings%rowtype;
  deal_uuid uuid;
  unit_price numeric;
  total numeric;
begin
  if buyer is null then raise exception 'Sign in before placing an order'; end if;
  if p_quantity is null or p_quantity < 1 then raise exception 'Quantity must be at least one'; end if;

  select * into listing_row
  from public.listings
  where id = p_listing_id
  for update;
  if not found or listing_row.status <> 'active' then
    raise exception 'This listing is no longer available';
  end if;
  if listing_row.seller_id = buyer then raise exception 'You cannot order your own listing'; end if;
  if listing_row.quantity_available < p_quantity then
    raise exception 'Only % units remain', listing_row.quantity_available;
  end if;
  if public.is_blocked_between(buyer, listing_row.seller_id) then
    raise exception 'This transaction is unavailable';
  end if;

  perform public.campy_wallet_pin_check(buyer, p_pin);
  unit_price := public.campy_listing_unit_price(
    listing_row.price,
    listing_row.is_free,
    listing_row.promo_discount_percent
  );
  total := unit_price * p_quantity;
  if total > 0 then
    perform public.campy_wallet_debit(
      buyer, 'product', total, 'Payment · ' || listing_row.title
    );
  end if;

  update public.listings
  set quantity_available = quantity_available - p_quantity,
      status = case when quantity_available - p_quantity = 0 then 'sold' else status end,
      sold_at = case when quantity_available - p_quantity = 0 then now() else sold_at end,
      archive_after = case
        when quantity_available - p_quantity = 0
          then now() + interval '24 hours'
        else archive_after
      end
  where id = p_listing_id;

  insert into public.deals (
    listing_id, buyer_id, seller_id, quantity, unit_price_ugx, status,
    buyer_confirmed_at, payment_method, paid_amount_ugx, paid_at
  ) values (
    listing_row.id, buyer, listing_row.seller_id, p_quantity, unit_price,
    'pending', now(), 'wallet', total, now()
  )
  returning id into deal_uuid;

  insert into public.notifications (
    recipient_id, sender_id, kind, title, body, listing_id, deal_id, data
  ) values (
    listing_row.seller_id, buyer, 'purchase_request', 'New paid order',
    p_quantity::text || ' × ' || listing_row.title || ' · Paid '
      || public.format_ugx(total) || ' to Campy',
    listing_row.id, deal_uuid,
    jsonb_build_object(
      'deal_id', deal_uuid,
      'listing_id', listing_row.id,
      'quantity', p_quantity,
      'price_ugx', total,
      'paid', true,
      'currency', 'UGX'
    )
  );
  return deal_uuid;
end;
$$;
revoke all on function public.purchase_listing_wallet(uuid, integer, text) from public;
grant execute on function public.purchase_listing_wallet(uuid, integer, text) to authenticated;

create or replace function public.purchase_listing_momo(
  p_listing_id uuid,
  p_quantity integer,
  p_phone text,
  p_ref text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  buyer uuid := (select auth.uid());
  listing_row public.listings%rowtype;
  deal_uuid uuid;
  unit_price numeric;
  total numeric;
begin
  if buyer is null then raise exception 'Sign in before placing an order'; end if;
  if p_quantity is null or p_quantity < 1 then raise exception 'Quantity must be at least one'; end if;

  select * into listing_row
  from public.listings
  where id = p_listing_id
  for update;
  if not found or listing_row.status <> 'active' then
    raise exception 'This listing is no longer available';
  end if;
  if listing_row.seller_id = buyer then raise exception 'You cannot order your own listing'; end if;
  if listing_row.quantity_available < p_quantity then
    raise exception 'Only % units remain', listing_row.quantity_available;
  end if;
  if public.is_blocked_between(buyer, listing_row.seller_id) then
    raise exception 'This transaction is unavailable';
  end if;

  unit_price := public.campy_listing_unit_price(
    listing_row.price,
    listing_row.is_free,
    listing_row.promo_discount_percent
  );
  total := unit_price * p_quantity;

  update public.listings
  set quantity_available = quantity_available - p_quantity,
      status = case when quantity_available - p_quantity = 0 then 'sold' else status end,
      sold_at = case when quantity_available - p_quantity = 0 then now() else sold_at end,
      archive_after = case
        when quantity_available - p_quantity = 0
          then now() + interval '24 hours'
        else archive_after
      end
  where id = p_listing_id;

  insert into public.deals (
    listing_id, buyer_id, seller_id, quantity, unit_price_ugx, status,
    buyer_confirmed_at, payment_method, paid_amount_ugx, paid_at
  ) values (
    listing_row.id, buyer, listing_row.seller_id, p_quantity, unit_price,
    'pending', now(), 'mobile_money', total, now()
  )
  returning id into deal_uuid;

  insert into public.notifications (
    recipient_id, sender_id, kind, title, body, listing_id, deal_id, data
  ) values (
    listing_row.seller_id, buyer, 'purchase_request', 'New paid order',
    p_quantity::text || ' × ' || listing_row.title || ' · Paid '
      || public.format_ugx(total) || ' by mobile money',
    listing_row.id, deal_uuid,
    jsonb_build_object(
      'deal_id', deal_uuid,
      'listing_id', listing_row.id,
      'quantity', p_quantity,
      'price_ugx', total,
      'paid', true,
      'phone', coalesce(p_phone, ''),
      'currency', 'UGX'
    )
  );
  return deal_uuid;
end;
$$;
revoke all on function public.purchase_listing_momo(uuid, integer, text, text) from public;
grant execute on function public.purchase_listing_momo(uuid, integer, text, text) to authenticated;

create or replace function public.create_purchase_request(
  p_listing_id uuid,
  p_quantity integer default 1
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  buyer uuid := (select auth.uid());
  listing_row public.listings%rowtype;
  deal_uuid uuid;
  conversation_uuid uuid;
  unit_price numeric;
begin
  if buyer is null then raise exception 'Sign in before placing an order'; end if;
  if p_quantity is null or p_quantity < 1 then raise exception 'Quantity must be at least one'; end if;

  select * into listing_row
  from public.listings
  where id = p_listing_id
  for update;
  if not found or listing_row.status <> 'active' then
    raise exception 'This listing is no longer available';
  end if;
  if listing_row.seller_id = buyer then raise exception 'You cannot order your own listing'; end if;
  if listing_row.quantity_available < p_quantity then
    raise exception 'Only % units remain', listing_row.quantity_available;
  end if;
  if public.is_blocked_between(buyer, listing_row.seller_id) then
    raise exception 'This transaction is unavailable';
  end if;

  unit_price := public.campy_listing_unit_price(
    listing_row.price,
    listing_row.is_free,
    listing_row.promo_discount_percent
  );

  update public.listings
  set quantity_available = quantity_available - p_quantity,
      status = case when quantity_available - p_quantity = 0 then 'sold' else status end,
      sold_at = case when quantity_available - p_quantity = 0 then now() else sold_at end,
      archive_after = case
        when quantity_available - p_quantity = 0
          then now() + interval '24 hours'
        else archive_after
      end
  where id = p_listing_id;

  insert into public.deals (
    listing_id, buyer_id, seller_id, quantity, unit_price_ugx,
    status, buyer_confirmed_at
  ) values (
    listing_row.id, buyer, listing_row.seller_id, p_quantity,
    unit_price, 'pending', now()
  )
  returning id into deal_uuid;

  select id into conversation_uuid
  from public.conversations
  where listing_id is null and wanted_post_id is null
    and ((participant_a = buyer and participant_b = listing_row.seller_id)
      or (participant_a = listing_row.seller_id and participant_b = buyer))
  limit 1;

  if conversation_uuid is null then
    insert into public.conversations (participant_a, participant_b)
    values (buyer, listing_row.seller_id)
    on conflict do nothing
    returning id into conversation_uuid;

    if conversation_uuid is null then
      select id into conversation_uuid
      from public.conversations
      where listing_id is null and wanted_post_id is null
        and ((participant_a = buyer and participant_b = listing_row.seller_id)
          or (participant_a = listing_row.seller_id and participant_b = buyer))
      limit 1;
    end if;
  end if;

  insert into public.messages (conversation_id, sender_id, kind, deal_id, body)
  values (
    conversation_uuid,
    buyer,
    'order_request',
    deal_uuid,
    p_quantity::text || ' × ' || listing_row.title || ' · ' ||
      case when unit_price = 0 then 'Free'
           else public.format_ugx(unit_price) end
  );

  return deal_uuid;
end;
$$;
revoke all on function public.create_purchase_request(uuid, integer) from public;
grant execute on function public.create_purchase_request(uuid, integer) to authenticated;

create or replace function public.vendor_campaign_activity(p_hours integer default 24)
returns table (
  bucket timestamptz,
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
  window_hours integer := greatest(1, least(coalesce(p_hours, 24), 168));
begin
  if actor is null then raise exception 'Sign in to view promotion analytics'; end if;

  return query
  with time_buckets as (
    select generate_series(
      date_trunc('hour', now()) - ((window_hours - 1) * interval '1 hour'),
      date_trunc('hour', now()),
      interval '1 hour'
    ) as bucket
  ),
  event_counts as (
    select
      date_trunc('hour', e.created_at) as bucket,
      count(*) filter (where e.kind = 'impression')::bigint as impressions,
      count(*) filter (where e.kind = 'click')::bigint as clicks
    from public.ad_events e
    join public.ad_campaigns c on c.id = e.campaign_id
    join public.vendor_shops s on s.id = c.vendor_id
    where s.owner_id = actor
      and e.created_at >= now() - (window_hours * interval '1 hour')
    group by date_trunc('hour', e.created_at)
  )
  select
    b.bucket,
    coalesce(ec.impressions, 0),
    coalesce(ec.clicks, 0)
  from time_buckets b
  left join event_counts ec on ec.bucket = b.bucket
  order by b.bucket;
end;
$$;
revoke all on function public.vendor_campaign_activity(integer) from public;
grant execute on function public.vendor_campaign_activity(integer) to authenticated;

-- Product-linked popup ads should continue directly to the purchase flow.
update public.ad_campaigns
set cta_label = 'Buy now'
where surface = 'popup'
  and listing_id is not null
  and cta_label is distinct from 'Buy now';

create or replace function public.set_product_popup_cta()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if new.surface = 'popup' and new.listing_id is not null then
    new.cta_label := 'Buy now';
  end if;
  return new;
end;
$$;
revoke all on function public.set_product_popup_cta() from public;

drop trigger if exists ad_campaign_product_popup_cta on public.ad_campaigns;
create trigger ad_campaign_product_popup_cta
  before insert or update of surface, listing_id, cta_label
  on public.ad_campaigns
  for each row execute function public.set_product_popup_cta();
