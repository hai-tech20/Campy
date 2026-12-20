# Deep links and push — how to verify

Factual checklist for Campy's App Links / Universal Links and native push. Replace
`<id>` (a listing/profile UUID) and `<team-id>` (your Apple Team ID) with real
values. `<project-ref>` is the Supabase project ref (`kjgkvhvbabzgdladsqci`).

## A. Public URLs to test

All of these are plain HTTPS endpoints that must return the right content
**without running JavaScript**.

| URL | Expected |
| --- | --- |
| `https://campy.skybuildtechnologies.com/.well-known/assetlinks.json` | JSON, `Content-Type: application/json` |
| `https://campy.skybuildtechnologies.com/.well-known/apple-app-site-association` | JSON, `Content-Type: application/json` |
| `https://campy.skybuildtechnologies.com/apple-app-site-association` | same JSON (rewrite destination) |
| `https://campy.skybuildtechnologies.com/?listing=<id>` | Open Graph HTML (title/price/photo) when fetched by a link crawler; humans are redirected into the app |

```powershell
curl.exe -sI https://campy.skybuildtechnologies.com/.well-known/assetlinks.json
curl.exe -s  https://campy.skybuildtechnologies.com/.well-known/apple-app-site-association
```

The file's `package_name` / `sha256_cert_fingerprints` (assetlinks) must match the
shipping Android app, and the Apple `appID` must be `<team-id>.com.campy.app.campy`.
`vercel.json` rewrites `/.well-known/*` to the files at the deploy root and pins
their `Content-Type`.

## B. Verifying App Links (Android)

Package (applicationId) is `com.skybuildtechnologies.campy`.

```bash
# Re-verify the domain association after installing a build, then inspect state.
adb shell pm verify-app-links --re-verify com.skybuildtechnologies.campy
adb shell pm get-app-links com.skybuildtechnologies.campy
# status should show verified / delegated; open a link to confirm it opens the app
adb shell am start -a android.intent.action.VIEW -d "https://campy.skybuildtechnologies.com/listing/<id>"
```

Also confirm the statements Google can see for the domain:

```
https://digitalassetlinks.googleapis.com/v1/statements:list?source.web.site=https://campy.skybuildtechnologies.com&relation=delegate_permission/common.handle_all_urls
```

(Google's "Statement List Generator" produces the `assetlinks.json` entry; the
API above lists what is actually published.)

## C. Push checklist

1. **`google-services.json` in place** — `android/app/google-services.json` must
   exist in the Android build environment. It is git-ignored; add its full
   contents as the secure `GOOGLE_SERVICES_JSON` variable in Codemagic's
   `campy_secrets` group. Vercel does not build the Android APK.
   `android/app/build.gradle.kts` applies the google-services plugin only when
   that file is present.
2. **Token registration reachable** — apply `supabase/push_welcome_wanted_migration.sql`
   so the `public.register_push_token(p_token, p_platform)` RPC and the
   `push_tokens` table exist; the app registers tokens at sign-in and syncs
   again when Firebase rotates a device token.
3. **Deploy the sender** —
   `supabase functions deploy push-notify --no-verify-jwt`
   (`--no-verify-jwt` because the Database Webhook carries no user JWT; the
   function validates its own shared webhook secret).
4. **Set the Firebase secret** —
   `FCM_SERVICE_ACCOUNT` as an Edge Function secret. Keep the Firebase JSON
   private. Set `PUSH_WEBHOOK_SECRET` as an Edge Function secret and store the
   same randomly generated value in Supabase **Database → Vault**, named
   `campy_push_webhook_secret`. Do not put either secret in source control or
   share it in chat. For app-update broadcasts, set `UPDATE_BROADCAST_SECRET`
   as a Supabase Edge Function secret and as a secure variable in Codemagic's
   `campy_secrets` group, using the same value in both places. The release
   workflow now fails early if its Firebase config or broadcast secret is
   missing, and fails if the broadcast request is rejected.
5. **Apply the webhook** — run `supabase/push_webhook_migration.sql`, which
   enables `pg_net` and creates the `notifications_deliver_push` trigger that
   POSTs notification rows with the Vault-backed `x-campy-webhook` header.
   (Alternatively create the Database Webhook in the Dashboard with that same
   header. Do not install both.)

Send a test by inserting a `public.notifications` row for a user that has a token
in `push_tokens`; the app should receive the push with the app closed, and the
notification tap should route via the `path` in the FCM `data` block.

Android push uses `android/app/google-services.json`. iOS also needs
`ios/Runner/GoogleService-Info.plist`, Firebase APNs credentials, and the
appropriate Xcode push-notification capability before remote notifications can
arrive there. The current APK update flow is Android-only: tapping its update
notification downloads the APK, then Android asks the member to confirm the
installation. Silent installation is not supported for sideloaded APKs.
