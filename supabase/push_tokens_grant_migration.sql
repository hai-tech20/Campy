-- Allow the push-notify Edge Function (service_role) to read device FCM tokens
-- from public.push_tokens when delivering notifications.
-- Without this grant, push-notify fails with HTTP 500 / PostgreSQL 42501
-- ("permission denied for table push_tokens") on every notification insert.

grant select on public.push_tokens to service_role;
