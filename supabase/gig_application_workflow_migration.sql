-- Structured gig applications, advertiser inbox review, and capacity handling.
-- Run after gig_applications_migration.sql, chat_vendor_account_fixes_migration.sql,
-- user_mentions_notifications_migration.sql, campy_support_inbox_migration.sql,
-- and all other notification-kind migrations.

alter table public.wanted_posts
  add column if not exists gig_people_needed integer;

do $$
begin
  if not exists (
    select 1 from pg_constraint
    where conrelid = 'public.wanted_posts'::regclass
      and conname = 'wanted_posts_gig_people_needed_check'
  ) then
    alter table public.wanted_posts
      add constraint wanted_posts_gig_people_needed_check
      check (gig_people_needed is null or gig_people_needed >= 1);
  end if;
end
$$;

update public.wanted_posts
set gig_people_needed = coalesce(
  nullif(substring(description from 'People needed: ([0-9]+)'), '')::integer,
  1
)
where post_type = 'gig' and gig_people_needed is null;

create or replace function public.set_gig_people_needed_from_description()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if new.post_type = 'gig' then
    new.gig_people_needed := coalesce(
      new.gig_people_needed,
      nullif(substring(coalesce(new.description, '') from 'People needed: ([0-9]+)'), '')::integer,
      1
    );
  else
    new.gig_people_needed := null;
  end if;
  return new;
end;
$$;
revoke all on function public.set_gig_people_needed_from_description() from public;

drop trigger if exists wanted_posts_set_gig_people_needed
  on public.wanted_posts;
create trigger wanted_posts_set_gig_people_needed
  before insert or update of post_type, description, gig_people_needed
  on public.wanted_posts
  for each row execute function public.set_gig_people_needed_from_description();

alter table public.gig_applications
  add column if not exists applicant_name text,
  add column if not exists skills text,
  add column if not exists location text,
  add column if not exists conversation_id uuid
    references public.conversations(id) on delete set null;

alter table public.messages
  add column if not exists gig_application_id uuid
    references public.gig_applications(id) on delete set null,
  add column if not exists action_conversation_id uuid
    references public.conversations(id) on delete set null;

alter table public.messages drop constraint if exists messages_kind_check;
alter table public.messages add constraint messages_kind_check
  check (kind in (
    'text', 'image', 'order_request', 'gig_application',
    'gig_application_reviewed', 'gig_selected', 'gig_rejected'
  ));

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
    'mention_post', 'mention_comment', 'mention_message',
    'gig_application', 'gig_selected'
  ));

drop policy if exists "Members apply to gigs" on public.gig_applications;
drop policy if exists "Gig owners manage applications" on public.gig_applications;
revoke insert, update on public.gig_applications from authenticated;
drop policy if exists "Applicants withdraw gig applications" on public.gig_applications;
create policy "Applicants withdraw pending gig applications"
  on public.gig_applications
  for delete to authenticated
  using (applicant_id = (select auth.uid()) and status = 'applied');

drop policy if exists "Participants send messages as themselves" on public.messages;
create policy "Participants send messages as themselves"
  on public.messages
  for insert to authenticated
  with check (
    sender_id = (select auth.uid())
    and kind in ('text', 'image')
    and gig_application_id is null
    and action_conversation_id is null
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

create or replace function public.send_gig_support_message(
  p_applicant_id uuid,
  p_advertiser_id uuid,
  p_application_id uuid,
  p_body text,
  p_kind text,
  p_action_conversation_id uuid default null
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  support_id uuid;
  conversation_uuid uuid;
begin
  if p_kind not in ('gig_selected', 'gig_rejected') then
    raise exception 'Unsupported Campy Support gig response';
  end if;
  if p_applicant_id is null or p_advertiser_id is null
     or p_application_id is null
     or p_body is null or length(btrim(p_body)) < 1 then
    raise exception 'Gig response details are incomplete';
  end if;

  select s.user_id into support_id
  from public.campy_support_account s
  where s.singleton;
  if support_id is null then
    raise exception 'Campy Support is not configured';
  end if;

  if p_kind = 'gig_selected' and (
    p_action_conversation_id is null
    or not exists (
      select 1 from public.conversations c
      where c.id = p_action_conversation_id
        and c.listing_id is null
        and c.wanted_post_id is null
        and (
          (c.participant_a = p_applicant_id and c.participant_b = p_advertiser_id)
          or (c.participant_a = p_advertiser_id and c.participant_b = p_applicant_id)
        )
    )
  ) then
    raise exception 'The advertiser conversation is unavailable';
  end if;

  select c.id into conversation_uuid
  from public.conversations c
  where c.listing_id is null and c.wanted_post_id is null
    and (
      (c.participant_a = support_id and c.participant_b = p_applicant_id)
      or (c.participant_a = p_applicant_id and c.participant_b = support_id)
    )
  limit 1;

  if conversation_uuid is null then
    insert into public.conversations (participant_a, participant_b)
    values (support_id, p_applicant_id)
    on conflict do nothing
    returning id into conversation_uuid;
    if conversation_uuid is null then
      select c.id into conversation_uuid
      from public.conversations c
      where c.listing_id is null and c.wanted_post_id is null
        and (
          (c.participant_a = support_id and c.participant_b = p_applicant_id)
          or (c.participant_a = p_applicant_id and c.participant_b = support_id)
        )
      limit 1;
    end if;
  end if;

  if conversation_uuid is null then
    raise exception 'Could not open the Campy Support inbox';
  end if;

  insert into public.messages (
    conversation_id, sender_id, body, kind,
    gig_application_id, action_conversation_id
  ) values (
    conversation_uuid, support_id, btrim(p_body), p_kind,
    p_application_id,
    case when p_kind = 'gig_selected' then p_action_conversation_id else null end
  );
end;
$$;
revoke all on function public.send_gig_support_message(
  uuid, uuid, uuid, text, text, uuid
) from public, anon, authenticated;

create or replace function public.close_full_gig(p_gig_post_id uuid)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  gig_row public.wanted_posts%rowtype;
  selected_count integer;
  rejected_count integer := 0;
  application_row record;
begin
  select * into gig_row
  from public.wanted_posts
  where id = p_gig_post_id and post_type = 'gig'
  for update;
  if not found then raise exception 'Gig not found'; end if;

  select count(*)::integer into selected_count
  from public.gig_applications
  where gig_post_id = p_gig_post_id and status = 'selected';

  if gig_row.status <> 'open'
     or selected_count < coalesce(gig_row.gig_people_needed, 1) then
    return 0;
  end if;

  update public.wanted_posts
  set status = 'closed', updated_at = now()
  where id = p_gig_post_id and status = 'open';

  for application_row in
    select id, applicant_id, conversation_id
    from public.gig_applications
    where gig_post_id = p_gig_post_id and status = 'applied'
    for update
  loop
    update public.gig_applications
    set status = 'rejected', updated_at = now()
    where id = application_row.id;

    update public.messages
    set kind = 'gig_application_reviewed'
    where gig_application_id = application_row.id
      and kind = 'gig_application';

    perform public.send_gig_support_message(
      application_row.applicant_id,
      gig_row.user_id,
      application_row.id,
      'We’re sorry, but you were not selected for “' || gig_row.title ||
        '”. Thank you for applying, and we hope another opportunity is a better fit.',
      'gig_rejected'
    );
    rejected_count := rejected_count + 1;
  end loop;

  return rejected_count;
end;
$$;
revoke all on function public.close_full_gig(uuid) from public, anon, authenticated;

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
  post_title text;
  listing_uuid uuid;
  notification_uuid uuid;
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

  if new.kind = 'gig_application' then
    select w.title into post_title
    from public.gig_applications a
    join public.wanted_posts w on w.id = a.gig_post_id
    where a.id = new.gig_application_id;

    if post_title is null then
      raise exception 'Gig application details are unavailable';
    end if;

    insert into public.notifications
      (recipient_id, sender_id, kind, title, body, conversation_id, data)
    values (
      peer_id,
      new.sender_id,
      'gig_application',
      'New gig application',
      'A member applied for ' || post_title || '.',
      conversation_row.id,
      jsonb_build_object(
        'gig_application_id', new.gig_application_id,
        'conversation_id', conversation_row.id,
        'message_id', new.id,
        'path', 'chat/' || conversation_row.id::text
          || '?message_id=' || new.id::text
      )
    );
    return new;
  end if;

  if new.kind = 'order_request' and new.deal_id is not null then
    select d.listing_id into listing_uuid
    from public.deals d
    where d.id = new.deal_id;

    select n.id into notification_uuid
    from public.notifications n
    where n.recipient_id = peer_id
      and n.deal_id = new.deal_id
      and n.kind = 'purchase_request'
    order by n.created_at desc
    limit 1;

    if notification_uuid is null then
      insert into public.notifications
        (recipient_id, sender_id, kind, title, body, listing_id, deal_id,
         conversation_id, data)
      values (
        peer_id, new.sender_id, 'purchase_request', 'New order request',
        left(coalesce(new.body, 'A member sent an order request.'), 1000),
        listing_uuid, new.deal_id, conversation_row.id,
        jsonb_build_object(
          'deal_id', new.deal_id,
          'listing_id', listing_uuid,
          'conversation_id', conversation_row.id,
          'message_id', new.id,
          'path', 'chat/' || conversation_row.id::text
            || '?message_id=' || new.id::text
        )
      );
    else
      update public.notifications
      set conversation_id = conversation_row.id,
          data = coalesce(data, '{}'::jsonb) || jsonb_build_object(
            'conversation_id', conversation_row.id,
            'message_id', new.id,
            'path', 'chat/' || conversation_row.id::text
              || '?message_id=' || new.id::text
          )
      where id = notification_uuid;
    end if;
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

create or replace function public.gig_application_summaries(p_gig_post_ids uuid[])
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  actor uuid := (select auth.uid());
  result jsonb;
begin
  if coalesce(cardinality(p_gig_post_ids), 0) > 120 then
    raise exception 'Too many gigs requested';
  end if;

  select coalesce(
    jsonb_object_agg(
      w.id::text,
      jsonb_build_object(
        'application_count', (
          select count(*)::integer from public.gig_applications a
          where a.gig_post_id = w.id
        ),
        'selected_count', (
          select count(*)::integer from public.gig_applications a
          where a.gig_post_id = w.id and a.status = 'selected'
        ),
        'applied_by_me', actor is not null and exists (
          select 1 from public.gig_applications a
          where a.gig_post_id = w.id and a.applicant_id = actor
        ),
        'is_owner', actor is not null and w.user_id = actor,
        'people_needed', coalesce(w.gig_people_needed, 1)
      )
    ),
    '{}'::jsonb
  )
  into result
  from public.wanted_posts w
  where w.id = any(coalesce(p_gig_post_ids, '{}'::uuid[]))
    and w.post_type = 'gig'
    and w.status = 'open';

  return result;
end;
$$;
revoke all on function public.gig_application_summaries(uuid[]) from public;
grant execute on function public.gig_application_summaries(uuid[])
  to anon, authenticated;

create or replace function public.gig_application_summary(p_gig_post_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  result jsonb;
begin
  if p_gig_post_id is null then return '{}'::jsonb; end if;
  select public.gig_application_summaries(array[p_gig_post_id])
    -> p_gig_post_id::text
    into result;
  return coalesce(result, '{}'::jsonb);
end;
$$;
revoke all on function public.gig_application_summary(uuid) from public;
grant execute on function public.gig_application_summary(uuid)
  to anon, authenticated;

create or replace function public.create_wanted_post(
  p_university_id uuid,
  p_category_id uuid,
  p_title text,
  p_description text,
  p_budget_min numeric,
  p_budget_max numeric,
  p_place_id uuid,
  p_place_position text,
  p_place_note text,
  p_post_type text,
  p_gig_people_needed integer
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  actor uuid := (select auth.uid());
  kind text := case
    when lower(btrim(coalesce(p_post_type, 'wanted'))) = 'gig' then 'gig'
    else 'wanted'
  end;
  post_uuid uuid;
begin
  if actor is null then raise exception 'Sign in before posting a request'; end if;
  if kind = 'gig' and (p_gig_people_needed is null or p_gig_people_needed < 1) then
    raise exception 'Enter how many people are needed for the gig';
  end if;

  post_uuid := public.create_wanted_post(
    p_university_id, p_category_id, p_title, p_description,
    p_budget_min, p_budget_max, p_place_id, p_place_position,
    p_place_note, kind
  );

  update public.wanted_posts
  set gig_people_needed = case when kind = 'gig' then p_gig_people_needed else null end
  where id = post_uuid and user_id = actor;
  if not found then raise exception 'Could not save the gig capacity'; end if;
  return post_uuid;
end;
$$;
revoke all on function public.create_wanted_post(
  uuid, uuid, text, text, numeric, numeric, uuid, text, text, text, integer
) from public;
grant execute on function public.create_wanted_post(
  uuid, uuid, text, text, numeric, numeric, uuid, text, text, text, integer
) to authenticated;

create or replace function public.apply_to_gig(
  p_gig_post_id uuid,
  p_applicant_name text,
  p_skills text,
  p_location text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  actor uuid := (select auth.uid());
  gig_row public.wanted_posts%rowtype;
  application_uuid uuid;
  conversation_uuid uuid;
  application_count integer;
  selected_count integer;
  rejected_count integer;
  applicant_name_value text := btrim(coalesce(p_applicant_name, ''));
  skills_value text := btrim(coalesce(p_skills, ''));
  location_value text := nullif(btrim(coalesce(p_location, '')), '');
begin
  if actor is null then raise exception 'Sign in to apply for a gig'; end if;
  if length(applicant_name_value) < 2 or length(applicant_name_value) > 100 then
    raise exception 'Enter your full name (2 to 100 characters)';
  end if;
  if length(skills_value) < 2 or length(skills_value) > 1000 then
    raise exception 'Describe your skills in 2 to 1000 characters';
  end if;
  if location_value is not null and length(location_value) > 120 then
    raise exception 'Location must be 120 characters or fewer';
  end if;

  select * into gig_row
  from public.wanted_posts
  where id = p_gig_post_id and post_type = 'gig' and status = 'open'
  for update;
  if not found then raise exception 'That gig is no longer available'; end if;
  if gig_row.user_id = actor then raise exception 'You cannot apply to your own gig'; end if;
  if public.is_blocked_between(actor, gig_row.user_id) then
    raise exception 'This gig is unavailable';
  end if;

  select count(*)::integer into selected_count
  from public.gig_applications
  where gig_post_id = p_gig_post_id and status = 'selected';
  if selected_count >= coalesce(gig_row.gig_people_needed, 1) then
    rejected_count := public.close_full_gig(p_gig_post_id);
    return jsonb_build_object(
      'applied', false, 'closed', true,
      'auto_rejected_count', rejected_count
    );
  end if;

  if exists (
    select 1 from public.gig_applications
    where gig_post_id = p_gig_post_id and applicant_id = actor
  ) then
    raise exception 'You have already applied for this gig';
  end if;

  select c.id into conversation_uuid
  from public.conversations c
  where c.listing_id is null and c.wanted_post_id is null
    and (
      (c.participant_a = actor and c.participant_b = gig_row.user_id)
      or (c.participant_a = gig_row.user_id and c.participant_b = actor)
    )
  limit 1;

  if conversation_uuid is null then
    insert into public.conversations (participant_a, participant_b)
    values (actor, gig_row.user_id)
    on conflict do nothing
    returning id into conversation_uuid;
    if conversation_uuid is null then
      select c.id into conversation_uuid
      from public.conversations c
      where c.listing_id is null and c.wanted_post_id is null
        and (
          (c.participant_a = actor and c.participant_b = gig_row.user_id)
          or (c.participant_a = gig_row.user_id and c.participant_b = actor)
        )
      limit 1;
    end if;
  end if;
  if conversation_uuid is null then
    raise exception 'Could not open the advertiser inbox';
  end if;

  insert into public.gig_applications (
    gig_post_id, applicant_id, applicant_name, skills, location,
    conversation_id
  ) values (
    p_gig_post_id, actor, applicant_name_value, skills_value,
    location_value, conversation_uuid
  ) returning id into application_uuid;

  insert into public.messages (
    conversation_id, sender_id, body, kind, gig_application_id
  ) values (
    conversation_uuid,
    actor,
    'Gig application: ' || gig_row.title || E'\n\nFull name: ' ||
      applicant_name_value || E'\nSkills and experience: ' || skills_value ||
      E'\nLocation: ' || coalesce(location_value, 'Not provided'),
    'gig_application',
    application_uuid
  );

  select count(*)::integer into application_count
  from public.gig_applications
  where gig_post_id = p_gig_post_id;

  return jsonb_build_object(
    'applied', true,
    'application_id', application_uuid,
    'conversation_id', conversation_uuid,
    'application_count', application_count
  );
end;
$$;
revoke all on function public.apply_to_gig(uuid, text, text, text) from public;
grant execute on function public.apply_to_gig(uuid, text, text, text)
  to authenticated;

create or replace function public.apply_to_gig(p_gig_post_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  actor uuid := (select auth.uid());
  applicant_name_value text;
begin
  if actor is null then raise exception 'Sign in to apply for a gig'; end if;
  select p.name into applicant_name_value
  from public.profiles p where p.id = actor;
  return public.apply_to_gig(
    p_gig_post_id,
    coalesce(nullif(btrim(applicant_name_value), ''), 'Campus member'),
    'Additional details were not provided by this app version.',
    null
  );
end;
$$;
revoke all on function public.apply_to_gig(uuid) from public;
grant execute on function public.apply_to_gig(uuid) to authenticated;

create or replace function public.review_gig_application(
  p_application_id uuid,
  p_decision text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  actor uuid := (select auth.uid());
  gig_post_uuid uuid;
  gig_row public.wanted_posts%rowtype;
  application_row public.gig_applications%rowtype;
  selected_count integer;
  rejected_count integer := 0;
  final_status text;
  conversation_uuid uuid;
begin
  if actor is null then raise exception 'Sign in to review gig applications'; end if;
  if p_decision not in ('approve', 'reject') then
    raise exception 'Choose approve or reject';
  end if;

  select a.gig_post_id into gig_post_uuid
  from public.gig_applications a
  where a.id = p_application_id;
  if not found then raise exception 'Gig application not found'; end if;

  select * into gig_row
  from public.wanted_posts
  where id = gig_post_uuid and post_type = 'gig'
  for update;
  if not found or gig_row.user_id <> actor then
    raise exception 'Only the advertiser can review this application';
  end if;

  select * into application_row
  from public.gig_applications
  where id = p_application_id
  for update;
  if not found or application_row.status <> 'applied' then
    raise exception 'This application has already been reviewed';
  end if;

  if p_decision = 'reject' then
    update public.gig_applications
    set status = 'rejected', updated_at = now()
    where id = p_application_id;
    update public.messages
    set kind = 'gig_application_reviewed'
    where gig_application_id = p_application_id and kind = 'gig_application';
    perform public.send_gig_support_message(
      application_row.applicant_id,
      gig_row.user_id,
      application_row.id,
      'We’re sorry, but you do not qualify for “' || gig_row.title ||
        '”. Thank you for your interest, and we hope you find another opportunity soon.',
      'gig_rejected'
    );
    return jsonb_build_object('decision', 'rejected', 'closed', false);
  end if;

  select count(*)::integer into selected_count
  from public.gig_applications
  where gig_post_id = gig_post_uuid and status = 'selected';
  if selected_count >= coalesce(gig_row.gig_people_needed, 1) then
    rejected_count := public.close_full_gig(gig_post_uuid);
    return jsonb_build_object(
      'decision', 'rejected',
      'closed', true,
      'auto_rejected_count', rejected_count
    );
  end if;

  conversation_uuid := application_row.conversation_id;
  if conversation_uuid is null then
    select c.id into conversation_uuid
    from public.conversations c
    where c.listing_id is null and c.wanted_post_id is null
      and (
        (c.participant_a = actor and c.participant_b = application_row.applicant_id)
        or (c.participant_a = application_row.applicant_id and c.participant_b = actor)
      )
    limit 1;
    if conversation_uuid is null then
      insert into public.conversations (participant_a, participant_b)
      values (actor, application_row.applicant_id)
      on conflict do nothing
      returning id into conversation_uuid;
      if conversation_uuid is null then
        select c.id into conversation_uuid
        from public.conversations c
        where c.listing_id is null and c.wanted_post_id is null
          and (
            (c.participant_a = actor and c.participant_b = application_row.applicant_id)
            or (c.participant_a = application_row.applicant_id and c.participant_b = actor)
          )
        limit 1;
      end if;
    end if;
    update public.gig_applications
    set conversation_id = conversation_uuid
    where id = p_application_id;
  end if;
  if conversation_uuid is null then
    raise exception 'Could not open the applicant inbox';
  end if;

  update public.gig_applications
  set status = 'selected', updated_at = now()
  where id = p_application_id;
  update public.messages
  set kind = 'gig_application_reviewed'
  where gig_application_id = p_application_id and kind = 'gig_application';

  perform public.send_gig_support_message(
    application_row.applicant_id,
    actor,
    application_row.id,
    'Congratulations! You qualify for “' || gig_row.title ||
      '”. Use the button below to message the advertiser.',
    'gig_selected',
    conversation_uuid
  );

  rejected_count := public.close_full_gig(gig_post_uuid);
  select status into final_status
  from public.wanted_posts where id = gig_post_uuid;

  return jsonb_build_object(
    'decision', 'selected',
    'closed', final_status = 'closed',
    'auto_rejected_count', rejected_count
  );
end;
$$;
revoke all on function public.review_gig_application(uuid, text) from public;
grant execute on function public.review_gig_application(uuid, text)
  to authenticated;

create or replace function public.select_gig_applicant(
  p_gig_post_id uuid,
  p_applicant_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  application_uuid uuid;
begin
  select a.id into application_uuid
  from public.gig_applications a
  where a.gig_post_id = p_gig_post_id
    and a.applicant_id = p_applicant_id;
  if application_uuid is null then
    raise exception 'That applicant has not applied';
  end if;
  return public.review_gig_application(application_uuid, 'approve');
end;
$$;
revoke all on function public.select_gig_applicant(uuid, uuid) from public;
grant execute on function public.select_gig_applicant(uuid, uuid)
  to authenticated;
