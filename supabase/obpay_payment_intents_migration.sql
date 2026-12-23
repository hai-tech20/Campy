-- ObPay payment intents.
-- Run after product_advertising_mobile_money_migration.sql and
-- event_discovery_advertising_migration.sql.
--
-- Stores advertising checkout details before calling ObPay /collect so the
-- signed obpay-webhook can activate an ad even if the app is closed before the
-- PIN prompt is approved. Activation itself remains once-only through the
-- existing product_advertising_mobile_payments /
-- event_advertising_mobile_payments idempotency tables.

create table if not exists public.obpay_payment_intents (
  external_reference text primary key,
  kind text not null check (kind in ('advertise', 'advertise_event')),
  user_id uuid not null references public.profiles(id),
  entity_id uuid not null,
  tier_ugx integer,
  include_spotlight boolean not null default false,
  include_popup boolean not null default false,
  amount_ugx integer not null check (amount_ugx > 0),
  created_at timestamptz not null default now()
);

alter table public.obpay_payment_intents enable row level security;
revoke all on public.obpay_payment_intents from public, anon, authenticated;
grant all on public.obpay_payment_intents to service_role;
