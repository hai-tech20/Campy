-- Campy "community-built meetup locations" - Step 2 of 6: search & suggestions.
-- Run after places_migration.sql.
--
-- Two read-only RPCs:
--   * search_places(query)  -> ranked suggestions from our own saved places
--                              (own university first, then nearby universities).
--   * similar_places(name)  -> near-duplicates, used for the "Did you mean" prompt.
-- No Google Places / Autocomplete is used anywhere.
--
-- pg_trgm location varies by project (Supabase usually puts it in `extensions`,
-- some setups leave it in `public`). SQL-function bodies are resolved against
-- the function's OWN pinned search_path, so calling `similarity(...)` by bare
-- name is fragile and produced:
--   "function similarity(text, text) does not exist".
-- Fix: detect the extension's real schema once, expose a schema-qualified
-- wrapper `public.campy_similarity` in `public`, and have the RPCs call that.

create extension if not exists pg_trgm;

do $do$
declare
  ext_schema text;
begin
  select n.nspname
    into ext_schema
    from pg_extension e
    join pg_namespace n on n.oid = e.extnamespace
   where e.extname = 'pg_trgm';

  if ext_schema is null then
    raise exception
      'pg_trgm is not installed. Enable it under Database > Extensions first.';
  end if;

  -- Wrapper is fully schema-qualified at creation time, so it never depends on
  -- search_path. Distinct name avoids colliding with the extension's own object.
  execute format(
    $fmt$
      create or replace function public.campy_similarity(text, text)
      returns real
      language sql
      immutable
      strict
      parallel safe
      set search_path = ''
      as $fn$ select %I.similarity($1, $2) $fn$;
    $fmt$,
    ext_schema
  );
end
$do$;

revoke all on function public.campy_similarity(text, text) from public;
grant execute on function public.campy_similarity(text, text) to authenticated;

-- ---------------------------------------------------------------------------
-- search_places
--   Ranking: own university > nearby universities, then prefix match, then
--   fuzzy similarity, then verified status, then use_count.
-- ---------------------------------------------------------------------------
create or replace function public.search_places(
  p_query text,
  p_limit integer default 5,
  p_university_id uuid default null,
  p_nearby_limit integer default 3
)
returns table (
  place_id uuid,
  university_id uuid,
  university_name text,
  name text,
  latitude double precision,
  longitude double precision,
  status text,
  use_count integer,
  similarity real,
  is_own_university boolean,
  match_kind text
)
language sql
stable
security definer
set search_path = 'public'
as $$
  with me as (
    select coalesce(p_university_id, pr.university_id) as university_id
    from public.profiles pr
    where pr.id = (select auth.uid())
  ),
  q as (
    select nullif(public.normalize_place_name(p_query), '') as norm
  ),
  own as (
    select u.id, u.name, u.latitude, u.longitude
    from public.universities u
    join me on me.university_id = u.id
  ),
  nearby as (
    select u.id,
           u.name,
           u.latitude,
           u.longitude,
           public.distance_km(own.latitude, own.longitude, u.latitude, u.longitude) as dist
    from public.universities u
    cross join own
    where u.id <> own.id
      and u.is_active
      and u.latitude is not null and u.longitude is not null
      and own.latitude is not null and own.longitude is not null
    order by dist
    limit greatest(p_nearby_limit, 0)
  ),
  scope as (
    select id, name, latitude, longitude, true as is_own from own
    union all
    select id, name, latitude, longitude, false from nearby
  ),
  candidates as (
    select
      pl.id as place_id,
      pl.university_id,
      s.name as university_name,
      pl.name,
      pl.latitude,
      pl.longitude,
      pl.status,
      pl.use_count,
      s.is_own as is_own_university,
      (
        pl.normalized_name like q.norm || '%'
        or exists (
          select 1 from unnest(pl.aliases) a
          where public.normalize_place_name(a) like q.norm || '%'
        )
      ) as is_prefix,
      greatest(
        public.campy_similarity(pl.normalized_name, q.norm),
        coalesce(
          (select max(public.campy_similarity(public.normalize_place_name(a), q.norm))
           from unnest(pl.aliases) a),
          0::real
        )
      ) as sim
    from scope s
    join public.places pl on pl.university_id = s.id
    cross join q
    where q.norm is not null
      and pl.status <> 'hidden'
  )
  select
    place_id,
    university_id,
    university_name,
    name,
    latitude,
    longitude,
    status,
    use_count,
    sim as similarity,
    is_own_university,
    case when is_prefix then 'prefix' else 'fuzzy' end as match_kind
  from candidates
  where is_prefix or sim >= 0.30
  order by
    is_own_university desc,
    is_prefix desc,
    sim desc,
    (status = 'verified') desc,
    use_count desc,
    name asc
  limit greatest(p_limit, 1);
$$;
revoke all on function public.search_places(text, integer, uuid, integer) from public;
grant execute on function public.search_places(text, integer, uuid, integer) to authenticated;

-- ---------------------------------------------------------------------------
-- similar_places: near-duplicates within one university, for "Did you mean".
-- Threshold comes from app_config.place_duplicate_similarity.
-- ---------------------------------------------------------------------------
create or replace function public.similar_places(
  p_name text,
  p_university_id uuid default null,
  p_limit integer default 3
)
returns table (
  place_id uuid,
  name text,
  similarity real
)
language sql
stable
security definer
set search_path = 'public'
as $$
  with me as (
    select coalesce(p_university_id, pr.university_id) as university_id
    from public.profiles pr
    where pr.id = (select auth.uid())
  ),
  q as (
    select public.normalize_place_name(p_name) as norm
  ),
  thr as (
    select coalesce(
      (select value::real from public.app_config where key = 'place_duplicate_similarity'),
      0.55::real
    ) as t
  )
  select
    pl.id as place_id,
    pl.name,
    public.campy_similarity(pl.normalized_name, q.norm) as similarity
  from public.places pl
  join me on me.university_id = pl.university_id
  cross join q
  cross join thr
  where q.norm <> ''
    and pl.status <> 'hidden'
    and public.campy_similarity(pl.normalized_name, q.norm) >= thr.t
  order by similarity desc, pl.use_count desc
  limit greatest(p_limit, 1);
$$;
revoke all on function public.similar_places(text, uuid, integer) from public;
grant execute on function public.similar_places(text, uuid, integer) to authenticated;
