-- Campy registration profile fields.
-- Run after places_admin_migration.sql (or any time after schema.sql).
--
-- Collects the extra details required at sign-up: date of birth, course,
-- the student/vendor account type, and legal acceptance timestamps. Also
-- teaches handle_new_user() to copy values passed in the signUp metadata so
-- the profile is populated the moment an account is created.

alter table public.profiles
  add column if not exists date_of_birth date,
  add column if not exists course text,
  add column if not exists account_type text,
  add column if not exists account_type_selected_at timestamptz,
  add column if not exists accepted_terms_at timestamptz,
  add column if not exists accepted_privacy_at timestamptz;

-- Constraints, added once so re-runs stay safe.
do $do$
begin
  if not exists (
    select 1 from pg_constraint
    where conname = 'profiles_account_type_check'
      and conrelid = 'public.profiles'::regclass
  ) then
    alter table public.profiles
      add constraint profiles_account_type_check
      check (account_type is null or account_type in ('student', 'vendor'));
  end if;

  if not exists (
    select 1 from pg_constraint
    where conname = 'profiles_date_of_birth_check'
      and conrelid = 'public.profiles'::regclass
  ) then
    alter table public.profiles
      add constraint profiles_date_of_birth_check
      check (date_of_birth is null or date_of_birth >= date '1900-01-01');
  end if;
end $do$;

-- Let members edit their own new fields (phone is already granted).
grant update (date_of_birth, course, account_type, accepted_terms_at, accepted_privacy_at)
  on public.profiles to authenticated;

-- --- Stamp account_type_selected_at when a type is first chosen -------------
create or replace function public.profiles_stamp_account_type()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if new.account_type is not null and new.account_type_selected_at is null then
    new.account_type_selected_at := now();
  end if;
  return new;
end;
$$;

drop trigger if exists profiles_stamp_account_type on public.profiles;
create trigger profiles_stamp_account_type
  before insert or update on public.profiles
  for each row execute function public.profiles_stamp_account_type();

-- --- handle_new_user: copy sign-up metadata into the profile ----------------
create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  meta jsonb := coalesce(new.raw_user_meta_data, '{}'::jsonb);
  phone_value text := nullif(btrim(coalesce(meta ->> 'phone', '')), '');
  course_value text := nullif(btrim(coalesce(meta ->> 'course', '')), '');
  account_value text := nullif(btrim(coalesce(meta ->> 'account_type', '')), '');
  accepted_value boolean := (meta ->> 'accepted_legal')::boolean is true;
  dob_text text := nullif(btrim(coalesce(meta ->> 'date_of_birth', '')), '');
  dob_value date := dob_text::date;
begin
  if account_value is not null and account_value not in ('student', 'vendor') then
    account_value := null;
  end if;

  insert into public.profiles (
    id, name, phone, date_of_birth, course, account_type,
    account_type_selected_at, accepted_terms_at, accepted_privacy_at
  ) values (
    new.id,
    coalesce(
      nullif(btrim(meta ->> 'name'), ''),
      nullif(btrim(meta ->> 'full_name'), ''),
      nullif(split_part(coalesce(new.email, ''), '@', 1), ''),
      'Campus member'
    ),
    phone_value,
    dob_value,
    course_value,
    account_value,
    case when account_value is not null then now() end,
    case when accepted_value then now() end,
    case when accepted_value then now() end
  )
  on conflict (id) do nothing;

  return new;
end;
$$;
revoke all on function public.handle_new_user() from public;

-- --- Let clients finish registration when sign-up metadata is unavailable ---
-- (e.g. email-confirmation flows, or a Google sign-up missing a field).
create or replace function public.complete_registration(
  p_date_of_birth date default null,
  p_course text default null,
  p_phone text default null,
  p_account_type text default null,
  p_accepted_legal boolean default false
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  actor uuid := (select auth.uid());
begin
  if actor is null then raise exception 'Sign in to complete your registration'; end if;
  if p_account_type is not null and p_account_type not in ('student', 'vendor') then
    raise exception 'Choose a valid account type';
  end if;
  if p_date_of_birth is not null and p_date_of_birth > current_date then
    raise exception 'Date of birth cannot be in the future';
  end if;

  update public.profiles
  set date_of_birth = coalesce(p_date_of_birth, date_of_birth),
      course = coalesce(nullif(btrim(coalesce(p_course, '')), ''), course),
      phone = coalesce(nullif(btrim(coalesce(p_phone, '')), ''), phone),
      account_type = coalesce(p_account_type, account_type),
      accepted_terms_at = case when p_accepted_legal then coalesce(accepted_terms_at, now()) else accepted_terms_at end,
      accepted_privacy_at = case when p_accepted_legal then coalesce(accepted_privacy_at, now()) else accepted_privacy_at end,
      updated_at = now()
  where id = actor;
end;
$$;
revoke all on function public.complete_registration(date, text, text, text, boolean) from public;
grant execute on function public.complete_registration(date, text, text, text, boolean) to authenticated;

create or replace function public.set_account_type(p_account_type text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  actor uuid := (select auth.uid());
begin
  if actor is null then raise exception 'Sign in first'; end if;
  if p_account_type not in ('student', 'vendor') then
    raise exception 'Choose a valid account type';
  end if;

  update public.profiles
  set account_type = p_account_type,
      updated_at = now()
  where id = actor;
end;
$$;
revoke all on function public.set_account_type(text) from public;
grant execute on function public.set_account_type(text) to authenticated;
