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
        FilledButton.icon(
          style: FilledButton.styleFrom(backgroundColor: _orange),
          onPressed: () {
            Navigator.of(context).pop();
            launchUrl(
              Uri.parse(info.downloadUrl),
              mode: LaunchMode.externalApplication,
            );
          },
          icon: const Icon(Icons.download_rounded),
          label: const Text('Download update'),
        ),
      ],
    ),
  );
}
