-- Public usernames with database-enforced uniqueness and a 30-day change limit.
-- Run after registration_profiles_migration.sql and commerce_notifications_migration.sql.

alter table public.profiles
  add column if not exists username text,
  add column if not exists username_changed_at timestamptz;

update public.profiles
set username = 'user_' || substr(replace(id::text, '-', ''), 1, 12)
where username is null or btrim(username) = '';

alter table public.profiles
  alter column username set not null;

alter table public.profiles
  drop constraint if exists profiles_username_format_check;
alter table public.profiles
  add constraint profiles_username_format_check
  check (
    char_length(username) between 3 and 24
    and username = lower(username)
    and username ~ '^[a-z0-9]+([._][a-z0-9]+)*$'
  );

create unique index if not exists profiles_username_unique_idx
  on public.profiles (username);

revoke update on public.profiles from authenticated;
grant update (name, phone, photo_url, university_id, university_name,
              faculty, year_of_study, campus_area)
  on public.profiles to authenticated;

create or replace function public.profiles_assign_username()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  requested_username text;
begin
  if new.username is null or btrim(new.username) = '' then
    select lower(btrim(u.raw_user_meta_data ->> 'username'))
    into requested_username
    from auth.users u
    where u.id = new.id;

    if requested_username is null or requested_username = '' then
      new.username := 'user_' || substr(replace(new.id::text, '-', ''), 1, 12);
      new.username_changed_at := null;
    else
      new.username := requested_username;
      new.username_changed_at := now();
    end if;
  else
    new.username := lower(btrim(new.username));
  end if;

  return new;
end;
$$;
revoke all on function public.profiles_assign_username() from public;

drop trigger if exists profiles_assign_username on public.profiles;
create trigger profiles_assign_username
  before insert on public.profiles
  for each row execute function public.profiles_assign_username();

create or replace function public.profiles_enforce_username_cooldown()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.username is not distinct from old.username then
    return new;
  end if;

  if (select auth.uid()) is not null
    and (select auth.uid()) <> old.id then
    raise exception 'You can only change your own username';
  end if;

  if old.username_changed_at is not null
    and now() < old.username_changed_at + interval '30 days' then
    raise exception 'You can change your username once every 30 days';
  end if;

  new.username := lower(btrim(new.username));
  new.username_changed_at := now();
  return new;
end;
$$;
revoke all on function public.profiles_enforce_username_cooldown() from public;

drop trigger if exists profiles_enforce_username_cooldown on public.profiles;
create trigger profiles_enforce_username_cooldown
  before update of username on public.profiles
  for each row execute function public.profiles_enforce_username_cooldown();

create or replace function public.set_my_username(p_username text)
returns timestamptz
language plpgsql
security definer
set search_path = ''
as $$
declare
  actor uuid := (select auth.uid());
  normalized_username text := lower(btrim(coalesce(p_username, '')));
  changed_at timestamptz;
begin
  if actor is null then
    raise exception 'Sign in to choose a username';
  end if;
  if char_length(normalized_username) not between 3 and 24
    or normalized_username !~ '^[a-z0-9]+([._][a-z0-9]+)*$' then
    raise exception 'Use 3–24 lowercase letters, numbers, periods, or underscores';
  end if;

  update public.profiles
  set username = normalized_username
  where id = actor
  returning username_changed_at into changed_at;

  if not found then
    raise exception 'Profile not found';
  end if;
  return changed_at;
exception
  when unique_violation then
    raise exception 'That username is already taken';
end;
$$;
revoke all on function public.set_my_username(text) from public;
grant execute on function public.set_my_username(text) to authenticated;

create or replace view public.public_profiles with (security_invoker = false) as
  select id, name, photo_url, university_id, faculty, year_of_study,
         rating_avg, rating_count, created_at, is_verified, is_system_account,
         username
  from public.profiles;
grant select on public.public_profiles to authenticated;
