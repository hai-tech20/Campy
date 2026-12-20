import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Keeps ticket and hosted-event snapshots on-device, isolated by account.
class EventOfflineCache {
  EventOfflineCache._();

  static const FlutterSecureStorage _storage = FlutterSecureStorage();
  static const String _prefix = 'campy.events.v1.';
  static const int _maxTickets = 300;
  static const int _maxEvents = 100;

  static String _indexKey(String userId, String kind) =>
      '$_prefix$userId.$kind.index';

  static String _recordKey(String userId, String kind, String id) =>
      '$_prefix$userId.$kind.$id';

  static Future<List<Map<String, dynamic>>> readBuyerTickets(String userId) =>
      _readRows(userId, 'tickets');

  static Future<void> writeBuyerTickets(
    String userId,
    List<Map<String, dynamic>> tickets,
  ) => _writeRows(userId, 'tickets', tickets, _maxTickets);

  static Future<void> upsertBuyerTicket(
    String userId,
    Map<String, dynamic> ticket,
  ) => _upsertRow(userId, 'tickets', ticket, _maxTickets);

  static Future<List<Map<String, dynamic>>> readHostedEvents(String userId) =>
      _readRows(userId, 'hosted');

  static Future<void> writeHostedEvents(
    String userId,
    List<Map<String, dynamic>> events,
  ) => _writeRows(userId, 'hosted', events, _maxEvents);

  static Future<void> upsertHostedEvent(
    String userId,
    Map<String, dynamic> event,
  ) => _upsertRow(userId, 'hosted', event, _maxEvents);

  static Future<List<Map<String, dynamic>>> _readRows(
    String userId,
    String kind,
  ) async {
    if (userId.isEmpty) return const [];
    try {
      final prefs = await SharedPreferences.getInstance();
      final ids = prefs.getStringList(_indexKey(userId, kind)) ?? const [];
      final rows = <Map<String, dynamic>>[];
      final values = await Future.wait(
        ids.map((id) => _storage.read(key: _recordKey(userId, kind, id))),
      );
      for (final raw in values) {
        if (raw == null) continue;
        final value = jsonDecode(raw);
        if (value is Map) rows.add(value.cast<String, dynamic>());
      }
      return rows;
    } catch (_) {
      return const [];
    }
  }

  static Future<void> _writeRows(
    String userId,
    String kind,
    List<Map<String, dynamic>> rows,
    int limit,
  ) async {
    if (userId.isEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final indexKey = _indexKey(userId, kind);
      final previous = prefs.getStringList(indexKey) ?? const [];
      final byId = <String, Map<String, dynamic>>{};
      for (final row in rows) {
        final id = row['id']?.toString();
        if (id != null && id.isNotEmpty) byId[id] = row;
      }
      final ids = byId.keys.toList(growable: false);
      final keptIds = ids.length > limit
          ? ids.skip(ids.length - limit).toList(growable: false)
          : ids;

      await Future.wait(
        keptIds.map(
          (id) => _storage.write(
            key: _recordKey(userId, kind, id),
            value: jsonEncode(byId[id]),
          ),
        ),
      );
      await _deleteRows(userId, kind, previous, keptIds);
      await prefs.setStringList(indexKey, keptIds);
    } catch (_) {
      // Private offline data is best-effort; online event flows remain available.
    }
  }

  static Future<void> _upsertRow(
    String userId,
    String kind,
    Map<String, dynamic> row,
    int limit,
  ) async {
    final id = row['id']?.toString();
    if (userId.isEmpty || id == null || id.isEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final indexKey = _indexKey(userId, kind);
      final previous = prefs.getStringList(indexKey) ?? const [];
      final ids = previous.where((existing) => existing != id).toList()
        ..add(id);
      final keptIds = ids.length > limit
          ? ids.skip(ids.length - limit).toList(growable: false)
          : ids;
      await _storage.write(
        key: _recordKey(userId, kind, id),
        value: jsonEncode(row),
      );
      await _deleteRows(userId, kind, previous, keptIds);
      await prefs.setStringList(indexKey, keptIds);
    } catch (_) {
      // Private offline data is best-effort; online event flows remain available.
    }
  }

  static Future<void> _deleteRows(
    String userId,
    String kind,
    List<String> previous,
    List<String> kept,
  ) async {
    await Future.wait(
      previous
          .where((id) => !kept.contains(id))
          .map((id) => _storage.delete(key: _recordKey(userId, kind, id))),
    );
  }
}
