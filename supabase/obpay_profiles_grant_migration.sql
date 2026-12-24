-- Allow the Supabase Edge payment service (service_role) to read member names
-- from public.profiles when preparing ObPay collection/payout requests.
-- Without this grant, obpay-gateway fails with PostgreSQL 42501
-- ("permission denied for table profiles") before calling ObPay.

grant select on public.profiles to service_role;
