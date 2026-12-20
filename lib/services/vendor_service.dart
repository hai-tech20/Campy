import 'package:supabase_flutter/supabase_flutter.dart';

const productSpotlightAdTiersUgx = <int>[2000, 1500, 1000];
const popupProductAdPriceUgx = 4000;

int priceAfterDiscountUgx(int priceUgx, int? discountPercent) {
  if (priceUgx < 0) throw ArgumentError.value(priceUgx, 'priceUgx');
  if (discountPercent == null) return priceUgx;
  if (discountPercent < 1 || discountPercent > 100) {
    throw ArgumentError.value(discountPercent, 'discountPercent');
  }
  return (priceUgx * (100 - discountPercent) / 100).round();
}

int calculateProductAdvertisingTotalUgx({
  required int? spotlightTierUgx,
  required bool includeSpotlight,
  required bool includePopup,
}) {
  if (!includeSpotlight && !includePopup) {
    throw ArgumentError('Choose at least one product ad placement');
  }
  if (includeSpotlight &&
      !productSpotlightAdTiersUgx.contains(spotlightTierUgx)) {
    throw ArgumentError.value(spotlightTierUgx, 'spotlightTierUgx');
  }

  final subtotal =
      (includeSpotlight ? spotlightTierUgx! : 0) +
      (includePopup ? popupProductAdPriceUgx : 0);
  return includeSpotlight && includePopup
      ? (subtotal * 95 / 100).round()
      : subtotal;
}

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
    this.ratingAvg = 0,
    this.ratingCount = 0,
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
    ratingAvg: (map['rating_avg'] as num?)?.toDouble() ?? 0,
    ratingCount: (map['rating_count'] as num?)?.toInt() ?? 0,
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
  final double ratingAvg;
  final int ratingCount;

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

class VendorCampaignActivityPoint {
  const VendorCampaignActivityPoint({
    required this.bucket,
    required this.impressions,
    required this.clicks,
  });

  factory VendorCampaignActivityPoint.fromMap(Map<String, dynamic> map) =>
      VendorCampaignActivityPoint(
        bucket:
            DateTime.tryParse(map['bucket'] as String? ?? '')?.toLocal() ??
            DateTime.now(),
        impressions: (map['impressions'] as num?)?.toInt() ?? 0,
        clicks: (map['clicks'] as num?)?.toInt() ?? 0,
      );

  final DateTime bucket;
  final int impressions;
  final int clicks;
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
    this.photoPath,
    this.boostedUntil,
    this.discountPercent,
  });

  factory VendorProduct.fromMap(Map<String, dynamic> map) {
    final photos = map['listing_photos'];
    final first = photos is List && photos.isNotEmpty ? photos.first : null;
    return VendorProduct(
      id: map['id'] as String,
      title: map['title'] as String? ?? '',
      priceUgx: (map['price'] as num?)?.round() ?? 0,
      isFree: map['is_free'] as bool? ?? false,
      quantityAvailable: (map['quantity_available'] as num?)?.toInt() ?? 0,
      status: map['status'] as String? ?? 'active',
      photoCount: photos is List ? photos.length : 0,
      photoPath: first is Map ? first['storage_path'] as String? : null,
      boostedUntil: DateTime.tryParse('${map['boosted_until']}'),
      discountPercent: (map['promo_discount_percent'] as num?)?.toInt(),
    );
  }

  final String id;
  final String title;
  final int priceUgx;
  final bool isFree;
  final int quantityAvailable;
  final String status;
  final int photoCount;

  /// Storage path of the listing's first photo, if any.
  final String? photoPath;
  final DateTime? boostedUntil;
  final int? discountPercent;

  bool get isBoosted =>
      boostedUntil != null && boostedUntil!.isAfter(DateTime.now());

  bool get isAdvertisable => status == 'active' && quantityAvailable > 0;

  int get promotionalPriceUgx =>
      priceAfterDiscountUgx(priceUgx, discountPercent);

  String get priceLabel => isFree || promotionalPriceUgx == 0
      ? 'Free'
      : 'UGX ${_formatUgx(promotionalPriceUgx)}';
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

  /// Reads any single shop by id (shops are publicly readable, so this also
  /// works for guests). Mirrors the `vendor_shops` table/columns used by
  /// [myShop].
  Future<VendorShop?> shopById(String shopId) async {
    final row = await client
        .from('vendor_shops')
        .select()
        .eq('id', shopId)
        .maybeSingle();
    return row == null ? null : VendorShop.fromMap(row);
  }

  /// Reads a shop's public (active) products.
  ///
  /// `listings` has no direct shop column; a listing belongs to a shop when
  /// its seller is the shop owner (`listings.seller_id` = `vendor_shops
  /// .owner_id`), the same link `boost_listing` uses. Selects the same columns
  /// as [myProducts] and only surfaces active listings.
  Future<List<VendorProduct>> productsForShop(String shopId) async {
    final shop = await shopById(shopId);
    final ownerId = shop?.ownerId;
    if (ownerId == null || ownerId.isEmpty) return const [];
    final rows = await client
        .from('listings')
        .select(
          'id,title,price,is_free,quantity_available,status,boosted_until,promo_discount_percent,listing_photos(storage_path)',
        )
        .eq('seller_id', ownerId)
        .eq('status', 'active')
        .order('created_at', ascending: false);
    return [for (final row in rows) VendorProduct.fromMap(row)];
  }

  /// Shops to feature on the home rail. Verified shops surface first.
  Future<List<VendorShop>> featuredShops({int limit = 20}) async {
    final rows = await client
        .from('vendor_shops')
        .select()
        .order('rating_avg', ascending: false)
        .order('rating_count', ascending: false)
        .order('created_at', ascending: false)
        .limit(limit);
    final shops = [
      for (final row in (rows as List))
        VendorShop.fromMap((row as Map).cast<String, dynamic>()),
    ];
    shops.sort((a, b) {
      final ratingCompare = b.ratingAvg.compareTo(a.ratingAvg);
      if (ratingCompare != 0) return ratingCompare;
      final countCompare = b.ratingCount.compareTo(a.ratingCount);
      if (countCompare != 0) return countCompare;
      if (a.isVerified == b.isVerified) return 0;
      return a.isVerified ? -1 : 1;
    });
    return shops;
  }

  /// The shop id a listing belongs to, or null if it has no shop.
  ///
  /// `listings` has no `shop_id`/`vendor_id` column, so the link is resolved
  /// through the seller: `listings.seller_id` matches `vendor_shops.owner_id`
  /// (mirrors `boost_listing`). Returns null when the listing is missing or
  /// its seller has no shop.
  Future<String?> shopIdForListing(String listingId) async {
    final listing = await client
        .from('listings')
        .select('seller_id')
        .eq('id', listingId)
        .maybeSingle();
    final ownerId = listing?['seller_id'] as String?;
    if (ownerId == null) return null;
    final shop = await client
        .from('vendor_shops')
        .select('id')
        .eq('owner_id', ownerId)
        .maybeSingle();
    return shop?['id'] as String?;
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

  Future<void> submitVerification() => client.rpc('submit_vendor_verification');

  Future<void> deleteShop() => client.rpc('delete_my_vendor_shop');

  Future<void> deleteListing(String listingId) =>
      client.rpc('delete_my_listing', params: {'p_listing_id': listingId});

  Future<void> boostListing(String listingId, {int days = 3}) => client.rpc(
    'boost_listing',
    params: {'p_listing_id': listingId, 'p_days': days},
  );

  Future<void> setListingPromotion({
    required String listingId,
    required int? discountPercent,
  }) => client.rpc(
    'set_listing_promotion',
    params: {'p_listing_id': listingId, 'p_discount_percent': discountPercent},
  );

  Future<String> advertiseListing({
    required String listingId,
    required int? tierUgx,
    required bool includeSpotlight,
    required bool includePopup,
    required String pin,
  }) async {
    final result = await client.rpc(
      'advertise_listing',
      params: {
        'p_listing_id': listingId,
        'p_tier_ugx': tierUgx,
        'p_include_spotlight': includeSpotlight,
        'p_include_popup': includePopup,
        'p_pin': pin,
      },
    );
    return result as String;
  }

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

  Future<void> setCampaignStatus(String campaignId, String status) =>
      client.rpc(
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

  Future<List<VendorCampaignActivityPoint>> campaignActivity({
    int hours = 24,
  }) async {
    final rows = await client.rpc(
      'vendor_campaign_activity',
      params: {'p_hours': hours},
    );
    return [
      for (final row in (rows as List))
        VendorCampaignActivityPoint.fromMap(
          (row as Map).cast<String, dynamic>(),
        ),
    ];
  }

  Future<List<VendorProduct>> myProducts() async {
    final uid = _uid;
    if (uid == null) return const [];
    final rows = await client
        .from('listings')
        .select(
          'id,title,price,is_free,quantity_available,status,boosted_until,promo_discount_percent,listing_photos(storage_path)',
        )
        .eq('seller_id', uid)
        .order('created_at', ascending: false);
    return [for (final row in rows) VendorProduct.fromMap(row)];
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
      for (final row in (rows as List)) (row as Map).cast<String, dynamic>(),
    ];
  }

  Future<void> reviewAd(
    String campaignId, {
    required bool approve,
    String? note,
  }) => client.rpc(
    'admin_review_ad',
    params: {'p_campaign_id': campaignId, 'p_approve': approve, 'p_note': note},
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

  /// Sends one member a direct message as Campy admin. Returns the id of the
  /// conversation it was dropped into, so the caller can open it.
  Future<String?> adminMessageMember({
    required String recipientId,
    required String body,
  }) async {
    final result = await client.rpc(
      'admin_message_member',
      params: {'p_recipient': recipientId, 'p_body': body},
    );
    return result as String?;
  }

  Future<Map<String, dynamic>> adminPlatformStats() async {
    final result = await client.rpc('admin_platform_stats');
    return (result as Map).cast<String, dynamic>();
  }

  Future<Map<String, dynamic>> adminPlatformRevenueStats() async {
    final result = await client.rpc('admin_platform_revenue_stats');
    return Map<String, dynamic>.from(result as Map);
  }

  Future<List<Map<String, dynamic>>> adminPendingPlatformPayouts() async {
    final result = await client.rpc('admin_pending_platform_payouts');
    if (result is! List) {
      throw const FormatException('Platform payout list is invalid.');
    }
    return result.map((row) => Map<String, dynamic>.from(row as Map)).toList();
  }

  Future<Map<String, dynamic>> adminPlatformPayout({
    required int amountUgx,
    required String phone,
    required String network,
  }) async {
    final reservation = await client.rpc(
      'admin_begin_platform_payout',
      params: {'p_amount': amountUgx, 'p_phone': phone, 'p_network': network},
    );
    final payout = Map<String, dynamic>.from(reservation as Map);
    final payoutId = payout['id']?.toString();
    final reference = payout['external_reference']?.toString();
    if (payoutId == null || reference == null) {
      throw const FormatException('Could not prepare the platform payout.');
    }
    final response = await client.functions.invoke(
      'ssentezo-gateway',
      body: {
        'action': 'admin_payout',
        'operationId': payoutId,
        'externalReference': reference,
        'amount': amountUgx,
        'msisdn': phone,
        'name': 'Campy Platform',
        'reason': 'Campy platform revenue payout',
      },
    );
    return {
      ...payout,
      'status': _platformProviderStatus(response.data) ?? 'PENDING',
    };
  }

  Future<String?> checkPlatformPayoutStatus(String reference) async {
    final response = await client.functions.invoke(
      'ssentezo-gateway',
      body: {'action': 'status', 'externalReference': reference},
    );
    return _platformProviderStatus(response.data);
  }

  Future<Map<String, dynamic>> adminPlatformTransfer({
    required String accountNumber,
    required int amountUgx,
    String note = '',
  }) async {
    final result = await client.rpc(
      'admin_platform_transfer',
      params: {
        'p_account': accountNumber.trim(),
        'p_amount': amountUgx,
        'p_note': note.trim(),
      },
    );
    return Map<String, dynamic>.from(result as Map);
  }

  String? _platformProviderStatus(dynamic response) {
    if (response is! Map) return null;
    final result = response['result'];
    if (result is! Map) return null;
    final data = result['data'];
    if (data is! Map) return null;
    final status = data['transactionStatus'];
    return status is String ? status : null;
  }
}
