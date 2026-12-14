-- Campy "community-built meetup locations" - Step 3 of 6: create-place flow.
-- Run after places_search_migration.sql.
--
-- Writes are funnelled through security-definer RPCs so `places` stays
-- client read-only. (Rate limits, banned words and the radius check are layered
-- on in Step 5; this file gets the flow working end to end.)
--
--   create_place(name, university_id, latitude, longitude) -> uuid
--       Saves a new place as `unverified` with created_by = auth.uid().
--       Idempotent: if the normalized name already exists for that university
--       the existing id is returned instead of raising a unique violation.
--
--   record_place_use(place_id) -> integer
--       Records that the current user used a place and returns its use_count.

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
  place_uuid uuid;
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

create or replace function public.record_place_use(p_place_id uuid)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  actor uuid := (select auth.uid());
  total integer;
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

  return coalesce(total, 0);
end;
$$;
revoke all on function public.record_place_use(uuid) from public;
grant execute on function public.record_place_use(uuid) to authenticated;
