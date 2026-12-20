import 'package:supabase_flutter/supabase_flutter.dart';

/// One live advertisement returned by `public.campy_active_ads()`.
class ActiveAd {
  const ActiveAd({
    required this.campaignId,
    required this.vendorId,
    required this.shopName,
    required this.shopVerified,
    required this.title,
    required this.body,
    required this.priority,
    this.ctaLabel,
    this.imagePath,
    this.listingId,
    this.eventId,
  });

  factory ActiveAd.fromMap(Map<String, dynamic> map) => ActiveAd(
    campaignId: map['campaign_id'] as String,
    vendorId: map['vendor_id'] as String? ?? '',
    shopName: map['shop_name'] as String? ?? '',
    shopVerified: map['shop_verified'] as bool? ?? false,
    title: map['title'] as String? ?? '',
    body: map['body'] as String? ?? '',
    priority: (map['priority'] as num?)?.toInt() ?? 0,
    ctaLabel: map['cta_label'] as String?,
    imagePath: map['image_path'] as String?,
    listingId: map['listing_id'] as String?,
    eventId: map['event_id'] as String?,
  );

  final String campaignId;
  final String vendorId;
  final String shopName;
  final bool shopVerified;
  final String title;
  final String body;
  final int priority;
  final String? ctaLabel;
  final String? imagePath;
  final String? listingId;
  final String? eventId;
}

/// Fetches the ads a signed-in member should see and reports impressions and
/// clicks. Reads are best-effort: a failure simply yields no ads rather than
/// breaking the page.
class AdsService {
  AdsService({required this.client});

  final SupabaseClient client;

  Future<List<ActiveAd>> activeAds(
    String surface, {
    String? universityId,
    String? categoryId,
    int limit = 20,
  }) async {
    try {
      final rows = await client.rpc(
        'campy_active_ads',
        params: {
          'p_surface': surface,
          'p_university_id': universityId,
          'p_category_id': categoryId,
          'p_limit': limit,
        },
      );
      return [
        for (final row in (rows as List))
          ActiveAd.fromMap((row as Map).cast<String, dynamic>()),
      ];
    } catch (_) {
      return const [];
    }
  }

  /// Records an `impression` or `click`. Swallows errors so ad tracking can
  /// never interrupt the user's flow.
  Future<void> recordEvent(String campaignId, String kind) async {
    try {
      await client.rpc(
        'record_ad_event',
        params: {'p_campaign_id': campaignId, 'p_kind': kind},
      );
    } catch (_) {
      // Analytics only.
    }
  }
}
