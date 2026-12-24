import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// Timestamped, JSON-backed offline cache on top of [SharedPreferences].
///
/// Used to show the last-known lists (listings, wanted posts, chats, tickets,
/// upcoming events) when the device is offline. It is intentionally tiny and
/// dependency-free (only `shared_preferences` plus `dart:convert`) and fails
/// soft: no public method ever throws, so caching can never break the app.
class OfflineCache {
  OfflineCache._();

  /// Prefix shared by every key this cache writes. Keys passed to [put] that do
  /// not already carry it are normalised, so [clear] can target only Campy
  /// cache entries without touching unrelated preferences.
  static const String _prefix = 'campy_cache_';

  /// Field holding the ISO-8601 UTC timestamp of the last write.
  static const String _atKey = 'at';

  /// Field holding the wrapped payload.
  static const String _valueKey = 'value';

  /// Lazily initialised [SharedPreferences] instance. Held so the synchronous
  /// [read]/[readList]/[readMap]/[savedAt] calls can access it without awaiting.
  static SharedPreferences? _prefs;

  /// Whether the underlying [SharedPreferences] instance has been loaded so the
  /// synchronous reads can succeed.
  static bool get isReady => _prefs != null;

  /// Warms up the cache by loading [SharedPreferences].
  ///
  /// Safe to call at startup. It never throws; if it has not finished yet the
  /// synchronous readers simply return `null` instead of blocking.
  static Future<void> warmUp() async {
    await _ensurePrefs();
  }

  /// Stores [value] (any JSON-encodable object) under [key] with a fresh
  /// timestamp (the current time in UTC).
  static Future<void> put(String key, Object value) async {
    try {
      final prefs = await _ensurePrefs();
      if (prefs == null) return;
      final payload = <String, dynamic>{
        _atKey: DateTime.now().toUtc().toIso8601String(),
        _valueKey: value,
      };
      await prefs.setString(_normalize(key), jsonEncode(payload));
    } catch (_) {
      // Caching must never break the app: fail soft.
    }
  }

  /// Reads a previously stored JSON value (a List or Map) under [key], or
  /// `null` when nothing was stored, the instance is not ready yet, or the
  /// payload cannot be decoded.
  static Object? read(String key) {
    try {
      final raw = _prefs?.getString(_normalize(key));
      if (raw == null) return null;
      final decoded = jsonDecode(raw);
      if (decoded is Map) return decoded[_valueKey];
      return null;
    } catch (_) {
      return null;
    }
  }

  /// Convenience: the stored value under [key] as a List, or `null`.
  static List<dynamic>? readList(String key) {
    final value = read(key);
    return value is List ? value : null;
  }

  /// Convenience: the stored value under [key] as a Map, or `null`.
  static Map<String, dynamic>? readMap(String key) {
    final value = read(key);
    return value is Map ? value.cast<String, dynamic>() : null;
  }

  /// When the entry under [key] was last written, or `null` if never written or
  /// the timestamp cannot be parsed.
  static DateTime? savedAt(String key) {
    try {
      final raw = _prefs?.getString(_normalize(key));
      if (raw == null) return null;
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        final at = decoded[_atKey];
        if (at is String) return DateTime.parse(at);
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  /// Removes a single entry under [key].
  static Future<void> remove(String key) async {
    try {
      await _prefs?.remove(_normalize(key));
    } catch (_) {
      // Fail soft.
    }
  }

  /// Removes entries matching a Campy cache-key prefix.
  static Future<void> removeWithPrefix(String prefix) async {
    try {
      final prefs = await _ensurePrefs();
      if (prefs == null) return;
      final normalized = _normalize(prefix);
      final keys = prefs
          .getKeys()
          .where((key) => key.startsWith(normalized))
          .toList();
      for (final key in keys) {
        await prefs.remove(key);
      }
    } catch (_) {
      // Cache cleanup must not prevent sign-out.
    }
  }

  /// Appends a small pending-write queue item and keeps history bounded.
  static Future<void> queueJson(String key, Map<String, dynamic> value) async {
    try {
      final existing = readList(key) ?? const <dynamic>[];
      final items = [...existing.cast<Map<String, dynamic>>(), value];
      final recent = items.length > 100
          ? items.skip(items.length - 100).toList(growable: false)
          : items;
      await put(key, recent);
    } catch (_) {
      // Queuing is best-effort and must never block chat.
    }
  }

  /// Clears the pending queue after it is successfully flushed.
  static Future<void> clearList(String key) async => remove(key);

  /// Removes every Campy cache entry (keys starting with `campy_cache_`)
  /// without touching unrelated preferences.
  static Future<void> clear() async {
    try {
      final prefs = _prefs;
      if (prefs == null) return;
      final keys = prefs.getKeys().where((k) => k.startsWith(_prefix)).toList();
      for (final key in keys) {
        await prefs.remove(key);
      }
    } catch (_) {
      // Fail soft.
    }
  }

  /// Normalises [key] so every stored key carries [_prefix].
  static String _normalize(String key) =>
      key.startsWith(_prefix) ? key : '$_prefix$key';

  /// Returns the [SharedPreferences] instance, loading it on first use.
  ///
  /// Returns `null` (instead of throwing) when loading fails.
  static Future<SharedPreferences?> _ensurePrefs() async {
    final existing = _prefs;
    if (existing != null) return existing;
    try {
      final prefs = await SharedPreferences.getInstance();
      _prefs = prefs;
      return prefs;
    } catch (_) {
      return null;
    }
  }
}

/// Storage keys for cached lists. Keep these stable.
class OfflineCacheKeys {
  OfflineCacheKeys._();
  static const String listings = 'campy_cache_listings';
  static const String wantedPosts = 'campy_cache_wanted_posts';
  static const String chatThreads = 'campy_cache_chat_threads';
  static const String chatMessages = 'campy_cache_chat_messages';
  static const String pendingMessages = 'campy_cache_pending_messages';
  static const String notifications = 'campy_cache_notifications';
  static const String tickets = 'campy_cache_tickets';
  static const String upcomingEvents = 'campy_cache_upcoming_events';
  static const String myProfile = 'campy_profile_me';
  static String accountTypeFor(String userId) =>
      'campy_cache_account_type_$userId';
}
