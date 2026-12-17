import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';

import 'app_release_config.dart' as release_config;

/// The result of checking the published version against the installed build.
class AppUpdateInfo {
  const AppUpdateInfo({
    required this.updateAvailable,
    required this.latestVersion,
    required this.latestBuildNumber,
    required this.currentVersion,
    required this.currentBuildNumber,
    this.downloadUrl = release_config.apkDownloadUrl,
  });

  final bool updateAvailable;
  final String latestVersion;
  final int latestBuildNumber;
  final String currentVersion;
  final int currentBuildNumber;
  final String downloadUrl;
}

/// Reads the published [versionManifestUrl] and compares it to the running
/// build. Returns `null` when the check fails or the app is running in a
/// context where native APK updates do not apply (web, desktop).
Future<AppUpdateInfo?> checkForAppUpdate() async {
  if (kIsWeb) return null;

  try {
    final response = await http
        .get(Uri.parse(release_config.versionManifestUrl))
        .timeout(const Duration(seconds: 5));
    if (response.statusCode != 200) return null;

    final payload = jsonDecode(response.body) as Map<String, dynamic>;
    final latestVersion = (payload['version'] as String?) ?? '0.0.0';
    final latestBuildNumber = (payload['buildNumber'] as num?)?.toInt() ?? 0;

    final info = await PackageInfo.fromPlatform();
    final currentBuildNumber = int.tryParse(info.buildNumber) ?? 0;

    return AppUpdateInfo(
      updateAvailable: latestBuildNumber > currentBuildNumber,
      latestVersion: latestVersion,
      latestBuildNumber: latestBuildNumber,
      currentVersion: info.version,
      currentBuildNumber: currentBuildNumber,
    );
  } catch (error) {
    debugPrint('Campy update check failed: $error');
    // Network errors, missing manifest, or a malformed payload are all
    // non-fatal: the update prompt simply doesn't show.
    return null;
  }
}
