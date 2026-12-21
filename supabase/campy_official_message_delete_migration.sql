-- Sender-only deletion for messages in the shared Campy Official channel.
-- Run after campy_official_inbox_migration.sql.

alter table public.campy_official_messages
  add column if not exists deleted_at timestamptz;

create or replace function public.delete_official_message_for_everyone(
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

  update public.campy_official_messages
     set body = 'This message was deleted',
         image_path = null,
         deleted_at = now()
   where id = p_message_id
     and sender_id = actor_id
     and deleted_at is null;

  if not found then
    raise exception 'Only the sender can delete this message';
  end if;
end;
$$;

revoke all on function public.delete_official_message_for_everyone(uuid)
  from public, anon;
grant execute on function public.delete_official_message_for_everyone(uuid)
  to authenticated;
