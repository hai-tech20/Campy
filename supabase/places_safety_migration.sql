-- Campy "community-built meetup locations" - Step 5 of 6: safety rules.
-- Run after places_create_migration.sql.
--
-- Hardens the create-place flow (and adds reporting):
--   * banned words and length/name checks
--   * per-day creation limits (stricter for brand-new accounts)
--   * a max radius from the university centre so pins stay on campus
--   * auto-verification once enough distinct users have used a place
--   * report_place(), feeding the Step 6 admin queue
-- Every threshold is read from public.app_config, so it is tunable without a
-- deploy.

create or replace function public.app_config_num(p_key text, p_default numeric)
returns numeric
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce((select value::numeric from public.app_config where key = p_key), p_default);
$$;
revoke all on function public.app_config_num(text, numeric) from public;

-- ---------------------------------------------------------------------------
-- create_place: now with banned-word, rate-limit and radius enforcement.
-- ---------------------------------------------------------------------------
create or replace function public.create_place(
  p_name text,
  p_university_id uuid,
  p_latitude double precision,
  p_longitude double precision
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  actor uuid := (select auth.uid());
  clean_name text := btrim(coalesce(p_name, ''));
  normalized text;
  existing_id uuid;
  place_uuid uuid;
  created_today integer;
  account_hours numeric;
  daily_limit numeric;
  max_radius numeric;
  uni_name text;
  uni_lat double precision;
  uni_lon double precision;
begin
  if actor is null then
    raise exception 'Sign in before adding a place';
  end if;
  if char_length(clean_name) < 2 or char_length(clean_name) > 60 then
    raise exception 'Place names must be between 2 and 60 characters';
  end if;
  if p_university_id is null then
    raise exception 'Choose your university first';
  end if;
  if p_latitude is null or p_longitude is null
     or p_latitude not between -90 and 90
     or p_longitude not between -180 and 180 then
    raise exception 'Drop a pin to set the place location';
  end if;

  normalized := public.normalize_place_name(clean_name);

  -- Reusing an existing place never counts against the daily limit.
  select pl.id into existing_id
  from public.places pl
  where pl.university_id = p_university_id
    and pl.normalized_name = normalized
  limit 1;
  if existing_id is not null then
    return existing_id;
  end if;

  if exists (
    select 1
    from unnest(string_to_array(normalized, ' ')) as w
    where w in (select word from public.place_banned_words)
  ) then
    raise exception 'That name is not allowed. Please choose another.';
  end if;

  select count(*) into created_today
  from public.places
  where created_by = actor
    and created_at > now() - interval '24 hours';

  select coalesce(extract(epoch from (now() - created_at)) / 3600.0, 0)
    into account_hours
  from public.profiles
  where id = actor;

  if account_hours < public.app_config_num('place_new_account_hours', 24) then
    daily_limit := public.app_config_num('place_max_per_user_first_day', 2);
  else
    daily_limit := public.app_config_num('place_max_per_user_per_day', 5);
  end if;

  if created_today >= daily_limit then
    raise exception 'You have reached today''s limit for new places. Try again later.';
  end if;

  select u.name, u.latitude, u.longitude
    into uni_name, uni_lat, uni_lon
  from public.universities u
  where u.id = p_university_id;

  max_radius := public.app_config_num('place_max_radius_km', 3);
  if uni_lat is not null and uni_lon is not null
     and public.distance_km(uni_lat, uni_lon, p_latitude, p_longitude) > max_radius then
    raise exception 'That pin is more than % km from %. Move it closer to campus.',
      round(max_radius), coalesce(uni_name, 'your university');
  end if;

  insert into public.places (
    university_id, name, latitude, longitude, status, created_by
  ) values (
    p_university_id, clean_name, p_latitude, p_longitude, 'unverified', actor
  )
  on conflict (university_id, normalized_name) do update
    set updated_at = now()
  returning id into place_uuid;

  return place_uuid;
end;
$$;
revoke all on function public.create_place(text, uuid, double precision, double precision) from public;
grant execute on function public.create_place(text, uuid, double precision, double precision) to authenticated;

-- ---------------------------------------------------------------------------
-- record_place_use: bumps usage and auto-verifies at the distinct-user threshold.
-- ---------------------------------------------------------------------------
create or replace function public.record_place_use(p_place_id uuid)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  actor uuid := (select auth.uid());
  total integer;
  distinct_users integer;
begin
  if actor is null then
    raise exception 'Sign in before using a place';
  end if;

  insert into public.place_uses (place_id, user_id)
  values (p_place_id, actor)
  on conflict (place_id, user_id) do update
    set use_count = public.place_uses.use_count + 1,
        last_used_at = now();

  update public.places
  set use_count = use_count + 1
  where id = p_place_id
  returning use_count into total;

  select count(*) into distinct_users
  from public.place_uses
  where place_id = p_place_id;

  if distinct_users >= public.app_config_num('place_verify_distinct_users', 3) then
    update public.places
    set status = 'verified'
    where id = p_place_id and status = 'unverified';
  end if;

  return coalesce(total, 0);
end;
$$;
revoke all on function public.record_place_use(uuid) from public;
grant execute on function public.record_place_use(uuid) to authenticated;

-- ---------------------------------------------------------------------------
-- report_place: user feedback; flags the place for admin review past threshold.
-- ---------------------------------------------------------------------------
create or replace function public.report_place(
  p_place_id uuid,
  p_reason text,
  p_note text default null
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  actor uuid := (select auth.uid());
  inserted integer;
  total_reports integer;
begin
  if actor is null then
    raise exception 'Sign in before reporting a place';
  end if;

  insert into public.place_reports (place_id, reporter_id, reason, note)
  values (p_place_id, actor, coalesce(p_reason, 'pin_wrong'), nullif(btrim(p_note), ''))
  on conflict (place_id, reporter_id, reason) do nothing;
  get diagnostics inserted = row_count;

  if inserted = 0 then
    return;
  end if;

  update public.places
  set report_count = report_count + 1
  where id = p_place_id
  returning report_count into total_reports;

  if total_reports >= public.app_config_num('place_flag_report_threshold', 3) then
    update public.places
    set status = 'unverified'
    where id = p_place_id and status = 'verified';
  end if;
end;
$$;
revoke all on function public.report_place(uuid, text, text) from public;
grant execute on function public.report_place(uuid, text, text) to authenticated;
