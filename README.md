# Campy

Campy is a Flutter campus marketplace. The interface currently shows empty
states until sign-in and live Supabase queries are connected. Listing forms do
not save records yet. Prices use `$` until a launch country and currency are
selected. Any email address and any typed university name are allowed; the
Ugandan institution directory is suggestions only, not an accreditation gate.

## Run Locally

```powershell
flutter pub get
flutter run
```

Run the widget tests with `flutter test`.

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

## Supabase Setup

The project URL is `https://kjgkvhvbabzgdladsqci.supabase.co`. In the Supabase
Dashboard, open **SQL Editor**, create a query, paste in
[`supabase/schema.sql`](supabase/schema.sql), and run it. The script creates the
MVP tables, row-level security policies, and the `campy-images` storage bucket.

To enable moderation, first create a user account, then add that user's UUID to
`public.admin_users` from the SQL Editor. The app still needs the project's
publishable (formerly anon) key before Supabase client integration. Never put a
`service_role` key in the mobile app or share it in chat.

To add the directory and pickup coordinates, run
[`supabase/university_directory_migration.sql`](supabase/university_directory_migration.sql)
after `schema.sql`.

## Campus And Pickup Maps

The catalog's city/district labels are suggestions only; missing coordinates
remain null rather than being guessed from a district. For reliable distance
sorting, verify each campus pin once and save its latitude/longitude. For seller
pickup, use Places Autocomplete and save the selected public place name,
place ID, and coordinates. Distance can then be computed from stored points;
the app should not geocode every listing while loading the feed.

Google Maps/Places UI is not connected yet. It needs a Google Cloud project with
billing and APIs enabled, plus Android/iOS-restricted keys configured outside
source control. Until then, sellers can type a pickup area and the app does not
claim to calculate exact nearby distances.
