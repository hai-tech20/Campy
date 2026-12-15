import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Background message handler for Firebase Cloud Messaging.
///
/// FCM requires a top-level (or static) handler annotated with
/// `@pragma('vm:entry-point')` so it survives tree-shaking when a push wakes
/// the app in the background or a terminated state. The operating system draws
/// the notification from the push payload itself, so there is nothing to do
/// here beyond letting the message be acknowledged.
@pragma('vm:entry-point')
Future<void> campyPushBackgroundHandler(RemoteMessage message) async {}

/// Thin wrapper around Firebase Cloud Messaging and the local-notifications
/// plugin used by Campy.
///
/// Firebase is not configured in every build (there is no `google-services.json`
/// yet), so every Firebase call is guarded: when initialisation fails the class
/// reports [available] as `false` and all public methods become safe no-ops.
/// Local notifications keep working without Firebase.
class CampyPush {
  CampyPush._();

  static const String _androidChannelId = 'campy_default';
  static const String _tokenPrefsKey = 'campy.push.token';

  static bool _available = false;
  static FlutterLocalNotificationsPlugin? _notifications;

  /// True once Firebase + local notifications are ready on this device.
  static bool get available => _available;

  /// Emits a deep-link path when the user taps a push/local notification,
  /// e.g. `listing/<id>`, `wanted/<id>`, `chat/<id>`, `profile/<id>`.
  /// Assign a handler here; it is called on the main isolate.
  static void Function(String path)? onOpenPath;

  /// Initialises Firebase (guarded), the local-notifications plugin, the
  /// Android notification channel, and requests notification permission.
  /// Safe to call once at app start.
  static Future<void> initialize() async {
    final plugin = FlutterLocalNotificationsPlugin();
    _notifications = plugin;

    var firebaseReady = true;
    try {
      await Firebase.initializeApp();
    } catch (_) {
      // A missing google-services.json / GoogleService-Info.plist (or any
      // other Firebase setup problem) must never crash the app.
      firebaseReady = false;
      _available = false;
    }

    // Local notifications do not depend on Firebase, so always set them up and
    // ask the user for permission even when Firebase is unavailable.
    await _setupLocalNotifications(plugin);

    if (!firebaseReady) return;

    try {
      await _createAndroidChannel(plugin);

      final messaging = FirebaseMessaging.instance;
      await messaging.requestPermission();

      FirebaseMessaging.onBackgroundMessage(campyPushBackgroundHandler);
      FirebaseMessaging.onMessage.listen(_showForegroundNotification);
      FirebaseMessaging.onMessageOpenedApp.listen(_emitPathFromMessage);

      final initial = await messaging.getInitialMessage();
      if (initial != null) _emitPathFromMessage(initial);

      _available = true;
    } catch (_) {
      _available = false;
    }
  }

  /// Returns the current FCM device token, or null when unavailable.
  static Future<String?> currentToken() async {
    if (!_available) return null;
    try {
      // ignore: deprecated_member_use
      return await FirebaseMessaging.instance.getToken();
    } catch (_) {
      return null;
    }
  }

  /// Fetches the FCM token and upserts it for [userId] via the Supabase RPC
  /// `register_push_token(p_token, p_platform)`. Uses Supabase.instance.client.
  static Future<void> syncToken(String userId) async {
    if (userId.isEmpty) return;

    final token = await currentToken();
    if (token == null || token.isEmpty) return;

    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_tokenPrefsKey, token);
    } catch (_) {
      // Caching is best-effort; the RPC below still runs.
    }

    try {
      await Supabase.instance.client.rpc(
        'register_push_token',
        params: {'p_token': token, 'p_platform': _platform},
      );
    } catch (_) {
      // A failed registration is non-fatal: it retries on the next sign-in.
    }
  }

  /// Clears the locally cached token (call on sign-out). Best-effort.
  static Future<void> clearToken() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_tokenPrefsKey);
    } catch (_) {
      // Best-effort.
    }
  }

  static Future<void> _setupLocalNotifications(
    FlutterLocalNotificationsPlugin plugin,
  ) async {
    try {
      const settings = InitializationSettings(
        android: AndroidInitializationSettings('ic_stat_campy'),
        iOS: DarwinInitializationSettings(),
      );
      await plugin.initialize(
        settings: settings,
        onDidReceiveNotificationResponse: (response) {
          final payload = response.payload;
          if (payload != null && payload.isNotEmpty) {
            onOpenPath?.call(payload);
          }
        },
      );

      final android = plugin.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();
      await android?.requestNotificationsPermission();
    } catch (_) {
      // Never block startup on local-notification setup.
    }
  }

  static Future<void> _createAndroidChannel(
    FlutterLocalNotificationsPlugin plugin,
  ) async {
    const channel = AndroidNotificationChannel(
      _androidChannelId,
      'Campy',
      importance: Importance.high,
    );
    try {
      await plugin
          .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin>()
          ?.createNotificationChannel(channel);
    } catch (_) {
      // Only supported on Android 8.0+; harmless everywhere else.
    }
  }

  /// Displays a foreground push as a local notification, since the OS does not
  /// show FCM messages while the app is in the foreground.
  static Future<void> _showForegroundNotification(RemoteMessage message) async {
    final plugin = _notifications;
    if (plugin == null) return;
    try {
      final notification = message.notification;
      final title =
          notification?.title ?? message.data['title']?.toString() ?? 'Campy';
      final body = notification?.body ?? message.data['body']?.toString();
      final id =
          (message.messageId ?? DateTime.now().microsecondsSinceEpoch.toString())
                  .hashCode &
              0x7FFFFFFF;

      await plugin.show(
        id: id,
        title: title,
        body: body,
        notificationDetails: const NotificationDetails(
          android: AndroidNotificationDetails(
            _androidChannelId,
            'Campy',
            importance: Importance.high,
            priority: Priority.high,
          ),
          iOS: DarwinNotificationDetails(),
        ),
        payload: _pathFromData(message.data),
      );
    } catch (_) {
      // Showing a foreground notification is best-effort.
    }
  }

  static void _emitPathFromMessage(RemoteMessage message) {
    final path = _pathFromData(message.data);
    if (path != null) onOpenPath?.call(path);
  }

  /// Derives a deep-link path from a push payload, or null when none is present.
  static String? _pathFromData(Map<String, dynamic> data) {
    final explicit = data['path'];
    if (explicit is String && explicit.trim().isNotEmpty) {
      return explicit.trim();
    }

    String? read(String key) {
      final text = data[key]?.toString().trim();
      return (text == null || text.isEmpty) ? null : text;
    }

    final listingId = read('listing_id');
    if (listingId != null) return 'listing/$listingId';

    final wantedId = read('wanted_post_id');
    if (wantedId != null) return 'wanted/$wantedId';

    final conversationId = read('conversation_id');
    if (conversationId != null) return 'chat/$conversationId';

    final profileId = read('user_id') ?? read('sender_id');
    if (profileId != null) return 'profile/$profileId';

    return null;
  }

  /// Uses `defaultTargetPlatform` rather than `dart:io` so the web build (which
  /// Vercel serves) keeps compiling.
  static String get _platform {
    if (kIsWeb) return 'web';
    return switch (defaultTargetPlatform) {
      TargetPlatform.android => 'android',
      TargetPlatform.iOS => 'ios',
      _ => 'unknown',
    };
  }
}
