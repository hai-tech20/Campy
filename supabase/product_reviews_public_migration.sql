-- Public product reviews and purchase-verified review writes.
-- Run after final_marketplace_rules_migration.sql.

alter table public.listing_reviews enable row level security;

drop policy if exists "Listing reviews readable" on public.listing_reviews;
create policy "Listing reviews readable"
  on public.listing_reviews
  for select to authenticated
  using (true);

drop policy if exists "Buyer reviews bought listing" on public.listing_reviews;
create policy "Buyer reviews bought listing"
  on public.listing_reviews
  for insert to authenticated
  with check (
    reviewer_id = (select auth.uid())
    and reviewer_id <> reviewed_seller_id
    and reviewed_seller_id = (
      select l.seller_id
      from public.listings l
      where l.id = listing_reviews.listing_id
    )
    and exists (
      select 1
      from public.deals d
      where d.listing_id = listing_reviews.listing_id
        and d.buyer_id = (select auth.uid())
        and d.status = 'completed'
    )
  );

grant insert (listing_id, reviewer_id, reviewed_seller_id, stars, comment)
  on public.listing_reviews to authenticated;

create index if not exists listing_reviews_listing_created_idx
  on public.listing_reviews (listing_id, created_at desc);

-- Only reviewer display names and photos are exposed to guests. Keep all other
-- profile fields behind the existing public_profiles access rules.
create or replace view public.listing_reviews_public as
  select
    r.id,
    r.listing_id,
    r.reviewer_id,
    coalesce(nullif(btrim(p.name), ''), 'Campus member') as reviewer_name,
    p.photo_url as reviewer_photo_url,
    r.stars,
    r.comment,
    r.created_at
  from public.listing_reviews r
  join public.profiles p on p.id = r.reviewer_id;

grant select on public.listing_reviews_public to anon, authenticated;
