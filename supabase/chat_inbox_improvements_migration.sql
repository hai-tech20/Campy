-- Consolidate each member pair into one direct thread and track Campy Official reads.
-- Run after commerce_notifications_migration.sql, push_welcome_wanted_migration.sql,
-- chat_vendor_account_fixes_migration.sql, and campy_official_inbox_migration.sql.

do $$
declare
  member_pair record;
  direct_conversation_id uuid;
begin
  for member_pair in
    select least(participant_a, participant_b) as participant_a,
           greatest(participant_a, participant_b) as participant_b
    from public.conversations
    group by 1, 2
  loop
    select id
    into direct_conversation_id
    from public.conversations
    where listing_id is null
      and wanted_post_id is null
      and least(participant_a, participant_b) = member_pair.participant_a
      and greatest(participant_a, participant_b) = member_pair.participant_b
    limit 1;

    if direct_conversation_id is null then
      insert into public.conversations (participant_a, participant_b)
      values (member_pair.participant_a, member_pair.participant_b)
      returning id into direct_conversation_id;
    end if;

    update public.notifications
    set conversation_id = direct_conversation_id
    where conversation_id in (
      select id
      from public.conversations
      where least(participant_a, participant_b) = member_pair.participant_a
        and greatest(participant_a, participant_b) = member_pair.participant_b
    )
      and conversation_id <> direct_conversation_id;

    update public.messages
    set conversation_id = direct_conversation_id
    where conversation_id in (
      select id
      from public.conversations
      where least(participant_a, participant_b) = member_pair.participant_a
        and greatest(participant_a, participant_b) = member_pair.participant_b
    )
      and conversation_id <> direct_conversation_id;

    delete from public.conversations
    where least(participant_a, participant_b) = member_pair.participant_a
      and greatest(participant_a, participant_b) = member_pair.participant_b
      and id <> direct_conversation_id;
  end loop;
end
$$;

create table if not exists public.campy_official_reads (
  user_id uuid primary key references public.profiles(id) on delete cascade,
  last_read_at timestamptz not null default now()
);

alter table public.campy_official_reads enable row level security;
revoke all on public.campy_official_reads from public, anon;
grant select on public.campy_official_reads to authenticated;
grant insert (user_id, last_read_at), update (last_read_at)
  on public.campy_official_reads to authenticated;

drop policy if exists "Members read their Campy Official read marker"
  on public.campy_official_reads;
create policy "Members read their Campy Official read marker"
  on public.campy_official_reads
  for select to authenticated
  using (user_id = (select auth.uid()));

drop policy if exists "Members insert their Campy Official read marker"
  on public.campy_official_reads;
create policy "Members insert their Campy Official read marker"
  on public.campy_official_reads
  for insert to authenticated
  with check (user_id = (select auth.uid()));

drop policy if exists "Members update their Campy Official read marker"
  on public.campy_official_reads;
create policy "Members update their Campy Official read marker"
  on public.campy_official_reads
  for update to authenticated
  using (user_id = (select auth.uid()))
  with check (user_id = (select auth.uid()));

create or replace function public.mark_campy_official_read()
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  actor uuid := (select auth.uid());
begin
  if actor is null then
    raise exception 'Sign in to mark Campy Official messages as read';
  end if;
  insert into public.campy_official_reads (user_id, last_read_at)
  values (actor, now())
  on conflict (user_id) do update
  set last_read_at = excluded.last_read_at;
end;
$$;
revoke all on function public.mark_campy_official_read() from public;
grant execute on function public.mark_campy_official_read() to authenticated;

create or replace function public.campy_official_unread_count()
returns bigint
language plpgsql
security definer
set search_path = ''
as $$
declare
  actor uuid := (select auth.uid());
  last_read timestamptz;
  unread_count bigint;
begin
  if actor is null then
    return 0;
  end if;

  insert into public.campy_official_reads (user_id, last_read_at)
  values (actor, now())
  on conflict (user_id) do nothing;

  select r.last_read_at
  into last_read
  from public.campy_official_reads r
  where r.user_id = actor;

  select count(*)
  into unread_count
  from public.campy_official_messages m
  where m.sender_id <> actor
    and m.created_at > last_read
    and not public.is_blocked_between(actor, m.sender_id);

  return unread_count;
end;
$$;
revoke all on function public.campy_official_unread_count() from public;
grant execute on function public.campy_official_unread_count() to authenticated;
