-- Restore the complete notification-kind allowlist and include gig alerts.
-- Run after the other notification migrations and gig_applications_migration.sql.

alter table public.notifications drop constraint if exists notifications_kind_check;
alter table public.notifications add constraint notifications_kind_check
  check (kind in (
    'new_listing', 'purchase_request', 'order_accepted', 'order_rejected',
    'new_message', 'campy_announcement', 'tutor_available',
    'order_completed', 'review_received',
    'new_wanted', 'welcome', 'campy_official_message',
    'event_sold', 'event_ticket', 'event_reminder',
    'wallet_deposit', 'wallet_withdrawal', 'wallet_transfer', 'wallet_received',
    'wallet_payment', 'wanted_comment',
    'mention_post', 'mention_comment', 'mention_message',
    'gig_application', 'gig_selected'
  ));
