-- Push every new Campy Official post to members, once per member.
-- Mentioned members receive the more specific mention notification instead.
-- Run after user_mentions_notifications_migration.sql and push_webhook_migration.sql.

create or replace function public.notify_campy_official_mentions()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  mentioned_ids uuid[] := coalesce(new.mentioned_user_ids, '{}'::uuid[]);
begin
  insert into public.notifications
    (recipient_id, sender_id, kind, title, body, data)
  select
    p.id,
    new.sender_id,
    case
      when p.id = any(mentioned_ids) then 'mention_message'
      else 'campy_official_message'
    end,
    case
      when p.id = any(mentioned_ids) then 'You were mentioned in Campy Official'
      else 'Campy Official'
    end,
    case
      when p.id = any(mentioned_ids) then 'Tap to view the message.'
      else 'A new message was posted. Tap to view it.'
    end,
    jsonb_build_object(
      'official_message_id', new.id,
      'message_id', new.id,
      'path', 'chat/campy-official?message_id=' || new.id::text
    )
  from public.profiles p
  where p.id <> new.sender_id
    and not public.is_blocked_between(p.id, new.sender_id);

  return new;
end;
$$;
revoke all on function public.notify_campy_official_mentions() from public;

drop trigger if exists campy_official_messages_notify_mentions
  on public.campy_official_messages;
create trigger campy_official_messages_notify_mentions
  after insert on public.campy_official_messages
  for each row execute function public.notify_campy_official_mentions();
