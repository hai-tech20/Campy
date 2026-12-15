import 'dart:js_interop';

import 'package:web/web.dart' as web;

/// The install prompt only exists on the web.
bool supportsInstallPrompt() => true;

/// True when Campy is running as an installed app — a home-screen icon or an
/// installed PWA — instead of a plain browser tab. In that case we stay quiet.
bool isAppInstalled() {
  try {
    final standalone = web.window
        .matchMedia('(display-mode: standalone)')
        .matches;
    return standalone || (_navigatorStandalone?.toDart ?? false);
  } catch (_) {
    return false;
  }
}

/// iOS Safari exposes `navigator.standalone`; every other browser leaves it
/// undefined.
@JS('navigator.standalone')
external JSBoolean? get _navigatorStandalone;

/// Best-effort platform sniff from the user agent. Returns one of `'ios'`,
/// `'android'`, `'windows'`, `'macos'` or `'other'`.
String visitorPlatform() {
  final ua = web.window.navigator.userAgent.toLowerCase();
  if (ua.contains('iphone') || ua.contains('ipad') || ua.contains('ipod')) {
    return 'ios';
  }
  if (ua.contains('android')) return 'android';
  if (ua.contains('windows')) return 'windows';
  if (ua.contains('macintosh') || ua.contains('mac os x')) return 'macos';
  return 'other';
}

/// The `beforeinstallprompt` event carries the deferred one-tap install. We
/// stash it so the UI can replay it when the member taps "Install".
extension type _InstallPromptEvent._(JSObject _) implements JSObject {
  external JSPromise<JSAny?> prompt();
  external JSPromise<JSAny?> get userChoice;
}

JSObject? _installEvent;
bool _listening = false;

/// Registers the listeners that capture the deferred install prompt. Safe to
/// call more than once.
void prepareInstallPrompt() {
  if (_listening) return;
  _listening = true;
  web.window.addEventListener('beforeinstallprompt', (web.Event event) {
    event.preventDefault();
    _installEvent = event;
  }.toJS);
  web.window.addEventListener('appinstalled', (web.Event event) {
    _installEvent = null;
  }.toJS);
}

/// True while the browser has offered an in-place, one-tap install.
bool canInstallApp() => _installEvent != null;

/// Replays the browser's native install dialog. Returns true when it was shown:
/// the member only has to accept the permission prompt — no file hunting.
Future<bool> promptInstall() async {
  final raw = _installEvent;
  if (raw == null) return false;
  final prompt = _InstallPromptEvent._(raw);
  try {
    await prompt.prompt().toDart;
    await prompt.userChoice.toDart;
  } catch (_) {
    // A deferred prompt can only be replayed once; ignore any failure.
  }
  _installEvent = null;
  return true;
}

/// Opens [url] in a new tab. For an `.apk` this is what triggers the browser
/// download and the phone's install-permission prompt.
void openExternalUrl(String url) {
  web.window.open(url, '_blank');
}

/// Saves [url] as a file download instead of navigating to it. Used for the
/// hosted `.apk` / `.exe` / `.dmg` installers so a tap downloads the build.
void triggerDownload(String url) {
  final anchor = web.document.createElement('a') as web.HTMLAnchorElement;
  anchor.href = url;
  anchor.setAttribute('download', '');
  anchor.setAttribute('rel', 'noopener');
  web.document.body?.append(anchor);
  anchor.click();
  anchor.remove();
}
