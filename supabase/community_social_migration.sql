-- Campy community + social layer.
-- Run after wallet_payments_migration.sql (i.e. after the full migration set).
--
-- Adds:
--   * Wants/Gigs: a post_type on wanted_posts, likes and comments, plus the
--     RPCs the app uses (toggle_wanted_like, wanted_post_summary,
--     add_wanted_comment, record_wanted_share).
--   * Per-event ticket scanning: each ticket tracks scans_used against its
--     seats, so a couples ticket (seats = 2) needs two gate scans before it is
--     fully redeemed.
--   * Admin broadcast: admin_broadcast() sends a campy_announcement to an
--     audience, and admin_list_broadcasts() reads recent ones back.
--
-- NOTE ON scan_event_ticket: its signature is unchanged
-- (public.scan_event_ticket(text) returns jsonb) so the existing client call
-- keeps working. The returned JSON keeps the old keys ('status', 'message',
-- 'buyer_name', 'ticket_type', 'seats', 'event_title') and adds the new ones
-- ('ok', 'ticket_id', 'scans_used', 'remaining', 'fully_redeemed', 'redeemed_at').
--
-- Everything here is idempotent: safe to run more than once.

-- ===========================================================================
-- 0. Allow the new notification kind (keep every kind allowed so far)
-- ===========================================================================

alter table public.notifications drop constraint if exists notifications_kind_check;
alter table public.notifications add constraint notifications_kind_check
  check (kind in (
    'new_listing', 'purchase_request', 'order_accepted', 'order_rejected',
    'new_message', 'campy_announcement', 'tutor_available',
    'order_completed', 'review_received',
    'new_wanted', 'welcome', 'campy_official_message',
    'event_sold', 'event_ticket', 'event_reminder',
    'wallet_deposit', 'wallet_withdrawal', 'wallet_transfer', 'wallet_received',
    'wallet_payment',
    'wanted_comment'
  ));

-- ===========================================================================
-- 1. Wants / Gigs: post_type, likes and comments
-- ===========================================================================

-- A wanted_posts row is either a WANT (someone looking for something) or a GIG
-- (someone offering a service). Default keeps every existing row a WANT.
alter table public.wanted_posts
  add column if not exists post_type text not null default 'wanted';
alter table public.wanted_posts drop constraint if exists wanted_posts_post_type_check;
alter table public.wanted_posts add constraint wanted_posts_post_type_check
  check (post_type in ('wanted', 'gig'));

alter table public.wanted_posts
  add column if not exists share_count integer not null default 0;
alter table public.wanted_posts drop constraint if exists wanted_posts_share_count_check;
alter table public.wanted_posts add constraint wanted_posts_share_count_check
  check (share_count >= 0);

create table if not exists public.wanted_post_likes (
  post_id uuid not null references public.wanted_posts(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (post_id, user_id)
);

create table if not exists public.wanted_post_comments (
  id uuid primary key default gen_random_uuid(),
  post_id uuid not null references public.wanted_posts(id) on delete cascade,
  author_id uuid not null references public.profiles(id) on delete cascade,
  body text not null check (char_length(body) between 1 and 1000),
  created_at timestamptz not null default now()
);

create index if not exists wanted_post_likes_post_idx
  on public.wanted_post_likes (post_id);
create index if not exists wanted_post_comments_post_idx
  on public.wanted_post_comments (post_id, created_at);

alter table public.wanted_post_likes enable row level security;
alter table public.wanted_post_comments enable row level security;

-- Likes and comments are readable by everyone; writes belong to their owner.
drop policy if exists "Wanted likes are readable" on public.wanted_post_likes;
create policy "Wanted likes are readable" on public.wanted_post_likes
  for select to anon, authenticated using (true);
drop policy if exists "Members like wanted posts" on public.wanted_post_likes;
create policy "Members like wanted posts" on public.wanted_post_likes
  for insert to authenticated with check (user_id = (select auth.uid()));
drop policy if exists "Members remove their own wanted like" on public.wanted_post_likes;
create policy "Members remove their own wanted like" on public.wanted_post_likes
  for delete to authenticated using (user_id = (select auth.uid()));

drop policy if exists "Wanted comments are readable" on public.wanted_post_comments;
create policy "Wanted comments are readable" on public.wanted_post_comments
  for select to anon, authenticated using (true);
drop policy if exists "Members comment on wanted posts" on public.wanted_post_comments;
create policy "Members comment on wanted posts" on public.wanted_post_comments
  for insert to authenticated with check (author_id = (select auth.uid()));
drop policy if exists "Authors or post owners delete wanted comments" on public.wanted_post_comments;
create policy "Authors or post owners delete wanted comments" on public.wanted_post_comments
  for delete to authenticated using (
    author_id = (select auth.uid())
    or exists (
      select 1 from public.wanted_posts w
      where w.id = post_id and w.user_id = (select auth.uid())
    )
  );

grant select on public.wanted_post_likes, public.wanted_post_comments
  to anon, authenticated;
grant insert, delete on public.wanted_post_likes to authenticated;
grant insert, delete on public.wanted_post_comments to authenticated;

-- Toggle the caller's like and report the new state.
drop function if exists public.toggle_wanted_like(uuid);
create or replace function public.toggle_wanted_like(p_post_id uuid)
returns jsonb language plpgsql security definer set search_path = ''
as $$
declare
  actor uuid := (select auth.uid());
  liked boolean;
  like_count integer;
begin
  if actor is null then raise exception 'Sign in to like a post'; end if;
  if not exists (select 1 from public.wanted_posts where id = p_post_id) then
    raise exception 'That post no longer exists';
  end if;

  delete from public.wanted_post_likes
  where post_id = p_post_id and user_id = actor;

  if found then
    liked := false;
  else
    insert into public.wanted_post_likes (post_id, user_id)
    values (p_post_id, actor)
    on conflict (post_id, user_id) do nothing;
    liked := true;
  end if;

  select count(*)::int into like_count
  from public.wanted_post_likes
  where post_id = p_post_id;

  return jsonb_build_object('liked', liked, 'like_count', coalesce(like_count, 0));
end;
$$;
revoke all on function public.toggle_wanted_like(uuid) from public;
grant execute on function public.toggle_wanted_like(uuid) to authenticated;

-- One call that returns every social counter for a post.
drop function if exists public.wanted_post_summary(uuid);
create or replace function public.wanted_post_summary(p_post_id uuid)
returns jsonb language plpgsql stable security definer set search_path = ''
as $$
declare
  actor uuid := (select auth.uid());
  like_count integer;
  comment_count integer;
  share_count integer;
  liked boolean;
begin
  select count(*)::int into like_count
  from public.wanted_post_likes where post_id = p_post_id;
  select count(*)::int into comment_count
  from public.wanted_post_comments where post_id = p_post_id;
  select coalesce(w.share_count, 0) into share_count
  from public.wanted_posts w where w.id = p_post_id;
  liked := actor is not null and exists (
    select 1 from public.wanted_post_likes
    where post_id = p_post_id and user_id = actor
  );

  return jsonb_build_object(
    'like_count', coalesce(like_count, 0),
    'comment_count', coalesce(comment_count, 0),
    'share_count', coalesce(share_count, 0),
    'liked', coalesce(liked, false)
  );
end;
$$;
revoke all on function public.wanted_post_summary(uuid) from public;
grant execute on function public.wanted_post_summary(uuid) to authenticated;

-- Add a comment and tell the post author someone replied.
drop function if exists public.add_wanted_comment(uuid, text);
create or replace function public.add_wanted_comment(p_post_id uuid, p_body text)
returns uuid language plpgsql security definer set search_path = ''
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

  select user_id into author from public.wanted_posts where id = p_post_id;
  if author is null then raise exception 'That post no longer exists'; end if;

  insert into public.wanted_post_comments (post_id, author_id, body)
  values (p_post_id, actor, body_value)
  returning id into comment_uuid;

  if author <> actor then
    insert into public.notifications
      (recipient_id, sender_id, kind, title, body, data)
    values (
      author, actor, 'wanted_comment', 'New comment',
      'Someone commented on your post: ' || left(body_value, 120),
      jsonb_build_object('post_id', p_post_id, 'comment_id', comment_uuid)
    );
  end if;

  return comment_uuid;
end;
$$;
revoke all on function public.add_wanted_comment(uuid, text) from public;
grant execute on function public.add_wanted_comment(uuid, text) to authenticated;

-- Bump the share counter (clients have no direct write on share_count).
drop function if exists public.record_wanted_share(uuid);
create or replace function public.record_wanted_share(p_post_id uuid)
returns void language plpgsql security definer set search_path = ''
as $$
begin
  update public.wanted_posts
  set share_count = share_count + 1
  where id = p_post_id;
end;
$$;
revoke all on function public.record_wanted_share(uuid) from public;
grant execute on function public.record_wanted_share(uuid) to authenticated;

-- ===========================================================================
-- 2. Per-event ticket scanning: each ticket has seats, a scan spends one
-- ===========================================================================

alter table public.event_tickets
  add column if not exists scans_used integer not null default 0;
alter table public.event_tickets
  add column if not exists seats integer not null default 1;
alter table public.event_tickets drop constraint if exists event_tickets_scans_used_check;
alter table public.event_tickets add constraint event_tickets_scans_used_check
  check (scans_used >= 0);

-- Gate check. Each scan uses one seat; a couples ticket (seats = 2) is only
-- marked redeemed once scans_used reaches its seats. The optional p_event_id
-- scopes the gate to one event: a ticket from a different event is rejected as
-- invalid even when it belongs to the same host. The payload carries the old
-- keys plus scans_used / remaining / fully_redeemed.
drop function if exists public.scan_event_ticket(text);
drop function if exists public.scan_event_ticket(text, uuid);
create or replace function public.scan_event_ticket(
  p_qr_code text,
  p_event_id uuid default null
)
returns jsonb language plpgsql security definer set search_path = ''
as $$
declare
  actor uuid := (select auth.uid());
  ticket public.event_tickets%rowtype;
  ev public.events%rowtype;
  new_scans integer;
  remaining integer;
  fully boolean;
begin
  if actor is null then raise exception 'Sign in to verify tickets'; end if;
  if char_length(btrim(coalesce(p_qr_code, ''))) < 4 then
    raise exception 'That code is not a Campy ticket';
  end if;

  select * into ticket
  from public.event_tickets
  where qr_code = btrim(p_qr_code)
  limit 1;

  if not found then
    return jsonb_build_object(
      'ok', false, 'status', 'invalid',
      'message', 'This ticket was not found');
  end if;

  if ticket.host_id <> actor then
    return jsonb_build_object(
      'ok', false, 'status', 'invalid',
      'message', 'This ticket belongs to another host');
  end if;

  -- When the gate is opened for a specific event, a ticket from any other
  -- event is rejected as invalid, so a host can never redeem the wrong event's
  -- ticket even though both belong to them.
  if p_event_id is not null and ticket.event_id <> p_event_id then
    return jsonb_build_object(
      'ok', false, 'status', 'invalid',
      'message', 'This ticket is for a different event',
      'ticket_id', ticket.id,
      'buyer_name', ticket.buyer_name,
      'ticket_type', ticket.ticket_type,
      'seats', ticket.seats,
      'event_title', (select title from public.events where id = ticket.event_id));
  end if;

  select * into ev from public.events where id = ticket.event_id;

  if ticket.status = 'refunded' then
    return jsonb_build_object(
      'ok', false, 'status', 'refunded',
      'message', 'This ticket was refunded',
      'ticket_id', ticket.id,
      'buyer_name', ticket.buyer_name,
      'ticket_type', ticket.ticket_type,
      'seats', ticket.seats,
      'scans_used', ticket.scans_used,
      'remaining', greatest(ticket.seats - ticket.scans_used, 0),
      'fully_redeemed', false,
      'event_title', ev.title,
      'redeemed_at', ticket.redeemed_at);
  end if;

  if ticket.status = 'redeemed' then
    return jsonb_build_object(
      'ok', false, 'status', 'redeemed',
      'message', 'Ticket already redeemed',
      'ticket_id', ticket.id,
      'buyer_name', ticket.buyer_name,
      'ticket_type', ticket.ticket_type,
      'seats', ticket.seats,
      'scans_used', ticket.scans_used,
      'remaining', greatest(ticket.seats - ticket.scans_used, 0),
      'fully_redeemed', true,
      'event_title', ev.title,
      'redeemed_at', ticket.redeemed_at);
  end if;

  -- A valid ticket: spend one seat.
  new_scans := coalesce(ticket.scans_used, 0) + 1;
  remaining := greatest(ticket.seats - new_scans, 0);
  fully := new_scans >= ticket.seats;

  update public.event_tickets
  set scans_used = new_scans,
      status = case when fully then 'redeemed' else status end,
      redeemed_at = case when fully then now() else redeemed_at end,
      redeemed_by = case when fully then actor else redeemed_by end
  where id = ticket.id;

  return jsonb_build_object(
    'ok', true,
    'status', case when fully then 'redeemed' else 'ok' end,
    'message', case
      when fully then 'Verified · ticket fully redeemed'
      when remaining = 1 then 'Verified · 1 more scan needed'
      else 'Verified · ' || remaining || ' more scans needed'
    end,
    'ticket_id', ticket.id,
    'buyer_name', ticket.buyer_name,
    'ticket_type', ticket.ticket_type,
    'seats', ticket.seats,
    'scans_used', new_scans,
    'remaining', remaining,
    'fully_redeemed', fully,
    'event_title', ev.title,
    'redeemed_at', case when fully then now() else ticket.redeemed_at end);
end;
$$;
revoke all on function public.scan_event_ticket(text, uuid) from public;
grant execute on function public.scan_event_ticket(text, uuid) to authenticated;

-- ===========================================================================
-- 3. Admin broadcast / announcement inbox
-- ===========================================================================

-- Send a campy_announcement to an audience and report how many were sent.
-- audience: 'all' | 'vendors' (verified/vendor accounts) | 'university'
-- (members of the admin's own university).
drop function if exists public.admin_broadcast(text, text, text);
create or replace function public.admin_broadcast(
  p_title text,
  p_body text,
  p_audience text default 'all'
)
returns integer language plpgsql security definer set search_path = ''
as $$
declare
  actor uuid := (select auth.uid());
  audience text := lower(btrim(coalesce(p_audience, 'all')));
  admin_university uuid;
  created integer;
begin
  if not (select public.is_campy_admin()) then
    raise exception 'Only Campy admins can send announcements';
  end if;
  if char_length(btrim(coalesce(p_title, ''))) < 1
    or char_length(btrim(coalesce(p_title, ''))) > 160 then
    raise exception 'Give the announcement a title of up to 160 characters';
  end if;
  if char_length(coalesce(p_body, '')) > 1000 then
    raise exception 'Keep the announcement under 1000 characters';
  end if;
  if audience not in ('all', 'vendors', 'university') then
    raise exception 'Unknown audience: %', p_audience;
  end if;

  select university_id into admin_university
  from public.profiles where id = actor;
  if audience = 'university' and admin_university is null then
    raise exception 'Your admin account has no university to target';
  end if;

  with targets as (
    select p.id
    from public.profiles p
    where p.id <> actor
      and (
        audience = 'all'
        or (audience = 'vendors' and (
             p.is_verified
             or p.account_type = 'vendor'
             or exists (
               select 1 from public.vendor_shops s
               where s.owner_id = p.id and s.status = 'verified'
             )
        ))
        or (audience = 'university' and p.university_id = admin_university)
      )
  )
  insert into public.notifications
    (recipient_id, sender_id, kind, title, body, data)
  select t.id, actor, 'campy_announcement', btrim(p_title),
    coalesce(p_body, ''),
    jsonb_build_object('audience', audience, 'broadcast', true)
  from targets t;

  get diagnostics created = row_count;
  return created;
end;
$$;
revoke all on function public.admin_broadcast(text, text, text) from public;
grant execute on function public.admin_broadcast(text, text, text) to authenticated;

-- Recent campy_announcement rows, for the admin inbox. Admins only.
drop function if exists public.admin_list_broadcasts(integer);
create or replace function public.admin_list_broadcasts(p_limit integer default 50)
returns setof public.notifications
language plpgsql stable security definer set search_path = ''
as $$
begin
  if not (select public.is_campy_admin()) then
    raise exception 'Only Campy admins can view announcements';
  end if;
  return query
  select n.*
  from public.notifications n
  where n.kind = 'campy_announcement'
  order by n.created_at desc
  limit greatest(1, least(coalesce(p_limit, 50), 500));
end;
$$;
revoke all on function public.admin_list_broadcasts(integer) from public;
grant execute on function public.admin_list_broadcasts(integer) to authenticated;

-- ===========================================================================
-- 4. create_wanted_post gains a post_type (Wants vs Gigs)
-- ===========================================================================
-- The original 9-argument version always created a WANT. This rebuilds it with
-- an extra p_post_type argument (default 'wanted') and drops the old signature
-- so there is exactly one function and no ambiguous overload.

drop function if exists public.create_wanted_post(
  uuid, uuid, text, text, numeric, numeric, uuid, text, text
);

create or replace function public.create_wanted_post(
  p_university_id uuid,
  p_category_id uuid,
  p_title text,
  p_description text,
  p_budget_min numeric,
  p_budget_max numeric,
  p_place_id uuid default null,
  p_place_position text default null,
  p_place_note text default null,
  p_post_type text default 'wanted'
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  author uuid := (select auth.uid());
  post_uuid uuid;
  kind text := case
    when lower(btrim(coalesce(p_post_type, 'wanted'))) = 'gig' then 'gig'
    else 'wanted'
  end;
begin
  if author is null then raise exception 'Sign in before posting a request'; end if;
  if length(trim(coalesce(p_title, ''))) < 2 then raise exception 'Add a short title'; end if;
  if coalesce(p_budget_min, 0) < 0 or coalesce(p_budget_max, 0) < 0 then
    raise exception 'Budget cannot be negative';
  end if;
  if p_budget_min is not null and p_budget_max is not null and p_budget_min > p_budget_max then
    raise exception 'Minimum budget cannot exceed the maximum';
  end if;

  insert into public.wanted_posts (
    user_id, university_id, category_id, title, description,
    budget_min, budget_max, status, post_type,
    place_id, place_position, place_note
  ) values (
    author, p_university_id, p_category_id, trim(p_title),
    coalesce(p_description, ''), p_budget_min, p_budget_max, 'open', kind,
    p_place_id, coalesce(nullif(p_place_position, ''), 'at'),
    nullif(btrim(coalesce(p_place_note, '')), '')
  ) returning id into post_uuid;

  return post_uuid;
end;
$$;
revoke all on function public.create_wanted_post(
  uuid, uuid, text, text, numeric, numeric, uuid, text, text, text
) from public;
grant execute on function public.create_wanted_post(
  uuid, uuid, text, text, numeric, numeric, uuid, text, text, text
) to authenticated;
