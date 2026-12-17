-- ===========================================================================
-- Campy — soft-copy book downloads
-- ===========================================================================
--
-- A seller listing a "soft copy" book attaches a PDF/Word file. The app uploads
-- it to the `campy-images` bucket under `<seller-uid>/digital/<listing-id>/...`
-- and then calls set_listing_digital_file() to record the path on the listing.
--
-- Buyers only get a download button once they are entitled to the file: the app
-- offers it for a free book, or after a paid/completed deal for that listing.
-- The download itself uses a short-lived signed URL so the stored path is not a
-- permanent public link.
--
-- Idempotent: safe to run more than once.
-- ===========================================================================

alter table public.listings add column if not exists digital_file_path text;
alter table public.listings add column if not exists digital_file_name text;

-- The seller records (or replaces) the downloadable file for their own listing.
create or replace function public.set_listing_digital_file(
  p_listing_id uuid,
  p_path text,
  p_name text
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  me uuid := (select auth.uid());
  owner uuid;
begin
  if me is null then raise exception 'Sign in before attaching a file'; end if;
  if p_listing_id is null then raise exception 'Missing listing'; end if;
  if nullif(btrim(coalesce(p_path, '')), '') is null then
    raise exception 'Missing file path';
  end if;

  select seller_id into owner from public.listings where id = p_listing_id;
  if owner is null then raise exception 'That listing no longer exists'; end if;
  if owner <> me then raise exception 'Only the seller can attach this file'; end if;

  update public.listings
  set digital_file_path = btrim(p_path),
      digital_file_name = nullif(btrim(coalesce(p_name, '')), '')
  where id = p_listing_id;
end;
$$;

revoke all on function public.set_listing_digital_file(uuid, text, text) from public;
grant execute on function public.set_listing_digital_file(uuid, text, text) to authenticated;
