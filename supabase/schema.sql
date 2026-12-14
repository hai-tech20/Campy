-- Campy MVP schema. Run this in the Supabase SQL Editor.
-- Authentication accepts any email address; email_domain is campus metadata only.

create extension if not exists pgcrypto;

create table if not exists public.universities (
  id uuid primary key default gen_random_uuid(),
  name text not null unique,
  city text,
  country text,
  latitude double precision check (latitude between -90 and 90),
  longitude double precision check (longitude between -180 and 180),
  email_domain text,
  is_active boolean not null default true,
  created_at timestamptz not null default now()
);

create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  name text not null default 'Campus member',
  phone text,
  photo_url text,
  university_id uuid references public.universities(id) on delete set null,
  faculty text,
  year_of_study smallint check (year_of_study between 1 and 20),
  campus_area text,
  rating_avg numeric(3, 2) not null default 0 check (rating_avg between 0 and 5),
  rating_count integer not null default 0 check (rating_count >= 0),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.categories (
  id uuid primary key default gen_random_uuid(),
  name text not null unique,
  slug text not null unique,
  sort_order integer not null default 0,
  is_active boolean not null default true,
  created_at timestamptz not null default now()
);

insert into public.categories (name, slug, sort_order) values
  ('Textbooks and study materials', 'textbooks', 1),
  ('Electronics', 'electronics', 2),
  ('Furniture and room items', 'furniture-room', 3),
  ('Clothing and accessories', 'clothing', 4),
  ('Food and snacks', 'food', 5),
  ('Tutoring and academic services', 'tutoring', 6),
  ('Other services', 'other-services', 7),
  ('Accommodation and property', 'accommodation', 8),
  ('Tickets and events', 'tickets-events', 9),
  ('Free stuff', 'free', 10),
  ('Other', 'other', 11)
on conflict (slug) do nothing;

create table if not exists public.listings (
  id uuid primary key default gen_random_uuid(),
  seller_id uuid not null references public.profiles(id) on delete cascade,
  university_id uuid references public.universities(id) on delete set null,
  category_id uuid references public.categories(id) on delete set null,
  title text not null check (char_length(title) between 2 and 120),
  description text not null default '' check (char_length(description) <= 5000),
  search_vector tsvector generated always as (
    to_tsvector('simple', coalesce(title, '') || ' ' || coalesce(description, ''))
  ) stored,
  price numeric(12, 2) check (price is null or price >= 0),
  is_free boolean not null default false,
  is_negotiable boolean not null default false,
  item_condition text check (item_condition in ('new', 'like_new', 'good', 'fair', 'not_applicable')),
  pickup_location text,
  status text not null default 'active' check (status in ('active', 'paused', 'sold', 'deleted')),
  boosted_until timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (not is_free or coalesce(price, 0) = 0)
);

create table if not exists public.listing_photos (
  id uuid primary key default gen_random_uuid(),
  listing_id uuid not null references public.listings(id) on delete cascade,
  storage_path text not null unique,
  sort_order smallint not null default 0 check (sort_order between 0 and 7),
  created_at timestamptz not null default now(),
  unique (listing_id, sort_order)
);

create table if not exists public.wanted_posts (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  university_id uuid references public.universities(id) on delete set null,
  category_id uuid references public.categories(id) on delete set null,
  title text not null check (char_length(title) between 2 and 120),
  description text not null default '' check (char_length(description) <= 5000),
  budget_min numeric(12, 2) check (budget_min is null or budget_min >= 0),
  budget_max numeric(12, 2) check (budget_max is null or budget_max >= 0),
  photo_path text,
  status text not null default 'open' check (status in ('open', 'found', 'closed')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (budget_min is null or budget_max is null or budget_min <= budget_max)
);

create table if not exists public.conversations (
  id uuid primary key default gen_random_uuid(),
  participant_a uuid not null references public.profiles(id) on delete cascade,
  participant_b uuid not null references public.profiles(id) on delete cascade,
  listing_id uuid references public.listings(id) on delete cascade,
  wanted_post_id uuid references public.wanted_posts(id) on delete cascade,
  created_at timestamptz not null default now(),
  check (participant_a <> participant_b),
  check ((listing_id is not null) <> (wanted_post_id is not null))
);

create table if not exists public.messages (
  id uuid primary key default gen_random_uuid(),
  conversation_id uuid not null references public.conversations(id) on delete cascade,
  sender_id uuid not null references public.profiles(id) on delete cascade,
  body text check (body is null or char_length(body) <= 5000),
  image_path text,
  read_at timestamptz,
  created_at timestamptz not null default now(),
  check (nullif(trim(body), '') is not null or image_path is not null)
);

create table if not exists public.deals (
  id uuid primary key default gen_random_uuid(),
  listing_id uuid not null references public.listings(id) on delete cascade,
  buyer_id uuid not null references public.profiles(id) on delete cascade,
  seller_id uuid not null references public.profiles(id) on delete cascade,
  status text not null default 'pending' check (status in ('pending', 'completed', 'cancelled')),
  buyer_confirmed_at timestamptz,
  seller_confirmed_at timestamptz,
  completed_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (listing_id, buyer_id),
  check (buyer_id <> seller_id),
  check ((status <> 'completed') or completed_at is not null)
);

create table if not exists public.favorites (
  user_id uuid not null references public.profiles(id) on delete cascade,
  listing_id uuid not null references public.listings(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (user_id, listing_id)
);

create table if not exists public.blocks (
  user_id uuid not null references public.profiles(id) on delete cascade,
  blocked_user_id uuid not null references public.profiles(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (user_id, blocked_user_id),
  check (user_id <> blocked_user_id)
);

create table if not exists public.reviews (
  id uuid primary key default gen_random_uuid(),
  reviewer_id uuid not null references public.profiles(id) on delete cascade,
  reviewed_id uuid not null references public.profiles(id) on delete cascade,
  listing_id uuid not null references public.listings(id) on delete cascade,
  stars smallint not null check (stars between 1 and 5),
  comment text check (comment is null or char_length(comment) <= 2000),
  created_at timestamptz not null default now(),
  unique (reviewer_id, listing_id),
  check (reviewer_id <> reviewed_id)
);

create or replace function public.refresh_profile_rating(profile_id uuid)
returns void
language sql
security definer
set search_path = ''
as $$
  update public.profiles p
  set rating_avg = coalesce(r.avg_stars, 0),
      rating_count = coalesce(r.review_count, 0)
  from (
    select coalesce(round(avg(stars)::numeric, 2), 0) as avg_stars,
           count(*)::integer as review_count
    from public.reviews
    where reviewed_id = profile_id
  ) r
  where p.id = profile_id;
$$;

create or replace function public.update_profile_rating_from_review()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if tg_op = 'DELETE' then
    perform public.refresh_profile_rating(old.reviewed_id);
    return old;
  end if;
  perform public.refresh_profile_rating(new.reviewed_id);
  return new;
end;
$$;
revoke all on function public.refresh_profile_rating(uuid) from public;
revoke all on function public.update_profile_rating_from_review() from public;

drop trigger if exists reviews_refresh_profile_rating on public.reviews;
create trigger reviews_refresh_profile_rating
  after insert or delete on public.reviews
  for each row execute function public.update_profile_rating_from_review();

create table if not exists public.reports (
  id uuid primary key default gen_random_uuid(),
  reporter_id uuid not null references public.profiles(id) on delete cascade,
  target_type text not null check (target_type in ('profile', 'listing', 'wanted_post', 'conversation', 'message')),
  target_id uuid not null,
  reason text not null check (char_length(reason) between 2 and 1000),
  status text not null default 'open' check (status in ('open', 'reviewing', 'actioned', 'dismissed')),
  reviewed_by uuid references public.profiles(id) on delete set null,
  reviewed_at timestamptz,
  created_at timestamptz not null default now()
);

create table if not exists public.push_tokens (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  token text not null unique,
  platform text not null check (platform in ('ios', 'android', 'web')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.admin_users (
  user_id uuid primary key references public.profiles(id) on delete cascade,
  created_at timestamptz not null default now()
);

create table if not exists public.university_requests (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  university_name text not null check (char_length(university_name) between 2 and 160),
  city text,
  country text,
  status text not null default 'pending' check (status in ('pending', 'approved', 'declined')),
  created_at timestamptz not null default now()
);

create index if not exists listings_feed_idx
  on public.listings (university_id, status, created_at desc);
create index if not exists listings_category_idx
  on public.listings (category_id, status, created_at desc);
create index if not exists listings_seller_idx
  on public.listings (seller_id, status, created_at desc);
create index if not exists listings_search_idx
  on public.listings using gin (search_vector);
create index if not exists wanted_feed_idx
  on public.wanted_posts (university_id, status, created_at desc);
create index if not exists messages_conversation_idx
  on public.messages (conversation_id, created_at);
create index if not exists deals_buyer_idx on public.deals (buyer_id, status);
create index if not exists deals_seller_idx on public.deals (seller_id, status);
create index if not exists reports_queue_idx
  on public.reports (status, created_at desc);
create index if not exists reviews_reviewed_idx
  on public.reviews (reviewed_id, created_at desc);

create or replace function public.set_updated_at()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  new.updated_at = now();
  return new;
end;
$$;
revoke all on function public.set_updated_at() from public;

drop trigger if exists profiles_set_updated_at on public.profiles;
create trigger profiles_set_updated_at before update on public.profiles
  for each row execute function public.set_updated_at();
drop trigger if exists listings_set_updated_at on public.listings;
create trigger listings_set_updated_at before update on public.listings
  for each row execute function public.set_updated_at();
drop trigger if exists wanted_posts_set_updated_at on public.wanted_posts;
create trigger wanted_posts_set_updated_at before update on public.wanted_posts
  for each row execute function public.set_updated_at();
drop trigger if exists push_tokens_set_updated_at on public.push_tokens;
create trigger push_tokens_set_updated_at before update on public.push_tokens
  for each row execute function public.set_updated_at();
drop trigger if exists deals_set_updated_at on public.deals;
create trigger deals_set_updated_at before update on public.deals
  for each row execute function public.set_updated_at();

create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.profiles (id, name)
  values (
    new.id,
    coalesce(
      nullif(trim(new.raw_user_meta_data ->> 'name'), ''),
      nullif(trim(new.raw_user_meta_data ->> 'full_name'), ''),
      nullif(split_part(coalesce(new.email, ''), '@', 1), ''),
      'Campus member'
    )
  )
  on conflict (id) do nothing;
  return new;
end;
$$;
revoke all on function public.handle_new_user() from public;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created after insert on auth.users
  for each row execute function public.handle_new_user();

create or replace function public.is_campy_admin()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.admin_users a
    where a.user_id = (select auth.uid())
  );
$$;
revoke all on function public.is_campy_admin() from public;
grant execute on function public.is_campy_admin() to authenticated;

create or replace function public.is_blocked_between(user_a uuid, user_b uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select case
    when user_a is distinct from (select auth.uid()) then false
    else exists (
      select 1 from public.blocks b
      where (b.user_id = user_a and b.blocked_user_id = user_b)
         or (b.user_id = user_b and b.blocked_user_id = user_a)
    )
  end;
$$;
revoke all on function public.is_blocked_between(uuid, uuid) from public;
grant execute on function public.is_blocked_between(uuid, uuid) to authenticated;

create or replace function public.confirm_deal(deal_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  update public.deals d
  set buyer_confirmed_at = case
        when d.buyer_id = (select auth.uid()) then now()
        else d.buyer_confirmed_at
      end,
      seller_confirmed_at = case
        when d.seller_id = (select auth.uid()) then now()
        else d.seller_confirmed_at
      end,
      status = case
        when (d.buyer_id = (select auth.uid()) and d.seller_confirmed_at is not null)
          or (d.seller_id = (select auth.uid()) and d.buyer_confirmed_at is not null)
          then 'completed'
        else d.status
      end,
      completed_at = case
        when (d.buyer_id = (select auth.uid()) and d.seller_confirmed_at is not null)
          or (d.seller_id = (select auth.uid()) and d.buyer_confirmed_at is not null)
          then now()
        else d.completed_at
      end
  where d.id = confirm_deal.deal_id
    and (select auth.uid()) in (d.buyer_id, d.seller_id)
    and d.status = 'pending';
end;
$$;
revoke all on function public.confirm_deal(uuid) from public;
grant execute on function public.confirm_deal(uuid) to authenticated;

create or replace view public.public_profiles with (security_invoker = false) as
  select id, name, photo_url, university_id, faculty, year_of_study,
         rating_avg, rating_count, created_at
  from public.profiles;
revoke all on public.public_profiles from public;
grant select on public.public_profiles to authenticated;

alter table public.universities enable row level security;
alter table public.profiles enable row level security;
alter table public.categories enable row level security;
alter table public.listings enable row level security;
alter table public.listing_photos enable row level security;
alter table public.wanted_posts enable row level security;
alter table public.conversations enable row level security;
alter table public.messages enable row level security;
alter table public.deals enable row level security;
alter table public.favorites enable row level security;
alter table public.blocks enable row level security;
alter table public.reviews enable row level security;
alter table public.reports enable row level security;
alter table public.push_tokens enable row level security;
alter table public.admin_users enable row level security;
alter table public.university_requests enable row level security;

revoke update on public.profiles from authenticated;
grant update (name, phone, photo_url, university_id, faculty, year_of_study, campus_area)
  on public.profiles to authenticated;
revoke insert on public.conversations from authenticated;
grant insert (participant_a, participant_b, listing_id, wanted_post_id)
  on public.conversations to authenticated;
revoke insert on public.messages from authenticated;
grant insert (conversation_id, sender_id, body, image_path)
  on public.messages to authenticated;
revoke update on public.messages from authenticated;
grant update (read_at) on public.messages to authenticated;
revoke insert, update on public.deals from authenticated;
grant insert (listing_id, buyer_id, seller_id) on public.deals to authenticated;
revoke insert on public.reports from authenticated;
grant insert (reporter_id, target_type, target_id, reason)
  on public.reports to authenticated;
revoke update on public.reports from authenticated;
grant update (status, reviewed_by, reviewed_at) on public.reports to authenticated;
revoke insert on public.listings from authenticated;
grant insert (seller_id, university_id, category_id, title, description, price,
              is_free, is_negotiable, item_condition, pickup_location, status)
  on public.listings to authenticated;
revoke update on public.listings from authenticated;
grant update (university_id, category_id, title, description, price, is_free,
              is_negotiable, item_condition, pickup_location, status)
  on public.listings to authenticated;
revoke insert on public.wanted_posts from authenticated;
grant insert (user_id, university_id, category_id, title, description, budget_min,
              budget_max, photo_path, status)
  on public.wanted_posts to authenticated;
revoke update on public.wanted_posts from authenticated;
grant update (university_id, category_id, title, description, budget_min,
              budget_max, photo_path, status)
  on public.wanted_posts to authenticated;

grant select on public.universities, public.profiles, public.categories,
  public.listings, public.listing_photos, public.wanted_posts,
  public.conversations, public.messages, public.deals, public.favorites,
  public.blocks, public.reviews, public.reports, public.push_tokens,
  public.university_requests to authenticated;
grant insert, update, delete on public.universities, public.categories
  to authenticated;
grant insert (listing_id, storage_path, sort_order) on public.listing_photos
  to authenticated;
grant delete on public.listing_photos to authenticated;
grant delete on public.listings, public.wanted_posts to authenticated;
grant insert (user_id, listing_id) on public.favorites to authenticated;
grant delete on public.favorites to authenticated;
grant insert (user_id, blocked_user_id) on public.blocks to authenticated;
grant delete on public.blocks to authenticated;
grant insert (reviewer_id, reviewed_id, listing_id, stars, comment)
  on public.reviews to authenticated;
grant insert (user_id, university_name, city, country), update (status)
  on public.university_requests to authenticated;
revoke insert, update, delete on public.push_tokens from authenticated;
grant insert (user_id, token, platform), update (token, platform)
  on public.push_tokens to authenticated;
grant delete on public.push_tokens to authenticated;

drop policy if exists "Active universities are readable" on public.universities;
create policy "Active universities are readable" on public.universities
  for select to authenticated using (is_active);
drop policy if exists "Admins manage universities" on public.universities;
create policy "Admins manage universities" on public.universities
  for all to authenticated using ((select public.is_campy_admin()))
  with check ((select public.is_campy_admin()));

drop policy if exists "Users read their own profile" on public.profiles;
create policy "Users read their own profile" on public.profiles
  for select to authenticated using (id = (select auth.uid()));
drop policy if exists "Users update their own profile" on public.profiles;
create policy "Users update their own profile" on public.profiles
  for update to authenticated using (id = (select auth.uid()))
  with check (id = (select auth.uid()));

drop policy if exists "Active categories are readable" on public.categories;
create policy "Active categories are readable" on public.categories
  for select to authenticated using (is_active);
drop policy if exists "Admins manage categories" on public.categories;
create policy "Admins manage categories" on public.categories
  for all to authenticated using ((select public.is_campy_admin()))
  with check ((select public.is_campy_admin()));

drop policy if exists "Listings are readable when active or owned" on public.listings;
create policy "Listings are readable when active or owned" on public.listings
  for select to authenticated using (
    (status = 'active' or seller_id = (select auth.uid()))
    and not exists (
      select 1 where public.is_blocked_between((select auth.uid()), seller_id)
    )
  );
drop policy if exists "Users create their own listings" on public.listings;
create policy "Users create their own listings" on public.listings
  for insert to authenticated with check (seller_id = (select auth.uid()));
drop policy if exists "Users update their own listings" on public.listings;
create policy "Users update their own listings" on public.listings
  for update to authenticated using (seller_id = (select auth.uid()))
  with check (seller_id = (select auth.uid()));
drop policy if exists "Users delete their own listings" on public.listings;
create policy "Users delete their own listings" on public.listings
  for delete to authenticated using (seller_id = (select auth.uid()));

drop policy if exists "Listing photos follow listing visibility" on public.listing_photos;
create policy "Listing photos follow listing visibility" on public.listing_photos
  for select to authenticated using (
    exists (
      select 1 from public.listings l
      where l.id = listing_id and (l.status = 'active' or l.seller_id = (select auth.uid()))
    )
  );
drop policy if exists "Sellers add photos to their listings" on public.listing_photos;
create policy "Sellers add photos to their listings" on public.listing_photos
  for insert to authenticated with check (
    exists (select 1 from public.listings l where l.id = listing_id and l.seller_id = (select auth.uid()))
  );
drop policy if exists "Sellers remove photos from their listings" on public.listing_photos;
create policy "Sellers remove photos from their listings" on public.listing_photos
  for delete to authenticated using (
    exists (select 1 from public.listings l where l.id = listing_id and l.seller_id = (select auth.uid()))
  );

drop policy if exists "Open wanted posts are readable" on public.wanted_posts;
create policy "Open wanted posts are readable" on public.wanted_posts
  for select to authenticated using (
    (status = 'open' or user_id = (select auth.uid()))
    and not exists (
      select 1 where public.is_blocked_between((select auth.uid()), wanted_posts.user_id)
    )
  );
drop policy if exists "Users create their own wanted posts" on public.wanted_posts;
create policy "Users create their own wanted posts" on public.wanted_posts
  for insert to authenticated with check (user_id = (select auth.uid()));
drop policy if exists "Users update their own wanted posts" on public.wanted_posts;
create policy "Users update their own wanted posts" on public.wanted_posts
  for update to authenticated using (user_id = (select auth.uid()))
  with check (user_id = (select auth.uid()));
drop policy if exists "Users delete their own wanted posts" on public.wanted_posts;
create policy "Users delete their own wanted posts" on public.wanted_posts
  for delete to authenticated using (user_id = (select auth.uid()));

drop policy if exists "Participants read their conversations" on public.conversations;
create policy "Participants read their conversations" on public.conversations
  for select to authenticated using (
    (select auth.uid()) in (participant_a, participant_b)
    and not public.is_blocked_between(
      (select auth.uid()),
      case when participant_a = (select auth.uid()) then participant_b else participant_a end
    )
  );
drop policy if exists "Users start linked conversations" on public.conversations;
create policy "Users start linked conversations" on public.conversations
  for insert to authenticated with check (
    participant_a = (select auth.uid())
    and participant_b <> (select auth.uid())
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

drop policy if exists "Conversation participants read messages" on public.messages;
create policy "Conversation participants read messages" on public.messages
  for select to authenticated using (
    exists (
      select 1 from public.conversations c
      where c.id = conversation_id
        and (select auth.uid()) in (c.participant_a, c.participant_b)
        and not public.is_blocked_between(
          (select auth.uid()),
          case when c.participant_a = (select auth.uid()) then c.participant_b else c.participant_a end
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
        and not public.is_blocked_between(
          (select auth.uid()),
          case when c.participant_a = (select auth.uid()) then c.participant_b else c.participant_a end
        )
    )
  );
drop policy if exists "Recipients mark messages read" on public.messages;
create policy "Recipients mark messages read" on public.messages
  for update to authenticated using (
    sender_id <> (select auth.uid())
    and exists (
      select 1 from public.conversations c
      where c.id = conversation_id
        and (select auth.uid()) in (c.participant_a, c.participant_b)
        and not public.is_blocked_between(
          (select auth.uid()),
          case when c.participant_a = (select auth.uid()) then c.participant_b else c.participant_a end
        )
    )
  ) with check (
    sender_id <> (select auth.uid())
    and exists (
      select 1 from public.conversations c
      where c.id = conversation_id
        and (select auth.uid()) in (c.participant_a, c.participant_b)
        and not public.is_blocked_between(
          (select auth.uid()),
          case when c.participant_a = (select auth.uid()) then c.participant_b else c.participant_a end
        )
    )
  );

drop policy if exists "Participants read deals" on public.deals;
create policy "Participants read deals" on public.deals
  for select to authenticated using (
    (select auth.uid()) in (buyer_id, seller_id)
  );
drop policy if exists "Buyers create deals for active listings" on public.deals;
create policy "Buyers create deals for active listings" on public.deals
  for insert to authenticated with check (
    buyer_id = (select auth.uid())
    and exists (
      select 1 from public.listings l
      where l.id = listing_id and l.seller_id = seller_id and l.status = 'active'
    )
    and not public.is_blocked_between((select auth.uid()), seller_id)
  );

drop policy if exists "Users manage their own favorites" on public.favorites;
create policy "Users manage their own favorites" on public.favorites
  for all to authenticated using (user_id = (select auth.uid()))
  with check (user_id = (select auth.uid()));
drop policy if exists "Users manage blocks they create" on public.blocks;
create policy "Users manage blocks they create" on public.blocks
  for all to authenticated using (user_id = (select auth.uid()))
  with check (user_id = (select auth.uid()));

drop policy if exists "Reviews are readable by signed-in users" on public.reviews;
create policy "Reviews are readable by signed-in users" on public.reviews
  for select to authenticated using (true);
drop policy if exists "Users create reviews as themselves" on public.reviews;
create policy "Users create reviews as themselves" on public.reviews
  for insert to authenticated with check (
    reviewer_id = (select auth.uid())
    and exists (
      select 1 from public.deals d
      where d.listing_id = reviews.listing_id
        and d.status = 'completed'
        and (
          (d.buyer_id = (select auth.uid()) and d.seller_id = reviewed_id)
          or (d.seller_id = (select auth.uid()) and d.buyer_id = reviewed_id)
        )
    )
  );

drop policy if exists "Users submit reports as themselves" on public.reports;
create policy "Users submit reports as themselves" on public.reports
  for insert to authenticated with check (reporter_id = (select auth.uid()));
drop policy if exists "Users and admins read reports" on public.reports;
create policy "Users and admins read reports" on public.reports
  for select to authenticated using (
    reporter_id = (select auth.uid()) or (select public.is_campy_admin())
  );
drop policy if exists "Admins review reports" on public.reports;
create policy "Admins review reports" on public.reports
  for update to authenticated using ((select public.is_campy_admin()))
  with check ((select public.is_campy_admin()));

drop policy if exists "Users manage their own push tokens" on public.push_tokens;
create policy "Users manage their own push tokens" on public.push_tokens
  for all to authenticated using (user_id = (select auth.uid()))
  with check (user_id = (select auth.uid()));

drop policy if exists "Users submit university requests" on public.university_requests;
create policy "Users submit university requests" on public.university_requests
  for insert to authenticated with check (user_id = (select auth.uid()));
drop policy if exists "Users and admins read university requests" on public.university_requests;
create policy "Users and admins read university requests" on public.university_requests
  for select to authenticated using (
    user_id = (select auth.uid()) or (select public.is_campy_admin())
  );
drop policy if exists "Admins review university requests" on public.university_requests;
create policy "Admins review university requests" on public.university_requests
  for update to authenticated using ((select public.is_campy_admin()))
  with check ((select public.is_campy_admin()));

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values (
  'campy-images',
  'campy-images',
  true,
  1048576,
  array['image/jpeg', 'image/png', 'image/webp']
)
on conflict (id) do nothing;

drop policy if exists "Campus images are publicly readable" on storage.objects;
create policy "Campus images are publicly readable" on storage.objects
  for select using (bucket_id = 'campy-images');
drop policy if exists "Signed-in users upload to their own folder" on storage.objects;
create policy "Signed-in users upload to their own folder" on storage.objects
  for insert to authenticated with check (
    bucket_id = 'campy-images'
    and (storage.foldername(name))[1] = (select auth.uid())::text
  );
drop policy if exists "Users update files in their own folder" on storage.objects;
create policy "Users update files in their own folder" on storage.objects
  for update to authenticated using (
    bucket_id = 'campy-images'
    and (storage.foldername(name))[1] = (select auth.uid())::text
  ) with check (
    bucket_id = 'campy-images'
    and (storage.foldername(name))[1] = (select auth.uid())::text
  );
drop policy if exists "Users delete files in their own folder" on storage.objects;
create policy "Users delete files in their own folder" on storage.objects
  for delete to authenticated using (
    bucket_id = 'campy-images'
    and (storage.foldername(name))[1] = (select auth.uid())::text
  );