import 'package:flutter/material.dart';

import '../services/app_update_service.dart';

const _orange = Color(0xFFF36B21);
const _navy = Color(0xFF172746);

/// Shows a non-blocking "Update available" card. Returns when dismissed.
Future<void> showAppUpdateDialog(BuildContext context, AppUpdateInfo info) {
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (context) => AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      title: Row(
        children: const [
          Icon(Icons.system_update_alt_rounded, color: _orange),
          SizedBox(width: 10),
          Flexible(
            child: Text(
              'Update available',
              style: TextStyle(color: _navy, fontWeight: FontWeight.w900),
            ),
          ),
        ],
      ),
      content: Text(
        'Campy ${info.latestVersion} (build ${info.latestBuildNumber}) is ready. '
        'You are on ${info.currentVersion} (build ${info.currentBuildNumber}). '
        'Download the APK, then open it and confirm Install. Android requires '
        'your approval to install updates.',
        style: TextStyle(color: _navy.withValues(alpha: 0.75), height: 1.45),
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
    try {
      await openAppUpdateDownload(widget.info.downloadUrl);
      if (mounted) Navigator.of(context).pop();
    } catch (error) {
      debugPrint('Campy update download could not be opened: $error');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text(
            'Could not open the APK download. Check your connection and retry.',
          ),
          action: SnackBarAction(label: 'Retry', onPressed: _launchUpdate),
        ),
      );
      setState(() => _launching = false);
    }
  }

  @override
  Widget build(BuildContext context) => FilledButton.icon(
    style: FilledButton.styleFrom(backgroundColor: _orange),
    onPressed: _launching ? null : _launchUpdate,
    icon: _launching
        ? const SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
        : const Icon(Icons.download_rounded),
    label: Text(_launching ? 'Opening...' : 'Download APK'),
  );
}
