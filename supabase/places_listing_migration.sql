-- Campy "community-built meetup locations" - Step 4 of 6: post integration.
-- Run after places_create_migration.sql.
--
-- Sellers/buyers attach a saved place plus a position chip and a short note to
-- their posts. The human-readable label is composed here so the feed keeps
-- showing a normal string in `pickup_location`.

-- --- Shared display helper -------------------------------------------------
create or replace function public.format_place_label(
  p_place_name text,
  p_position text,
  p_note text
)
returns text
language sql
immutable
set search_path = ''
as $$
  select nullif(btrim(
    coalesce(p_place_name, '')
    || case
         when coalesce(nullif(p_position, ''), 'at') = 'at' then ''
         else ' (' || replace(p_position, '_', ' ') || ')'
       end
    || case
         when nullif(btrim(coalesce(p_note, '')), '') is not null
           then ' — ' || btrim(p_note)
         else ''
       end
  ), '');
$$;
revoke all on function public.format_place_label(text, text, text) from public;
grant execute on function public.format_place_label(text, text, text) to authenticated;

-- --- create_listing: now records the structured place -----------------------
-- The old 13-argument signature is dropped so there is a single function.
drop function if exists public.create_listing(
  uuid, uuid, text, text, numeric, boolean, boolean, text, text,
  double precision, double precision, text, integer
);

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
  p_quantity integer,
  p_place_id uuid default null,
  p_place_position text default null,
  p_place_note text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  seller uuid := (select auth.uid());
  listing_uuid uuid;
  place_name text;
  place_lat double precision;
  place_lon double precision;
  label text;
begin
  if seller is null then raise exception 'Sign in before publishing'; end if;
  if p_quantity is null or p_quantity < 1 then raise exception 'Quantity must be at least one'; end if;
  if length(trim(coalesce(p_title, ''))) < 2 then raise exception 'Add a listing title'; end if;
  if not coalesce(p_is_free, false) and coalesce(p_price, -1) < 0 then
    raise exception 'Enter a valid UGX price or choose Free';
  end if;

  if p_place_id is not null then
    select pl.name, pl.latitude, pl.longitude
      into place_name, place_lat, place_lon
    from public.places pl
    where pl.id = p_place_id;
    if place_name is null then
      raise exception 'That meetup location no longer exists';
    end if;
    label := public.format_place_label(place_name, p_place_position, p_place_note);
  end if;

  insert into public.listings (
    seller_id, university_id, category_id, title, description, price,
    is_free, is_negotiable, item_condition, pickup_location,
    pickup_latitude, pickup_longitude, pickup_place_id,
    place_id, place_position, place_note,
    price_currency, quantity_available, status
  ) values (
    seller, p_university_id, p_category_id, trim(p_title),
    coalesce(p_description, ''), case when p_is_free then 0 else p_price end,
    coalesce(p_is_free, false), coalesce(p_is_negotiable, false),
    p_item_condition,
    coalesce(label, p_pickup_location),
    coalesce(place_lat, p_pickup_latitude), coalesce(place_lon, p_pickup_longitude),
    p_pickup_place_id,
    p_place_id, coalesce(nullif(p_place_position, ''), 'at'), nullif(btrim(coalesce(p_place_note, '')), ''),
    'UGX', p_quantity, 'active'
  ) returning id into listing_uuid;

  return listing_uuid;
end;
$$;
revoke all on function public.create_listing(
  uuid, uuid, text, text, numeric, boolean, boolean, text, text,
  double precision, double precision, text, integer, uuid, text, text
) from public;
grant execute on function public.create_listing(
  uuid, uuid, text, text, numeric, boolean, boolean, text, text,
  double precision, double precision, text, integer, uuid, text, text
) to authenticated;

-- --- create_wanted_post -----------------------------------------------------
create or replace function public.create_wanted_post(
  p_university_id uuid,
  p_category_id uuid,
  p_title text,
  p_description text,
  p_budget_min numeric,
  p_budget_max numeric,
  p_place_id uuid default null,
  p_place_position text default null,
  p_place_note text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  author uuid := (select auth.uid());
  post_uuid uuid;
begin
  if author is null then raise exception 'Sign in before posting a request'; end if;
  if length(trim(coalesce(p_title, ''))) < 2 then raise exception 'Add a short title'; end if;
  if coalesce(p_budget_min, 0) < 0 or coalesce(p_budget_max, 0) < 0 then
    raise exception 'Budget cannot be negative';
  end if;
  if p_budget_min is not null and p_budget_max is not null and p_budget_min > p_budget_max then
    raise exception 'Minimum budget cannot exceed the maximum';
  end if;

  insert into public.wanted_posts (
    user_id, university_id, category_id, title, description,
    budget_min, budget_max, status,
    place_id, place_position, place_note
  ) values (
    author, p_university_id, p_category_id, trim(p_title),
    coalesce(p_description, ''), p_budget_min, p_budget_max, 'open',
    p_place_id, coalesce(nullif(p_place_position, ''), 'at'),
    nullif(btrim(coalesce(p_place_note, '')), '')
  ) returning id into post_uuid;

  return post_uuid;
end;
$$;
revoke all on function public.create_wanted_post(
  uuid, uuid, text, text, numeric, numeric, uuid, text, text
) from public;
grant execute on function public.create_wanted_post(
  uuid, uuid, text, text, numeric, numeric, uuid, text, text
) to authenticated;
