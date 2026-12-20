import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/app_update_service.dart';

const _orange = Color(0xFFF36B21);
const _downloadIdPreference = 'campy.update.download_id';
const _downloadBuildPreference = 'campy.update.download_build';

class AppUpdateDownloadPage extends StatefulWidget {
  const AppUpdateDownloadPage({super.key, required this.info});

  final AppUpdateInfo info;

  @override
  State<AppUpdateDownloadPage> createState() => _AppUpdateDownloadPageState();
}

class _AppUpdateDownloadPageState extends State<AppUpdateDownloadPage> {
  Timer? _pollTimer;
  AppUpdateDownloadProgress? _progress;
  int? _downloadId;
  String? _error;
  bool _starting = true;
  bool _polling = false;
  bool _installing = false;
  bool _needsInstallPermission = false;

  bool get _downloading => _starting || (_progress?.isActive ?? false);

  @override
  void initState() {
    super.initState();
    unawaited(_resumeOrStartDownload());
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    super.dispose();
  }

  Future<void> _resumeOrStartDownload() async {
    setState(() {
      _starting = true;
      _error = null;
    });
    try {
      final preferences = await SharedPreferences.getInstance();
      final previousId = preferences.getInt(_downloadIdPreference);
      final previousBuild = preferences.getInt(_downloadBuildPreference);

      if (previousId != null &&
          previousBuild == widget.info.latestBuildNumber) {
        try {
          final progress = await getAppUpdateDownloadProgress(previousId);
          if (progress.state != AppUpdateDownloadState.failed) {
            if (!mounted) return;
            setState(() {
              _downloadId = previousId;
              _progress = progress;
              _starting = false;
            });
            if (progress.isActive) _schedulePolling();
            return;
          }
        } catch (error) {
          debugPrint('Could not resume the Campy update download: $error');
        }
      }

      if (previousId != null) {
        try {
          await cancelAppUpdateDownload(previousId);
        } catch (error) {
          debugPrint(
            'Could not remove the previous Campy update download: $error',
          );
        }
      }
      await preferences.remove(_downloadIdPreference);
      await preferences.remove(_downloadBuildPreference);
      await _startNewDownload(preferences);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _starting = false;
        _error = error.toString();
      });
    }
  }

  Future<void> _startNewDownload(SharedPreferences preferences) async {
    if (mounted) {
      setState(() {
        _starting = true;
        _progress = null;
        _downloadId = null;
        _error = null;
        _needsInstallPermission = false;
      });
    }
    try {
      final id = await startAppUpdateDownload(widget.info.downloadUrl);
      try {
        await preferences.setInt(_downloadIdPreference, id);
        await preferences.setInt(
          _downloadBuildPreference,
          widget.info.latestBuildNumber,
        );
      } catch (_) {
        await cancelAppUpdateDownload(id);
        rethrow;
      }
      if (!mounted) return;
      setState(() {
        _downloadId = id;
        _starting = false;
      });
      await _pollDownload();
      if (_progress?.isActive == true) _schedulePolling();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _starting = false;
        _error = error.toString();
      });
    }
  }

  void _schedulePolling() {
    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(
      const Duration(milliseconds: 500),
      (_) => unawaited(_pollDownload()),
    );
  }

  Future<void> _pollDownload() async {
    final id = _downloadId;
    if (id == null || _polling) return;
    _polling = true;
    try {
      final progress = await getAppUpdateDownloadProgress(id);
      if (!mounted) return;
      setState(() {
        _progress = progress;
        _error = progress.state == AppUpdateDownloadState.failed
            ? 'Download failed (code ${progress.reason}). Check your connection and retry.'
            : null;
      });
      if (!progress.isActive) _pollTimer?.cancel();
    } catch (error) {
      _pollTimer?.cancel();
      if (mounted) {
        setState(() {
          _error = error.toString();
          _starting = false;
        });
      }
    } finally {
      _polling = false;
    }
  }

  Future<void> _retry() async {
    try {
      final previousId = _downloadId;
      if (previousId != null) await cancelAppUpdateDownload(previousId);
      final preferences = await SharedPreferences.getInstance();
      await preferences.remove(_downloadIdPreference);
      await preferences.remove(_downloadBuildPreference);
      await _startNewDownload(preferences);
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = error.toString());
    }
  }

  Future<void> _cancelDownload() async {
    try {
      final id = _downloadId;
      if (id != null) await cancelAppUpdateDownload(id);
      final preferences = await SharedPreferences.getInstance();
      await preferences.remove(_downloadIdPreference);
      await preferences.remove(_downloadBuildPreference);
      if (mounted) Navigator.of(context).pop();
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = error.toString());
    }
  }

  Future<void> _install() async {
    final id = _downloadId;
    if (id == null || _installing) return;
    setState(() {
      _installing = true;
      _needsInstallPermission = false;
      _error = null;
    });
    try {
      final launched = await installDownloadedAppUpdate(id);
      if (!mounted) return;
      setState(() {
        _installing = false;
        _needsInstallPermission = !launched;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _installing = false;
        _error = error.toString();
      });
    }
  }

  String _formatSize(int bytes) {
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  @override
  Widget build(BuildContext context) {
    final progress = _progress;
    final completed = progress?.state == AppUpdateDownloadState.successful;
    final fraction = progress?.fraction;

    return PopScope(
      canPop: !_downloading,
      child: Scaffold(
        appBar: AppBar(
          automaticallyImplyLeading: !_downloading,
          title: const Text('Updating Campy'),
        ),
        body: SafeArea(
          child: LayoutBuilder(
            builder: (context, constraints) => SingleChildScrollView(
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: constraints.maxHeight),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 480),
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const Icon(
                            Icons.system_update_alt_rounded,
                            color: _orange,
                            size: 64,
                          ),
                          const SizedBox(height: 20),
                          Text(
                            'Campy ${widget.info.latestVersion}',
                            style: Theme.of(context).textTheme.headlineSmall
                                ?.copyWith(fontWeight: FontWeight.w900),
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 12),
                          Text(
                            completed
                                ? 'The update is downloaded. Install it to finish updating Campy.'
                                : 'Keep this screen open while the update downloads.',
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 24),
                          LinearProgressIndicator(
                            value: completed ? 1 : fraction,
                            minHeight: 8,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          const SizedBox(height: 12),
                          Text(
                            _statusLabel(progress, completed),
                            textAlign: TextAlign.center,
                          ),
                          if (_needsInstallPermission) ...[
                            const SizedBox(height: 16),
                            const Text(
                              'Allow Campy to install apps from this source in Android Settings, then return and tap Install update.',
                              textAlign: TextAlign.center,
                            ),
                          ],
                          if (_error != null) ...[
                            const SizedBox(height: 16),
                            Text(
                              _error!,
                              style: TextStyle(
                                color: Theme.of(context).colorScheme.error,
                              ),
                              textAlign: TextAlign.center,
                            ),
                          ],
                          const SizedBox(height: 28),
                          if (completed)
                            FilledButton.icon(
                              onPressed: _installing ? null : _install,
                              icon: _installing
                                  ? const SizedBox(
                                      width: 18,
                                      height: 18,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Icon(Icons.install_mobile_rounded),
                              label: Text(
                                _installing
                                    ? 'Opening installer...'
                                    : 'Install update',
                              ),
                            )
                          else if (_error != null ||
                              progress?.state == AppUpdateDownloadState.failed)
                            Column(
                              children: [
                                FilledButton.icon(
                                  onPressed: _starting ? null : _retry,
                                  icon: const Icon(Icons.refresh_rounded),
                                  label: const Text('Retry download'),
                                ),
                                if (_downloadId != null) ...[
                                  const SizedBox(height: 8),
                                  OutlinedButton(
                                    onPressed: _cancelDownload,
                                    child: const Text('Cancel download'),
                                  ),
                                ],
                              ],
                            )
                          else if (!_starting)
                            OutlinedButton(
                              onPressed: _cancelDownload,
                              child: const Text('Cancel download'),
                            ),
                          const SizedBox(height: 8),
                          const Text(
                            'Android will ask you to confirm installation. Campy cannot install an APK silently.',
                            textAlign: TextAlign.center,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  String _statusLabel(AppUpdateDownloadProgress? progress, bool completed) {
    if (_starting) return 'Starting download…';
    if (_error != null) return 'Download did not finish';
    if (completed) return 'Download complete';
    if (progress?.state == AppUpdateDownloadState.paused) {
      return 'Waiting for a network connection…';
    }
    final fraction = progress?.fraction;
    if (fraction != null) {
      return '${(fraction * 100).round()}% · '
          '${_formatSize(progress!.downloadedBytes)} of '
          '${_formatSize(progress.totalBytes)}';
    }
    return 'Downloading update…';
  }
}
