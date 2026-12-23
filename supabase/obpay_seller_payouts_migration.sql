-- Immediate seller wallet credit for paid-up-front and digital (PDF) listings.
-- Run after wallet_payments_migration.sql and
-- listing_promotions_analytics_migration.sql.
--
-- Physical listings with `payment_timing = 'on_delivery'` keep holding the
-- money until both sides confirm delivery (existing confirm_deal flow).
-- `on_purchase` items and soft-copy/PDF books are delivered immediately, so
-- the lister's wallet is credited as soon as the verified payment creates the
-- deal. Credit is idempotent (keyed to the deal id) and shared by every
-- purchase path: ObPay wallet, ObPay mobile money and cart checkout.

create or replace function public.credit_wallet_on_deal_completed()
returns trigger language plpgsql security definer set search_path = ''
as $$
declare
  amount numeric;
  src text;
  title_text text;
begin
  if new.status <> 'completed' or old.status = 'completed' then return new; end if;
  if exists (
    select 1 from public.wallet_transactions
    where user_id = new.seller_id
      and direction = 'credit'
      and reference_id = new.id
      and source in ('product', 'rent', 'tutoring')
  ) then return new; end if;

  amount := coalesce(new.unit_price_ugx, 0) * coalesce(new.quantity, 1);
  if amount <= 0 then return new; end if;

  select
    case
      when l.is_rent then 'rent'
      when lower(coalesce(c.slug, '')) = 'tutoring' then 'tutoring'
      else 'product'
    end,
    l.title
    into src, title_text
  from public.listings l
  left join public.categories c on c.id = l.category_id
  where l.id = new.listing_id;

  perform public.credit_wallet(
    new.seller_id,
    amount,
    coalesce(src, 'product'),
    case coalesce(src, 'product')
      when 'tutoring' then 'Tutoring - ' || coalesce(title_text, 'session')
      when 'rent' then 'Rental - ' || coalesce(title_text, 'item')
      else 'Sale - ' || coalesce(title_text, 'item')
    end,
    new.id
  );
  return new;
end;
$$;
revoke all on function public.credit_wallet_on_deal_completed() from public;
drop trigger if exists deals_credit_wallet on public.deals;
create trigger deals_credit_wallet after update on public.deals
  for each row execute function public.credit_wallet_on_deal_completed();

create or replace function public.complete_prepaid_listing_deal()
returns trigger language plpgsql security definer set search_path = ''
as $$
declare
  listing_row public.listings%rowtype;
begin
  if new.status <> 'pending' then return new; end if;
  select * into listing_row from public.listings where id = new.listing_id;
  if not found then return new; end if;
  if coalesce(listing_row.payment_timing, 'on_delivery') <> 'on_purchase'
     and lower(coalesce(listing_row.item_format, '')) <> 'soft' then
    return new;
  end if;

  update public.deals
  set status = 'completed',
      buyer_confirmed_at = coalesce(buyer_confirmed_at, now()),
      seller_confirmed_at = coalesce(seller_confirmed_at, now()),
      completed_at = now()
  where id = new.id and status = 'pending';

  insert into public.notifications
    (recipient_id, sender_id, kind, title, body, listing_id, deal_id, data)
  values
    (new.seller_id, new.buyer_id, 'order_completed', 'Order completed',
     coalesce(listing_row.title, 'Your listing') || ' is paid and ready.',
     new.listing_id, new.id,
     jsonb_build_object('deal_id', new.id, 'listing_id', new.listing_id,
       'role', 'seller')),
    (new.buyer_id, new.seller_id, 'order_completed', 'Order completed',
     coalesce(listing_row.title, 'Your order') || ' is complete.',
     new.listing_id, new.id,
     jsonb_build_object('deal_id', new.id, 'listing_id', new.listing_id,
       'role', 'buyer'));
  return new;
end;
$$;
revoke all on function public.complete_prepaid_listing_deal() from public;
drop trigger if exists deals_complete_prepaid on public.deals;
create trigger deals_complete_prepaid after insert on public.deals
  for each row execute function public.complete_prepaid_listing_deal();

-- Wallet purchases must honour the same promo discount as mobile money.
create or replace function public.purchase_listing_wallet(
  p_listing_id uuid, p_quantity integer, p_pin text)
returns uuid language plpgsql security definer set search_path = ''
as $$
declare
  buyer uuid := (select auth.uid());
  listing_row public.listings%rowtype;
  deal_uuid uuid;
  unit_price numeric;
  total numeric;
begin
  if buyer is null then raise exception 'Sign in before placing an order'; end if;
  if p_quantity is null or p_quantity < 1 then raise exception 'Quantity must be at least one'; end if;
  select * into listing_row from public.listings where id = p_listing_id for update;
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
  perform public.campy_wallet_pin_check(buyer, p_pin);
  unit_price := public.campy_listing_unit_price(
    listing_row.price, listing_row.is_free, listing_row.promo_discount_percent);
  total := unit_price * p_quantity;
  if total > 0 then
    perform public.campy_wallet_debit(
      buyer, 'product', total, 'Payment - ' || listing_row.title);
  end if;

  update public.listings
  set quantity_available = quantity_available - p_quantity,
      status = case when quantity_available - p_quantity = 0 then 'sold' else status end,
      sold_at = case when quantity_available - p_quantity = 0 then now() else sold_at end,
      archive_after = case when quantity_available - p_quantity = 0
        then now() + interval '24 hours' else archive_after end
  where id = p_listing_id;

  insert into public.deals
    (listing_id, buyer_id, seller_id, quantity, unit_price_ugx, status,
     buyer_confirmed_at, payment_method, paid_amount_ugx, paid_at)
  values (listing_row.id, buyer, listing_row.seller_id, p_quantity,
    unit_price, 'pending', now(), 'wallet', total, now())
  returning id into deal_uuid;

  insert into public.notifications
    (recipient_id, sender_id, kind, title, body, listing_id, deal_id, data)
  values (listing_row.seller_id, buyer, 'purchase_request', 'New paid order',
    p_quantity::text || ' x ' || listing_row.title || ' - Paid '
      || public.format_ugx(total) || ' to Campy',
    listing_row.id, deal_uuid,
    jsonb_build_object('deal_id', deal_uuid, 'listing_id', listing_row.id,
      'quantity', p_quantity, 'price_ugx', total, 'paid', true, 'currency', 'UGX'));
  return deal_uuid;
end;
$$;
revoke all on function public.purchase_listing_wallet(uuid, integer, text) from public;
grant execute on function public.purchase_listing_wallet(uuid, integer, text) to authenticated;
