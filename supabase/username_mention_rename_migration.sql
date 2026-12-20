-- Keep persisted mentions readable when an account changes its username.
-- Run after usernames_mentions_migration.sql and user_mentions_notifications_migration.sql.

drop trigger if exists wanted_posts_notify_mentions on public.wanted_posts;
create trigger wanted_posts_notify_mentions
  after insert or update of description on public.wanted_posts
  for each row
  when (
    current_setting('campy.propagating_username', true) is distinct from 'on'
  )
  execute function public.notify_wanted_post_mentions();

create or replace function public.profiles_propagate_username_rename()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  old_handle text := old.username;
  new_handle text := new.username;
  mention_pattern text;
  replacement text;
begin
  if old_handle is null or new_handle is null or old_handle = new_handle then
    return new;
  end if;

  mention_pattern :=
    '(^|[^a-z0-9._@])@'
    || replace(replace(old_handle, '.', '[.]'), '_', '[_]')
    || '($|[^a-z0-9._])';
  replacement := '\1@' || new_handle || '\2';

  update public.messages
     set body = regexp_replace(body, mention_pattern, replacement, 'gi')
   where body ~* mention_pattern;

  update public.campy_official_messages
     set body = regexp_replace(body, mention_pattern, replacement, 'gi')
   where body ~* mention_pattern;

  perform set_config('campy.propagating_username', 'on', true);
  update public.wanted_posts
     set description =
       regexp_replace(description, mention_pattern, replacement, 'gi')
   where description ~* mention_pattern;
  perform set_config('campy.propagating_username', 'off', true);

  update public.wanted_post_comments
     set body = regexp_replace(body, mention_pattern, replacement, 'gi')
   where body ~* mention_pattern;

  update public.notifications
     set title = replace(title, '@' || old_handle, '@' || new_handle),
         body = replace(body, '@' || old_handle, '@' || new_handle)
   where sender_id = new.id
     and kind in ('mention_post', 'mention_comment', 'mention_message')
     and (
       position('@' || old_handle in title) > 0
       or position('@' || old_handle in body) > 0
     );

  return new;
end;
$$;
revoke all on function public.profiles_propagate_username_rename() from public;

drop trigger if exists profiles_propagate_username_rename on public.profiles;
create trigger profiles_propagate_username_rename
  after update of username on public.profiles
  for each row execute function public.profiles_propagate_username_rename();
