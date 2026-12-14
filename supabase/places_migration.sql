-- Campy "community-built meetup locations" schema.
-- Run after schema.sql, university_directory_migration.sql, and
-- commerce_notifications_migration.sql.
--
-- Step 1 of 6: schema and migrations only. Search ranking, the create-place
-- flow, safety rules, and admin tooling are added by later steps, but every
-- column, index, and config key they need is created here.

-- Trigram/fuzzy matching for place suggestions.
create extension if not exists pg_trgm;

-- ---------------------------------------------------------------------------
-- Configurable safety thresholds (read by later steps, editable without a deploy)
-- ---------------------------------------------------------------------------
create table if not exists public.app_config (
  key text primary key,
  value text not null,
  updated_at timestamptz not null default now()
);

insert into public.app_config (key, value) values
  ('place_max_radius_km', '3'),           -- max distance of a new pin from its university
  ('place_max_per_user_per_day', '5'),    -- new places a normal account may create per day
  ('place_max_per_user_first_day', '2'),  -- stricter limit for accounts under the age below
  ('place_new_account_hours', '24'),      -- how long an account is treated as "new"
  ('place_verify_distinct_users', '3'),   -- distinct users needed to auto-verify a place
  ('place_flag_report_threshold', '3'),   -- reports that flag a place for admin review
  ('place_duplicate_similarity', '0.55')  -- trigram similarity that triggers "Did you mean"
on conflict (key) do nothing;

-- ---------------------------------------------------------------------------
-- Banned-word list (checked by the create-place function in step 5)
-- ---------------------------------------------------------------------------
create table if not exists public.place_banned_words (
  word text primary key
);

insert into public.place_banned_words (word) values
  ('fuck'), ('shit'), ('bitch'), ('asshole'), ('bastard'), ('cunt'),
  ('dick'), ('pussy'), ('nigger'), ('whore'), ('slut'), ('rape'), ('porn')
on conflict (word) do nothing;

-- ---------------------------------------------------------------------------
-- Name normalization: lowercase, trim, strip punctuation, collapse spaces.
-- Shared by the trigger below and by the search function in step 2.
-- ---------------------------------------------------------------------------
create or replace function public.normalize_place_name(p_name text)
returns text
language sql
immutable
strict
parallel safe
set search_path = ''
as $$
  select btrim(regexp_replace(lower(btrim(p_name)), '[^a-z0-9]+', ' ', 'g'));
$$;
revoke all on function public.normalize_place_name(text) from public;
grant execute on function public.normalize_place_name(text) to authenticated;

-- ---------------------------------------------------------------------------
-- places: student-saved meetup locations, per university
-- ---------------------------------------------------------------------------
create table if not exists public.places (
  id uuid primary key default gen_random_uuid(),
  university_id uuid not null references public.universities(id) on delete cascade,
  name text not null check (char_length(btrim(name)) between 2 and 60),
  normalized_name text not null,
  aliases text[] not null default '{}'::text[],
  latitude double precision not null check (latitude between -90 and 90),
  longitude double precision not null check (longitude between -180 and 180),
  status text not null default 'unverified'
    check (status in ('unverified', 'verified', 'hidden')),
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  use_count integer not null default 0 check (use_count >= 0),
  report_count integer not null default 0 check (report_count >= 0)
);

create or replace function public.set_place_normalized_name()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  new.normalized_name := public.normalize_place_name(new.name);
  return new;
end;
$$;
revoke all on function public.set_place_normalized_name() from public;

drop trigger if exists places_set_normalized_name on public.places;
create trigger places_set_normalized_name
  before insert or update of name on public.places
  for each row execute function public.set_place_normalized_name();

drop trigger if exists places_set_updated_at on public.places;
create trigger places_set_updated_at before update on public.places
  for each row execute function public.set_updated_at();

-- One place per normalized name per university. Aliases (from admin merges)
-- are what let "North Hall" and "Northern Hall" collapse to a single record.
create unique index if not exists places_university_normalized_idx
  on public.places (university_id, normalized_name);
create index if not exists places_name_trgm_idx
  on public.places using gin (normalized_name gin_trgm_ops);
create index if not exists places_aliases_idx
  on public.places using gin (aliases);
create index if not exists places_suggestion_idx
  on public.places (university_id, status, use_count desc);

-- ---------------------------------------------------------------------------
-- place_uses: one row per (place, user). Drives use_count and auto-verification.
-- ---------------------------------------------------------------------------
create table if not exists public.place_uses (
  place_id uuid not null references public.places(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  use_count integer not null default 1 check (use_count >= 1),
  first_used_at timestamptz not null default now(),
  last_used_at timestamptz not null default now(),
  primary key (place_id, user_id)
);
create index if not exists place_uses_place_idx on public.place_uses (place_id);
create index if not exists place_uses_user_idx on public.place_uses (user_id, last_used_at desc);

-- ---------------------------------------------------------------------------
-- place_reports: "Report place" / "Pin is wrong" feedback
-- ---------------------------------------------------------------------------
create table if not exists public.place_reports (
  id uuid primary key default gen_random_uuid(),
  place_id uuid not null references public.places(id) on delete cascade,
  reporter_id uuid not null references public.profiles(id) on delete cascade,
  reason text not null default 'pin_wrong'
    check (reason in ('pin_wrong', 'wrong_name', 'duplicate', 'inappropriate', 'closed', 'other')),
  note text check (note is null or char_length(note) <= 500),
  status text not null default 'open'
    check (status in ('open', 'reviewing', 'actioned', 'dismissed')),
  reviewed_by uuid references public.profiles(id) on delete set null,
  reviewed_at timestamptz,
  created_at timestamptz not null default now(),
  unique (place_id, reporter_id, reason)
);
create index if not exists place_reports_place_idx
  on public.place_reports (place_id, status);
create index if not exists place_reports_queue_idx
  on public.place_reports (status, created_at desc);

-- ---------------------------------------------------------------------------
-- Location fields on listings and wanted_posts.
-- The place name lives in public.places; position + note stay on the post.
-- ---------------------------------------------------------------------------
alter table public.listings
  add column if not exists place_id uuid references public.places(id) on delete set null,
  add column if not exists place_position text not null default 'at'
    check (place_position in ('at', 'behind', 'in_front_of', 'next_to', 'near')),
  add column if not exists place_note text
    check (place_note is null or char_length(place_note) <= 100);

alter table public.wanted_posts
  add column if not exists place_id uuid references public.places(id) on delete set null,
  add column if not exists place_position text not null default 'at'
    check (place_position in ('at', 'behind', 'in_front_of', 'next_to', 'near')),
  add column if not exists place_note text
    check (place_note is null or char_length(place_note) <= 100);

create index if not exists listings_place_idx
  on public.listings (place_id) where place_id is not null;
create index if not exists wanted_posts_place_idx
  on public.wanted_posts (place_id) where place_id is not null;

-- ---------------------------------------------------------------------------
-- Row Level Security. All writes go through security-definer RPCs (later steps),
-- so authenticated clients get SELECT only on the shared tables.
-- ---------------------------------------------------------------------------
alter table public.places enable row level security;
alter table public.place_uses enable row level security;
alter table public.place_reports enable row level security;
alter table public.app_config enable row level security;
alter table public.place_banned_words enable row level security;

revoke all on public.places from authenticated;
grant select on public.places to authenticated;

revoke all on public.place_uses from authenticated;
grant select on public.place_uses to authenticated;

revoke all on public.place_reports from authenticated;
grant select on public.place_reports to authenticated;
grant insert (place_id, reporter_id, reason, note) on public.place_reports to authenticated;
grant update (status, reviewed_by, reviewed_at) on public.place_reports to authenticated;

revoke all on public.app_config from authenticated;
grant select on public.app_config to authenticated;

revoke all on public.place_banned_words from authenticated;

drop policy if exists "Visible places are readable" on public.places;
create policy "Visible places are readable" on public.places
  for select to authenticated using (
    status <> 'hidden'
    or created_by = (select auth.uid())
    or (select public.is_campy_admin())
  );

drop policy if exists "Users read their own place uses" on public.place_uses;
create policy "Users read their own place uses" on public.place_uses
  for select to authenticated using (user_id = (select auth.uid()));

drop policy if exists "Users submit place reports as themselves" on public.place_reports;
create policy "Users submit place reports as themselves" on public.place_reports
  for insert to authenticated with check (reporter_id = (select auth.uid()));

drop policy if exists "Users and admins read place reports" on public.place_reports;
create policy "Users and admins read place reports" on public.place_reports
  for select to authenticated using (
    reporter_id = (select auth.uid()) or (select public.is_campy_admin())
  );

drop policy if exists "Admins review place reports" on public.place_reports;
create policy "Admins review place reports" on public.place_reports
  for update to authenticated using ((select public.is_campy_admin()))
  with check ((select public.is_campy_admin()));

drop policy if exists "App config is readable" on public.app_config;
create policy "App config is readable" on public.app_config
  for select to authenticated using (true);

-- ---------------------------------------------------------------------------
-- Realtime: keep each device's cached place list in sync in the background.
-- ---------------------------------------------------------------------------
do $$
begin
  if not exists (
    select 1 from pg_publication_tables
    where pubname = 'supabase_realtime'
      and schemaname = 'public'
      and tablename = 'places'
  ) then
    execute 'alter publication supabase_realtime add table public.places';
  end if;
exception when undefined_object then
  raise notice 'Enable the supabase_realtime publication in Supabase.';
end;
$$;
