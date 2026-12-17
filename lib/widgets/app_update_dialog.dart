import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/app_update_service.dart';

const _orange = Color(0xFFF36B21);
const _navy = Color(0xFF172746);

/// Shows a non-blocking "Update available" card. Returns when dismissed.
Future<void> showAppUpdateDialog(
  BuildContext context,
  AppUpdateInfo info,
) {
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
        'Campy ${info.latestVersion} is ready. You are on '
        '${info.currentVersion}. Download the update to get the newest '
        'features and fixes.',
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
      final uri = Uri.tryParse(widget.info.downloadUrl);
      if (uri == null || !uri.hasScheme) throw const FormatException('invalid update URL');
      final canLaunch = await canLaunchUrl(uri);
      if (!canLaunch) throw Exception('No app can open this update link');
      final launched = await launchUrl(
        uri,
        mode: LaunchMode.externalApplication,
      );
      if (!launched) throw Exception('The update link did not open');
      if (mounted) Navigator.of(context).pop();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Could not start the update: $error'),
          action: SnackBarAction(
            label: 'Retry',
            onPressed: _launchUpdate,
          ),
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
    label: Text(_launching ? 'Opening...' : 'Download update'),
  );
}
