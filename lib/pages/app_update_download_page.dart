import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/app_update_service.dart';

const _orange = Color(0xFFF36B21);
const _downloadIdPreference = 'campy.update.download_id';
const _downloadBuildPreference = 'campy.update.download_build';
final _downloadTimeout = const Duration(minutes: 10);

class AppUpdateDownloadPage extends StatefulWidget {
  const AppUpdateDownloadPage({super.key, required this.info});

  final AppUpdateInfo info;

  @override
  State<AppUpdateDownloadPage> createState() => _AppUpdateDownloadPageState();
}

class _AppUpdateDownloadPageState extends State<AppUpdateDownloadPage>
    with WidgetsBindingObserver {
  Timer? _pollTimer;
  AppUpdateDownloadProgress? _progress;
  int? _downloadId;
  String? _error;
  bool _checkingPermission = true;
  bool _starting = false;
  bool _polling = false;
  bool _installing = false;
  bool _needsInstallPermission = false;
  DateTime? _downloadStartedAt;

  bool get _downloading =>
      !_needsInstallPermission && (_starting || (_progress?.isActive ?? false));

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_prepareAndStart());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _needsInstallPermission) {
      unawaited(_checkInstallPermission(startWhenGranted: true));
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _pollTimer?.cancel();
    super.dispose();
  }

  Future<void> _prepareAndStart() async {
    setState(() {
      _checkingPermission = true;
      _error = null;
    });
    try {
      final allowed = await canInstallAppUpdate();
      if (!mounted) return;
      setState(() => _checkingPermission = false);
      if (!allowed) {
        setState(() => _needsInstallPermission = true);
        return;
      }
      await _resumeOrStartDownload();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _checkingPermission = false;
        _needsInstallPermission = true;
        _error = error.toString();
      });
    }
  }

  Future<void> _checkInstallPermission({required bool startWhenGranted}) async {
    try {
      final allowed = await canInstallAppUpdate();
      if (!mounted) return;
      setState(() {
        _needsInstallPermission = !allowed;
        _error = null;
      });
      if (allowed && startWhenGranted) {
        await _resumeOrStartDownload();
      }
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = error.toString());
    }
  }

  Future<void> _askForInstallPermission() async {
    try {
      final granted = await requestInstallAppUpdatePermission();
      if (!mounted) return;
      await _checkInstallPermission(startWhenGranted: granted);
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = error.toString());
    }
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
              _downloadStartedAt = DateTime.now();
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
        _downloadStartedAt = DateTime.now();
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
      const Duration(seconds: 1),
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
      final startedAt = _downloadStartedAt;
      final timedOut =
          progress.isActive &&
          startedAt != null &&
          DateTime.now().difference(startedAt) > _downloadTimeout;
      setState(() {
        _progress = progress;
        _error = timedOut
            ? 'The update took too long to download. Check your connection and try again.'
            : progress.state == AppUpdateDownloadState.failed
            ? 'Download failed (code ${progress.reason}). Check your connection and retry.'
            : null;
      });
      if (!progress.isActive || timedOut) _pollTimer?.cancel();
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
    _pollTimer?.cancel();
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
    _pollTimer?.cancel();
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
      canPop: !_downloading && !_checkingPermission,
      child: Scaffold(
        appBar: AppBar(
          automaticallyImplyLeading: !_downloading && !_checkingPermission,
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
                            _needsInstallPermission
                                ? 'Allow Campy to install updates from this source before downloading.'
                                : completed
                                ? 'The update is downloaded. Install it to finish updating Campy.'
                                : 'Keep this screen open while the update downloads.',
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 24),
                          LinearProgressIndicator(
                            value:
                                _checkingPermission || _needsInstallPermission
                                ? 0
                                : (completed ? 1 : fraction),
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
                              'Android will ask you to allow installation from this source. '
                              'Turn it on, return to Campy, and the update will continue.',
                              textAlign: TextAlign.center,
                            ),
                            const SizedBox(height: 16),
                            FilledButton.icon(
                              onPressed: _askForInstallPermission,
                              icon: const Icon(Icons.settings_rounded),
                              label: const Text('Allow installation'),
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
                          if (_needsInstallPermission || _checkingPermission)
                            OutlinedButton(
                              onPressed: () => Navigator.of(context).pop(),
                              child: const Text('Not now'),
                            )
                          else if (completed)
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
    if (_checkingPermission) return 'Checking install permission…';
    if (_needsInstallPermission) return 'Install permission needed';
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
