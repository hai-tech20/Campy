import 'package:supabase_flutter/supabase_flutter.dart';

/// A shop owned by a vendor account. Backed by `public.vendor_shops`.
class VendorShop {
  const VendorShop({
    required this.id,
    required this.ownerId,
    required this.name,
    required this.about,
    required this.status,
    this.logoPath,
    this.bannerPath,
    this.phone,
    this.whatsapp,
    this.hours,
    this.universityId,
  });

  factory VendorShop.fromMap(Map<String, dynamic> map) => VendorShop(
    id: map['id'] as String,
    ownerId: map['owner_id'] as String? ?? '',
    name: map['name'] as String? ?? '',
    about: map['about'] as String? ?? '',
    status: map['status'] as String? ?? 'unverified',
    logoPath: map['logo_path'] as String?,
    bannerPath: map['banner_path'] as String?,
    phone: map['phone'] as String?,
    whatsapp: map['whatsapp'] as String?,
    hours: map['hours'] as String?,
    universityId: map['university_id'] as String?,
  );

  final String id;
  final String ownerId;
  final String name;
  final String about;
  final String status;
  final String? logoPath;
  final String? bannerPath;
  final String? phone;
  final String? whatsapp;
  final String? hours;
  final String? universityId;

  bool get isVerified => status == 'verified';
  bool get isPending => status == 'pending';
  bool get isSuspended => status == 'suspended';
}

/// Per-campaign engagement, from `public.vendor_campaign_stats()`.
class VendorCampaignStat {
  const VendorCampaignStat({
    required this.campaignId,
    required this.status,
    required this.surface,
    required this.title,
    required this.impressions,
    required this.clicks,
  });

  factory VendorCampaignStat.fromMap(Map<String, dynamic> map) =>
      VendorCampaignStat(
        campaignId: map['campaign_id'] as String,
        status: map['status'] as String? ?? 'draft',
        surface: map['surface'] as String? ?? '',
        title: map['title'] as String? ?? '',
        impressions: (map['impressions'] as num?)?.toInt() ?? 0,
        clicks: (map['clicks'] as num?)?.toInt() ?? 0,
      );

  final String campaignId;
  final String status;
  final String surface;
  final String title;
  final int impressions;
  final int clicks;

  double get ctr => impressions == 0 ? 0 : clicks / impressions;
}

/// A listing owned by the signed-in vendor.
class VendorProduct {
  const VendorProduct({
    required this.id,
    required this.title,
    required this.priceUgx,
    required this.isFree,
    required this.quantityAvailable,
    required this.status,
    required this.photoCount,
    this.boostedUntil,
  });

  factory VendorProduct.fromMap(Map<String, dynamic> map) {
    final photos = map['listing_photos'];
    return VendorProduct(
      id: map['id'] as String,
      title: map['title'] as String? ?? '',
      priceUgx: (map['price'] as num?)?.round() ?? 0,
      isFree: map['is_free'] as bool? ?? false,
      quantityAvailable: (map['quantity_available'] as num?)?.toInt() ?? 0,
      status: map['status'] as String? ?? 'active',
      photoCount: photos is List ? photos.length : 0,
      boostedUntil: DateTime.tryParse('${map['boosted_until']}'),
    );
  }

  final String id;
  final String title;
  final int priceUgx;
  final bool isFree;
  final int quantityAvailable;
  final String status;
  final int photoCount;
  final DateTime? boostedUntil;

  bool get isBoosted =>
      boostedUntil != null && boostedUntil!.isAfter(DateTime.now());

  String get priceLabel =>
      isFree || priceUgx == 0 ? 'Free' : 'UGX ${_formatUgx(priceUgx)}';
}

String _formatUgx(int value) {
  final digits = value.toString();
  final buffer = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) buffer.write(',');
    buffer.write(digits[i]);
  }
  return buffer.toString();
}

/// Reads and writes everything a vendor account needs: their shop, their
/// products, promotional campaigns, and (for admins) the campaign review
/// queue. All mutations go through the security-definer RPCs in
/// `supabase/vendor_ads_migration.sql`.
class VendorService {
  VendorService({required this.client});

  final SupabaseClient client;

  String? get _uid => client.auth.currentUser?.id;

  Future<VendorShop?> myShop() async {
    final uid = _uid;
    if (uid == null) return null;
    final row = await client
        .from('vendor_shops')
        .select()
        .eq('owner_id', uid)
        .maybeSingle();
    return row == null ? null : VendorShop.fromMap(row);
  }

  Future<String> upsertShop({
    required String name,
    String about = '',
    String? phone,
    String? whatsapp,
    String? hours,
    String? universityId,
  }) async {
    final result = await client.rpc(
      'upsert_vendor_shop',
      params: {
        'p_name': name,
        'p_about': about,
        'p_phone': phone,
        'p_whatsapp': whatsapp,
        'p_hours': hours,
        'p_university_id': universityId,
      },
    );
    return result as String;
  }

  /// Saves logo/banner paths on the caller's own shop row (RLS allows the
  /// owner to update their own record directly).
  Future<void> updateShopMedia({
    required String shopId,
    String? logoPath,
    String? bannerPath,
  }) async {
    final patch = <String, dynamic>{};
    if (logoPath != null) patch['logo_path'] = logoPath;
    if (bannerPath != null) patch['banner_path'] = bannerPath;
    if (patch.isEmpty) return;
    await client.from('vendor_shops').update(patch).eq('id', shopId);
  }

  Future<void> submitVerification() =>
      client.rpc('submit_vendor_verification');

  Future<void> boostListing(String listingId, {int days = 3}) => client.rpc(
    'boost_listing',
    params: {'p_listing_id': listingId, 'p_days': days},
  );

  Future<String> createCampaign({
    required String surface,
    String? title,
    String body = '',
    String? ctaLabel,
    String? listingId,
    String? imagePath,
    String? targetUniversityId,
    String? targetCategoryId,
    DateTime? startAt,
    DateTime? endAt,
    num budgetUgx = 0,
    num? dailyCapUgx,
    int priority = 0,
  }) async {
    final result = await client.rpc(
      'create_ad_campaign',
      params: {
        'p_surface': surface,
        'p_title': title,
        'p_body': body,
        'p_cta_label': ctaLabel,
        'p_listing_id': listingId,
        'p_image_path': imagePath,
        'p_target_university_id': targetUniversityId,
        'p_target_category_id': targetCategoryId,
        'p_start_at': startAt?.toUtc().toIso8601String(),
        'p_end_at': endAt?.toUtc().toIso8601String(),
        'p_budget_ugx': budgetUgx,
        'p_daily_cap_ugx': dailyCapUgx,
        'p_priority': priority,
      },
    );
    return result as String;
  }

  Future<void> setCampaignStatus(String campaignId, String status) => client.rpc(
    'set_campaign_status',
    params: {'p_campaign_id': campaignId, 'p_status': status},
  );

  Future<List<VendorCampaignStat>> campaignStats() async {
    final rows = await client.rpc('vendor_campaign_stats');
    return [
      for (final row in (rows as List))
        VendorCampaignStat.fromMap((row as Map).cast<String, dynamic>()),
    ];
  }

  Future<List<VendorProduct>> myProducts() async {
    final uid = _uid;
    if (uid == null) return const [];
    final rows = await client
        .from('listings')
        .select(
          'id,title,price,is_free,quantity_available,status,boosted_until,listing_photos(storage_path)',
        )
        .eq('seller_id', uid)
        .order('created_at', ascending: false);
    return [
      for (final row in rows) VendorProduct.fromMap(row),
    ];
  }

  /// True when the signed-in member is a Campy admin. Never throws.
  Future<bool> isAdmin() async {
    try {
      final result = await client.rpc('is_campy_admin');
      return result == true;
    } catch (_) {
      return false;
    }
  }

  Future<List<Map<String, dynamic>>> adReviewQueue({int limit = 100}) async {
    final rows = await client.rpc('admin_ad_queue', params: {'p_limit': limit});
    return [
      for (final row in (rows as List))
        (row as Map).cast<String, dynamic>(),
    ];
  }

  Future<void> reviewAd(
    String campaignId, {
    required bool approve,
    String? note,
  }) => client.rpc(
    'admin_review_ad',
    params: {
      'p_campaign_id': campaignId,
      'p_approve': approve,
      'p_note': note,
    },
  );

  // --- Admin: members & platform analytics --------------------------------

  Future<List<Map<String, dynamic>>> adminSearchProfiles({
    String? query,
    int limit = 60,
  }) async {
    final rows = await client.rpc(
      'admin_search_profiles',
      params: {'p_query': query, 'p_limit': limit},
    );
    return [
      for (final row in (rows as List)) (row as Map).cast<String, dynamic>(),
    ];
  }

  /// Grants or removes the Campy verified badge (and official status) on a
  /// member. The badge then trails their name everywhere they appear.
  Future<void> setTrustFlags({
    required String userId,
    required bool verified,
    bool systemAccount = false,
  }) => client.rpc(
    'set_profile_trust_flags',
    params: {
      'target_user_id': userId,
      'verified': verified,
      'system_account': systemAccount,
    },
  );

  Future<void> adminSetShopStatus(String shopId, String status) => client.rpc(
    'admin_set_shop_status',
    params: {'p_shop_id': shopId, 'p_status': status},
  );

  Future<Map<String, dynamic>> adminPlatformStats() async {
    final result = await client.rpc('admin_platform_stats');
    return (result as Map).cast<String, dynamic>();
  }
}
