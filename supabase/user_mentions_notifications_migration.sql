-- Inline @mentions in Wanted/Gig posts, comments, direct chats, and Campy Official.
-- Run after usernames_mentions_migration.sql, community_social_migration.sql,
-- push_welcome_wanted_migration.sql, and campy_official_inbox_migration.sql.

alter table public.notifications drop constraint if exists notifications_kind_check;
alter table public.notifications add constraint notifications_kind_check
  check (kind in (
    'new_listing', 'purchase_request', 'order_accepted', 'order_rejected',
    'new_message', 'campy_announcement', 'tutor_available',
    'order_completed', 'review_received',
    'new_wanted', 'welcome', 'campy_official_message',
    'event_sold', 'event_ticket', 'event_reminder',
    'wallet_deposit', 'wallet_withdrawal', 'wallet_transfer', 'wallet_received',
    'wallet_payment', 'wanted_comment',
    'mention_post', 'mention_comment', 'mention_message'
  ));

create or replace function public.campy_mentioned_user_ids(
  p_text text,
  p_sender_id uuid
)
returns uuid[]
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(array_agg(distinct p.id), '{}'::uuid[])
  from public.profiles p
  where p.id <> p_sender_id
    and p.username in (
      select parts.captures[2]
      from regexp_matches(
        lower(coalesce(p_text, '')),
        '(^|[^a-z0-9._@])@([a-z0-9]+([._][a-z0-9]+)*)',
        'g'
      ) as parts(captures)
    );
$$;
revoke all on function public.campy_mentioned_user_ids(text, uuid) from public;

-- Resolve mention handles on the server so clients cannot choose notification
-- recipients by supplying their own mentioned_user_ids array.
alter table public.messages
  add column if not exists mentioned_user_ids uuid[] not null default '{}';
alter table public.campy_official_messages
  add column if not exists mentioned_user_ids uuid[] not null default '{}';
grant select (mentioned_user_ids)
  on public.messages, public.campy_official_messages
  to authenticated;

create or replace function public.resolve_message_mentions()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  new.mentioned_user_ids :=
    public.campy_mentioned_user_ids(new.body, new.sender_id);
  return new;
end;
$$;
revoke all on function public.resolve_message_mentions() from public;

drop trigger if exists messages_resolve_mentions on public.messages;
create trigger messages_resolve_mentions
  before insert on public.messages
  for each row execute function public.resolve_message_mentions();

drop trigger if exists campy_official_messages_resolve_mentions
  on public.campy_official_messages;
create trigger campy_official_messages_resolve_mentions
  before insert on public.campy_official_messages
  for each row execute function public.resolve_message_mentions();

create or replace function public.notify_wanted_post_mentions()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  recipient_id uuid;
  recipient_ids uuid[];
  sender_username text;
begin
  select username into sender_username
  from public.profiles
  where id = new.user_id;

  recipient_ids :=
    public.campy_mentioned_user_ids(new.description, new.user_id);

  if tg_op = 'UPDATE' then
    select coalesce(array_agg(current_id), '{}'::uuid[])
    into recipient_ids
    from unnest(recipient_ids) as current_ids(current_id)
    where not current_id = any(
      public.campy_mentioned_user_ids(old.description, old.user_id)
    );
  end if;

  foreach recipient_id in array recipient_ids loop
    if not public.is_blocked_between(recipient_id, new.user_id) then
      insert into public.notifications
        (recipient_id, sender_id, kind, title, body, data)
      values (
        recipient_id,
        new.user_id,
        'mention_post',
        '@' || sender_username || ' mentioned you',
        '@' || sender_username || ' mentioned you in a post.',
        jsonb_build_object(
          'wanted_post_id', new.id,
          'path', 'wanted/' || new.id::text
        )
      );
    end if;
  end loop;

  return new;
end;
$$;
revoke all on function public.notify_wanted_post_mentions() from public;
drop trigger if exists wanted_posts_notify_mentions on public.wanted_posts;
create trigger wanted_posts_notify_mentions
  after insert or update of description on public.wanted_posts
  for each row execute function public.notify_wanted_post_mentions();

create or replace function public.notify_wanted_comment_mentions()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  sender_username text;
  recipient_id uuid;
  recipient_ids uuid[];
begin
  select username into sender_username
  from public.profiles
  where id = new.author_id;

  recipient_ids :=
    public.campy_mentioned_user_ids(new.body, new.author_id);

  foreach recipient_id in array recipient_ids loop
    if not public.is_blocked_between(recipient_id, new.author_id) then
      insert into public.notifications
        (recipient_id, sender_id, kind, title, body, data)
      values (
        recipient_id,
        new.author_id,
        'mention_comment',
        '@' || sender_username || ' mentioned you',
        '@' || sender_username || ' mentioned you in a comment.',
        jsonb_build_object(
          'wanted_post_id', new.post_id,
          'comment_id', new.id,
          'path', 'wanted/' || new.post_id::text
        )
      );
    end if;
  end loop;

  return new;
end;
$$;
revoke all on function public.notify_wanted_comment_mentions() from public;
drop trigger if exists wanted_post_comments_notify_mentions
  on public.wanted_post_comments;
create trigger wanted_post_comments_notify_mentions
  after insert on public.wanted_post_comments
  for each row execute function public.notify_wanted_comment_mentions();

-- Keep the existing RPC contract, but avoid a duplicate ordinary alert when a
-- comment directly mentions the post owner.
create or replace function public.add_wanted_comment(p_post_id uuid, p_body text)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  actor uuid := (select auth.uid());
  body_value text := btrim(coalesce(p_body, ''));
  author uuid;
  comment_uuid uuid;
begin
  if actor is null then raise exception 'Sign in to comment'; end if;
  if char_length(body_value) < 1 or char_length(body_value) > 1000 then
    raise exception 'Write a comment between 1 and 1000 characters';
  end if;

  select user_id into author
  from public.wanted_posts
  where id = p_post_id;
  if author is null then raise exception 'That post no longer exists'; end if;

  insert into public.wanted_post_comments (post_id, author_id, body)
  values (p_post_id, actor, body_value)
  returning id into comment_uuid;

  if author <> actor
    and not author = any(
      public.campy_mentioned_user_ids(body_value, actor)
    )
    and not public.is_blocked_between(author, actor) then
    insert into public.notifications
      (recipient_id, sender_id, kind, title, body, data)
    values (
      author,
      actor,
      'wanted_comment',
      'New comment',
      'Someone commented on your post: ' || left(body_value, 120),
      jsonb_build_object(
        'post_id', p_post_id,
        'comment_id', comment_uuid,
        'path', 'wanted/' || p_post_id::text
      )
    );
  end if;

  return comment_uuid;
end;
$$;
revoke all on function public.add_wanted_comment(uuid, text) from public;
grant execute on function public.add_wanted_comment(uuid, text) to authenticated;

create or replace function public.notify_conversation_peer()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  peer_id uuid;
  sender_username text;
  conversation_row public.conversations%rowtype;
begin
  select * into conversation_row
  from public.conversations
  where id = new.conversation_id;
  if not found then return new; end if;

  peer_id := case
    when new.sender_id = conversation_row.participant_a
      then conversation_row.participant_b
    else conversation_row.participant_a
  end;
  if peer_id = new.sender_id
    or public.is_blocked_between(peer_id, new.sender_id) then
    return new;
  end if;

  select username into sender_username
  from public.profiles
  where id = new.sender_id;

  if not peer_id = any(new.mentioned_user_ids) then
    insert into public.notifications
      (recipient_id, sender_id, kind, title, body, conversation_id, data)
    values (
      peer_id,
      new.sender_id,
      'new_message',
      'New message',
      coalesce(nullif(new.body, ''), 'Photo message'),
      conversation_row.id,
      jsonb_build_object(
        'conversation_id', conversation_row.id,
        'message_id', new.id
      )
    );
  else
    insert into public.notifications
      (recipient_id, sender_id, kind, title, body, conversation_id, data)
    values (
      peer_id,
      new.sender_id,
      'mention_message',
      '@' || sender_username || ' mentioned you',
      '@' || sender_username || ' mentioned you in a message.',
      conversation_row.id,
      jsonb_build_object(
        'conversation_id', conversation_row.id,
        'message_id', new.id,
        'path', 'chat/' || conversation_row.id::text
          || '?message_id=' || new.id::text
      )
    );
  end if;

  return new;
end;
$$;
revoke all on function public.notify_conversation_peer() from public;
drop trigger if exists messages_notify_conversation_peer on public.messages;
create trigger messages_notify_conversation_peer
  after insert on public.messages
  for each row execute function public.notify_conversation_peer();

create or replace function public.notify_campy_official_mentions()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  sender_username text;
  recipient_id uuid;
begin
  select username into sender_username
  from public.profiles
  where id = new.sender_id;

  foreach recipient_id in array new.mentioned_user_ids loop
    if not public.is_blocked_between(recipient_id, new.sender_id) then
      insert into public.notifications
        (recipient_id, sender_id, kind, title, body, data)
      values (
        recipient_id,
        new.sender_id,
        'mention_message',
        '@' || sender_username || ' mentioned you',
        '@' || sender_username || ' mentioned you in a Campy Official message.',
        jsonb_build_object(
          'official_message_id', new.id,
          'message_id', new.id,
          'path', 'chat/campy-official?message_id=' || new.id::text
        )
      );
    end if;
  end loop;

  return new;
end;
$$;
revoke all on function public.notify_campy_official_mentions() from public;
drop trigger if exists campy_official_messages_notify_mentions
  on public.campy_official_messages;
create trigger campy_official_messages_notify_mentions
  after insert on public.campy_official_messages
  for each row execute function public.notify_campy_official_mentions();
