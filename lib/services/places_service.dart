import 'dart:async';
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Lowercase, strip punctuation, collapse spaces, trim.
/// Mirrors `public.normalize_place_name()` in Postgres so local and server
/// matching agree.
String normalizePlaceName(String value) => value
    .toLowerCase()
    .replaceAll(RegExp('[^a-z0-9]+'), ' ')
    .trim();

/// How a suggestion matched the query.
enum PlaceMatch { prefix, fuzzy }

/// Positions the user can attach to a saved place on their post.
const List<String> kPlacePositions = [
  'at',
  'behind',
  'in_front_of',
  'next_to',
  'near',
];

/// Human label for a stored position value (defaults to "At").
String placePositionLabel(String value) => switch (value) {
  'behind' => 'Behind',
  'in_front_of' => 'In front of',
  'next_to' => 'Next to',
  'near' => 'Near',
  _ => 'At',
};

/// A saved meetup place from the `places` table.
class Place {
  const Place({
    required this.id,
    required this.universityId,
    required this.name,
    required this.normalizedName,
    required this.latitude,
    required this.longitude,
    required this.status,
    required this.useCount,
    this.universityName,
    this.aliases = const <String>[],
  });

  final String id;
  final String universityId;
  final String name;
  final String normalizedName;
  final double latitude;
  final double longitude;
  final String status; // unverified | verified | hidden
  final int useCount;
  final String? universityName;
  final List<String> aliases;

  bool get isVerified => status == 'verified';

  factory Place.fromJson(Map<String, dynamic> json) => Place(
    id: json['id'] as String,
    universityId: json['university_id'] as String,
    name: json['name'] as String,
    normalizedName:
        (json['normalized_name'] as String?) ??
        normalizePlaceName(json['name'] as String? ?? ''),
    latitude: (json['latitude'] as num).toDouble(),
    longitude: (json['longitude'] as num).toDouble(),
    status: (json['status'] as String?) ?? 'unverified',
    useCount: (json['use_count'] as num?)?.toInt() ?? 0,
    universityName: json['university_name'] as String?,
    aliases: (json['aliases'] as List<dynamic>?)?.cast<String>() ?? const [],
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'university_id': universityId,
    'name': name,
    'normalized_name': normalizedName,
    'latitude': latitude,
    'longitude': longitude,
    'status': status,
    'use_count': useCount,
    'university_name': universityName,
    'aliases': aliases,
  };
}

/// A ranked suggestion returned by search or computed from the local cache.
class PlaceSuggestion {
  const PlaceSuggestion({
    required this.place,
    required this.similarity,
    required this.isOwnUniversity,
    required this.match,
  });

  final Place place;
  final double similarity;
  final bool isOwnUniversity;
  final PlaceMatch match;

  factory PlaceSuggestion.fromRpc(Map<String, dynamic> row) => PlaceSuggestion(
    place: Place(
      id: row['place_id'] as String,
      universityId: row['university_id'] as String,
      name: row['name'] as String,
      normalizedName: normalizePlaceName(row['name'] as String? ?? ''),
      latitude: (row['latitude'] as num).toDouble(),
      longitude: (row['longitude'] as num).toDouble(),
      status: (row['status'] as String?) ?? 'unverified',
      useCount: (row['use_count'] as num?)?.toInt() ?? 0,
      universityName: row['university_name'] as String?,
    ),
    similarity: (row['similarity'] as num?)?.toDouble() ?? 0,
    isOwnUniversity: row['is_own_university'] == true,
    match: row['match_kind'] == 'prefix' ? PlaceMatch.prefix : PlaceMatch.fuzzy,
  );
}

/// A near-duplicate candidate for the "Did you mean" prompt.
class SimilarPlace {
  const SimilarPlace({
    required this.placeId,
    required this.name,
    required this.similarity,
  });

  final String placeId;
  final String name;
  final double similarity;

  factory SimilarPlace.fromRpc(Map<String, dynamic> row) => SimilarPlace(
    placeId: row['place_id'] as String,
    name: row['name'] as String,
    similarity: (row['similarity'] as num?)?.toDouble() ?? 0,
  );
}

/// Read path for community-built meetup locations.
///
/// Suggestion sources, in order: the instant local cache for the user's own
/// university, then the ranked `search_places` RPC (own + nearby universities).
/// No Google Places / Autocomplete is used.
class PlacesService {
  PlacesService({SupabaseClient? client}) : _client = client;

  final SupabaseClient? _client;

  final Map<String, List<Place>> _cache = {};
  final Map<String, DateTime> _cacheAt = {};
  final Set<String> _refreshing = {};

  RealtimeChannel? _channel;
  String? _channelUniversityId;

  static const Duration _cacheTtl = Duration(minutes: 15);
  static const String _prefsPrefix = 'campy.places.';
  static const double _localMatchFloor = 0.30;

  bool get isAvailable => _client != null;

  // ---------------------------------------------------------------------------
  // Public API
  // ---------------------------------------------------------------------------

  /// Instant, offline-friendly search over the cached places of one university.
  List<PlaceSuggestion> searchLocal(
    String universityId,
    String query, {
    int limit = 5,
  }) {
    final norm = normalizePlaceName(query);
    if (norm.isEmpty) return const [];

    final places = _cache[universityId] ?? const <Place>[];
    final scored = <PlaceSuggestion>[];

    for (final place in places) {
      if (place.status == 'hidden') continue;

      final names = <String>[
        place.normalizedName,
        ...place.aliases.map(normalizePlaceName),
      ];

      var best = 0.0;
      var prefix = false;
      for (final name in names) {
        if (name.isEmpty) continue;
        if (name.startsWith(norm)) {
          prefix = true;
          best = 1;
          break;
        }
        final sim = _trigramSimilarity(name, norm);
        if (sim > best) best = sim;
      }

      if (prefix || best >= _localMatchFloor) {
        scored.add(
          PlaceSuggestion(
            place: place,
            similarity: best,
            isOwnUniversity: true,
            match: prefix ? PlaceMatch.prefix : PlaceMatch.fuzzy,
          ),
        );
      }
    }

    scored.sort(_byRank);
    return scored.take(limit).toList(growable: false);
  }

  /// Ranked suggestions merged from cache + server. Falls back to cache only
  /// when there is no client or the request fails (weak connection).
  Future<List<PlaceSuggestion>> suggest(
    String query, {
    String? universityId,
    int limit = 5,
  }) async {
    final local = universityId == null
        ? const <PlaceSuggestion>[]
        : searchLocal(universityId, query, limit: limit);

    final client = _client;
    if (client == null || normalizePlaceName(query).isEmpty) return local;

    try {
      final rows =
          await client.rpc(
                'search_places',
                params: {
                  'p_query': query,
                  'p_limit': limit,
                  'p_university_id': universityId,
                },
              )
              as List<dynamic>;

      final remote = rows
          .whereType<Map<String, dynamic>>()
          .map(PlaceSuggestion.fromRpc)
          .toList(growable: false);

      return _merge(local, remote, limit);
    } catch (_) {
      return local;
    }
  }

  /// Near-duplicate places for "Did you mean".
  Future<List<SimilarPlace>> findSimilar(
    String name, {
    String? universityId,
    int limit = 3,
  }) async {
    final client = _client;
    if (client == null || normalizePlaceName(name).isEmpty) return const [];

    try {
      final rows =
          await client.rpc(
                'similar_places',
                params: {
                  'p_name': name,
                  'p_limit': limit,
                  'p_university_id': universityId,
                },
              )
              as List<dynamic>;

      return rows
          .whereType<Map<String, dynamic>>()
          .map(SimilarPlace.fromRpc)
          .toList(growable: false);
    } catch (_) {
      return const [];
    }
  }

  /// Creates (or reuses) a community place and returns the saved row.
  Future<Place> createPlace({
    required String name,
    required String universityId,
    required double latitude,
    required double longitude,
  }) async {
    final client = _requireClient();
    final id =
        await client.rpc(
              'create_place',
              params: {
                'p_name': name,
                'p_university_id': universityId,
                'p_latitude': latitude,
                'p_longitude': longitude,
              },
            )
            as String;

    final row = await client.from('places').select().eq('id', id).single();
    final place = Place.fromJson(row);
    _upsertCache(place);
    return place;
  }

  /// Loads a single saved place by id (used to reuse a near-duplicate picked
  /// from the "Did you mean" prompt). Updates the cache.
  Future<Place> fetchPlaceById(String placeId) async {
    final client = _requireClient();
    final row = await client.from('places').select().eq('id', placeId).single();
    final place = Place.fromJson(row);
    _upsertCache(place);
    return place;
  }

  /// Records that the current user used a place; returns the new use_count.
  Future<int> recordPlaceUse(String placeId) async {
    final client = _requireClient();
    final total = await client.rpc(
      'record_place_use',
      params: {'p_place_id': placeId},
    );
    return (total as num?)?.toInt() ?? 0;
  }

  /// Reports a saved place (wrong pin, duplicate, etc.).
  Future<void> reportPlace(
    String placeId, {
    String reason = 'pin_wrong',
    String? note,
  }) async {
    final client = _requireClient();
    await client.rpc(
      'report_place',
      params: {'p_place_id': placeId, 'p_reason': reason, 'p_note': note},
    );
  }

  /// Loads (and caches) every visible place for a university. Returns cached
  /// or persisted data immediately while a background refresh runs.
  Future<List<Place>> fetchUniversityPlaces(
    String universityId, {
    bool force = false,
  }) async {
    final cached = _cache[universityId];
    final fetchedAt = _cacheAt[universityId];
    final isFresh =
        fetchedAt != null && DateTime.now().difference(fetchedAt) < _cacheTtl;

    if (!force && cached != null && isFresh) return cached;

    if (!force && cached != null) {
      _refreshInBackground(universityId);
      return cached;
    }

    final client = _client;
    if (client == null) {
      return cached ?? await _loadPersisted(universityId);
    }

    try {
      final rows = await client
          .from('places')
          .select()
          .eq('university_id', universityId)
          .neq('status', 'hidden');

      final places = rows
          .whereType<Map<String, dynamic>>()
          .map(Place.fromJson)
          .toList(growable: false);

      _cache[universityId] = places;
      _cacheAt[universityId] = DateTime.now();
      await _persist(universityId, places);
      return places;
    } catch (_) {
      return cached ?? await _loadPersisted(universityId);
    }
  }

  /// Pre-warms the cache (e.g. when a listing form opens).
  Future<void> warmCache(String universityId) =>
      fetchUniversityPlaces(universityId);

  /// Subscribes to live place changes for a university so the cache stays fresh.
  void watchUniversity(String universityId) {
    final client = _client;
    if (client == null || _channelUniversityId == universityId) return;

    _channel?.unsubscribe();
    _channelUniversityId = universityId;
    _channel = client
        .channel('places:$universityId')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'places',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'university_id',
            value: universityId,
          ),
          callback: (_) => _refreshInBackground(universityId),
        )
        .subscribe();
  }

  void dispose() {
    _channel?.unsubscribe();
    _channel = null;
    _channelUniversityId = null;
  }

  // ---------------------------------------------------------------------------
  // Internals
  // ---------------------------------------------------------------------------

  SupabaseClient _requireClient() {
    final client = _client;
    if (client == null) {
      throw AuthException('Sign in to save meetup locations.');
    }
    return client;
  }

  void _upsertCache(Place place) {
    final list = _cache[place.universityId];
    if (list == null) return;
    final index = list.indexWhere((existing) => existing.id == place.id);
    if (index >= 0) {
      list[index] = place;
    } else {
      list.add(place);
    }
  }

  void _refreshInBackground(String universityId) {
    if (_refreshing.contains(universityId)) return;
    _refreshing.add(universityId);
    unawaited(
      fetchUniversityPlaces(universityId, force: true)
          .catchError((_) => const <Place>[])
          .whenComplete(() => _refreshing.remove(universityId)),
    );
  }

  List<PlaceSuggestion> _merge(
    List<PlaceSuggestion> local,
    List<PlaceSuggestion> remote,
    int limit,
  ) {
    final byId = <String, PlaceSuggestion>{};
    for (final suggestion in remote) {
      byId[suggestion.place.id] = suggestion;
    }
    for (final suggestion in local) {
      byId.putIfAbsent(suggestion.place.id, () => suggestion);
    }
    final merged = byId.values.toList(growable: false)..sort(_byRank);
    return merged.take(limit).toList(growable: false);
  }

  int _byRank(PlaceSuggestion a, PlaceSuggestion b) {
    if (a.isOwnUniversity != b.isOwnUniversity) {
      return a.isOwnUniversity ? -1 : 1;
    }
    final aPrefix = a.match == PlaceMatch.prefix ? 1 : 0;
    final bPrefix = b.match == PlaceMatch.prefix ? 1 : 0;
    if (aPrefix != bPrefix) return bPrefix - aPrefix;
    if (a.similarity != b.similarity) {
      return b.similarity.compareTo(a.similarity);
    }
    if (a.place.isVerified != b.place.isVerified) {
      return a.place.isVerified ? -1 : 1;
    }
    return b.place.useCount.compareTo(a.place.useCount);
  }

  String _prefsKey(String universityId) => '$_prefsPrefix$universityId';

  Future<void> _persist(String universityId, List<Place> places) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _prefsKey(universityId),
        jsonEncode(places.map((place) => place.toJson()).toList()),
      );
    } catch (_) {
      // Caching is best-effort.
    }
  }

  Future<List<Place>> _loadPersisted(String universityId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefsKey(universityId));
      if (raw == null) return const [];
      final decoded = jsonDecode(raw) as List<dynamic>;
      return decoded
          .whereType<Map<String, dynamic>>()
          .map(Place.fromJson)
          .toList(growable: false);
    } catch (_) {
      return const [];
    }
  }

  Set<String> _trigrams(String value) {
    final padded = '  $value ';
    final grams = <String>{};
    for (var i = 0; i + 3 <= padded.length; i++) {
      grams.add(padded.substring(i, i + 3));
    }
    return grams;
  }

  double _trigramSimilarity(String a, String b) {
    if (a == b) return 1;
    final left = _trigrams(a);
    final right = _trigrams(b);
    if (left.isEmpty || right.isEmpty) return 0;
    var shared = 0;
    for (final gram in left) {
      if (right.contains(gram)) shared++;
    }
    final union = left.length + right.length - shared;
    return union == 0 ? 0 : shared / union;
  }
}
