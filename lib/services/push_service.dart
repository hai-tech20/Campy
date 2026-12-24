import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _alertsChannelId = 'campy_alerts';

/// Background message handler for Firebase Cloud Messaging.
///
/// Messages that include a notification block are drawn by Android itself.
/// Data-only messages are not, so this draws one on the same high-priority
/// channel. That is what shows on the lock screen while Campy is closed.
@pragma('vm:entry-point')
Future<void> campyPushBackgroundHandler(RemoteMessage message) async {
  if (message.notification != null) return;
  final title = message.data['title']?.toString().trim() ?? '';
  if (title.isEmpty) return;
  final body = message.data['body']?.toString() ?? '';
  final plugin = FlutterLocalNotificationsPlugin();
  try {
    await plugin.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings('ic_stat_campy'),
        iOS: DarwinInitializationSettings(),
      ),
    );
    await plugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >()
        ?.createNotificationChannel(_alertsChannel);
    await plugin.show(
      id:
          (message.messageId ??
                  DateTime.now().microsecondsSinceEpoch.toString())
              .hashCode &
          0x7FFFFFFF,
      title: title,
      body: body,
      notificationDetails: _headsUpDetails(),
      payload: message.data['path']?.toString(),
    );
  } catch (error) {
    debugPrint('Could not display a background Campy notification: $error');
  }
}

const AndroidNotificationChannel _alertsChannel = AndroidNotificationChannel(
  _alertsChannelId,
  'Campy',
  description: 'Messages, orders and app updates',
  importance: Importance.max,
);

NotificationDetails _headsUpDetails() => const NotificationDetails(
  android: AndroidNotificationDetails(
    _alertsChannelId,
    'Campy',
    channelDescription: 'Messages, orders and app updates',
    importance: Importance.max,
    priority: Priority.max,
    category: AndroidNotificationCategory.message,
    visibility: NotificationVisibility.public,
  ),
  iOS: DarwinNotificationDetails(),
);

/// Thin wrapper around Firebase Cloud Messaging and the local-notifications
/// plugin used by Campy.
///
/// Firebase configuration is supplied by each platform build, so every
/// Firebase call is guarded and initialization failures are logged.
/// Local notifications keep working without Firebase.
class CampyPush {
  CampyPush._();

  static const String _tokenPrefsKey = 'campy.push.token';

  static bool _available = false;
  static FlutterLocalNotificationsPlugin? _notifications;

  /// True once Firebase + local notifications are ready on this device.
  static bool get available => _available;

  /// Emits a deep-link path when the user taps a push/local notification,
  /// e.g. `listing/<id>`, `wanted/<id>`, `chat/<id>`, `profile/<id>`.
  /// Assign a handler here; it is called on the main isolate.
  static void Function(String path)? _onOpenPath;
  static String? _pendingOpenPath;

  static set onOpenPath(void Function(String path)? handler) {
    _onOpenPath = handler;
    final pendingPath = _pendingOpenPath;
    if (handler != null && pendingPath != null) {
      _pendingOpenPath = null;
      handler(pendingPath);
    }
  }

  /// Initialises Firebase (guarded), the local-notifications plugin, the
  /// Android notification channel, and requests notification permission.
  /// Safe to call once at app start.
  static Future<void> initialize() async {
    final plugin = FlutterLocalNotificationsPlugin();
    _notifications = plugin;

    var firebaseReady = true;
    try {
      await Firebase.initializeApp();
    } catch (error) {
      // A missing google-services.json / GoogleService-Info.plist (or any
      // other Firebase setup problem) must never crash the app.
      debugPrint('Campy Firebase initialization failed: $error');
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
      _available = true;

      try {
        final permission = await messaging.requestPermission(
          alert: true,
          badge: true,
          sound: true,
        );
        if (permission.authorizationStatus == AuthorizationStatus.denied) {
          debugPrint('Campy push notifications are disabled by device settings.');
        }
      } catch (error) {
        debugPrint('Campy push permission request failed: $error');
      }

      FirebaseMessaging.onBackgroundMessage(campyPushBackgroundHandler);
      FirebaseMessaging.onMessage.listen(_showForegroundNotification);
      FirebaseMessaging.onMessageOpenedApp.listen(_emitPathFromMessage);
      messaging.onRegistered.listen(
        (_) {
          final userId = Supabase.instance.client.auth.currentUser?.id;
          if (userId != null) unawaited(syncToken(userId));
        },
        onError: (Object error, StackTrace stackTrace) {
          debugPrint('FCM registration listener failed: $error');
        },
      );
      try {
        await messaging.register().timeout(const Duration(seconds: 6));
      } catch (error) {
        debugPrint('Campy FCM registration failed: $error');
      }
      // APK release alerts only apply to Android installs.
      if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
        try {
          await messaging
              .subscribeToTopic('campy_updates')
              .timeout(const Duration(seconds: 6));
        } catch (error) {
          debugPrint('Campy FCM topic subscription failed: $error');
        }
      }

      try {
        final initial = await messaging
            .getInitialMessage()
            .timeout(const Duration(seconds: 4));
        if (initial != null) _emitPathFromMessage(initial);
      } catch (error) {
        debugPrint('Campy FCM initial message lookup failed: $error');
      }

      final userId = Supabase.instance.client.auth.currentUser?.id;
      if (userId != null) unawaited(syncToken(userId));
    } catch (error) {
      debugPrint('Campy push setup failed: $error');
      _available = false;
    }
  }

  /// Returns the current FCM device token, or null when unavailable.
  static Future<String?> currentToken() async {
    if (!_available) return null;
    try {
      // ignore: deprecated_member_use
      return await FirebaseMessaging.instance.getToken();
    } catch (error) {
      debugPrint('Could not fetch the Campy FCM token: $error');
      return null;
    }
  }

  /// Fetches the FCM token and upserts it for [userId] via the Supabase RPC
  /// `register_push_token(p_token, p_platform)`. Uses Supabase.instance.client.
  static Future<void> syncToken(String userId) async {
    if (userId.isEmpty || _platform == 'unknown') return;

    final token = await currentToken();
    if (token == null || token.isEmpty) return;

    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_tokenPrefsKey, token);
    } catch (error) {
      debugPrint('Could not cache the Campy FCM token: $error');
    }

    try {
      final client = Supabase.instance.client;
      if (client.auth.currentUser?.id != userId) return;
      await client.rpc(
        'register_push_token',
        params: {'p_token': token, 'p_platform': _platform},
      );
    } catch (error) {
      debugPrint('Could not register the Campy push token: $error');
    }
  }

  /// Clears the locally cached token (call on sign-out). Best-effort.
  static Future<void> clearToken() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_tokenPrefsKey);
    } catch (error) {
      debugPrint('Could not clear the cached Campy FCM token: $error');
    }
  }

  /// Unregisters this device from the current user's push targets before
  /// signing out, then clears its local token cache.
  static Future<void> unregisterToken(String userId) async {
    try {
      final client = Supabase.instance.client;
      if (client.auth.currentUser?.id != userId) return;
      final prefs = await SharedPreferences.getInstance();
      final token = prefs.getString(_tokenPrefsKey);
      if (token != null && token.isNotEmpty && userId.isNotEmpty) {
        await client.rpc('unregister_push_token', params: {'p_token': token});
      }
    } catch (error) {
      debugPrint('Could not unregister the Campy push token: $error');
    }
    await clearToken();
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
          _openPayload(response.payload);
        },
      );
      final launch = await plugin.getNotificationAppLaunchDetails();
      if (launch?.didNotificationLaunchApp == true) {
        _openPayload(launch?.notificationResponse?.payload);
      }

      final android = plugin
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >();
      await android?.requestNotificationsPermission();
    } catch (error) {
      debugPrint('Could not initialize Campy local notifications: $error');
    }
  }

  static Future<void> _createAndroidChannel(
    FlutterLocalNotificationsPlugin plugin,
  ) async {
    const channel = _alertsChannel;
    try {
      await plugin
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >()
          ?.createNotificationChannel(channel);
    } catch (error) {
      debugPrint('Could not create the Campy notification channel: $error');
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
          (message.messageId ??
                  DateTime.now().microsecondsSinceEpoch.toString())
              .hashCode &
          0x7FFFFFFF;

      await plugin.show(
        id: id,
        title: title,
        body: body,
        notificationDetails: _headsUpDetails(),
        payload: _pathFromData(message.data),
      );
    } catch (error) {
      debugPrint('Could not display a foreground Campy notification: $error');
    }
  }

  /// Posts a heads-up notification on the phone, including the shade, even
  /// while Campy is open. Used for the "update ready" alert.
  static Future<void> showSystem({
    required String title,
    required String body,
    String? payload,
    int id = 42,
  }) async {
    final plugin = _notifications;
    if (plugin == null) return;
    try {
      await _createAndroidChannel(plugin);
      await plugin.show(
        id: id,
        title: title,
        body: body,
        notificationDetails: _headsUpDetails(),
        payload: payload,
      );
    } catch (error) {
      debugPrint('Could not display the Campy system notification: $error');
    }
  }

  static void _openPayload(String? payload) {
    if (payload == null || payload.isEmpty) return;
    _emitOpenPath(payload);
  }

  static void _emitPathFromMessage(RemoteMessage message) {
    final path = _pathFromData(message.data);
    if (path != null) _emitOpenPath(path);
  }

  static void _emitOpenPath(String path) {
    final handler = _onOpenPath;
    if (handler == null) {
      _pendingOpenPath = path;
    } else {
      handler(path);
    }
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

    final ticketId = read('ticket_id');
    if (ticketId != null) return 'tickets';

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
