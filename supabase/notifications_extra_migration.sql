-- Campy notifications - extra alerts.
-- Run after tutor_notifications_migration.sql.
--
-- Completes the alert set with two emitters whose flows already exist in the
-- schema so members are told when something relevant happens to them:
--
--   * order_completed  -> both the buyer and the seller are notified when a
--                         deal reaches 'completed' (confirm_deal).
--   * review_received  -> the reviewed member is notified when a review lands.
--
-- Every emitter writes through the security-definer functions, so clients still
-- have no direct insert rights on public.notifications.

-- --- Allow the new notification kinds --------------------------------------
alter table public.notifications drop constraint if exists notifications_kind_check;
alter table public.notifications add constraint notifications_kind_check
  check (kind in (
    'new_listing', 'purchase_request', 'order_accepted', 'order_rejected',
    'new_message', 'campy_announcement', 'tutor_available',
    'order_completed', 'review_received'
  ));

-- --- confirm_deal: notify both parties on completion ------------------------
create or replace function public.confirm_deal(deal_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  actor uuid := (select auth.uid());
  deal_row public.deals%rowtype;
  before_status text;
  after_status text;
  listing_title text;
begin
  select * into deal_row
  from public.deals d
  where d.id = confirm_deal.deal_id
    and actor in (d.buyer_id, d.seller_id)
  for update;
  if not found then
    raise exception 'This deal is not available';
  end if;

  before_status := deal_row.status;

  update public.deals d
  set buyer_confirmed_at = case
        when d.buyer_id = actor then now() else d.buyer_confirmed_at end,
      seller_confirmed_at = case
        when d.seller_id = actor then now() else d.seller_confirmed_at end,
      status = case
        when (d.buyer_id = actor and d.seller_confirmed_at is not null)
          or (d.seller_id = actor and d.buyer_confirmed_at is not null)
          then 'completed' else d.status end,
      completed_at = case
        when (d.buyer_id = actor and d.seller_confirmed_at is not null)
          or (d.seller_id = actor and d.buyer_confirmed_at is not null)
          then now() else d.completed_at end
  where d.id = deal_row.id
  returning status into after_status;

  if before_status <> 'completed' and after_status = 'completed' then
    select l.title into listing_title
    from public.listings l where l.id = deal_row.listing_id;

    insert into public.notifications
      (recipient_id, sender_id, kind, title, body, listing_id, deal_id, data)
    values
      (deal_row.buyer_id, actor, 'order_completed', 'Order completed',
       coalesce(listing_title, 'Your order') || ' is complete. Leave a review!',
       deal_row.listing_id, deal_row.id,
       jsonb_build_object('deal_id', deal_row.id,
         'listing_id', deal_row.listing_id, 'role', 'buyer')),
      (deal_row.seller_id, actor, 'order_completed', 'Order completed',
       coalesce(listing_title, 'Your listing') || ' is complete.',
       deal_row.listing_id, deal_row.id,
       jsonb_build_object('deal_id', deal_row.id,
         'listing_id', deal_row.listing_id, 'role', 'seller'));
  end if;
end;
$$;
revoke all on function public.confirm_deal(uuid) from public;
grant execute on function public.confirm_deal(uuid) to authenticated;

-- --- reviews: tell the member who was reviewed ------------------------------
create or replace function public.notify_review_received()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  listing_title text;
begin
  select l.title into listing_title
  from public.listings l where l.id = new.listing_id;

  insert into public.notifications
    (recipient_id, sender_id, kind, title, body, listing_id, data)
  values (
    new.reviewed_id,
    new.reviewer_id,
    'review_received',
    'New review',
    new.stars::text || '-star review'
      || coalesce(' on ' || listing_title, '')
      || coalesce(' — ' || nullif(btrim(coalesce(new.comment, '')), ''), ''),
    new.listing_id,
    jsonb_build_object('review_id', new.id, 'listing_id', new.listing_id,
      'stars', new.stars)
  );
  return new;
end;
$$;
revoke all on function public.notify_review_received() from public;
drop trigger if exists reviews_notify_received on public.reviews;
create trigger reviews_notify_received after insert on public.reviews
  for each row execute function public.notify_review_received();

-- --- Keep notifications streaming over realtime (idempotent) ----------------
do $$
begin
  if not exists (
    select 1 from pg_publication_tables
    where pubname = 'supabase_realtime'
      and schemaname = 'public'
      and tablename = 'notifications'
  ) then
    alter publication supabase_realtime add table public.notifications;
  end if;
exception when undefined_object then
  raise notice 'Enable the supabase_realtime publication in Supabase.';
end;
$$;
