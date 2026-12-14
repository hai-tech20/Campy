import 'dart:async';

import 'package:flutter/material.dart';

import '../web/app_install.dart' as web_install;

/// Where the Android build is published. Point it at whatever hosts your APK,
/// e.g. `--dart-define=APP_APK_URL=https://campy.app/downloads/campy.apk`.
/// The default resolves to the GitHub release asset named `campy.apk`.
const _apkUrl = String.fromEnvironment(
  'APP_APK_URL',
  defaultValue:
      'https://github.com/hai-tech20/Campy/releases/latest/download/campy.apk',
);

/// Where the iOS build is published (App Store or TestFlight).
/// `--dart-define=APP_IOS_URL=https://apps.apple.com/app/id0000000000`.
/// Empty by default; iOS then falls back to "Add to Home Screen" guidance.
const _iosUrl = String.fromEnvironment('APP_IOS_URL');

const _orange = Color(0xFFF36B21);
const _navy = Color(0xFF172746);
const _teal = Color(0xFF2E8E86);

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
Future<void> maybePromptAppInstall(BuildContext context) async {
  if (!web_install.supportsInstallPrompt()) return;
  if (web_install.isAppInstalled()) return;
  if (_promptedThisSession) return;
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

  Future<void> _install() async {
    setState(() => _busy = true);
    final shown = await web_install.promptInstall();
    if (!mounted) return;
    setState(() => _busy = false);
    if (shown) Navigator.of(context).pop();
  }

  void _download(String url) {
    web_install.openExternalUrl(url);
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final platform = web_install.visitorPlatform();
    final canPrompt = web_install.canInstallApp();

    return Dialog(
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 380),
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
              const Text(
                'Get the Campy app',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: _navy,
                  fontWeight: FontWeight.w900,
                  fontSize: 19,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                _blurb(platform),
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: _navy.withValues(alpha: 0.7),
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
    );
  }

  List<Widget> _actions(String platform, bool canPrompt) {
    if (platform == 'ios') {
      if (_iosUrl.isNotEmpty) {
        return [
          _primaryButton(
            label: 'Get it on the App Store',
            onPressed: () => _download(_iosUrl),
          ),
          const SizedBox(height: 10),
          _addToHomeHint(),
        ];
      }
      return [_addToHomeHint()];
    }

    // Android and desktop browsers expose a native one-tap install; use it
    // first, then offer the direct APK download as an alternative.
    if (canPrompt) {
      return [
        _primaryButton(
          label: _busy ? 'Opening installer…' : 'Install app',
          onPressed: _busy ? null : _install,
        ),
        const SizedBox(height: 6),
        Align(
          alignment: Alignment.center,
          child: TextButton(
            onPressed: _busy ? null : () => _download(_apkUrl),
            child: const Text('Download the .apk instead'),
          ),
        ),
      ];
    }

    return [
      _primaryButton(
        label: 'Download app',
        onPressed: () => _download(_apkUrl),
      ),
    ];
  }

  Widget _primaryButton({required String label, VoidCallback? onPressed}) {
    return SizedBox(
      width: double.infinity,
      child: FilledButton(
        style: FilledButton.styleFrom(
          backgroundColor: _orange,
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

  Widget _addToHomeHint() {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: _teal.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: _teal.withValues(alpha: 0.25)),
      ),
      child: const Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.ios_share, size: 18, color: _teal),
          SizedBox(width: 10),
          Expanded(
            child: Text(
              'To install: tap the Share icon in Safari, then choose '
              '"Add to Home Screen".',
              style: TextStyle(color: _navy, fontSize: 12.5, height: 1.35),
            ),
          ),
        ],
      ),
    );
  }

  String _blurb(String platform) {
    switch (platform) {
      case 'ios':
        return 'You are browsing Campy on the web. Add it to your home screen '
            'for one-tap, full-screen access.';
      case 'android':
        return 'You are browsing Campy on the web. Install the app to put it '
            'straight on your phone and open it from your home screen.';
      default:
        return 'You are browsing Campy on the web. Install the app for quick, '
            'full-screen access.';
    }
  }
}
