import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Shows a short, native Android toast through the "campy/native" channel.
///
/// The channel has no implementation on iOS, web and desktop, so every call
/// silently does nothing there instead of throwing.
class NativeToast {
  NativeToast._();

  static const MethodChannel _channel = MethodChannel('campy/native');

  /// Whether the running platform has a native toast implementation.
  static bool get isSupported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// Shows [message] as a native toast. No-ops (and never throws) on platforms
  /// without the native implementation.
  static Future<void> show(String message) async {
    if (!isSupported) return;
    try {
      await _channel.invokeMethod<void>('toast', message);
    } catch (_) {
      // Missing channel/plugin: nothing to show, so stay silent.
    }
  }
}
