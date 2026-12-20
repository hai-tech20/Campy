import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Stores private chat data in the platform's protected key store, scoped to
/// the signed-in member so it can be removed when that account signs out.
class ChatOfflineCache {
  ChatOfflineCache._();

  static const FlutterSecureStorage _storage = FlutterSecureStorage();
  static const String _prefix = 'campy.chat.v1.';
  static const int _maxMessages = 150;
  static const int _maxThreads = 100;
  static const int _maxPendingMessages = 100;

  static String _key(String userId, String name) => '$_prefix$userId.$name';

  static Future<List<Map<String, dynamic>>> readThreads(String userId) async {
    final value = await _readJson(userId, 'threads');
    return _asRows(value);
  }

  static Future<void> writeThreads(
    String userId,
    List<Map<String, dynamic>> threads,
  ) => _writeJson(
    userId,
    'threads',
    threads.take(_maxThreads).toList(growable: false),
  );

  static Future<List<Map<String, dynamic>>> readMessages(
    String userId,
    String threadId,
  ) async {
    final value = await _readJson(userId, 'messages.$threadId');
    return _asRows(value);
  }

  static Future<void> writeMessages(
    String userId,
    String threadId,
    List<Map<String, dynamic>> messages,
  ) {
    final recent = messages.length > _maxMessages
        ? messages.sublist(messages.length - _maxMessages)
        : messages;
    return _writeJson(userId, 'messages.$threadId', recent);
  }

  static Future<List<Map<String, dynamic>>> readPendingMessages(
    String userId,
  ) async {
    final value = await _readJson(userId, 'pending');
    return _asRows(value);
  }

  static Future<void> queueMessage(
    String userId,
    Map<String, dynamic> message,
  ) async {
    final existing = await readPendingMessages(userId);
    final withoutDuplicate = existing
        .where((row) => row['id'] != message['id'])
        .toList();
    withoutDuplicate.add(message);
    final recent = withoutDuplicate.length > _maxPendingMessages
        ? withoutDuplicate.skip(withoutDuplicate.length - _maxPendingMessages)
        : withoutDuplicate;
    await _writeJson(userId, 'pending', recent.toList(growable: false));
  }

  static Future<void> removePendingMessage(String userId, String id) async {
    final remaining = (await readPendingMessages(
      userId,
    )).where((row) => row['id'] != id).toList(growable: false);
    await _writeJson(userId, 'pending', remaining);
  }

  static Future<void> clearUser(String userId) async {
    try {
      final values = await _storage.readAll();
      final userPrefix = '$_prefix$userId.';
      for (final key in values.keys.where(
        (key) => key.startsWith(userPrefix),
      )) {
        await _storage.delete(key: key);
      }
    } catch (_) {
      // Cache cleanup must not prevent sign-out.
    }
  }

  static Future<void> clearAll() async {
    try {
      final values = await _storage.readAll();
      for (final key in values.keys.where((key) => key.startsWith(_prefix))) {
        await _storage.delete(key: key);
      }
    } catch (_) {
      // Cache cleanup must not prevent the app from opening.
    }
  }

  static Future<Object?> _readJson(String userId, String name) async {
    try {
      final raw = await _storage.read(key: _key(userId, name));
      return raw == null ? null : jsonDecode(raw);
    } catch (_) {
      return null;
    }
  }

  static Future<void> _writeJson(
    String userId,
    String name,
    Object value,
  ) async {
    try {
      await _storage.write(key: _key(userId, name), value: jsonEncode(value));
    } catch (_) {
      // Offline caching is best-effort; online chat remains unaffected.
    }
  }

  static List<Map<String, dynamic>> _asRows(Object? value) {
    if (value is! List) return const [];
    return [
      for (final row in value)
        if (row is Map) row.cast<String, dynamic>(),
    ];
  }
}
