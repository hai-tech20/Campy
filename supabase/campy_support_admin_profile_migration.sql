-- Configure the existing Campy admin as the Campy Support message identity.
-- Run after campy_support_inbox_migration.sql.

do $$
declare
  support_id constant uuid := '9462b4e7-f6a9-4b11-9863-6c1e48945e37';
begin
  if not exists (
    select 1 from public.profiles where id = support_id
  ) then
    raise exception 'The configured Campy Support profile does not exist';
  end if;

  if not exists (
    select 1 from public.admin_users where user_id = support_id
  ) then
    raise exception 'The configured Campy Support profile is not a Campy admin';
  end if;

  if exists (
    select 1
    from public.campy_support_account
    where singleton and user_id <> support_id
  ) then
    raise exception
      'A different Campy Support profile is already configured; review it before switching';
  end if;

  update public.profiles
  set name = 'Campy Support',
      is_system_account = true,
      is_verified = true
  where id = support_id;

  insert into public.campy_support_account (singleton, user_id)
  values (true, support_id)
  on conflict (singleton) do update
    set user_id = excluded.user_id;
end
$$;
