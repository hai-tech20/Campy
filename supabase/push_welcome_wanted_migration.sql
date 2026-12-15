-- Campy push tokens, welcome DM and wanted-area alerts.
-- Run after notifications_extra_migration.sql (i.e. after the full migration set).
--
-- Builds on the existing notification emitters by adding:
--   * three new notification kinds (new_wanted, welcome, campy_official_message),
--   * register_push_token() so the app can store its FCM/APNs token,
--   * a wanted-post area alert trigger (notify_audience_of_new_wanted),
--   * an official "welcome" direct message + notification created at sign-up,
--   * send_official_message() so verified Campy Support can DM a member.
--
-- Native push delivery is handled by the push-notify Edge Function
-- (supabase/functions/push-notify), triggered by a Database Webhook on
-- public.notifications inserts.
--
-- Everything here is safe to run more than once.

-- --- Allow the new notification kinds --------------------------------------
-- Preserve every kind allowed so far and add new_wanted, welcome and
-- campy_official_message.
alter table public.notifications drop constraint if exists notifications_kind_check;
alter table public.notifications add constraint notifications_kind_check
  check (kind in (
    'new_listing', 'purchase_request', 'order_accepted', 'order_rejected',
    'new_message', 'campy_announcement', 'tutor_available',
    'order_completed', 'review_received',
    'new_wanted', 'welcome', 'campy_official_message'
  ));

-- --- Let a conversation exist without a listing / wanted post --------------
-- schema.sql enforced "exactly one of listing_id / wanted_post_id" so every
-- conversation was anchored to a listing or wanted post. Campy Support DMs and
-- the sign-up welcome message need a plain participant-to-participant thread,
-- so relax the check to "at most one" (still never both) and keep one direct
-- thread per pair via a partial unique index.
do $do$
declare
  con record;
begin
  for con in
    select conname
    from pg_constraint
    where conrelid = 'public.conversations'::regclass
      and contype = 'c'
      and conname <> 'conversations_link_check'
      and pg_get_constraintdef(oid) like '%listing_id%'
      and pg_get_constraintdef(oid) like '%wanted_post_id%'
  loop
    execute format('alter table public.conversations drop constraint %I', con.conname);
  end loop;

  if not exists (
    select 1 from pg_constraint
    where conname = 'conversations_link_check'
      and conrelid = 'public.conversations'::regclass
  ) then
    alter table public.conversations
      add constraint conversations_link_check
      check (not (listing_id is not null and wanted_post_id is not null));
  end if;
end $do$;

create unique index if not exists conversations_direct_pair_idx
  on public.conversations (
    least(participant_a, participant_b),
    greatest(participant_a, participant_b)
  )
  where listing_id is null and wanted_post_id is null;

-- --- register_push_token: store the caller's device token ------------------
create or replace function public.register_push_token(p_token text, p_platform text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  actor uuid := (select auth.uid());
begin
  if actor is null then raise exception 'Sign in to register a push token'; end if;
  if p_platform is null or p_platform not in ('ios', 'android', 'web') then
    raise exception 'Unsupported push platform';
  end if;
  if length(btrim(coalesce(p_token, ''))) < 1 then
    raise exception 'Missing push token';
  end if;

  insert into public.push_tokens (user_id, token, platform)
  values (actor, p_token, p_platform)
  on conflict (token) do update
    set user_id = actor,
        platform = excluded.platform,
        updated_at = now();
end;
$$;
revoke all on function public.register_push_token(text, text) from public;
grant execute on function public.register_push_token(text, text) to authenticated;

-- --- wanted posts: alert members on the same campus ------------------------
-- Mirrors notify_audience_of_new_listing(): every other member of the same
-- university is told about the new request. Failures never block the insert.
create or replace function public.notify_audience_of_new_wanted()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  author_name text;
begin
  if new.university_id is null then return new; end if;

  begin
    select coalesce(nullif(btrim(p.name), ''), 'Someone') into author_name
    from public.profiles p
    where p.id = new.user_id;

    insert into public.notifications
      (recipient_id, sender_id, kind, title, body, data)
    select p.id, new.user_id, 'new_wanted',
      coalesce(author_name, 'Someone') || ' is in need of ' || new.title,
      left(coalesce(new.description, ''), 1000),
      jsonb_build_object('wanted_post_id', new.id,
        'university_id', new.university_id, 'author_id', new.user_id)
    from public.profiles p
    where p.id <> new.user_id
      and p.university_id = new.university_id
      and not public.is_blocked_between(p.id, new.user_id);
  exception when others then
    null;
  end;

  return new;
end;
$$;
revoke all on function public.notify_audience_of_new_wanted() from public;
drop trigger if exists wanted_posts_notify_nearby_users on public.wanted_posts;
create trigger wanted_posts_notify_nearby_users after insert on public.wanted_posts
  for each row execute function public.notify_audience_of_new_wanted();

-- --- handle_new_user: existing behaviour + Campy official welcome ----------
-- Reproduces the current definition verbatim and appends a welcome DM from the
-- Campy official account. The welcome block is fully guarded so registration can
-- never fail because of it.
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
  official_id uuid;
  welcome_conversation uuid;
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

  -- --- Campy official welcome (never blocks registration) ------------------
  begin
    select p.id into official_id
    from public.profiles p
    where p.is_system_account
    order by p.created_at asc
    limit 1;

    if official_id is not null and official_id <> new.id then
      select c.id into welcome_conversation
      from public.conversations c
      where c.listing_id is null and c.wanted_post_id is null
        and ((c.participant_a = new.id and c.participant_b = official_id)
          or (c.participant_a = official_id and c.participant_b = new.id))
      limit 1;

      if welcome_conversation is null then
        insert into public.conversations (participant_a, participant_b)
        values (official_id, new.id)
        returning id into welcome_conversation;
      end if;

      insert into public.messages (conversation_id, sender_id, body)
      values (
        welcome_conversation,
        official_id,
        'Welcome to Campy! Browse listings, post what you need, and chat with students around campus. Say hi anytime.'
      );

      insert into public.notifications
        (recipient_id, sender_id, kind, title, body, conversation_id, data)
      values (
        new.id, official_id, 'welcome', 'Welcome to Campy 👋',
        'Your campus marketplace is ready. Browse listings, post what you need, and say hi.',
        welcome_conversation,
        jsonb_build_object('conversation_id', welcome_conversation, 'official', true)
      );
    end if;
  exception when others then
    null;
  end;

  return new;
end;
$$;
revoke all on function public.handle_new_user() from public;

-- --- send_official_message: verified Campy Support can DM a member ---------
create or replace function public.send_official_message(p_recipient uuid, p_body text)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  actor uuid := (select auth.uid());
  conversation_uuid uuid;
begin
  if actor is null then raise exception 'Sign in to send an official message'; end if;
  if not exists (
    select 1 from public.profiles
    where id = actor and is_system_account and is_verified
  ) then
    raise exception 'Only verified Campy Support can send official messages';
  end if;
  if p_recipient is null then raise exception 'Choose a recipient'; end if;
  if p_recipient = actor then raise exception 'You cannot message yourself'; end if;
  if length(btrim(coalesce(p_body, ''))) < 1 then raise exception 'Write a message'; end if;

  select c.id into conversation_uuid
  from public.conversations c
  where c.listing_id is null and c.wanted_post_id is null
    and ((c.participant_a = actor and c.participant_b = p_recipient)
      or (c.participant_a = p_recipient and c.participant_b = actor))
  limit 1;

  if conversation_uuid is null then
    insert into public.conversations (participant_a, participant_b)
    values (actor, p_recipient)
    returning id into conversation_uuid;
  end if;

  insert into public.messages (conversation_id, sender_id, body)
  values (conversation_uuid, actor, p_body);

  insert into public.notifications
    (recipient_id, sender_id, kind, title, body, conversation_id, data)
  values (
    p_recipient, actor, 'campy_official_message', 'Campy official', p_body,
    conversation_uuid,
    jsonb_build_object('conversation_id', conversation_uuid, 'official', true)
  );

  return conversation_uuid;
end;
$$;
revoke all on function public.send_official_message(uuid, text) from public;
grant execute on function public.send_official_message(uuid, text) to authenticated;
