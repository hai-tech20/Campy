-- Final marketplace rules for Campy.
-- Run in Supabase SQL Editor after the existing migrations.

alter table public.ad_campaigns
  add column if not exists campaign_tier text;

-- Price and duration rules.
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
  start_time timestamptz := coalesce(p_start_at, now());
  end_time timestamptz;
  budget numeric := coalesce(p_budget_ugx, 0);
  priority_value integer := coalesce(p_priority, 0);
begin
  if actor is null then raise exception 'Sign in before creating a campaign'; end if;
  if p_surface is null or p_surface not in (
    'boost','banner','popup','featured_vendor','category_pin','promo_notification','spotlight'
  ) then
    raise exception 'Unknown ad surface: %', p_surface;
  end if;

  select id into shop_uuid from public.vendor_shops where owner_id = actor;
  if shop_uuid is null then raise exception 'Create your vendor shop first'; end if;

  if p_surface = 'popup' then
    budget := 4000;
    priority_value := 1;
  elsif p_surface = 'spotlight' then
    if budget = 2000 then priority_value := 300;
    elsif budget = 1500 then priority_value := 200;
    elsif budget = 1000 then priority_value := 100;
    else raise exception 'Spotlight ads cost UGX 2000, 1500 or 1000'; end if;
  elsif p_surface = 'banner' then
    priority_value := greatest(priority_value, 10);
  elsif p_surface = 'featured_vendor' then
    priority_value := greatest(priority_value, 1);
  end if;

  end_time := coalesce(p_end_at, start_time + interval '3 days');
  if end_time <= start_time then raise exception 'The campaign must end after it starts'; end if;

  if p_surface in ('spotlight','popup') then
    if (
      select count(*) from public.ad_campaigns
      where surface = p_surface
        and status in ('pending_review','active')
        and vendor_id = shop_uuid
    ) >= 4 then
      raise exception 'This ad surface already has 4 campaigns';
    end if;
  end if;

  insert into public.ad_campaigns (
    vendor_id, surface, status, target_university_id, target_category_id,
    title, body, cta_label, listing_id, image_path,
    start_at, end_at, budget_ugx, daily_cap_ugx, priority, campaign_tier
  ) values (
    shop_uuid, p_surface, 'pending_review', p_target_university_id, p_target_category_id,
    p_title, coalesce(p_body,''), p_cta_label, p_listing_id, p_image_path,
    start_time, end_time, budget, p_daily_cap_ugx, priority_value,
    case when p_surface = 'popup' then '4000-ugx'
         when p_surface = 'spotlight' then budget::text || '-ugx'
         else null end
  ) returning id into campaign_uuid;

  return campaign_uuid;
end;
$$;
revoke all on function public.create_ad_campaign(
  text,text,text,text,uuid,text,uuid,uuid,timestamptz,timestamptz,numeric,numeric,integer
) from public;
grant execute on function public.create_ad_campaign(
  text,text,text,text,uuid,text,uuid,uuid,timestamptz,timestamptz,numeric,numeric,integer
) to authenticated;

-- Cap public active ad delivery at four for rotating paid surfaces.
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
  where c.status='active'
    and now() between coalesce(c.start_at,now()) and coalesce(c.end_at,'infinity'::timestamptz)
    and c.surface=p_surface
    and (c.target_university_id is null or c.target_university_id=p_university_id)
    and (c.target_category_id is null or c.target_category_id=p_category_id)
    and s.status <> 'suspended'
  order by c.priority desc,c.created_at desc
  limit effective_limit;
end;
$$;
revoke all on function public.campy_active_ads(text,uuid,uuid,integer) from public;
grant execute on function public.campy_active_ads(text,uuid,uuid,integer) to anon, authenticated;

-- Per-product ratings.
create table if not exists public.listing_reviews (
  id uuid primary key default gen_random_uuid(),
  listing_id uuid not null references public.listings(id) on delete cascade,
  reviewer_id uuid not null references public.profiles(id) on delete cascade,
  reviewed_seller_id uuid not null references public.profiles(id) on delete cascade,
  stars smallint not null check (stars between 1 and 5),
  comment text check (comment is null or char_length(comment) <= 2000),
  created_at timestamptz not null default now(),
  unique (listing_id, reviewer_id)
);

alter table public.listings
  add column if not exists rating_avg numeric(3,2) not null default 0 check (rating_avg between 0 and 5),
  add column if not exists rating_count integer not null default 0 check (rating_count >= 0);

alter table public.vendor_shops
  add column if not exists rating_avg numeric(3,2) not null default 0 check (rating_avg between 0 and 5),
  add column if not exists rating_count integer not null default 0 check (rating_count >= 0);

alter table public.listing_reviews enable row level security;

drop policy if exists "Listing reviews readable" on public.listing_reviews;
create policy "Listing reviews readable" on public.listing_reviews
  for select to authenticated using (true);

drop policy if exists "Buyer reviews bought listing" on public.listing_reviews;
create policy "Buyer reviews bought listing" on public.listing_reviews
  for insert to authenticated with check (
    reviewer_id=(select auth.uid())
    and exists (
      select 1 from public.deals d
      where d.listing_id=listing_reviews.listing_id
        and d.buyer_id=(select auth.uid())
        and d.status='completed'
    )
  );

create or replace function public.refresh_listing_ratings()
returns trigger language plpgsql security definer set search_path='' as $$
declare
  seller_id_value uuid;
begin
  select seller_id into seller_id_value from public.listings
  where id=coalesce(new.listing_id, old.listing_id);

  update public.listings l
  set rating_avg=coalesce(r.average,0), rating_count=coalesce(r.total,0)
  from (
    select lr.listing_id, round(avg(lr.stars)::numeric,2) average, count(*)::int total
    from public.listing_reviews lr
    where lr.listing_id=coalesce(new.listing_id, old.listing_id)
    group by lr.listing_id
  ) r
  where l.id=r.listing_id;

  update public.listings
  set rating_avg=0, rating_count=0
  where id=coalesce(new.listing_id, old.listing_id)
    and not exists (
      select 1 from public.listing_reviews
      where listing_id=coalesce(new.listing_id, old.listing_id)
    );

  if seller_id_value is not null then
    update public.vendor_shops s
    set rating_avg=coalesce(r.average,0), rating_count=coalesce(r.total,0)
    from (
      select round(avg(lr.stars)::numeric,2) average, count(*)::int total
      from public.listing_reviews lr
      join public.listings l on l.id=lr.listing_id
      where l.seller_id=seller_id_value
    ) r
    where s.owner_id=seller_id_value;

    update public.vendor_shops s
    set rating_avg=0, rating_count=0
    where s.owner_id=seller_id_value
      and not exists (
        select 1
        from public.listing_reviews lr
        join public.listings l on l.id=lr.listing_id
        where l.seller_id=seller_id_value
      );
  end if;
  return coalesce(new,old);
end;
$$;
revoke all on function public.refresh_listing_ratings() from public;

drop trigger if exists listing_reviews_refresh on public.listing_reviews;
create trigger listing_reviews_refresh
after insert or update or delete on public.listing_reviews
for each row execute function public.refresh_listing_ratings();

-- One direct chat per participant pair already maintained by the direct-pair index.
-- No extra chat row is created for order acceptance here.
