import 'dart:async';

import 'package:flutter/material.dart';

import '../services/app_release_config.dart' as release_config;
import '../web/app_install.dart' as web_install;

/// Direct download for the Android build (.apk). Override with
/// `--dart-define=APP_APK_URL=https://.../campy.apk`.
///
/// Defaults to the latest GitHub Release asset, which Codemagic refreshes on
/// every build, so the button always serves the newest APK.
const _apkUrl = String.fromEnvironment(
  'APP_APK_URL',
  defaultValue: release_config.apkDownloadUrl,
);

/// Windows installer (.exe / .msi). Empty hides the button.
/// `--dart-define=APP_WINDOWS_URL=...`.
const _windowsUrl = String.fromEnvironment('APP_WINDOWS_URL');

/// macOS build (.dmg / .pkg). Empty hides the button.
/// `--dart-define=APP_MACOS_URL=...`.
const _macosUrl = String.fromEnvironment('APP_MACOS_URL');

/// iOS build (App Store or TestFlight). Empty falls back to "Add to Home
/// Screen" guidance. `--dart-define=APP_IOS_URL=...`.
const _iosUrl = String.fromEnvironment('APP_IOS_URL');

const _orange = Color(0xFFF36B21);
const _navy = Color(0xFF172746);
const _teal = Color(0xFF2E8E86);

/// One downloadable installable build.
class _AppTarget {
  const _AppTarget(this.platform, this.label, this.url, {this.store = false});

  final String platform;
  final String label;
  final String url;

  /// App Store / Play Store links open in a tab; every other target is a file.
  final bool store;
}

/// Shows the install prompt at most once per page load.
bool _promptedThisSession = false;

/// Wraps the home route and shows the "Get the Campy app" prompt when the site
/// is being viewed in a browser tab rather than as an installed app. No-op on
/// native builds and when the app is already installed.
class AppInstallGate extends StatefulWidget {
  const AppInstallGate({super.key, required this.child});

  final Widget child;

  @override
  State<AppInstallGate> createState() => _AppInstallGateState();
}

class _AppInstallGateState extends State<AppInstallGate> {
  @override
  void initState() {
    super.initState();
    if (!web_install.supportsInstallPrompt()) return;
    web_install.prepareInstallPrompt();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(maybePromptAppInstall(context));
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Shows the "Get the Campy app" prompt unless Campy is already installed.
Future<void> maybePromptAppInstall(
  BuildContext context, {
  bool force = false,
}) async {
  if (!web_install.supportsInstallPrompt()) return;
  if (!force && web_install.isAppInstalled()) return;
  if (!force && _promptedThisSession) return;
  _promptedThisSession = true;

  await showDialog<void>(
    context: context,
    builder: (_) => const _InstallDialog(),
  );
}

class _InstallDialog extends StatefulWidget {
  const _InstallDialog();

  @override
  State<_InstallDialog> createState() => _InstallDialogState();
}

class _InstallDialogState extends State<_InstallDialog> {
  bool _busy = false;
  bool _showIosGuide = false;

  Future<void> _install() async {
    setState(() => _busy = true);
    final shown = await web_install.promptInstall();
    if (!mounted) return;
    setState(() => _busy = false);
    if (shown) Navigator.of(context).pop();
  }

  void _download(String url, {bool store = false}) {
    if (store) {
      web_install.openExternalUrl(url);
    } else {
      web_install.triggerDownload(url);
    }
    Navigator.of(context).pop();
  }

  /// Every build that currently has a published download.
  List<_AppTarget> get _targets => [
    if (_apkUrl.isNotEmpty)
      const _AppTarget('android', 'Android (.apk)', _apkUrl),
    if (_windowsUrl.isNotEmpty)
      const _AppTarget('windows', 'Windows (.exe)', _windowsUrl),
    if (_macosUrl.isNotEmpty)
      const _AppTarget('macos', 'macOS (.dmg)', _macosUrl),
    if (_iosUrl.isNotEmpty)
      const _AppTarget('ios', 'iPhone / iPad', _iosUrl, store: true),
  ];

  _AppTarget? _targetFor(String platform) {
    for (final target in _targets) {
      if (target.platform == platform) return target;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final platform = web_install.visitorPlatform();
    final canPrompt = web_install.canInstallApp();
    final colors = Theme.of(context).colorScheme;

    return Dialog(
      backgroundColor: colors.surface,
      surfaceTintColor: Colors.transparent,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 380),
        child: SingleChildScrollView(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(22, 24, 22, 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: Container(
                    width: 62,
                    height: 62,
                    decoration: BoxDecoration(
                      color: _orange.withValues(alpha: 0.12),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      Icons.download_for_offline_outlined,
                      color: _orange,
                      size: 32,
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  'Get the Campy app',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: colors.onSurface,
                    fontWeight: FontWeight.w900,
                    fontSize: 19,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  _blurb(platform, canPrompt),
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: colors.onSurface.withValues(alpha: 0.72),
                    fontSize: 13.5,
                    height: 1.4,
                  ),
                ),
                const SizedBox(height: 20),
                ..._actions(platform, canPrompt),
                const SizedBox(height: 4),
                Align(
                  alignment: Alignment.center,
                  child: TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('Continue in browser'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _actions(String platform, bool canPrompt) {
    final widgets = <Widget>[];

    // 1. Primary action tailored to the visitor's device.
    if (platform == 'ios') {
      final target = _targetFor('ios');
      widgets.add(
        _primaryButton(
          label: 'Download for iOS',
          onPressed: () {
            if (target != null) {
              _download(target.url, store: true);
            } else {
              setState(() => _showIosGuide = true);
            }
          },
        ),
      );
      if (target == null && _showIosGuide) {
        widgets
          ..add(const SizedBox(height: 12))
          ..add(_iosStepsCard());
      } else if (target == null) {
        widgets
          ..add(const SizedBox(height: 10))
          ..add(_installHint(_iosHint));
      }
    } else if (platform == 'android') {
      final target = _targetFor('android');
      if (target != null) {
        widgets.add(
          _primaryButton(
            label: 'Download for Android',
            onPressed: () => _download(target.url, store: target.store),
          ),
        );
      }
      if (canPrompt) {
        widgets.add(
          Align(
            alignment: Alignment.center,
            child: TextButton(
              onPressed: _busy ? null : _install,
              child: Text(
                _busy ? 'Opening installer…' : 'Or install web app',
              ),
            ),
          ),
        );
      } else if (target == null) {
        widgets.add(_installHint(_manualHint(platform)));
      }
    } else if (canPrompt) {
      // Desktop browsers expose a native one-tap PWA install.
      widgets.add(
        _primaryButton(
          label: _busy ? 'Opening installer…' : 'Install web app',
          onPressed: _busy ? null : _install,
        ),
      );
      final target = _targetFor(platform);
      if (target != null) {
        widgets.add(
          Align(
            alignment: Alignment.center,
            child: TextButton(
              onPressed: _busy
                  ? null
                  : () => _download(target.url, store: target.store),
              child: Text('Download for ${_shortLabel(platform)}'),
            ),
          ),
        );
      }
    } else {
      final target = _targetFor(platform);
      if (target != null) {
        widgets.add(
          _primaryButton(
            label: 'Download for ${_shortLabel(platform)}',
            onPressed: () => _download(target.url, store: target.store),
          ),
        );
      } else {
        widgets.add(_installHint(_manualHint(platform)));
      }
    }

    // 2. Everything else that has a published build.
    final others = _targets
        .where((target) => target.platform != platform)
        .toList(growable: false);
    if (others.isNotEmpty) {
      widgets
        ..add(const SizedBox(height: 16))
        ..add(
          Text(
            'Other platforms',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: Theme.of(context).colorScheme.onSurface,
              fontWeight: FontWeight.w800,
              fontSize: 12.5,
              letterSpacing: 0.2,
            ),
          ),
        )
        ..add(const SizedBox(height: 8))
        ..add(
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final target in others)
                OutlinedButton.icon(
                  onPressed: () => _download(target.url, store: target.store),
                  icon: const Icon(Icons.download_rounded, size: 18),
                  label: Text(target.label),
                ),
            ],
          ),
        );
    }

    return widgets;
  }

  Widget _primaryButton({required String label, VoidCallback? onPressed}) {
    return SizedBox(
      width: double.infinity,
      child: FilledButton(
        style: FilledButton.styleFrom(
          backgroundColor: _orange,
          foregroundColor: _navy,
          padding: const EdgeInsets.symmetric(vertical: 14),
        ),
        onPressed: onPressed,
        child: Text(
          label,
          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
        ),
      ),
    );
  }

  Widget _installHint(String message) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: _teal.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: _teal.withValues(alpha: 0.25)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.ios_share, size: 18, color: _teal),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: TextStyle(
                color: colors.onSurface,
                fontSize: 12.5,
                height: 1.35,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _iosStepsCard() {
    final colors = Theme.of(context).colorScheme;
    Widget step(String number, String text) => Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 20,
            height: 20,
            alignment: Alignment.center,
            decoration: const BoxDecoration(
              color: _teal,
              shape: BoxShape.circle,
            ),
            child: Text(
              number,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 11,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                color: colors.onSurface,
                fontSize: 12.5,
                height: 1.35,
              ),
            ),
          ),
        ],
      ),
    );

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: _teal.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: _teal.withValues(alpha: 0.25)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Install Campy Web App on iPhone',
            style: TextStyle(
              color: colors.onSurface,
              fontWeight: FontWeight.w900,
              fontSize: 13,
            ),
          ),
          step('1', 'Open this page in Safari and tap the Share icon.'),
          step('2', 'Scroll down and tap "Add to Home Screen".'),
          step('3', 'Tap "Add" to put Campy on your Home Screen. It works offline and updates automatically.'),
        ],
      ),
    );
  }

  String get _iosHint =>
      'Tap "Download for iOS" to install the Campy Web App on your iPhone — '
      'full-screen, offline cache, and automatic updates.';

  String _manualHint(String platform) {
    if (platform == 'android') {
      return 'In Chrome, tap the ⋮ menu and choose "Add to Home screen" to '
          'put Campy on your phone.';
    }
    return 'Open your browser menu and choose "Install app" or "Add to Dock" '
        'to keep Campy one tap away.';
  }

  String _shortLabel(String platform) => switch (platform) {
    'android' => 'Android',
    'ios' => 'iPhone / iPad',
    'windows' => 'Windows',
    'macos' => 'macOS',
    _ => 'your device',
  };

  String _blurb(String platform, bool canPrompt) {
    if (platform == 'ios') {
      return 'Install Campy on your iPhone as a full-screen web app — same '
          'account, offline cache, and automatic updates with no App Store wait.';
    }
    if (platform == 'android') {
      return 'Download the Campy Android app for the fastest experience, '
          'native notifications, and offline access.';
    }
    if (canPrompt) {
      return 'You are browsing Campy on the web. Install the app to put it '
          'straight on your device and open it from your home screen.';
    }
    return 'You are browsing Campy on the web. Grab the app for a faster, '
        'full-screen Campy on this device.';
  }
}
