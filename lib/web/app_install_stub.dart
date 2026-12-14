// Non-web fallback. Install prompts are a browser affordance, so on native
// builds there is nothing to detect and nothing to open.

/// False off the web: the prompt only exists in a browser.
bool supportsInstallPrompt() => false;

/// True when the app is already installed (never the case off the web).
bool isAppInstalled() => false;

/// One of `'android'`, `'ios'` or `'other'`.
String visitorPlatform() => 'other';

/// No-op off the web.
void prepareInstallPrompt() {}

/// No deferred install prompt can be captured off the web.
bool canInstallApp() => false;

/// No-op off the web.
Future<bool> promptInstall() async => false;

/// Opens [url] in a new browser tab (no-op off the web).
void openExternalUrl(String url) {}
