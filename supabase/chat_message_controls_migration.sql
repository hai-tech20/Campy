-- Chat message read receipts, per-user deletion, sender-only global deletion,
-- and private conversation presence.

alter table public.messages
  add column if not exists deleted_at timestamptz,
  add column if not exists kind text not null default 'text',
  add column if not exists mentioned_user_ids uuid[] not null default '{}';

create table if not exists public.chat_message_hidden_for_users (
  user_id uuid not null references public.profiles(id) on delete cascade,
  message_id uuid not null references public.messages(id) on delete cascade,
  conversation_id uuid not null references public.conversations(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (user_id, message_id)
);

create index if not exists chat_message_hidden_conversation_idx
  on public.chat_message_hidden_for_users (user_id, conversation_id);

alter table public.chat_message_hidden_for_users enable row level security;
revoke all on public.chat_message_hidden_for_users from public, anon;
grant select, insert, delete on public.chat_message_hidden_for_users
  to authenticated;

drop policy if exists "Members read their hidden chat messages"
  on public.chat_message_hidden_for_users;
create policy "Members read their hidden chat messages"
  on public.chat_message_hidden_for_users
  for select to authenticated
  using (user_id = (select auth.uid()));

drop policy if exists "Members hide their own chat messages"
  on public.chat_message_hidden_for_users;
create policy "Members hide their own chat messages"
  on public.chat_message_hidden_for_users
  for insert to authenticated
  with check (
    user_id = (select auth.uid())
    and exists (
      select 1
      from public.messages m
      join public.conversations c on c.id = m.conversation_id
      where m.id = chat_message_hidden_for_users.message_id
        and m.conversation_id =
            chat_message_hidden_for_users.conversation_id
        and (
          c.participant_a = (select auth.uid())
          or c.participant_b = (select auth.uid())
        )
    )
  );

drop policy if exists "Members unhide their own chat messages"
  on public.chat_message_hidden_for_users;
create policy "Members unhide their own chat messages"
  on public.chat_message_hidden_for_users
  for delete to authenticated
  using (user_id = (select auth.uid()));

create or replace function public.delete_chat_message_for_everyone(
  p_message_id uuid
)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  actor_id uuid := auth.uid();
begin
  if actor_id is null then
    raise exception 'Sign in to delete a message';
  end if;

  update public.messages
     set body = 'This message was deleted',
         image_path = null,
         kind = 'text',
         mentioned_user_ids = '{}',
         deleted_at = now()
   where id = p_message_id
     and sender_id = actor_id
     and deleted_at is null;

  if not found then
    raise exception 'Only the sender can delete this message';
  end if;
end;
$$;

revoke all on function public.delete_chat_message_for_everyone(uuid)
  from public, anon;
grant execute on function public.delete_chat_message_for_everyone(uuid)
  to authenticated;

drop policy if exists "Conversation members read chat presence"
  on realtime.messages;
drop policy if exists "Members read their permitted online presence"
  on realtime.messages;
create policy "Members read their permitted online presence"
  on realtime.messages
  for select to authenticated
  using (
    extension = 'presence'
    and (
      realtime.topic() =
        'campy-user-presence:' || (select auth.uid())::text
      or exists (
        select 1
        from public.conversations c
        where (
          (
            realtime.topic() =
              'campy-user-presence:' || c.participant_a::text
            and c.participant_b = (select auth.uid())
          )
          or (
            realtime.topic() =
              'campy-user-presence:' || c.participant_b::text
            and c.participant_a = (select auth.uid())
          )
        )
          and not public.is_blocked_between(
            (select auth.uid()),
            case
              when c.participant_a = (select auth.uid())
                then c.participant_b
              else c.participant_a
            end
          )
      )
    )
  );

drop policy if exists "Conversation members publish chat presence"
  on realtime.messages;
drop policy if exists "Members publish only their own online presence"
  on realtime.messages;
create policy "Members publish only their own online presence"
  on realtime.messages
  for insert to authenticated
  with check (
    extension = 'presence'
    and realtime.topic() =
      'campy-user-presence:' || (select auth.uid())::text
  );
