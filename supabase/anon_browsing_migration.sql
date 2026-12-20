-- Anonymous (guest) browsing for the Campy marketplace.
--
-- Before this migration, every read policy targeted `authenticated`, so a
-- visitor who had not signed in could not load the feed at all. This grants
-- the `anon` role read-only access to the tables the home feed needs, while
-- keeping writes and private data locked down.
--
-- Run once in the Supabase SQL editor (Dashboard -> SQL Editor -> Run).
-- Safe to re-run: every policy is dropped before it is recreated.

-- ---------------------------------------------------------------------------
-- Column-level read grants for the anonymous role
-- ---------------------------------------------------------------------------

grant select on public.listings to anon;
grant select on public.listing_photos to anon;
grant select on public.categories to anon;
grant select on public.universities to anon;
grant select on public.wanted_posts to anon;
grant select on public.places to anon;
grant select on public.events to anon;
grant execute on function public.event_ticket_quote(uuid, text) to anon;

-- ---------------------------------------------------------------------------
-- Row Level Security policies: guests only ever see public content
-- ---------------------------------------------------------------------------

-- Active listings are visible to everyone.
drop policy if exists "Guests read active listings" on public.listings;
create policy "Guests read active listings" on public.listings
  for select to anon using (status = 'active');

-- Photos are visible when their listing is active.
drop policy if exists "Guests read photos of active listings" on public.listing_photos;
create policy "Guests read photos of active listings" on public.listing_photos
  for select to anon using (
    exists (
      select 1 from public.listings l
      where l.id = listing_id and l.status = 'active'
    )
  );

-- Active categories and universities are visible to everyone.
drop policy if exists "Guests read active categories" on public.categories;
create policy "Guests read active categories" on public.categories
  for select to anon using (is_active);

drop policy if exists "Guests read active universities" on public.universities;
create policy "Guests read active universities" on public.universities
  for select to anon using (is_active);

-- Open wanted posts are visible to everyone.
drop policy if exists "Guests read open wanted posts" on public.wanted_posts;
create policy "Guests read open wanted posts" on public.wanted_posts
  for select to anon using (status = 'open');

-- Live active events are visible to everyone, while purchase writes stay protected.
drop policy if exists "Guests read active events" on public.events;
create policy "Guests read active events" on public.events
  for select to anon using (
    status = 'active'
    and sales_close_at >= now()
  );

-- Public (non-hidden) places are visible to everyone.
drop policy if exists "Guests read visible places" on public.places;
create policy "Guests read visible places" on public.places
  for select to anon using (status <> 'hidden');

-- ---------------------------------------------------------------------------
-- Seller display names on the feed
-- ---------------------------------------------------------------------------
-- `public_profiles` is a security-definer view that exposes only the safe
-- profile columns, so it can be granted to guests directly.
grant select on public.public_profiles to anon;
