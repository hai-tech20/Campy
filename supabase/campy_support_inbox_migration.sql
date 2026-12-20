-- Dedicated, verified Campy Support identity for one-way member messages.
-- Run after admin_platform_migration.sql and push_welcome_wanted_migration.sql.

create table if not exists public.campy_support_account (
  singleton boolean primary key default true check (singleton),
  user_id uuid not null unique references public.profiles(id),
  created_at timestamptz not null default now()
);
alter table public.campy_support_account enable row level security;
revoke all on public.campy_support_account from public, anon, authenticated;

do $$
declare
  support_id uuid;
begin
  select p.id
    into support_id
    from public.profiles p
   where p.is_system_account
   order by p.created_at, p.id
   limit 1;

  if support_id is null then
    raise notice 'No system account exists yet; Campy Support must be configured before admin messages can be sent.';
  else
    update public.profiles
       set is_system_account = false
     where is_system_account and id <> support_id;

    update public.profiles
       set name = 'Campy Support',
           is_system_account = true,
           is_verified = true
     where id = support_id;

    insert into public.campy_support_account (singleton, user_id)
    values (true, support_id)
    on conflict (singleton) do update
      set user_id = excluded.user_id;
  end if;
end
$$;

create or replace function public.is_campy_support_account(p_user_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
      from public.campy_support_account s
     where s.singleton and s.user_id = p_user_id
  );
$$;
revoke all on function public.is_campy_support_account(uuid) from public, anon;
grant execute on function public.is_campy_support_account(uuid) to authenticated;

create or replace function public.keep_campy_support_identity()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if public.is_campy_support_account(old.id) then
    new.name := 'Campy Support';
    new.is_system_account := true;
    new.is_verified := true;
  end if;
  return new;
end;
$$;
revoke all on function public.keep_campy_support_identity() from public;
drop trigger if exists profiles_keep_campy_support_identity on public.profiles;
create trigger profiles_keep_campy_support_identity
  before update of name, is_system_account, is_verified on public.profiles
  for each row execute function public.keep_campy_support_identity();

drop policy if exists "Users start linked conversations" on public.conversations;
create policy "Users start linked conversations" on public.conversations
  for insert to authenticated with check (
    participant_a = (select auth.uid())
    and participant_b <> (select auth.uid())
    and not public.is_campy_support_account(participant_b)
    and not public.is_blocked_between((select auth.uid()), participant_b)
    and (
      exists (
        select 1 from public.listings l
        where l.id = listing_id and l.seller_id = participant_b
      )
      or exists (
        select 1 from public.wanted_posts w
        where w.id = wanted_post_id and w.user_id = participant_b
      )
    )
  );

drop policy if exists "Participants send messages as themselves" on public.messages;
create policy "Participants send messages as themselves" on public.messages
  for insert to authenticated with check (
    sender_id = (select auth.uid())
    and exists (
      select 1 from public.conversations c
      where c.id = conversation_id
        and (select auth.uid()) in (c.participant_a, c.participant_b)
        and not public.is_campy_support_account(
          case
            when c.participant_a = (select auth.uid()) then c.participant_b
            else c.participant_a
          end
        )
        and not public.is_blocked_between(
          (select auth.uid()),
          case
            when c.participant_a = (select auth.uid()) then c.participant_b
            else c.participant_a
          end
        )
    )
  );

create or replace function public.notify_conversation_peer()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  conversation_row public.conversations%rowtype;
  peer_id uuid;
  support_message boolean;
begin
  select * into conversation_row
    from public.conversations
   where id = new.conversation_id;
  if not found then return new; end if;

  peer_id := case
    when conversation_row.participant_a = new.sender_id
      then conversation_row.participant_b
    else conversation_row.participant_a
  end;
  support_message := public.is_campy_support_account(new.sender_id);

  insert into public.notifications
    (recipient_id, sender_id, kind, title, body, conversation_id, data)
  values (
    peer_id,
    new.sender_id,
    'new_message',
    case when support_message then 'Campy Support' else 'New message' end,
    coalesce(nullif(new.body, ''), 'Photo message'),
    conversation_row.id,
    jsonb_build_object(
      'conversation_id', conversation_row.id,
      'message_id', new.id,
      'support', support_message
    )
  );
  return new;
end;
$$;
revoke all on function public.notify_conversation_peer() from public;

create or replace function public.admin_message_member(
  p_recipient uuid,
  p_body text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  actor uuid := (select auth.uid());
  support_id uuid;
  conversation_uuid uuid;
begin
  if not (select public.is_campy_admin()) then
    raise exception 'Only Campy admins can message members';
  end if;
  if p_recipient is null then raise exception 'Choose a recipient'; end if;
  if p_body is null or length(btrim(p_body)) < 1 then
    raise exception 'Write a message';
  end if;
  if length(p_body) > 5000 then raise exception 'Message is too long'; end if;

  select s.user_id into support_id
    from public.campy_support_account s
   where s.singleton;
  if support_id is null then
    raise exception 'Campy Support is not configured; set up its system profile first';
  end if;
  if p_recipient = support_id then
    raise exception 'Campy Support cannot message itself';
  end if;

  select c.id into conversation_uuid
    from public.conversations c
   where c.listing_id is null
     and c.wanted_post_id is null
     and (
       (c.participant_a = support_id and c.participant_b = p_recipient)
       or (c.participant_a = p_recipient and c.participant_b = support_id)
     )
   limit 1;

  if conversation_uuid is null then
    insert into public.conversations (participant_a, participant_b)
    values (support_id, p_recipient)
    returning id into conversation_uuid;
  end if;

  insert into public.messages (conversation_id, sender_id, body)
  values (conversation_uuid, support_id, btrim(p_body));

  return conversation_uuid;
end;
$$;
revoke all on function public.admin_message_member(uuid, text) from public;
grant execute on function public.admin_message_member(uuid, text) to authenticated;

create or replace function public.send_official_message(
  p_recipient uuid,
  p_body text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  actor uuid := (select auth.uid());
  conversation_uuid uuid;
begin
  if actor is null then raise exception 'Sign in to send a Support message'; end if;
  if not public.is_campy_support_account(actor) then
    raise exception 'Only Campy Support can send Support messages';
  end if;
  if p_recipient is null then raise exception 'Choose a recipient'; end if;
  if p_recipient = actor then raise exception 'You cannot message yourself'; end if;
  if p_body is null or length(btrim(p_body)) < 1 then
    raise exception 'Write a message';
  end if;
  if length(p_body) > 5000 then raise exception 'Message is too long'; end if;

  select c.id into conversation_uuid
    from public.conversations c
   where c.listing_id is null
     and c.wanted_post_id is null
     and (
       (c.participant_a = actor and c.participant_b = p_recipient)
       or (c.participant_a = p_recipient and c.participant_b = actor)
     )
   limit 1;

  if conversation_uuid is null then
    insert into public.conversations (participant_a, participant_b)
    values (actor, p_recipient)
    returning id into conversation_uuid;
  end if;

  insert into public.messages (conversation_id, sender_id, body)
  values (conversation_uuid, actor, btrim(p_body));

  return conversation_uuid;
end;
$$;
revoke all on function public.send_official_message(uuid, text) from public;
grant execute on function public.send_official_message(uuid, text) to authenticated;
