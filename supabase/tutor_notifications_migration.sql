-- Campy tutor notifications.
-- Run after registration_profiles_migration.sql.
--
-- Adds a `tutor_course` to listings so a listing in the Tutoring category can
-- carry the course being offered. When such a listing is created, every member
-- studying the same course (at the same university) is notified.

alter table public.listings
  add column if not exists tutor_course text;

do $do$
begin
  if not exists (
    select 1 from pg_constraint
    where conname = 'listings_tutor_course_check'
      and conrelid = 'public.listings'::regclass
  ) then
    alter table public.listings
      add constraint listings_tutor_course_check
      check (tutor_course is null or char_length(btrim(tutor_course)) between 2 and 120);
  end if;
end $do$;

create index if not exists listings_tutor_course_idx
  on public.listings (lower(btrim(tutor_course)))
  where tutor_course is not null;

-- --- Allow the new notification kind ---------------------------------------
alter table public.notifications drop constraint if exists notifications_kind_check;
alter table public.notifications add constraint notifications_kind_check
  check (kind in (
    'new_listing', 'purchase_request', 'order_accepted', 'order_rejected',
    'new_message', 'campy_announcement', 'tutor_available'
  ));

-- --- create_listing: now also records tutor_course and notifies peers ------
-- Replace the 16-argument version with a 17-argument version.
drop function if exists public.create_listing(
  uuid, uuid, text, text, numeric, boolean, boolean, text, text,
  double precision, double precision, text, integer, uuid, text, text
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
  p_place_note text default null,
  p_tutor_course text default null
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
  tutor_course_value text := nullif(btrim(coalesce(p_tutor_course, '')), '');
begin
  if seller is null then raise exception 'Sign in before publishing'; end if;
  if p_quantity is null or p_quantity < 1 then raise exception 'Quantity must be at least one'; end if;
  if length(trim(coalesce(p_title, ''))) < 2 then raise exception 'Add a listing title'; end if;
  if not coalesce(p_is_free, false) and coalesce(p_price, -1) < 0 then
    raise exception 'Enter a valid UGX price or choose Free';
  end if;
  if tutor_course_value is not null and char_length(tutor_course_value) < 2 then
    raise exception 'Add the course you tutor';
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
    price_currency, quantity_available, status, tutor_course
  ) values (
    seller, p_university_id, p_category_id, trim(p_title),
    coalesce(p_description, ''), case when p_is_free then 0 else p_price end,
    coalesce(p_is_free, false), coalesce(p_is_negotiable, false),
    p_item_condition,
    coalesce(label, p_pickup_location),
    coalesce(place_lat, p_pickup_latitude), coalesce(place_lon, p_pickup_longitude),
    p_pickup_place_id,
    p_place_id, coalesce(nullif(p_place_position, ''), 'at'), nullif(btrim(coalesce(p_place_note, '')), ''),
    'UGX', p_quantity, 'active', tutor_course_value
  ) returning id into listing_uuid;

  -- Notify members studying the same course at the same university.
  if tutor_course_value is not null then
    insert into public.notifications (
      recipient_id, sender_id, kind, title, body, listing_id
    )
    select
      p.id,
      seller,
      'tutor_available',
      'New tutor for ' || tutor_course_value,
      'A tutor for your course just listed on Campy. Tap to view the listing.',
      listing_uuid
    from public.profiles p
    where p.id <> seller
      and p.course is not null
      and lower(btrim(p.course)) = lower(tutor_course_value)
      and (p_university_id is null or p.university_id = p_university_id);
  end if;

  return listing_uuid;
end;
$$;
revoke all on function public.create_listing(
  uuid, uuid, text, text, numeric, boolean, boolean, text, text,
  double precision, double precision, text, integer, uuid, text, text, text
) from public;
grant execute on function public.create_listing(
  uuid, uuid, text, text, numeric, boolean, boolean, text, text,
  double precision, double precision, text, integer, uuid, text, text, text
) to authenticated;
