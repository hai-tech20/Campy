import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';

import 'app_release_config.dart' as release_config;

const _nativeUpdateChannel = MethodChannel('campy/native');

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

enum AppUpdateDownloadState { pending, running, paused, successful, failed }

class AppUpdateDownloadProgress {
  const AppUpdateDownloadProgress({
    required this.state,
    required this.downloadedBytes,
    required this.totalBytes,
    required this.reason,
  });

  final AppUpdateDownloadState state;
  final int downloadedBytes;
  final int totalBytes;
  final int reason;

  bool get isActive =>
      state == AppUpdateDownloadState.pending ||
      state == AppUpdateDownloadState.running ||
      state == AppUpdateDownloadState.paused;

  double? get fraction {
    if (totalBytes <= 0) return null;
    return (downloadedBytes / totalBytes).clamp(0, 1).toDouble();
  }
}

/// Reads the published [versionManifestUrl] and compares it to the running
/// build. Returns `null` when the check fails or the app is running in a
/// context where native APK updates do not apply (web, desktop).
Future<AppUpdateInfo?> checkForAppUpdate() async {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return null;

  final response = await http
      .get(Uri.parse(release_config.versionManifestUrl))
      .timeout(const Duration(seconds: 5));
  if (response.statusCode != 200) {
    throw StateError(
      'The update service returned HTTP ${response.statusCode}.',
    );
  }

  final decoded = jsonDecode(response.body);
  if (decoded is! Map<String, dynamic>) {
    throw const FormatException('The update manifest is not an object.');
  }
  final version = decoded['version'];
  final buildNumber = decoded['buildNumber'];
  if (version is! String ||
      version.trim().isEmpty ||
      buildNumber is! num ||
      buildNumber < 1) {
    throw const FormatException('The update manifest is incomplete.');
  }

  final info = await PackageInfo.fromPlatform();
  final currentBuildNumber = int.tryParse(info.buildNumber);
  if (currentBuildNumber == null) {
    throw const FormatException('The installed build number is invalid.');
  }
  final latestBuildNumber = buildNumber.toInt();

  return AppUpdateInfo(
    updateAvailable: latestBuildNumber > currentBuildNumber,
    latestVersion: version,
    latestBuildNumber: latestBuildNumber,
    currentVersion: info.version,
    currentBuildNumber: currentBuildNumber,
  );
}

/// True when Android already allows Campy to install the downloaded APK.
Future<bool> canInstallAppUpdate() async {
  return await _nativeUpdateChannel.invokeMethod<bool>(
        'canInstallApkUpdates',
      ) ??
      false;
}

/// Opens Android's install-unknown-apps setting. Returns true when permission
/// was already granted.
Future<bool> requestInstallAppUpdatePermission() async {
  return await _nativeUpdateChannel.invokeMethod<bool>(
        'requestInstallApkPermission',
      ) ??
      false;
}

Future<int> startAppUpdateDownload([
  String downloadUrl = release_config.apkDownloadUrl,
]) async {
  final uri = Uri.tryParse(downloadUrl);
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.host != 'campy.skybuildtechnologies.com' ||
      uri.path != '/api/download-apk') {
    throw const FormatException('The update download URL is invalid');
  }

  final id = await _nativeUpdateChannel.invokeMethod<int>('startApkDownload', {
    'url': uri.toString(),
  });
  if (id == null || id < 1) {
    throw StateError('The update download did not start');
  }
  return id;
}

Future<AppUpdateDownloadProgress> getAppUpdateDownloadProgress(int id) async {
  final result = await _nativeUpdateChannel.invokeMapMethod<String, Object?>(
    'getApkDownloadProgress',
    {'id': id},
  );
  if (result == null) {
    throw StateError('The update download status is unavailable');
  }

  final status = result['status'];
  final state = switch (status) {
    'pending' => AppUpdateDownloadState.pending,
    'running' => AppUpdateDownloadState.running,
    'paused' => AppUpdateDownloadState.paused,
    'successful' => AppUpdateDownloadState.successful,
    'failed' => AppUpdateDownloadState.failed,
    _ => throw FormatException('Unknown APK download status: $status'),
  };

  int readInt(String key) {
    final value = result[key];
    return value is num ? value.toInt() : 0;
  }

  return AppUpdateDownloadProgress(
    state: state,
    downloadedBytes: readInt('downloadedBytes'),
    totalBytes: readInt('totalBytes'),
    reason: readInt('reason'),
  );
}

Future<void> cancelAppUpdateDownload(int id) async {
  await _nativeUpdateChannel.invokeMethod<void>('cancelApkDownload', {
    'id': id,
  });
}

/// Opens Android's installer. A false result means the user must allow
/// Campy to install apps from this source, then tap Install again.
Future<bool> installDownloadedAppUpdate(int id) async {
  return await _nativeUpdateChannel.invokeMethod<bool>('installApkUpdate', {
        'id': id,
      }) ??
      false;
}
