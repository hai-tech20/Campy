-- Complete notification coverage for Campy (app closed / phone locked).
-- Run after gig_notification_kinds_migration.sql and push_webhook_migration.sql.
--
-- Every notification is inserted into public.notifications, which automatically
-- queues a native push through deliver_push_on_notification() -> push-notify.

-- 1. Allow promotional discount alerts in the notification kind allowlist.
alter table public.notifications drop constraint if exists notifications_kind_check;
alter table public.notifications add constraint notifications_kind_check
  check (kind in (
    'new_listing', 'purchase_request', 'order_accepted', 'order_rejected',
    'new_message', 'campy_announcement', 'tutor_available',
    'order_completed', 'review_received',
    'new_wanted', 'welcome', 'campy_official_message',
    'event_sold', 'event_ticket', 'event_reminder',
    'wallet_deposit', 'wallet_withdrawal', 'wallet_transfer', 'wallet_received',
    'wallet_payment', 'wanted_comment',
    'mention_post', 'mention_comment', 'mention_message',
    'gig_application', 'gig_selected',
    'promo_discount'
  ));

-- 2. Promotions / discounts on a listing notify nearby members once per
--    discount change (guarded against duplicate triggers from the same value).
create or replace function public.notify_audience_of_listing_promo()
returns trigger language plpgsql security definer set search_path = ''
as $$
declare
  price_label text;
  discount integer := coalesce(new.promo_discount_percent, 0);
begin
  if new.status <> 'active' or new.quantity_available < 1 then
    return new;
  end if;
  if discount < 1 or discount = coalesce(old.promo_discount_percent, 0) then
    return new;
  end if;
  if new.is_free or coalesce(new.price, 0) <= 0 then
    return new;
  end if;

  price_label := public.format_ugx(
    public.campy_listing_unit_price(new.price, new.is_free, discount)
  );

  insert into public.notifications
    (recipient_id, sender_id, kind, title, body, listing_id, data)
  select p.id, new.seller_id, 'promo_discount',
    discount::text || '% off near you',
    new.title || ' · Now ' || price_label,
    new.id,
    jsonb_build_object(
      'listing_id', new.id,
      'discount_percent', discount,
      'price_ugx', public.campy_listing_unit_price(
        new.price, new.is_free, discount
      ),
      'currency', 'UGX',
      'seller_id', new.seller_id,
      'university_id', new.university_id,
      'pickup_location', new.pickup_location,
      'path', 'listing/' || new.id::text
    )
  from public.profiles p
  left join public.universities u on u.id = p.university_id
  where p.id <> new.seller_id
    and p.listing_alerts_enabled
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
revoke all on function public.notify_audience_of_listing_promo() from public;
drop trigger if exists listings_notify_promo_discount on public.listings;
create trigger listings_notify_promo_discount
  after update of promo_discount_percent on public.listings
  for each row execute function public.notify_audience_of_listing_promo();

-- 3. Promotional ad campaigns (spotlight / popup) notify nearby members once
--    when the campaign goes live, with a straight path to the listing.
create or replace function public.notify_audience_of_promo_campaign()
returns trigger language plpgsql security definer set search_path = ''
as $$
declare
  listing_row public.listings%rowtype;
  price_label text;
begin
  if new.status <> 'active' or new.listing_id is null
     or new.surface not in (
       'promo_notification', 'popup', 'banner', 'featured_vendor'
     )
     or (tg_op = 'UPDATE' and old.status = 'active') then
    return new;
  end if;

  select * into listing_row
  from public.listings
  where id = new.listing_id and status = 'active' and quantity_available > 0;
  if not found then return new; end if;

  price_label := case
    when listing_row.is_free or coalesce(listing_row.price, 0) = 0 then 'Free'
    else public.format_ugx(public.campy_listing_unit_price(
      listing_row.price, listing_row.is_free,
      listing_row.promo_discount_percent
    )) end;

  insert into public.notifications
    (recipient_id, sender_id, kind, title, body, listing_id, data)
  select p.id, listing_row.seller_id, 'promo_discount',
    'Promotion near you',
    listing_row.title || ' · ' ||
      case when coalesce(listing_row.promo_discount_percent, 0) > 0
        then listing_row.promo_discount_percent::text || '% off · ' || price_label
        else price_label end,
    listing_row.id,
    jsonb_build_object(
      'listing_id', listing_row.id,
      'campaign_id', new.id,
      'discount_percent', coalesce(listing_row.promo_discount_percent, 0),
      'price_ugx', public.campy_listing_unit_price(
        listing_row.price, listing_row.is_free,
        listing_row.promo_discount_percent
      ),
      'currency', 'UGX',
      'seller_id', listing_row.seller_id,
      'university_id', listing_row.university_id,
      'pickup_location', listing_row.pickup_location,
      'path', 'listing/' || listing_row.id::text
    )
  from public.profiles p
  left join public.universities u on u.id = p.university_id
  where p.id <> listing_row.seller_id
    and p.listing_alerts_enabled
    and not public.is_blocked_between(p.id, listing_row.seller_id)
    and (
      (listing_row.university_id is not null and p.university_id = listing_row.university_id)
      or (listing_row.pickup_location is not null and p.campus_area is not null
          and lower(trim(p.campus_area)) = lower(trim(listing_row.pickup_location)))
      or (listing_row.pickup_latitude is not null and listing_row.pickup_longitude is not null
          and u.latitude is not null and u.longitude is not null
          and public.distance_km(u.latitude, u.longitude,
            listing_row.pickup_latitude, listing_row.pickup_longitude) <= p.nearby_radius_km)
    )
    and not exists (
      select 1 from public.notifications n
      where n.kind = 'promo_discount'
        and n.listing_id = listing_row.id
        and n.data ->> 'campaign_id' = new.id::text
        and n.created_at > now() - interval '7 days'
    );
  return new;
end;
$$;
revoke all on function public.notify_audience_of_promo_campaign() from public;
drop trigger if exists ad_campaigns_notify_promo on public.ad_campaigns;
create trigger ad_campaigns_notify_promo
  after insert or update of status on public.ad_campaigns
  for each row execute function public.notify_audience_of_promo_campaign();

-- 4. Wanted posts / gigs reach nearby members by campus area or radius too,
--    not just members of the exact same university.
create or replace function public.notify_audience_of_new_wanted()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  author_name text;
begin
  if new.user_id is null then return new; end if;

  begin
    select coalesce(nullif(btrim(p.name), ''), 'Someone') into author_name
    from public.profiles p
    where p.id = new.user_id;

    insert into public.notifications
      (recipient_id, sender_id, kind, title, body, data)
    select p.id, new.user_id, 'new_wanted',
      coalesce(author_name, 'Someone') || ' is in need of ' || new.title,
      left(coalesce(new.description, ''), 1000),
      jsonb_build_object(
        'wanted_post_id', new.id,
        'university_id', new.university_id,
        'author_id', new.user_id,
        'path', 'wanted/' || new.id::text
      )
    from public.profiles p
    left join public.universities u on u.id = p.university_id
    left join public.places pl on pl.id = new.place_id
    where p.id <> new.user_id
      and not public.is_blocked_between(p.id, new.user_id)
      and coalesce(p.listing_alerts_enabled, true)
      and (
        (coalesce(pl.university_id, new.university_id) is not null
          and p.university_id = coalesce(pl.university_id, new.university_id))
        or (p.campus_area is not null and pl.name is not null
            and lower(trim(p.campus_area)) = lower(trim(pl.name)))
        or (pl.latitude is not null and pl.longitude is not null
            and u.latitude is not null and u.longitude is not null
            and public.distance_km(u.latitude, u.longitude,
              pl.latitude, pl.longitude) <= p.nearby_radius_km)
      );
  exception when others then
    raise warning 'wanted_posts notification could not be queued: %', sqlerrm;
  end;

  return new;
end;
$$;
revoke all on function public.notify_audience_of_new_wanted() from public;
drop trigger if exists wanted_posts_notify_nearby_users on public.wanted_posts;
create trigger wanted_posts_notify_nearby_users after insert on public.wanted_posts
  for each row execute function public.notify_audience_of_new_wanted();
