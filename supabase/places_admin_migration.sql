-- Campy "community-built meetup locations" - Step 6 of 6: admin tools.
-- Run after places_safety_migration.sql.
--
-- Moderation queue and actions for community places. Every function is a
-- security-definer RPC that first checks public.is_campy_admin(), so clients
-- never need insert/update rights on `places` itself.
--
--   admin_place_queue(limit, status)      -> review queue of places
--   admin_report_queue(limit)             -> open place_reports
--   admin_set_place_status(place, status) -> verify / hide / reset a place
--   admin_update_place(place, name, lat, lon, university)  -> fix a pin
--   admin_merge_places(source, target)    -> collapse a duplicate into target
--   admin_resolve_report(report, status)  -> close a report

-- ---------------------------------------------------------------------------
-- Shared guard
-- ---------------------------------------------------------------------------
create or replace function public.assert_campy_admin()
returns void
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if not (select public.is_campy_admin()) then
    raise exception 'Only Campy admins can moderate places';
  end if;
end;
$$;
revoke all on function public.assert_campy_admin() from public;
grant execute on function public.assert_campy_admin() to authenticated;

-- ---------------------------------------------------------------------------
-- Place review queue: newest places still needing a decision.
-- ---------------------------------------------------------------------------
create or replace function public.admin_place_queue(
  p_limit integer default 100,
  p_status text default 'unverified'
)
returns table (
  place_id uuid,
  name text,
  university_id uuid,
  university_name text,
  latitude double precision,
  longitude double precision,
  status text,
  use_count integer,
  report_count integer,
  created_at timestamptz,
  created_by_name text
)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  perform public.assert_campy_admin();

  return query
  select
    pl.id,
    pl.name,
    pl.university_id,
    u.name,
    pl.latitude,
    pl.longitude,
    pl.status,
    pl.use_count,
    pl.report_count,
    pl.created_at,
    pr.name
  from public.places pl
  join public.universities u on u.id = pl.university_id
  left join public.profiles pr on pr.id = pl.created_by
  where p_status is null or pl.status = p_status
  order by pl.report_count desc, pl.created_at desc
  limit greatest(1, least(coalesce(p_limit, 100), 500));
end;
$$;
revoke all on function public.admin_place_queue(integer, text) from public;
grant execute on function public.admin_place_queue(integer, text) to authenticated;

-- ---------------------------------------------------------------------------
-- Report queue: place_reports awaiting review.
-- ---------------------------------------------------------------------------
create or replace function public.admin_report_queue(p_limit integer default 100)
returns table (
  report_id uuid,
  place_id uuid,
  place_name text,
  university_id uuid,
  reason text,
  note text,
  status text,
  reporter_id uuid,
  created_at timestamptz
)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  perform public.assert_campy_admin();

  return query
  select
    r.id,
    r.place_id,
    pl.name,
    pl.university_id,
    r.reason,
    r.note,
    r.status,
    r.reporter_id,
    r.created_at
  from public.place_reports r
  join public.places pl on pl.id = r.place_id
  where r.status in ('open', 'reviewing')
  order by r.created_at desc
  limit greatest(1, least(coalesce(p_limit, 100), 500));
end;
$$;
revoke all on function public.admin_report_queue(integer) from public;
grant execute on function public.admin_report_queue(integer) to authenticated;

-- ---------------------------------------------------------------------------
-- Verify / hide / reset a single place.
-- ---------------------------------------------------------------------------
create or replace function public.admin_set_place_status(
  p_place_id uuid,
  p_status text
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform public.assert_campy_admin();

  if p_status not in ('unverified', 'verified', 'hidden') then
    raise exception 'Unknown place status: %', p_status;
  end if;

  update public.places
  set status = p_status,
      updated_at = now()
  where id = p_place_id;

  if not found then
    raise exception 'Place not found';
  end if;
end;
$$;
revoke all on function public.admin_set_place_status(uuid, text) from public;
grant execute on function public.admin_set_place_status(uuid, text) to authenticated;

-- ---------------------------------------------------------------------------
-- Fix a place's name, pin or university. Only the provided fields change.
-- ---------------------------------------------------------------------------
create or replace function public.admin_update_place(
  p_place_id uuid,
  p_name text default null,
  p_latitude double precision default null,
  p_longitude double precision default null,
  p_university_id uuid default null
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  clean_name text := nullif(btrim(coalesce(p_name, '')), '');
begin
  perform public.assert_campy_admin();

  if clean_name is not null and char_length(clean_name) not between 2 and 60 then
    raise exception 'Place names must be between 2 and 60 characters';
  end if;
  if p_latitude is not null and p_latitude not between -90 and 90 then
    raise exception 'Latitude is out of range';
  end if;
  if p_longitude is not null and p_longitude not between -180 and 180 then
    raise exception 'Longitude is out of range';
  end if;

  update public.places
  set name = coalesce(clean_name, name),
      latitude = coalesce(p_latitude, latitude),
      longitude = coalesce(p_longitude, longitude),
      university_id = coalesce(p_university_id, university_id),
      updated_at = now()
  where id = p_place_id;

  if not found then
    raise exception 'Place not found';
  end if;
end;
$$;
revoke all on function public.admin_update_place(uuid, text, double precision, double precision, uuid) from public;
grant execute on function public.admin_update_place(uuid, text, double precision, double precision, uuid) to authenticated;

-- ---------------------------------------------------------------------------
-- Merge a duplicate (source) into the surviving place (target):
--   * usages and reports move across (deduplicated),
--   * listings and wanted posts are repointed,
--   * the source name is kept as an alias so old searches still match,
--   * the source row is removed.
-- ---------------------------------------------------------------------------
create or replace function public.admin_merge_places(
  p_source_id uuid,
  p_target_id uuid
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  source_name text;
  source_aliases text[];
  source_use_count integer;
  source_report_count integer;
begin
  perform public.assert_campy_admin();

  if p_source_id = p_target_id then
    raise exception 'Pick two different places to merge';
  end if;

  select name, aliases, use_count, report_count
    into source_name, source_aliases, source_use_count, source_report_count
  from public.places where id = p_source_id;
  if source_name is null then
    raise exception 'Source place not found';
  end if;
  if not exists (select 1 from public.places where id = p_target_id) then
    raise exception 'Target place not found';
  end if;

  -- Move usages, summing counts on collision.
  insert into public.place_uses (place_id, user_id, use_count, first_used_at, last_used_at)
  select p_target_id, user_id, use_count, first_used_at, last_used_at
  from public.place_uses
  where place_id = p_source_id
  on conflict (place_id, user_id) do update
    set use_count = public.place_uses.use_count + excluded.use_count,
        first_used_at = least(public.place_uses.first_used_at, excluded.first_used_at),
        last_used_at = greatest(public.place_uses.last_used_at, excluded.last_used_at);
  delete from public.place_uses where place_id = p_source_id;

  -- Move reports, skipping ones the reporter already filed on the target.
  update public.place_reports r
  set place_id = p_target_id
  where r.place_id = p_source_id
    and not exists (
      select 1 from public.place_reports t
      where t.place_id = p_target_id
        and t.reporter_id = r.reporter_id
        and t.reason = r.reason
    );
  delete from public.place_reports where place_id = p_source_id;

  -- Repoint posts.
  update public.listings set place_id = p_target_id where place_id = p_source_id;
  update public.wanted_posts set place_id = p_target_id where place_id = p_source_id;

  -- Keep the old name searchable and fold the usage totals in.
  update public.places t
  set aliases = (
        select array_agg(distinct a)
        from unnest(t.aliases || source_name || coalesce(source_aliases, '{}'::text[])) as a
      ),
      use_count = t.use_count + source_use_count,
      report_count = t.report_count + source_report_count,
      updated_at = now()
  where t.id = p_target_id;

  delete from public.places where id = p_source_id;
end;
$$;
revoke all on function public.admin_merge_places(uuid, uuid) from public;
grant execute on function public.admin_merge_places(uuid, uuid) to authenticated;

-- ---------------------------------------------------------------------------
-- Close out a report.
-- ---------------------------------------------------------------------------
create or replace function public.admin_resolve_report(
  p_report_id uuid,
  p_status text
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  actor uuid := (select auth.uid());
begin
  perform public.assert_campy_admin();

  if p_status not in ('reviewing', 'actioned', 'dismissed') then
    raise exception 'Unknown report status: %', p_status;
  end if;

  update public.place_reports
  set status = p_status,
      reviewed_by = actor,
      reviewed_at = now()
  where id = p_report_id;

  if not found then
    raise exception 'Report not found';
  end if;
end;
$$;
revoke all on function public.admin_resolve_report(uuid, text) from public;
grant execute on function public.admin_resolve_report(uuid, text) to authenticated;
