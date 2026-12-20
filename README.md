# Campy

Campy is a Flutter campus marketplace backed by Supabase. Listings, wanted
posts, notifications, and community-built meetup locations all save to the live
database once the app is configured and the user signs in. Prices use UGX.

Any email address and any typed university name are allowed; the Ugandan
institution directory is suggestions only, not an accreditation gate.

## Run Locally

Sign-in and every live query need the project's publishable (formerly anon) key
at build time. Copy the example file and paste your key:

```powershell
Copy-Item dart_defines.example.json dart_defines.json
# then edit dart_defines.json

flutter pub get
flutter run --dart-define-from-file=dart_defines.json
```

For a web build or preview:

```powershell
flutter build web --release --dart-define-from-file=dart_defines.json
```

`dart_defines.json` is git-ignored; never commit the key or a `service_role`
key. The same key can be passed ad hoc with
`--dart-define=SUPABASE_PUBLISHABLE_KEY=...`.

Run the widget tests with `flutter test`.

## Vercel Environment Variables

The web build and the Open Graph API route accept `SUPABASE_PUBLISHABLE_KEY`.
Set it in Vercel under **Settings → Environment Variables** for Production,
Preview, and Development to override the public fallback key in the app. It is
a publishable key protected by Supabase RLS, not a server secret. The Supabase
project URL is already configured in the code.

`APP_APK_URL`, `APP_IOS_URL`, `APP_WINDOWS_URL`, and `APP_MACOS_URL` are optional
build-time links. The Android download URL already has a default. Do not put a
Supabase service-role key, Firebase service-account JSON, Ssentezo credentials,
or other private secrets in Vercel; those belong in the relevant Supabase Edge
Function secrets.

Android updates must be signed with the same stable keystore as the installed
APK. Keep Codemagic's `campy_keystore` unchanged between releases; switching
from a debug/local APK or replacing that key makes Android reject in-place
updates and require a one-time uninstall.

## Supabase Setup

The project URL is `https://kjgkvhvbabzgdladsqci.supabase.co`. In the Supabase
Dashboard, open **SQL Editor** and run the SQL files in this order:

1. [`supabase/schema.sql`](supabase/schema.sql) — tables, RLS, and the
   `campy-images` storage bucket.
2. [`supabase/university_directory_migration.sql`](supabase/university_directory_migration.sql)
   — directory metadata and pickup coordinates.
3. [`supabase/commerce_notifications_migration.sql`](supabase/commerce_notifications_migration.sql)
   — notifications, deals, and the base `create_listing`.
4. [`supabase/places_migration.sql`](supabase/places_migration.sql) — community
   places schema, RLS, and safety config.
5. [`supabase/places_search_migration.sql`](supabase/places_search_migration.sql)
   — ranked suggestion RPCs.
6. [`supabase/places_create_migration.sql`](supabase/places_create_migration.sql)
   — create/use RPCs.
7. [`supabase/places_listing_migration.sql`](supabase/places_listing_migration.sql)
   — places wired into listings and wanted posts.
8. [`supabase/places_safety_migration.sql`](supabase/places_safety_migration.sql)
   — banned words, rate limits, radius check, auto-verification, reporting.
9. [`supabase/places_admin_migration.sql`](supabase/places_admin_migration.sql)
   — admin moderation queue and merge tools.
10. [`supabase/registration_profiles_migration.sql`](supabase/registration_profiles_migration.sql)
    — sign-up profile fields (date of birth, course, account type, legal).
11. [`supabase/tutor_notifications_migration.sql`](supabase/tutor_notifications_migration.sql)
    — `tutor_course` on listings and course-based tutor alerts.
12. [`supabase/notifications_extra_migration.sql`](supabase/notifications_extra_migration.sql)
    — order-completed and review-received alerts.
13. [`supabase/vendor_ads_migration.sql`](supabase/vendor_ads_migration.sql)
    — vendor shops, promotional campaigns, and the ad review queue.
14. [`supabase/rent_listings_migration.sql`](supabase/rent_listings_migration.sql)
    — the `is_rent` flag for rental listings (clothes, cameras, cars).
15. [`supabase/product_advertising_migration.sql`](supabase/product_advertising_migration.sql)
    — paid 72-hour product spotlight ads, stock guards, and automatic ad removal.
16. [`supabase/product_advertising_options_migration.sql`](supabase/product_advertising_options_migration.sql)
    — popup-only or bundled product ads, four-slot limits, and the 5% bundle discount.
    Then run [`supabase/product_advertising_mobile_money_migration.sql`](supabase/product_advertising_mobile_money_migration.sql)
    to enable server-verified mobile-money ad payments.
17. [`supabase/listing_promotions_analytics_migration.sql`](supabase/listing_promotions_analytics_migration.sql)
    — seller-set discounts, discounted checkout pricing, and hourly ad analytics.
18. [`supabase/campy_official_inbox_migration.sql`](supabase/campy_official_inbox_migration.sql)
    — authenticated Campy Official group messages with private sender-owned image uploads.
19. [`supabase/event_management_migration.sql`](supabase/event_management_migration.sql)
    — host event editing, reminders at the 24-hour mark, and server-enforced ticket expiry.
    Run after `events_tickets_wallet_migration.sql` and `community_social_migration.sql`.
    Then run [`supabase/event_discovery_advertising_migration.sql`](supabase/event_discovery_advertising_migration.sql)
    after the event, marketplace ads, product mobile-money ads, and platform revenue migrations
    to enable event ratings, home ranking, and paid event ads.
20. [`supabase/chat_inbox_improvements_migration.sql`](supabase/chat_inbox_improvements_migration.sql)
    — consolidates each member pair into one chat and adds Campy Official unread tracking.
    Run after the commerce notifications, push/wanted, chat vendor fixes, and Campy Official inbox migrations.
21. [`supabase/usernames_mentions_migration.sql`](supabase/usernames_mentions_migration.sql)
    — unique public usernames, username validation, and server-enforced 30-day changes.
    Run after `registration_profiles_migration.sql` and `commerce_notifications_migration.sql`.
22. [`supabase/campy_support_inbox_migration.sql`](supabase/campy_support_inbox_migration.sql)
    — sets the dedicated verified Campy Support profile, routes admin and welcome
    messages through it, and prevents members from replying. Run after
    `admin_platform_migration.sql`, `push_welcome_wanted_migration.sql`, and
    `chat_inbox_improvements_migration.sql`.
    Then run [`supabase/campy_support_admin_profile_migration.sql`](supabase/campy_support_admin_profile_migration.sql)
    to use the existing Campy admin as the Support sender.
23. [`supabase/chat_message_controls_migration.sql`](supabase/chat_message_controls_migration.sql)
    — enables private conversation presence, read receipts, and persistent
    “Delete for me” / sender-only “Delete for everyone” controls. Run after
    `schema.sql`, `chat_vendor_account_fixes_migration.sql`, and
    `chat_inbox_improvements_migration.sql`.
24. [`supabase/username_mention_rename_migration.sql`](supabase/username_mention_rename_migration.sql)
    — updates stored mention handles after a username change. Run after
    `usernames_mentions_migration.sql` and
    `user_mentions_notifications_migration.sql`.

The Campy Support migration needs a pre-existing, dedicated system profile. If
it reports that no system account exists, mark the intended Campy Support
profile as a system account using the admin tools, then rerun the migration.
Do not use a normal member's profile for this purpose.

### Gig applications

After running `gig_applications_migration.sql`,
`chat_vendor_account_fixes_migration.sql`,
`user_mentions_notifications_migration.sql`, and
`campy_support_inbox_migration.sql`, run
[`supabase/gig_application_workflow_migration.sql`](supabase/gig_application_workflow_migration.sql)
last among the gig, chat, and notification migrations. It adds applicant
details, inbox review controls, Campy Support outcomes, and automatic gig
closure when all positions are filled. Redeploy `supabase/functions/push-notify`
after deploying the app changes so gig and order alerts open their conversations.
This migration includes the gig notification kinds; it supersedes the older
`gig_notification_kinds_migration.sql` for fresh deployments.

### Product reviews

After the existing Supabase migrations, run
[`supabase/final_marketplace_rules_migration.sql`](supabase/final_marketplace_rules_migration.sql)
to create the product-review table and rating totals. Then run
[`supabase/product_reviews_public_migration.sql`](supabase/product_reviews_public_migration.sql)
to enable safe public reviewer display and purchase-verified review writes.

### Event ratings and advertising

Run [`supabase/event_discovery_advertising_migration.sql`](supabase/event_discovery_advertising_migration.sql)
after `event_management_migration.sql`, `final_marketplace_rules_migration.sql`,
`product_advertising_mobile_money_migration.sql`, and `platform_revenue_migration.sql`.
Signed-in members can rate an event once (and update their rating); home event tiles
rank by average rating, then rating count. Event hosts can buy the existing 72-hour
home spotlight tiers or a popup, using wallet or mobile money. Event popup ads open
the event ticket checkout.

### Offline availability

Campy keeps recent marketplace listings, wanted posts, event/ticket details, and
chat history available from the device cache. Business account type and event
ticket/event caches are scoped to each account; ticket QR data uses protected
device storage and survives account switching. Private chat caches are cleared
on sign-out; unsent text messages retry after reconnecting. Chat photos are
compressed before upload and can be saved to the device gallery; messages
support per-user deletion and sender-only deletion for everyone. Payments,
orders, event edits, ticket scans, and photo uploads still require a live
connection so their server-side checks and storage writes cannot be skipped.

Run `supabase/campy_event_reminders_schedule_migration.sql` after the event
migrations to enable `pg_cron`, schedule `campy-event-reminders` every minute,
and close expired events every 15 minutes. Reminders use the
notifications/push integration.

`pg_trgm` must be enabled under **Database > Extensions** before step 5; the
migration detects its schema and wraps `similarity()` accordingly.

To enable moderation, create a user account, then add that user's UUID to
`public.admin_users` from the SQL Editor.

### Sign-in providers

In the Supabase Dashboard under **Authentication > Providers**: enable **Email**
and **Google**, and add the redirect URLs your build uses (for Google OAuth the
app uses `com.campy.app.campy://login-callback/` on mobile and the site origin
on web).

### Password-reset verification code (Resend)

The Flutter reset screen already requests a recovery email, verifies its
6-digit OTP, and then updates the password. To make Supabase send a code rather
than only a link, open **Authentication > Email Templates > Reset Password**,
set the subject to `Your Campy password reset code`, and use
[`supabase/templates/password_recovery.html`](supabase/templates/password_recovery.html)
as the message body. The important variable is `{{ .Token }}`. Keep the existing
Resend SMTP configuration under **Authentication > SMTP Settings**; this
template change does not require a function deployment or SQL migration.

After saving, request a reset for a test account. The email should contain the
code, and the app's code-entry screen should accept it. Do not share the code.

### Storage

Create a public bucket named `campy-images` (limit 1 MB, types
`image/jpeg`, `image/png`, `image/webp`) if `schema.sql` did not already.

## Community Places

Meetup locations are community-built and stored in `public.places`; the app does
not use Google Places or Autocomplete. Suggestions come from Campy's own saved
places for the user's university (plus nearby campuses). When nothing matches,
the user drops a pin on an OpenStreetMap map (`flutter_map`) to add a place,
which starts `unverified` and auto-verifies once three distinct users have used
it. New pins must fall within the configurable radius (`place_max_radius_km`,
default 3 km) of the university centre. Every listing or wanted post stores a
`place_id` plus a `position` chip (`at`, `behind`, `in_front_of`, `next_to`,
`near`) and an optional note (max 100 characters).

## University Logo Assets

The editable starter catalog is [`data/ug_institutions.json`](data/ug_institutions.json).
It is a small suggestion set, not a complete list: NCHE's live accredited
programme register reports many universities and other degree-awarding
institutions, and its data can change. Verify entries and official domains before
using the list as an authoritative register.

Install the pipeline dependencies and fetch/normalize logos with:

```powershell
python -m pip install -r scripts/requirements.txt
python scripts/fetch_ug_university_logos.py
```

The script checks `manual_raw/` first, then Wikipedia PageImages, then a domain
favicon. It writes padded 256x256 RGBA PNGs and a manifest under
`public/logos/universities/`; failures are recorded as `has_logo: false` and do
not fail the run. Keep source logos in `manual_raw/` and add a `manual_logo`
filename in the catalog when a specific brand asset should always win. See the
[manual override example](manual_raw/README.md) for SEETA University's official
download.

Generated assets are consumed by `UniversityLogo`, which uses a stable
monogram/icon fallback when an image is unavailable or fails to load. Re-run
`flutter pub get` after changing the catalog or assets.

## Native push notifications

Native push delivery requires Firebase outside source control:

- Add `android/app/google-services.json`.
- Add `ios/Runner/GoogleService-Info.plist` and enable Push Notifications and Background Modes.
- Configure Supabase Edge secret `FCM_SERVICE_ACCOUNT` with the Firebase service-account JSON.
- Configure the same random value as `PUSH_WEBHOOK_SECRET` in Edge Function secrets
  and as `campy_push_webhook_secret` in Supabase Vault.
- Deploy `supabase/functions/push-notify` with JWT verification disabled, then
  run `supabase/push_webhook_migration.sql`.
- After `user_mentions_notifications_migration.sql` and the push webhook,
  run `supabase/campy_official_channel_push_migration.sql` to push each new
  Official-channel post to every other unblocked member. Mentioned members get
  one mention alert instead of a duplicate.
- Run `supabase/push_token_cleanup_migration.sql` after
  `push_welcome_wanted_migration.sql` so sign-out unregisters that device's
  push token from the previous account.
- Do not commit Firebase config or service-account files.

The app already requests permission, registers FCM tokens after sign-in,
subscribes to Campy release alerts, displays foreground notifications, and
routes notification taps to listings, chats, Wanted posts, or profiles.
Other notification-producing features (direct messages, orders, announcements,
same-university listings, and event reminders) use the shared notification
webhook and are pushed to each recipient's registered devices.
Android release alerts open the in-app APK download progress page. Installation
still requires the user to approve Android's package installer and must use the
same stable signing key as the installed app.

## Ssentezo wallet payments

The Flutter app calls the `ssentezo-gateway` Supabase Edge Function. That
function authenticates app requests and forwards them to the Node relay in
[`ssentezo-relay`](ssentezo-relay).

Keep `SSENTEZO_API_USER` and `SSENTEZO_API_KEY` as Supabase Edge secrets. Set
`RELAY_SHARED_SECRET` on the VM and the matching `SSENTEZO_RELAY_TOKEN` Supabase
Edge secret. Set `SSENTEZO_RELAY_URL` to the relay's HTTPS origin (without a
path). Do not put these values in Flutter or source control, or send them over
unencrypted public HTTP.

For the outbound-IP allowlist you identified, submit the bare IP
`9.205.253.52` only, with no scheme, port, or path, after Azure confirms the
public IP resource is static. The relay binds to loopback on port 3000; expose
it through HTTPS instead of opening port 3000 publicly.

The public API uses HTTP Basic authentication. Ssentezo documents callback
requests as unsigned, sent once, and not retried; callbacks must be treated only
as a signal and verified through the status endpoint before updating a wallet or
order. Use the [official developer documentation](https://wallet.ssentezo.com/developers/getting-started)
and [webhook guide](https://wallet.ssentezo.com/developers/webhooks).

Product ad mobile-money checkout is quoted and finalized by the
`ssentezo-gateway` Edge Function; run the product-ad mobile-money SQL migration
above and redeploy the function after updating it. Regular purchases and
wallet payments continue to use the same gateway.

For wallet deposits, also run
[`supabase/wallet_deposits_migration.sql`](supabase/wallet_deposits_migration.sql)
after `wallet_payments_migration.sql` and `platform_revenue_migration.sql`, then
redeploy `ssentezo-gateway`. This migration records unique deposit requests,
prevents client-side balance credits, and allows only the payment service to
settle a verified deposit.

Deploy `supabase/functions/ssentezo-gateway` after the relay is configured.
Test in a SANDBOX merchant account first, then switch to LIVE only after
callback URLs and status verification are working.
