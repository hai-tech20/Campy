import 'package:flutter/material.dart';

import '../pages/app_update_download_page.dart';
import '../services/app_update_service.dart';

const _orange = Color(0xFFF36B21);
const _navy = Color(0xFF172746);

/// Shows a non-blocking "Update available" card. Returns when dismissed.
Future<void> showAppUpdateDialog(BuildContext context, AppUpdateInfo info) {
  final colors = Theme.of(context).colorScheme;
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (context) => AlertDialog(
      backgroundColor: colors.surface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      title: Row(
        children: [
          const Icon(Icons.system_update_alt_rounded, color: _orange),
          const SizedBox(width: 10),
          Flexible(
            child: Text(
              'Update available',
              style: TextStyle(
                color: colors.onSurface,
                fontWeight: FontWeight.w900,
              ),
            ),
          ),
        ],
      ),
      content: Text(
        'Campy ${info.latestVersion} (build ${info.latestBuildNumber}) is ready. '
        'You are on ${info.currentVersion} (build ${info.currentBuildNumber}). '
        'The update will download in Campy. Android will ask you to confirm '
        'installation when the download finishes.',
        style: TextStyle(
          color: colors.onSurface.withValues(alpha: 0.75),
          height: 1.45,
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Later'),
        ),
        _UpdateButton(info: info),
      ],
    ),
  );
}

class _UpdateButton extends StatefulWidget {
  const _UpdateButton({required this.info});

  final AppUpdateInfo info;

  @override
  State<_UpdateButton> createState() => _UpdateButtonState();
}

class _UpdateButtonState extends State<_UpdateButton> {
  bool _launching = false;

  Future<void> _launchUpdate() async {
    if (_launching) return;
    setState(() => _launching = true);
    final navigator = Navigator.of(context);
    navigator.pop();
    await navigator.push<void>(
      MaterialPageRoute<void>(
        builder: (_) => AppUpdateDownloadPage(info: widget.info),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => FilledButton.icon(
    style: FilledButton.styleFrom(
      backgroundColor: _orange,
      foregroundColor: _navy,
    ),
    onPressed: _launching ? null : _launchUpdate,
    icon: _launching
        ? const SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(strokeWidth: 2, color: _navy),
          )
        : const Icon(Icons.download_rounded),
    label: Text(_launching ? 'Starting...' : 'Download update'),
  );
}
