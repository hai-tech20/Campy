// Shared configuration for Campy's downloadable builds.
//
// Builds are published to GitHub Releases by Codemagic, then served to
// visitors through Vercel Edge Functions on the Campy domain. This keeps the
// in-app download button and update checker on campy.skybuildtechnologies.com
// instead of redirecting anyone to github.com.

/// Public site that hosts the installable builds via Vercel Edge Functions.
const String _siteBase = 'https://campy.skybuildtechnologies.com';

/// Direct download URL for the latest Android APK.
///
/// Served by `api/download-apk.ts`, which proxies the build from GitHub
/// Releases and forces a file download named `campy.apk`.
const String apkDownloadUrl = '$_siteBase/api/download-apk';

/// URL of the version manifest published alongside each APK.
///
/// Served by `api/version.ts`, which Vercel exposes at `/api/version` (the
/// file name becomes the route, so a `.json` suffix would 404). The response
/// is a single JSON object:
/// ```json
/// {"version": "1.0.0", "buildNumber": 2}
/// ```
/// `buildNumber` is compared against the installed app's version code to
/// decide whether an update is available.
const String versionManifestUrl = '$_siteBase/api/version';
