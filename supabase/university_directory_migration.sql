-- Run after schema.sql to add directory metadata and location fields.
-- University names remain optional/free text on profiles.

alter table public.universities
  add column if not exists slug text,
  add column if not exists abbreviation text,
  add column if not exists domain text,
  add column if not exists district text,
  add column if not exists logo_path text,
  add column if not exists directory_source text;

create unique index if not exists universities_slug_unique_idx
  on public.universities (slug)
  where slug is not null;

alter table public.profiles
  add column if not exists university_name text;

revoke update on public.profiles from authenticated;
grant update (name, phone, photo_url, university_id, university_name,
              faculty, year_of_study, campus_area)
  on public.profiles to authenticated;

alter table public.listings
  add column if not exists pickup_latitude double precision
    check (pickup_latitude between -90 and 90),
  add column if not exists pickup_longitude double precision
    check (pickup_longitude between -180 and 180),
  add column if not exists pickup_place_id text;

revoke insert on public.listings from authenticated;
grant insert (seller_id, university_id, category_id, title, description, price,
              is_free, is_negotiable, item_condition, pickup_location, status,
              pickup_latitude, pickup_longitude, pickup_place_id)
  on public.listings to authenticated;
revoke update on public.listings from authenticated;
grant update (university_id, category_id, title, description, price, is_free,
              is_negotiable, item_condition, pickup_location, status,
              pickup_latitude, pickup_longitude, pickup_place_id)
  on public.listings to authenticated;

create or replace function public.distance_km(
  origin_latitude double precision,
  origin_longitude double precision,
  destination_latitude double precision,
  destination_longitude double precision
)
returns double precision
language sql
immutable
strict
parallel safe
set search_path = ''
as $$
  select 6371.0088 * 2 * asin(sqrt(least(
    1.0::double precision,
    power(sin(radians(destination_latitude - origin_latitude) / 2), 2)
      + cos(radians(origin_latitude))
      * cos(radians(destination_latitude))
      * power(sin(radians(destination_longitude - origin_longitude) / 2), 2)
  )));
$$;

create index if not exists universities_coordinates_idx
  on public.universities (latitude, longitude)
  where latitude is not null and longitude is not null;

create index if not exists listings_pickup_coordinates_idx
  on public.listings (pickup_latitude, pickup_longitude)
  where pickup_latitude is not null and pickup_longitude is not null;