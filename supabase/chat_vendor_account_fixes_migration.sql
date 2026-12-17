-- Campy fixes for one-chat-per-member-pair and owner deletion.
-- Run after the existing schema and migrations.

-- Direct conversations are one thread per unordered participant pair.
create unique index if not exists conversations_direct_pair_idx
  on public.conversations (
    least(participant_a, participant_b),
    greatest(participant_a, participant_b)
  )
  where listing_id is null and wanted_post_id is null;

-- Rework order acceptance to reuse a direct conversation for the buyer/seller.
create or replace function public.respond_to_purchase_request(p_deal_id uuid, p_accept boolean)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  actor uuid := (select auth.uid());
  deal_row public.deals%rowtype;
  listing_row public.listings%rowtype;
  conversation_uuid uuid;
begin
  select * into deal_row from public.deals where id = p_deal_id for update;
  if not found or deal_row.seller_id <> actor or deal_row.status <> 'pending' then
    raise exception 'This purchase request is not available';
  end if;

  select * into listing_row from public.listings where id = deal_row.listing_id for update;
  if p_accept then
    update public.deals
    set status = 'accepted', seller_responded_at = now()
    where id = p_deal_id;

    select id into conversation_uuid
    from public.conversations
    where listing_id is null and wanted_post_id is null
      and ((participant_a = deal_row.buyer_id and participant_b = deal_row.seller_id)
        or (participant_a = deal_row.seller_id and participant_b = deal_row.buyer_id))
    limit 1;

    if conversation_uuid is null then
      insert into public.conversations (participant_a, participant_b)
      values (deal_row.buyer_id, deal_row.seller_id)
      on conflict do nothing
      returning id into conversation_uuid;

      if conversation_uuid is null then
        select id into conversation_uuid
        from public.conversations
        where listing_id is null and wanted_post_id is null
          and ((participant_a = deal_row.buyer_id and participant_b = deal_row.seller_id)
            or (participant_a = deal_row.seller_id and participant_b = deal_row.buyer_id))
        limit 1;
      end if;
    end if;

    insert into public.messages (conversation_id, sender_id, body)
    values (
      conversation_uuid,
      actor,
      'Your order request for ' || listing_row.title || ' has been approved.'
    );

  else
    update public.deals
    set status = 'rejected', seller_responded_at = now()
    where id = p_deal_id;

    update public.listings
    set quantity_available = quantity_available + deal_row.quantity,
        status = case when status = 'sold' then 'active' else status end,
        sold_at = null,
        archive_after = null
    where id = deal_row.listing_id;

    select id into conversation_uuid
    from public.conversations
    where listing_id is null and wanted_post_id is null
      and ((participant_a = deal_row.buyer_id and participant_b = deal_row.seller_id)
        or (participant_a = deal_row.seller_id and participant_b = deal_row.buyer_id))
    limit 1;

    if conversation_uuid is null then
      insert into public.conversations (participant_a, participant_b)
      values (deal_row.buyer_id, deal_row.seller_id)
      on conflict do nothing
      returning id into conversation_uuid;
      if conversation_uuid is null then
        select id into conversation_uuid
        from public.conversations
        where listing_id is null and wanted_post_id is null
          and ((participant_a = deal_row.buyer_id and participant_b = deal_row.seller_id)
            or (participant_a = deal_row.seller_id and participant_b = deal_row.buyer_id))
        limit 1;
      end if;
    end if;

    insert into public.messages (conversation_id, sender_id, body)
    values (
      conversation_uuid,
      actor,
      'Sorry, I could not approve your order request for ' || listing_row.title || '.'
    );
  end if;
end;
$$;
revoke all on function public.respond_to_purchase_request(uuid, boolean) from public;
grant execute on function public.respond_to_purchase_request(uuid, boolean) to authenticated;

create or replace function public.delete_my_listing(p_listing_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  actor uuid := (select auth.uid());
begin
  update public.listings
  set status = 'deleted', updated_at = now()
  where id = p_listing_id and seller_id = actor;
  if not found then
    raise exception 'Listing not found or you do not own it';
  end if;
end;
$$;
revoke all on function public.delete_my_listing(uuid) from public;
grant execute on function public.delete_my_listing(uuid) to authenticated;

create or replace function public.delete_my_vendor_shop()
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  actor uuid := (select auth.uid());
begin
  delete from public.vendor_shops where owner_id = actor;
  if not found then
    raise exception 'No vendor shop was found';
  end if;
end;
$$;
revoke all on function public.delete_my_vendor_shop() from public;
grant execute on function public.delete_my_vendor_shop() to authenticated;

alter table public.messages
  add column if not exists kind text not null default 'text',
  add column if not exists deal_id uuid references public.deals(id) on delete set null;

alter table public.messages drop constraint if exists messages_kind_check;
alter table public.messages add constraint messages_kind_check
  check (kind in ('text', 'image', 'order_request'));

-- Purchase requests create/reuse the buyer/seller chat and send a structured
-- order-request message. They do not create an Alerts notification.
create or replace function public.create_purchase_request(
  p_listing_id uuid,
  p_quantity integer default 1
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  buyer uuid := (select auth.uid());
  listing_row public.listings%rowtype;
  deal_uuid uuid;
  conversation_uuid uuid;
begin
  if buyer is null then raise exception 'Sign in before placing an order'; end if;
  if p_quantity is null or p_quantity < 1 then raise exception 'Quantity must be at least one'; end if;

  select * into listing_row
  from public.listings
  where id = p_listing_id
  for update;

  if not found or listing_row.status <> 'active' then
    raise exception 'This listing is no longer available';
  end if;
  if listing_row.seller_id = buyer then
    raise exception 'You cannot order your own listing';
  end if;
  if listing_row.quantity_available < p_quantity then
    raise exception 'Only % units remain', listing_row.quantity_available;
  end if;
  if public.is_blocked_between(buyer, listing_row.seller_id) then
    raise exception 'This transaction is unavailable';
  end if;

  update public.listings
  set quantity_available = quantity_available - p_quantity,
      status = case when quantity_available - p_quantity = 0 then 'sold' else status end,
      sold_at = case when quantity_available - p_quantity = 0 then now() else sold_at end,
      archive_after = case
        when quantity_available - p_quantity = 0 then now() + interval '24 hours'
        else archive_after
      end
  where id = p_listing_id;

  insert into public.deals (
    listing_id, buyer_id, seller_id, quantity, unit_price_ugx,
    status, buyer_confirmed_at
  ) values (
    listing_row.id,
    buyer,
    listing_row.seller_id,
    p_quantity,
    case when listing_row.is_free then 0 else listing_row.price end,
    'pending',
    now()
  ) returning id into deal_uuid;

  select id into conversation_uuid
  from public.conversations
  where listing_id is null and wanted_post_id is null
    and ((participant_a = buyer and participant_b = listing_row.seller_id)
      or (participant_a = listing_row.seller_id and participant_b = buyer))
  limit 1;

  if conversation_uuid is null then
    insert into public.conversations (participant_a, participant_b)
    values (buyer, listing_row.seller_id)
    on conflict do nothing
    returning id into conversation_uuid;

    if conversation_uuid is null then
      select id into conversation_uuid
      from public.conversations
      where listing_id is null and wanted_post_id is null
        and ((participant_a = buyer and participant_b = listing_row.seller_id)
          or (participant_a = listing_row.seller_id and participant_b = buyer))
      limit 1;
    end if;
  end if;

  insert into public.messages (
    conversation_id, sender_id, kind, deal_id, body
  ) values (
    conversation_uuid,
    buyer,
    'order_request',
    deal_uuid,
    p_quantity::text || ' × ' || listing_row.title || ' · ' ||
      case when listing_row.is_free then 'Free' else public.format_ugx(listing_row.price) end
  );

  return deal_uuid;
end;
$$;
revoke all on function public.create_purchase_request(uuid, integer) from public;
grant execute on function public.create_purchase_request(uuid, integer) to authenticated;
