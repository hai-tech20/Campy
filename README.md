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
Supabase service-role key, Firebase service-account JSON, Nylon Pay credentials,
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
    Then run [`supabase/campy_official_message_delete_migration.sql`](supabase/campy_official_message_delete_migration.sql)
    after `campy_official_inbox_migration.sql` to enable sender-only deletion
    in the shared Campy Official channel.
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

### Password reset (Resend)

The reset screen accepts the 6-digit recovery code and also handles a verified
Supabase recovery link opened by the app. In **Authentication > URL
Configuration**, allow `com.campy.app.campy://login-callback/` and the web
origin used by your deployment. In **Authentication > Email Templates > Reset
Password**, use
[`supabase/templates/password_recovery.html`](supabase/templates/password_recovery.html),
which includes both `{{ .ConfirmationURL }}` and `{{ .Token }}`. Keep the
existing Resend SMTP configuration under **Authentication > SMTP Settings**.
No database migration or function deployment is required for password reset.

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

## Keys and secrets inventory

ObPay and Firebase server credentials must never be embedded in the Flutter
app, the web bundle, or Codemagic. Put each value in exactly the stores below.

| Key / secret | Where to add it | Used for |
| --- | --- | --- |
| `OBPAY_SECRET_KEY` | **Supabase Edge secrets only** (`supabase secrets set OBPAY_SECRET_KEY="sk_live_..."`). Get it from https://obpay.online/dashboard/api-keys. | `obpay-gateway` + `obpay-webhook` authenticate to `https://obpay.online/api/public/v1` and verify every transaction via `GET /transactions/{reference}`. |
| `OBPAY_WEBHOOK_SECRET` | **Supabase Edge secrets** and the ObPay webhook registration (dashboard or `POST /webhooks` with the same signing secret). | `obpay-webhook` verifies `X-ObPay-Signature` = HMAC-SHA256 hex of the raw body. |
| `FCM_SERVICE_ACCOUNT` | **Supabase Edge secrets** (full Firebase service-account JSON as a single string). | `push-notify` mints Firebase OAuth2 tokens to deliver native pushes even when the app is closed. |
| `PUSH_WEBHOOK_SECRET` | **Supabase Edge secrets** AND **Supabase Vault** as `campy_push_webhook_secret` (same random value). | Authorises `pg_net` calls from `deliver_push_on_notification()` into `push-notify` for every `notifications` INSERT. |
| `UPDATE_BROADCAST_SECRET` | **Supabase Edge secrets** AND **Codemagic** `campy_secrets` SECURE variable (same value). | Authorises the `campy_updates` broadcast from the Codemagic release workflow. |
| `GOOGLE_SERVICES_JSON` | **Codemagic** `campy_secrets` SECURE variable (full contents of `android/app/google-services.json`); local Android dev also needs the file at that path (git-ignored). | Firebase Android app config for FCM tokens and closed-app pushes in the `.apk`. |
| `SUPABASE_PUBLISHABLE_KEY` | **Codemagic** `campy_secrets` SECURE variable, **Vercel** env / local `.env` and `dart_defines.json`. | Public Supabase anon key baked into the app/web build. Safe to ship; RLS protects data. |
| `GITHUB_TOKEN` | **Codemagic** `campy_secrets` SECURE variable (GitHub PAT with `repo` scope). | Publishes `campy.apk` + `version.json` to the `android-latest` GitHub release. |
| `campy_keystore` | **Codemagic** App settings -> Code signing identities (upload keystore; exports `CM_KEYSTORE_PATH`, `CM_KEYSTORE_PASSWORD`, `CM_KEY_ALIAS`, `CM_KEY_PASSWORD`). | Signs the release `.apk`. Its SHA-256 must match `web/assetlinks.json` for Android App Links and in-app updates. |

Do **not** add `OBPAY_SECRET_KEY`, `OBPAY_WEBHOOK_SECRET`, `FCM_SERVICE_ACCOUNT`
or `PUSH_WEBHOOK_SECRET` to Codemagic, `.env`, Vercel, or Flutter source. The
old `NYLONPAY_API_KEY` / `NYLONPAY_API_SECRET` / `NYLONPAY_WEBHOOK_SECRET` Edge
secrets may remain set but are no longer used.

## Native push notifications

Native push delivery requires Firebase outside source control:

- Add `android/app/google-services.json` locally, and set `GOOGLE_SERVICES_JSON`
  in Codemagic so every release `.apk` includes it.
- Add `ios/Runner/GoogleService-Info.plist` and enable Push Notifications and Background Modes.
- Configure Supabase Edge secret `FCM_SERVICE_ACCOUNT` with the Firebase service-account JSON.
- Configure the same random value as `PUSH_WEBHOOK_SECRET` in Edge Function secrets
  and as `campy_push_webhook_secret` in Supabase Vault.
- Deploy `supabase/functions/push-notify` with JWT verification disabled, then
  run `supabase/push_webhook_migration.sql`. Do not also create the same hook in
  the Dashboard (that would deliver every push twice).
- After `user_mentions_notifications_migration.sql`, run
  `supabase/campy_official_channel_push_migration.sql`,
  `supabase/obpay_notifications_migration.sql`, and
  `supabase/push_token_cleanup_migration.sql`.
- Do not commit Firebase config or service-account files.

The app requests notification permission, registers FCM tokens after sign-in,
subscribes to Campy release alerts, displays foreground notifications, and
routes notification taps to listings, chats, Wanted posts, tickets, wallet, or
profiles. Because every notification is written to `public.notifications` and
forwarded by `deliver_push_on_notification()`, phones receive pushes while the
app is closed for: nearby product/gig/want posts, promotions and discounts,
new inbox messages, Campy Official posts, Campy Support replies, and mentions.
Android release alerts open the in-app update page, which asks for Android's
install-permission before downloading and then installs the validated APK. The
release must use the same stable signing key as the installed app.

## ObPay (active payment aggregator)

The Flutter app calls `obpay-gateway`; Nylon Pay files remain in the repo but
are disconnected at runtime. API and webhook secrets stay in Supabase Edge
secrets and never reach Flutter or Codemagic.

Configure these two Edge secrets:

- `OBPAY_SECRET_KEY` — merchant secret key from https://obpay.online/dashboard/api-keys
- `OBPAY_WEBHOOK_SECRET` — webhook signing secret (separate from the API key)

Run these migrations after the wallet, advertising and notification migrations:

- `supabase/obpay_payment_intents_migration.sql` (persists advertising intents so
  signed webhooks can settle ads even when the app is closed)
- `supabase/obpay_seller_payouts_migration.sql` (credits the lister's wallet
  immediately for paid-up-front / PDF / soft-copy listings, keeps pay-on-delivery
  held until delivery confirmation, and applies promo discounts to wallet pays)
- `supabase/obpay_notifications_migration.sql` (promotion/discount and nearby
  gig/want push coverage)

Deploy both functions (`obpay-webhook` needs JWT verification disabled because
ObPay authenticates callbacks with its raw-body HMAC signature):

```powershell
supabase functions deploy obpay-gateway --project-ref <YOUR_PROJECT_REF>
supabase functions deploy obpay-webhook --no-verify-jwt --project-ref <YOUR_PROJECT_REF>
```

Register this webhook in ObPay (`POST /webhooks` or the ObPay dashboard) with
events `collection.success`, `collection.failed`, `payout.success`,
`payout.failed`, using `OBPAY_WEBHOOK_SECRET` as the signing secret:

```text
https://kjgkvhvbabzgdladsqci.supabase.co/functions/v1/obpay-webhook
```

The gateway demands a unique UUID reference, submits `POST /collect` or
`POST /payouts` in UGX, and never treats a creation response, redirect or
callback alone as payment confirmation. `obpay-webhook` verifies the signature,
re-checks the transaction with `GET /transactions/{reference}` (exact reference,
amount, currency, type and success status), and settles once via the existing
idempotent RPCs. HTTP 202 `submission_state: "uncertain"` leaves the reference
locked: the app tells the user to check status instead of auto-resending a
charge. See https://obpay.online/docs for the live API contract.
