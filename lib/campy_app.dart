import 'dart:async';
import 'dart:convert';

import 'package:app_links/app_links.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:image_picker/image_picker.dart';
// `latlong2` also exports a `Path` type; hide it so the bubble-tail painter
// keeps using the drawable `dart:ui` Path.
import 'package:latlong2/latlong.dart' hide Path;
import 'package:photo_manager/photo_manager.dart' hide LatLng;
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import 'pages/admin/admin_hub_page.dart';
import 'pages/admin/admin_inbox_page.dart';
import 'pages/app_update_download_page.dart';
import 'pages/events/event_detail_page.dart';
import 'pages/events/event_form_page.dart';
import 'pages/events/upcoming_events_page.dart';
import 'pages/forgot_password_page.dart';
import 'pages/legal_pages.dart';
import 'pages/register_page.dart';
import 'pages/vendor/business_hub_page.dart';
import 'pages/vendor/store_page.dart';
import 'pages/wallet/wallet_page.dart';
import 'services/ads_service.dart';
import 'services/app_update_service.dart';
import 'services/chat_offline_cache.dart';
import 'services/event_offline_cache.dart';
import 'services/events_service.dart';
import 'services/places_service.dart';
import 'services/wallet_service.dart';
import 'services/push_service.dart';
import 'services/storage_service.dart';
import 'services/user_facing_errors.dart';
import 'services/username_rules.dart';
import 'services/native_toast.dart';
import 'services/offline_cache.dart';
import 'services/vendor_service.dart';
import 'widgets/ad_surfaces.dart';
import 'widgets/app_install_prompt.dart';
import 'widgets/app_update_dialog.dart';
import 'widgets/cached_image.dart';
import 'widgets/events_rail.dart';
import 'widgets/interactive_text.dart';
import 'widgets/loading_button.dart';
import 'widgets/mention_autocomplete_field.dart';
import 'widgets/payment_ui.dart';
import 'widgets/place_picker_page.dart';
import 'widgets/place_suggestion_field.dart';
import 'widgets/university_logo.dart';
import 'widgets/university_picker.dart';

const _orange = Color(0xFFF36B21);
const _navy = Color(0xFF172746);
const _teal = Color(0xFF2E8E86);
const _promotionGreen = Color(0xFF18864B);
const _promotionBackground = Color(0xFFEAF7EF);
const _chatImageBucket = 'campy-chat-images';
const _verifiedGreen = Color(0xFF16A34A);

/// Public site used for shareable deep links.
const _siteBaseUrl = 'https://campy.skybuildtechnologies.com';

/// Deep link that opens a single listing.
String _listingShareUrl(String listingId) => '$_siteBaseUrl/p/$listingId';

/// Deep link that opens a member's public profile.
String _profileShareUrl(String userId) => '$_siteBaseUrl/u/$userId';

/// Deep link that opens one Want or Gig in the app.
String _wantedShareUrl(String postId) => '$_siteBaseUrl/wanted/$postId';

ThemeData _campyTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final textTheme =
      GoogleFonts.nunitoSansTextTheme(
        ThemeData(brightness: brightness).textTheme,
      ).apply(
        bodyColor: dark ? const Color(0xFFF4F3EF) : _navy,
        displayColor: dark ? const Color(0xFFF4F3EF) : _navy,
      );
  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: ColorScheme.fromSeed(
      seedColor: _orange,
      brightness: brightness,
      primary: _orange,
      secondary: _teal,
      surface: dark ? const Color(0xFF1C2735) : Colors.white,
    ),
    scaffoldBackgroundColor: dark
        ? const Color(0xFF111923)
        : const Color(0xFFF7F6F3),
    textTheme: textTheme,
    iconTheme: IconThemeData(color: dark ? const Color(0xFFE3E8EF) : _navy),
    cardTheme: CardThemeData(
      color: dark ? const Color(0xFF1C2735) : Colors.white,
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
    ),
    listTileTheme: ListTileThemeData(
      iconColor: dark ? const Color(0xFFCAD3DF) : _navy,
      textColor: dark ? const Color(0xFFF4F3EF) : _navy,
    ),
    dividerColor: dark ? const Color(0xFF354255) : const Color(0xFFE7E6E2),
    appBarTheme: AppBarTheme(
      backgroundColor: dark ? const Color(0xFF111923) : const Color(0xFFF7F6F3),
      surfaceTintColor: Colors.transparent,
      elevation: 0,
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: dark ? const Color(0xFF1C2735) : Colors.white,
      indicatorColor: _orange.withValues(alpha: dark ? 0.2 : 0.13),
      labelTextStyle: WidgetStatePropertyAll(
        textTheme.labelSmall?.copyWith(fontWeight: FontWeight.w800),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: dark ? const Color(0xFF1C2735) : Colors.white,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: BorderSide.none,
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: BorderSide(
          color: dark ? const Color(0xFF354255) : const Color(0xFFE7E6E2),
        ),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: const BorderSide(color: _orange, width: 1.5),
      ),
    ),
  );
}

class CampyApplication extends StatefulWidget {
  const CampyApplication({super.key, this.client});

  final SupabaseClient? client;

  @override
  State<CampyApplication> createState() => _CampyApplicationState();
}

class _CampyApplicationState extends State<CampyApplication> {
  static const _themePrefKey = 'campy_theme_mode';
  ThemeMode _themeMode = ThemeMode.system;

  @override
  void initState() {
    super.initState();
    unawaited(_restoreThemeMode());
  }

  Future<void> _restoreThemeMode() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final stored = prefs.getString(_themePrefKey);
      final mode = ThemeMode.values.firstWhere(
        (value) => value.name == stored,
        orElse: () => ThemeMode.system,
      );
      if (mounted) setState(() => _themeMode = mode);
    } catch (error) {
      // Fall back to the system default.
    }
  }

  Future<void> _setThemeMode(ThemeMode mode) async {
    setState(() => _themeMode = mode);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_themePrefKey, mode.name);
    } catch (_) {
      // Persisting the preference is best-effort.
    }
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Campy',
    debugShowCheckedModeBanner: false,
    theme: _campyTheme(Brightness.light),
    darkTheme: _campyTheme(Brightness.dark),
    themeMode: _themeMode,
    home: AppInstallGate(
      child: CampyHome(
        themeMode: _themeMode,
        onThemeModeChanged: _setThemeMode,
        client: widget.client,
      ),
    ),
  );
}

class _Listing {
  const _Listing({
    required this.id,
    required this.title,
    required this.category,
    required this.priceUgx,
    required this.isFree,
    required this.quantityAvailable,
    required this.location,
    required this.condition,
    this.description = '',
    this.photoUrls = const [],
    this.placeName,
    this.placePosition,
    this.placeNote,
    this.isRent = false,
    this.sellerId,
    this.sellerName,
    this.universityId,
    this.allowPayOnDelivery = false,
    this.ratingAvg = 0,
    this.ratingCount = 0,
    this.bookFormat,
    this.digitalFilePath,
    this.digitalFileName,
    this.promoDiscountPercent,
  });

  final String id;
  final String title;
  final String category;
  final int priceUgx;
  final bool isFree;
  final int quantityAvailable;
  final String location;
  final String condition;
  final String description;
  final List<String> photoUrls;
  final String? placeName;
  final String? placePosition;
  final String? placeNote;
  final bool isRent;
  final String? sellerId;
  final String? sellerName;

  /// Campus the listing was posted from. Used to rank the home feed.
  final String? universityId;
  final double ratingAvg;
  final int ratingCount;

  /// When true the buyer may choose to pay on delivery instead of at checkout.
  final bool allowPayOnDelivery;

  /// 'hard' or 'soft' for book listings, null for everything else.
  final String? bookFormat;

  /// Storage path of the downloadable PDF/Word file for a soft-copy book.
  final String? digitalFilePath;

  /// Original file name shown on the download button.
  final String? digitalFileName;
  final int? promoDiscountPercent;

  /// True when this listing ships a downloadable soft-copy file.
  bool get isDigital => (digitalFilePath ?? '').isNotEmpty;

  int get promotionalPriceUgx =>
      priceAfterDiscountUgx(priceUgx, promoDiscountPercent);

  bool get isComplimentary => isFree || promotionalPriceUgx == 0;

  bool get isOnPromotion => promoDiscountPercent != null;

  String get priceLabel {
    if (isComplimentary) return 'Free';
    final price = 'UGX ${_formatUgx(promotionalPriceUgx)}';
    return isRent ? 'For rent · $price' : price;
  }

  /// Meetup line shown on cards: the saved place, its position chip and the
  /// short note. Falls back to the free-text pickup location.
  String get meetupLabel {
    final name = (placeName ?? location).trim();
    final parts = <String>[
      if (name.isNotEmpty) name,
      if (placePosition != null && placePosition != 'at')
        placePositionLabel(placePosition!),
      if (placeNote != null && placeNote!.trim().isNotEmpty) placeNote!.trim(),
    ];
    return parts.isEmpty ? 'Campus pickup' : parts.join(' · ');
  }

  /// Compact representation kept in shared preferences so a glimpse of the
  /// feed stays visible on a poor connection.
  Map<String, dynamic> toCacheJson() => {
    'id': id,
    'title': title,
    'category': category,
    'price': priceUgx,
    'promo_discount_percent': promoDiscountPercent,
    'is_free': isFree,
    'is_rent': isRent,
    'quantity': quantityAvailable,
    'location': location,
    'condition': condition,
    'description': description,
    'photos': photoUrls,
    'place_name': placeName,
    'place_position': placePosition,
    'place_note': placeNote,
    'seller_id': sellerId,
    'seller_name': sellerName,
    'university_id': universityId,
    'rating_avg': ratingAvg,
    'rating_count': ratingCount,
  };

  static _Listing fromCacheJson(Map<String, dynamic> json) => _Listing(
    id: json['id'] as String? ?? '',
    title: json['title'] as String? ?? '',
    category: json['category'] as String? ?? 'Other',
    priceUgx: (json['price'] as num?)?.round() ?? 0,
    promoDiscountPercent: (json['promo_discount_percent'] as num?)?.toInt(),
    isFree: json['is_free'] as bool? ?? false,
    isRent: json['is_rent'] as bool? ?? false,
    quantityAvailable: (json['quantity'] as num?)?.toInt() ?? 1,
    location: json['location'] as String? ?? 'Campus pickup',
    condition: json['condition'] as String? ?? 'good',
    description: json['description'] as String? ?? '',
    photoUrls:
        (json['photos'] as List?)?.whereType<String>().toList(
          growable: false,
        ) ??
        const [],
    placeName: json['place_name'] as String?,
    placePosition: json['place_position'] as String?,
    placeNote: json['place_note'] as String?,
    sellerId: json['seller_id'] as String?,
    sellerName: json['seller_name'] as String?,
    universityId: json['university_id'] as String?,
    ratingAvg: (json['rating_avg'] as num?)?.toDouble() ?? 0,
    ratingCount: (json['rating_count'] as num?)?.toInt() ?? 0,
  );
}

String _formatUgx(int value) => value.toString().replaceAllMapped(
  RegExp(r'\B(?=(\d{3})+(?!\d))'),
  (_) => ',',
);

Future<void> _openExternalLink(BuildContext context, String value) async {
  final normalized =
      value.startsWith('www.') ||
          RegExp(r'^[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+').hasMatch(value)
      ? 'https://$value'
      : value;
  final uri = Uri.tryParse(normalized);
  if (uri == null ||
      !const {'http', 'https', 'mailto', 'tel'}.contains(uri.scheme)) {
    showCampyToast(context, 'That link is not supported.', isError: true);
    return;
  }
  try {
    if (!await launchUrl(uri, mode: LaunchMode.platformDefault) &&
        context.mounted) {
      showCampyToast(context, 'Could not open that link.', isError: true);
    }
  } catch (_) {
    if (context.mounted) {
      showCampyToast(context, 'Could not open that link.', isError: true);
    }
  }
}

Future<void> _insertMention(
  BuildContext context,
  SupabaseClient client,
  TextEditingController controller,
) async {
  final username = await showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _MentionPickerSheet(client: client),
  );
  if (username == null) return;

  final text = controller.text;
  final selection = controller.selection;
  final start = selection.isValid ? selection.start : text.length;
  final end = selection.isValid ? selection.end : text.length;
  final prefix = text.substring(0, start);
  final pendingMention = RegExp(r'(?:^|\s)@[A-Za-z0-9._]*$').firstMatch(prefix);
  final replaceStart = pendingMention == null
      ? start
      : pendingMention.start +
            (prefix[pendingMention.start].trim().isEmpty ? 1 : 0);
  final replacement = '@$username ';
  final updated = text.replaceRange(replaceStart, end, replacement);
  final cursor = replaceStart + replacement.length;
  controller.value = TextEditingValue(
    text: updated,
    selection: TextSelection.collapsed(offset: cursor),
  );
}

/// Turns the stored item-condition token into a human label.
String _conditionLabel(String condition) {
  switch (condition) {
    case 'new':
      return 'New';
    case 'like_new':
      return 'Like new';
    case 'fair':
      return 'Fair';
    case 'good':
    default:
      return 'Good';
  }
}

int compareCampusFeedListings({
  required double? leftDistanceKm,
  required double? rightDistanceKm,
  required int leftRatingCount,
  required int rightRatingCount,
  required double leftRatingAverage,
  required double rightRatingAverage,
  required int leftOriginalOrder,
  required int rightOriginalOrder,
}) {
  if (leftDistanceKm != null &&
      rightDistanceKm != null &&
      leftDistanceKm != rightDistanceKm) {
    return leftDistanceKm.compareTo(rightDistanceKm);
  }
  if (leftDistanceKm == null && rightDistanceKm != null) return 1;
  if (leftDistanceKm != null && rightDistanceKm == null) return -1;

  final reviewCount = rightRatingCount.compareTo(leftRatingCount);
  if (reviewCount != 0) return reviewCount;
  final average = rightRatingAverage.compareTo(leftRatingAverage);
  if (average != 0) return average;
  return leftOriginalOrder.compareTo(rightOriginalOrder);
}

/// What a member's public profile loads: their live listings, storefront name
/// and rating summary.
class _ProfileContent {
  const _ProfileContent({
    required this.listings,
    required this.shopName,
    required this.ratingAvg,
    required this.ratingCount,
    this.shopBannerUrl,
  });

  final List<_Listing> listings;
  final String? shopName;
  final double ratingAvg;
  final int ratingCount;

  /// Public URL of the seller's shop banner, if they set one.
  final String? shopBannerUrl;
}

/// Outcome of loading saved listings: the ones still available, and the ids
/// that can no longer be opened (sold out or deleted).
class _SavedListingsResult {
  const _SavedListingsResult({
    required this.available,
    required this.unavailableIds,
  });

  final List<_Listing> available;
  final List<String> unavailableIds;
}

/// A listing gathered into the cart, with the quantity the member picked.
class _CartItem {
  _CartItem({required this.listing, required this.quantity});

  final _Listing listing;
  int quantity;

  int get subtotalUgx =>
      listing.isComplimentary ? 0 : listing.promotionalPriceUgx * quantity;

  Map<String, dynamic> toJson() => {
    'listing': listing.toCacheJson(),
    'quantity': quantity,
  };

  static _CartItem fromJson(Map<String, dynamic> json) => _CartItem(
    listing: _Listing.fromCacheJson(
      (json['listing'] as Map).cast<String, dynamic>(),
    ),
    quantity: (json['quantity'] as num?)?.toInt() ?? 1,
  );
}

String _themeModeLabel(ThemeMode mode) => switch (mode) {
  ThemeMode.system => 'System default',
  ThemeMode.light => 'Light',
  ThemeMode.dark => 'Dark',
};

/// A "wanted" request posted by a campus member.
class _WantedPost {
  const _WantedPost({
    required this.id,
    required this.title,
    required this.category,
    required this.budget,
    required this.description,
    required this.authorId,
    required this.authorName,
    required this.authorUsername,
    required this.authorPhotoUrl,
    required this.placeLabel,
    required this.createdAt,
    this.postType = 'wanted',
    this.authorVerified = false,
    this.likeCount = 0,
    this.commentCount = 0,
    this.shareCount = 0,
    this.applicationCount = 0,
    this.selectedCount = 0,
    this.peopleNeeded = 1,
    this.appliedByMe = false,
    this.isGigOwner = false,
    this.liked = false,
  });

  final String id;
  final String title;
  final String category;
  final String budget;
  final String description;
  final String authorId;
  final String? authorName;
  final String? authorUsername;
  final String? authorPhotoUrl;
  final String? placeLabel;
  final DateTime? createdAt;
  final bool authorVerified;

  /// 'wanted' (someone is looking for something) or 'gig' (someone offers a
  /// service). Backed by public.wanted_posts.post_type.
  final String postType;
  final int likeCount;
  final int commentCount;
  final int shareCount;
  final int applicationCount;
  final int selectedCount;
  final int peopleNeeded;
  final bool appliedByMe;
  final bool isGigOwner;
  final bool liked;

  bool get isGig => postType == 'gig';

  /// JSON form used for the offline cache.
  Map<String, dynamic> toCacheJson() => {
    'id': id,
    'title': title,
    'category': category,
    'budget': budget,
    'description': description,
    'author_id': authorId,
    'author_name': authorName,
    'author_username': authorUsername,
    'author_photo_url': authorPhotoUrl,
    'place_label': placeLabel,
    'created_at': createdAt?.toIso8601String(),
    'author_verified': authorVerified,
    'post_type': postType,
    'like_count': likeCount,
    'comment_count': commentCount,
    'share_count': shareCount,
    'application_count': applicationCount,
    'selected_count': selectedCount,
    'people_needed': peopleNeeded,
    'applied_by_me': appliedByMe,
    'is_gig_owner': isGigOwner,
    'liked': liked,
  };

  /// Rebuilds a post from [toCacheJson] output.
  static _WantedPost fromCacheJson(Map<String, dynamic> json) => _WantedPost(
    id: json['id'] as String? ?? '',
    title: json['title'] as String? ?? '',
    category: json['category'] as String? ?? 'Other',
    budget: json['budget'] as String? ?? '',
    description: json['description'] as String? ?? '',
    authorId: json['author_id'] as String? ?? '',
    authorName: json['author_name'] as String?,
    authorUsername: json['author_username'] as String?,
    authorPhotoUrl: json['author_photo_url'] as String?,
    placeLabel: json['place_label'] as String?,
    createdAt: DateTime.tryParse(json['created_at'] as String? ?? ''),
    authorVerified: json['author_verified'] == true,
    postType: json['post_type'] as String? ?? 'wanted',
    likeCount: (json['like_count'] as num?)?.toInt() ?? 0,
    commentCount: (json['comment_count'] as num?)?.toInt() ?? 0,
    shareCount: (json['share_count'] as num?)?.toInt() ?? 0,
    applicationCount: (json['application_count'] as num?)?.toInt() ?? 0,
    selectedCount: (json['selected_count'] as num?)?.toInt() ?? 0,
    peopleNeeded: (json['people_needed'] as num?)?.toInt() ?? 1,
    appliedByMe: json['applied_by_me'] == true,
    isGigOwner: json['is_gig_owner'] == true,
    liked: json['liked'] == true,
  );

  /// Returns a copy with the social counters replaced (used after a like,
  /// comment or share so the card updates without a full reload).
  _WantedPost copyWith({
    int? likeCount,
    int? commentCount,
    int? shareCount,
    int? applicationCount,
    int? selectedCount,
    int? peopleNeeded,
    bool? appliedByMe,
    bool? isGigOwner,
    bool? liked,
  }) => _WantedPost(
    id: id,
    title: title,
    category: category,
    budget: budget,
    description: description,
    authorId: authorId,
    authorName: authorName,
    authorUsername: authorUsername,
    authorPhotoUrl: authorPhotoUrl,
    placeLabel: placeLabel,
    createdAt: createdAt,
    postType: postType,
    authorVerified: authorVerified,
    likeCount: likeCount ?? this.likeCount,
    commentCount: commentCount ?? this.commentCount,
    shareCount: shareCount ?? this.shareCount,
    applicationCount: applicationCount ?? this.applicationCount,
    selectedCount: selectedCount ?? this.selectedCount,
    peopleNeeded: peopleNeeded ?? this.peopleNeeded,
    appliedByMe: appliedByMe ?? this.appliedByMe,
    isGigOwner: isGigOwner ?? this.isGigOwner,
    liked: liked ?? this.liked,
  );
}

class CampyHome extends StatefulWidget {
  const CampyHome({
    super.key,
    required this.themeMode,
    required this.onThemeModeChanged,
    this.client,
  });

  final ThemeMode themeMode;
  final ValueChanged<ThemeMode> onThemeModeChanged;
  final SupabaseClient? client;

  @override
  State<CampyHome> createState() => _CampyHomeState();
}

class _CampyHomeState extends State<CampyHome> with WidgetsBindingObserver {
  final _searchController = TextEditingController();
  final _homeSearchFocusNode = FocusNode();
  final _wantedSearchController = TextEditingController();

  /// 'all' | 'wanted' | 'gig' filter for the Wanted tab.
  String _wantedFilter = 'wanted';
  late final Future<List<UniversityEntry>> _universityDirectory;
  final _listings = <_Listing>[];
  final _wantedPosts = <_WantedPost>[];
  final _favorites = <String>{};
  final _categories = const [
    'All',
    'Books',
    'Tech',
    'Room',
    'Style',
    'Food',
    'Tutoring',
    'Services',
    'Rent',
    'Events',
    'Free giveaways',
  ];
  int _selectedTab = 0;
  bool _homeSearchActive = false;
  bool _passwordRecoveryPageOpen = false;

  /// Vendors normally see their Business hub on the second tab; this flips that
  /// tab to the Wants & Gigs board when they tap "Wants board" from Business.
  bool _vendorCommunityView = false;
  String _selectedCategory = 'All';
  String _campusFilter = 'For you';
  bool _showAllFilters = false;
  String _priceFilter = 'All prices';
  double _maximumPrice = 500000;
  final Map<String, LatLng> _campusCenters = {};
  String _draftUniversityName = '';
  bool _editingUniversity = false;
  int _unreadMessages = 0;
  int _unreadOfficialMessages = 0;
  bool _officialInboxOpen = false;
  int _unreadNotifications = 0;
  bool _isLoadingListings = false;
  bool _isLoadingWanted = false;
  StreamSubscription<AuthState>? _authSubscription;
  StreamSubscription<List<Map<String, dynamic>>>? _notificationSubscription;
  StreamSubscription<List<Map<String, dynamic>>>? _chatMessageSubscription;
  StreamSubscription<List<Map<String, dynamic>>>? _officialMessageSubscription;
  RealtimeChannel? _onlinePresenceChannel;
  String? _onlinePresenceUserId;
  final Map<String, int> _unreadByConversation = {};
  final Map<String, Map<String, dynamic>> _latestChatMessages = {};
  final Set<String> _hiddenChatMessageIds = {};
  int _chatSnapshotRevision = 0;

  /// Live conversations for the signed-in member, captured so a tapped chat
  /// can resolve its peer without re-querying.
  List<Map<String, dynamic>> _conversations = const [];
  List<Map<String, dynamic>> _cachedChatThreads = const [];
  String? _chatCacheUserId;

  /// Resolved peer profile (name, avatar, verification) per other user id.
  final Map<String, _ChatPeer> _chatPeers = {};
  final Set<String> _chatPeersLoading = {};

  /// Chat search input and its lower-cased query.
  final _chatSearchController = TextEditingController();
  String _chatSearchQuery = '';

  /// Feed snapshot so the home grid is never blank on a weak connection.
  static const _feedCacheKey = 'campy_feed_cache_v1';

  /// A shared listing/profile link captured from the URL on launch.
  String? _pendingListingId;
  String? _pendingProfileId;
  String? _pendingWantedId;
  String? _pendingConversationId;
  String? _pendingMessageId;

  /// The wanted post to pulse briefly after arriving from an alert.
  String? _highlightWantedId;

  /// Tab visit order, so the system back button walks back through tabs
  /// instead of closing the app.
  final _tabHistory = <int>[];

  StreamSubscription<Uri>? _linkSubscription;

  late final PlacesService _places = PlacesService(client: widget.client);
  String? _myUniversityId;
  String _myUniversityName = '';
  UniversityEntry? _myUniversityEntry;
  LatLng? _myUniversityCenter;
  bool _accountTypePrompting = false;
  String? _myPhotoPath;
  String? _myName;
  String? _myUsername;
  DateTime? _myUsernameChangedAt;
  String? _myAccountType;
  bool _myVerified = false;
  String? _myShopId;
  String? _myShopName;
  bool _isCampyAdmin = false;
  bool _hasMyTickets = false;
  bool _hasHostedEvents = false;

  /// Campus stores, loaded once so a search can surface them as results.
  List<VendorShop> _shops = const [];

  /// The signed-in member's own live listings, shown on their profile.
  List<_Listing> _myListings = const [];
  bool _loadingMyListings = false;

  /// Items the member has gathered to request together, keyed by listing id.
  final _cart = <String, _CartItem>{};

  /// Last-known unread alert count per account id, so the profile can show a
  /// bubble for accounts the member is not currently signed in to.
  Map<String, int> _accountUnread = const {};

  StorageService get _storage => StorageService(client: widget.client!);

  int get _cartCount =>
      _cart.values.fold(0, (total, item) => total + item.quantity);

  static const Map<String, String> _categorySlugs = {
    'Books': 'textbooks',
    'Tech': 'electronics',
    'Room': 'furniture-room',
    'Style': 'clothing',
    'Food': 'food',
    'Tutoring': 'tutoring',
    'Services': 'other-services',
    'Other': 'other',
  };

  /// Reverse of [_categorySlugs]: a DB category slug back to its feed chip.
  static final Map<String, String> _categoryDisplayBySlug = {
    for (final entry in _categorySlugs.entries) entry.value: entry.key,
  };

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _universityDirectory = UniversityDirectory.load();
    _captureDeepLink();
    _listenForIncomingLinks();
    // Native push taps and local-notification taps both arrive here as a
    // deep-link path, then open the same destination as a web share link.
    CampyPush.onOpenPath = _handleDeepLinkPath;
    unawaited(
      OfflineCache.warmUp().then((_) async {
        await OfflineCache.remove(OfflineCacheKeys.tickets);
        await OfflineCache.remove(OfflineCacheKeys.upcomingEvents);
        await _loadCachedWanted();
      }),
    );
    unawaited(_loadCachedFeed());
    unawaited(_checkForAppUpdate());
    unawaited(_loadCart());
    unawaited(_loadAccountUnread());
    final client = widget.client;
    final userId = client?.auth.currentUser?.id;
    _chatCacheUserId = userId;
    _setOnlinePresence(userId);
    if (userId != null) unawaited(_loadCachedChatThreads(userId));
    if (userId != null) unawaited(_refreshEventShortcutVisibility(userId));
    if (client != null && userId == null) unawaited(ChatOfflineCache.clearAll());
    unawaited(OfflineCache.removeWithPrefix('chat_threads'));
    unawaited(OfflineCache.removeWithPrefix('chat_messages'));
    unawaited(OfflineCache.removeWithPrefix('pending_messages'));
    if (client != null) {
      // The marketplace feed and sponsored rail are visible to everyone,
      // signed in or not, so guests can explore before creating an account.
      unawaited(_loadListings());
      unawaited(_loadWantedPosts());
      unawaited(_loadShops());
    }
    if (client != null && userId != null) {
      _subscribeToNotifications(userId);
      unawaited(CampyPush.syncToken(userId));
      final cachedProfile = OfflineCache.readMap(OfflineCacheKeys.myProfile);
      if (cachedProfile != null && mounted) {
        setState(() {
          _myName = cachedProfile['name'] as String?;
          _myUsername = cachedProfile['username'] as String?;
          _myUniversityName =
              (cachedProfile['university_name'] as String?) ?? '';
          _myPhotoPath = cachedProfile['photo_path'] as String?;
          _myAccountType = cachedProfile['account_type'] as String?;
          _myVerified = cachedProfile['is_verified'] as bool? ?? false;
        });
      }
      unawaited(_loadMyCampus());
      unawaited(_loadMyListings());
      unawaited(_rememberAccount());
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        await _maybePromptAccountType();
        if (!mounted) return;
        await maybeShowPromoPopup(
          context,
          client: client,
          universityId: _myUniversityId,
          onOpen: _openActiveAd,
        );
      });
    }
    _authSubscription = widget.client?.auth.onAuthStateChange.listen((state) {
      if (state.event == AuthChangeEvent.passwordRecovery) {
        unawaited(_openPasswordRecoveryPage());
      }
      final nextUserId = state.session?.user.id;
      if (!mounted) return;
      final previousUserId = _chatCacheUserId;
      if (previousUserId != nextUserId) {
        _setOnlinePresence(nextUserId);
        unawaited(_notificationSubscription?.cancel());
        unawaited(_chatMessageSubscription?.cancel());
        unawaited(_officialMessageSubscription?.cancel());
        _notificationSubscription = null;
        _chatMessageSubscription = null;
        _officialMessageSubscription = null;
        if (previousUserId != null) {
          unawaited(ChatOfflineCache.clearUser(previousUserId));
        }
        unawaited(OfflineCache.removeWithPrefix('chat_threads'));
        unawaited(OfflineCache.removeWithPrefix('chat_messages'));
        unawaited(OfflineCache.removeWithPrefix('pending_messages'));
        _chatCacheUserId = nextUserId;
        _cachedChatThreads = const [];
        _unreadByConversation.clear();
        _latestChatMessages.clear();
        _hiddenChatMessageIds.clear();
        setState(() {
          _hasMyTickets = false;
          _hasHostedEvents = false;
          _myAccountType = null;
          _unreadOfficialMessages = 0;
          _unreadMessages = 0;
        });
        if (nextUserId != null) unawaited(_loadCachedChatThreads(nextUserId));
        if (nextUserId != null) {
          unawaited(_refreshEventShortcutVisibility(nextUserId));
        }
      }
      if (nextUserId == null) {
        unawaited(_notificationSubscription?.cancel());
        _notificationSubscription = null;
        unawaited(CampyPush.clearToken());
        setState(() {
          _unreadMessages = 0;
          _unreadOfficialMessages = 0;
          _unreadByConversation.clear();
          _unreadNotifications = 0;
          _myUniversityId = null;
          _myUniversityName = '';
          _myUniversityEntry = null;
          _myUniversityCenter = null;
          _myPhotoPath = null;
          _myName = null;
          _myUsername = null;
          _myUsernameChangedAt = null;
          _myAccountType = null;
          _myVerified = false;
          _myShopId = null;
          _myShopName = null;
          _myListings = const [];
          _selectedTab = 0;
        });
        unawaited(OfflineCache.remove(OfflineCacheKeys.myProfile));
        // The feed stays browsable after signing out; reload it as a guest.
        unawaited(_loadListings());
        unawaited(_loadWantedPosts());
      } else {
        _subscribeToNotifications(nextUserId);
        unawaited(CampyPush.syncToken(nextUserId));
        unawaited(_loadListings());
        final cachedProfile = OfflineCache.readMap(OfflineCacheKeys.myProfile);
        if (cachedProfile != null && mounted) {
          setState(() {
            _myName = cachedProfile['name'] as String?;
            _myUsername = cachedProfile['username'] as String?;
            _myUniversityName =
                (cachedProfile['university_name'] as String?) ?? '';
            _myPhotoPath = cachedProfile['photo_path'] as String?;
            _myAccountType = cachedProfile['account_type'] as String?;
            _myVerified = cachedProfile['is_verified'] as bool? ?? false;
          });
        }
        unawaited(_loadMyCampus());
        unawaited(_loadMyListings());
        unawaited(_rememberAccount());
        unawaited(_loadWantedPosts());
        unawaited(_maybePromptAccountType());
      }
    });
  }

  Future<void> _openPasswordRecoveryPage() async {
    final client = widget.client;
    if (!mounted || client == null || _passwordRecoveryPageOpen) return;
    _passwordRecoveryPageOpen = true;
    try {
      await Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (_) =>
              ForgotPasswordPage(client: client, recoveryLinkVerified: true),
        ),
      );
    } finally {
      _passwordRecoveryPageOpen = false;
    }
  }

  void _setOnlinePresence(String? userId) {
    final previous = _onlinePresenceChannel;
    _onlinePresenceChannel = null;
    _onlinePresenceUserId = userId;
    if (previous != null) unawaited(_removeOnlinePresence(previous));
    final client = widget.client;
    if (client == null || userId == null || userId.isEmpty) return;

    final channel = client.channel(
      'campy-user-presence:$userId',
      opts: RealtimeChannelConfig(private: true, key: userId),
    );
    _onlinePresenceChannel = channel;
    channel.subscribe((status, error) {
      if (status == RealtimeSubscribeStatus.subscribed &&
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
        unawaited(_publishOnlinePresence(channel, userId));
      } else if (error != null) {
        debugPrint('Campy online presence is unavailable: $error');
      }
    });
  }

  Future<void> _publishOnlinePresence(
    RealtimeChannel channel,
    String userId,
  ) async {
    if (_onlinePresenceChannel != channel || _onlinePresenceUserId != userId) {
      return;
    }
    try {
      await channel.track({'user_id': userId});
    } catch (error) {
      debugPrint('Could not publish Campy online presence: $error');
    }
  }

  Future<void> _removeOnlinePresence(RealtimeChannel channel) async {
    try {
      await channel.untrack();
    } catch (error) {
      debugPrint('Could not clear Campy online presence: $error');
    }
    try {
      await widget.client?.removeChannel(channel);
    } catch (error) {
      debugPrint('Could not remove Campy online presence channel: $error');
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final channel = _onlinePresenceChannel;
    final userId = _onlinePresenceUserId;
    if (channel == null || userId == null) return;
    if (state == AppLifecycleState.resumed) {
      unawaited(_publishOnlinePresence(channel, userId));
    } else if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      unawaited(_unpublishOnlinePresence(channel));
    }
  }

  Future<void> _unpublishOnlinePresence(RealtimeChannel channel) async {
    try {
      await channel.untrack();
    } catch (error) {
      debugPrint('Could not clear Campy online presence: $error');
    }
  }

  /// Subscribes to App Links / custom-scheme URIs delivered while the app is
  /// running, so shared product and profile links open in-app.
  void _listenForIncomingLinks() {
    if (kIsWeb) return;
    try {
      final links = AppLinks();
      _linkSubscription = links.uriLinkStream.listen(
        _handleIncomingUri,
        onError: (_) {
          // A malformed link is ignored rather than interrupting the session.
        },
      );
    } catch (_) {
      // App Links is unavailable on this platform; web/query capture still works.
    }
  }

  /// Parses an incoming URI into the pending destination the shell can open.
  void _handleIncomingUri(Uri uri) {
    final segments = uri.pathSegments;
    if (segments.length == 1) {
      final page = segments.first.toLowerCase();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        switch (page) {
          case 'marketplace':
          case 'home':
          case 'shop':
            setState(() => _selectedTab = 0);
          case 'wants':
          case 'gigs':
            setState(() => _selectedTab = 1);
          case 'sell':
            setState(() => _selectedTab = 2);
          case 'chats':
            setState(() => _selectedTab = 3);
          case 'account':
            setState(() => _selectedTab = 4);
          case 'events':
          case 'tickets':
            _openUpcomingEvents();
          case 'wallet':
            _openWallet();
          case 'download':
            unawaited(maybePromptAppInstall(context, force: true));
          case 'privacy':
            Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const PrivacyPolicyPage(),
              ),
            );
          case 'terms':
            Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const TermsOfServicePage(),
              ),
            );
        }
      });
      return;
    }
    if (segments.length >= 2) {
      final kind = segments[0].toLowerCase();
      final id = segments[1];
      switch (kind) {
        case 'listing':
        case 'product':
        case 'p':
          _queueDeepLink(listingId: id);
          return;
        case 'event':
        case 'events':
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) unawaited(_openEventAd(id));
          });
          return;
        case 'wanted':
          _queueDeepLink(wantedId: id);
          return;
        case 'chat':
        case 'conversation':
          _queueDeepLink(
            conversationId: id,
            messageId: uri.queryParameters['message_id'],
          );
          return;
        case 'profile':
        case 'u':
          _queueDeepLink(profileId: id);
          return;
      }
    }
    final params = uri.queryParameters;
    _queueDeepLink(
      listingId: params['listing'],
      profileId: params['u'],
      wantedId: params['wanted'],
      conversationId: params['chat'],
    );
  }

  /// Deep-link path coming from a notification tap (`listing/<id>` etc.).
  void _handleDeepLinkPath(String path) {
    if (path == 'app-update') {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_openUpdateFromNotification());
      });
      return;
    }
    if (path == 'alerts' ||
        path == 'orders' ||
        path == 'wallet' ||
        path == 'tickets' ||
        path == 'events') {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        switch (path) {
          case 'alerts':
            _openNotifications();
          case 'orders':
            _openOrderRequests();
          case 'wallet':
            _openWallet();
          case 'tickets':
            _openUpcomingEvents();
          case 'events':
            _openHostEvents();
        }
      });
      return;
    }
    final segments = path.split('/').where((part) => part.isNotEmpty).toList();
    if (segments.length >= 2) {
      _handleIncomingUri(Uri.parse('campy:///$path'));
      return;
    }
    if (segments.length == 1) {
      _handleIncomingUri(Uri.parse('campy:///${segments.first}'));
    }
  }

  /// Stores a destination from a link and opens it as soon as data is ready.
  void _queueDeepLink({
    String? listingId,
    String? profileId,
    String? wantedId,
    String? conversationId,
    String? messageId,
  }) {
    if (listingId == null &&
        profileId == null &&
        wantedId == null &&
        conversationId == null) {
      return;
    }
    _pendingListingId = listingId ?? _pendingListingId;
    _pendingProfileId = profileId ?? _pendingProfileId;
    _pendingWantedId = wantedId ?? _pendingWantedId;
    _pendingConversationId = conversationId ?? _pendingConversationId;
    _pendingMessageId = messageId ?? _pendingMessageId;
    _maybeOpenPendingDeepLink();
  }

  /// Reads `?listing=` / `?u=` from the current URL so a shared link opens the
  /// right listing or profile once data has loaded. On native builds the link
  /// is read from App Links instead.
  void _captureDeepLink() {
    if (kIsWeb) {
      final params = Uri.base.queryParameters;
      _pendingListingId = params['listing']?.trim();
      _pendingProfileId = params['u']?.trim();
      _pendingWantedId = params['wanted']?.trim();
      _pendingConversationId = params['chat']?.trim();
      _pendingMessageId = params['message_id']?.trim();
      if (_pendingListingId == null &&
          _pendingProfileId == null &&
          _pendingWantedId == null &&
          _pendingConversationId == null) {
        // Path-style links such as /p/<id>, /product/<id> or /u/<id>.
        _handleIncomingUri(Uri.base);
      }
      return;
    }
    unawaited(_captureInitialNativeLink());
  }

  /// Handles the link that launched the app from a terminated state.
  Future<void> _captureInitialNativeLink() async {
    try {
      final initial = await AppLinks().getInitialLink();
      if (initial != null) _handleIncomingUri(initial);
    } catch (_) {
      // No initial link, or App Links is unavailable on this platform.
    }
  }

  Future<void> _loadCachedFeed() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_feedCacheKey);
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw) as List<dynamic>;
      final cached = decoded
          .whereType<Map<String, dynamic>>()
          .map(_Listing.fromCacheJson)
          .where((listing) => listing.id.isNotEmpty)
          .toList();
      if (!mounted || cached.isEmpty || _listings.isNotEmpty) return;
      setState(() => _listings.addAll(cached));
    } catch (_) {
      // A corrupt cache is not worth surfacing.
    }
  }

  Future<void> _saveFeedCache() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final payload = jsonEncode([
        for (final listing in _listings.take(60)) listing.toCacheJson(),
      ]);
      await prefs.setString(_feedCacheKey, payload);
    } catch (_) {
      // Caching is best-effort.
    }
  }

  /// Checks for a newer Android APK and prompts while the app is in use.
  Future<void> _checkForAppUpdate() async {
    try {
      final info = await checkForAppUpdate();
      if (info == null || !info.updateAvailable || !mounted) return;
      await showAppUpdateDialog(context, info);
    } catch (error) {
      debugPrint('Campy update check failed: $error');
      if (mounted) {
        showCampyToast(
          context,
          userFacingError(
            error,
            fallback: 'Could not check for updates. Please try again later.',
          ),
          isError: true,
        );
      }
    }
  }

  Future<void> _openUpdateFromNotification() async {
    try {
      final info = await checkForAppUpdate();
      if (!mounted) return;
      if (info == null) {
        showCampyToast(
          context,
          'Updates are available on Android. Check your connection and try again.',
        );
        return;
      }
      if (!info.updateAvailable) {
        showCampyToast(context, 'This Campy version is already up to date.');
        return;
      }
      await Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (_) => AppUpdateDownloadPage(info: info),
        ),
      );
    } catch (error) {
      if (mounted) {
        showCampyToast(
          context,
          userFacingError(
            error,
            fallback: 'Could not open the Campy update. Please try again.',
          ),
          isError: true,
        );
      }
    }
  }

  /// Opens whatever a shared link pointed at, once the feed has loaded.
  void _maybeOpenPendingDeepLink() {
    final listingId = _pendingListingId;
    final profileId = _pendingProfileId;
    final wantedId = _pendingWantedId;
    final conversationId = _pendingConversationId;
    final messageId = _pendingMessageId;
    if (listingId == null &&
        profileId == null &&
        wantedId == null &&
        conversationId == null) {
      return;
    }
    _pendingListingId = null;
    _pendingProfileId = null;
    _pendingWantedId = null;
    _pendingConversationId = null;
    _pendingMessageId = null;
    if (listingId != null) {
      for (final listing in _listings) {
        if (listing.id == listingId) {
          unawaited(
            Future<void>.delayed(Duration.zero).then((_) {
              if (mounted) _openPurchaseSheet(listing);
            }),
          );
          return;
        }
      }
      unawaited(_openListingById(listingId));
      return;
    }
    if (profileId != null) {
      unawaited(_openProfileById(profileId));
      return;
    }
    if (wantedId != null) {
      _focusWantedPost(wantedId);
      return;
    }
    if (conversationId != null) {
      final client = widget.client;
      if (client != null) {
        unawaited(
          Future<void>.delayed(Duration.zero).then((_) {
            if (!mounted) return;
            if (conversationId == 'campy-official') {
              _openOfficialChannel(client, initialMessageId: messageId);
            } else {
              _openConversation(
                client,
                conversationId,
                initialMessageId: messageId,
              );
            }
          }),
        );
      }
    }
  }

  /// Jumps to the Wanted tab and pulses the post a notification pointed at.
  void _focusWantedPost(String wantedPostId) {
    if (mounted) setState(() => _selectedTab = 1);
    _highlightWantedId = wantedPostId;
    unawaited(_loadWantedPosts());
    unawaited(
      Future<void>.delayed(const Duration(milliseconds: 2400)).then((_) {
        if (mounted && _highlightWantedId == wantedPostId) {
          setState(() => _highlightWantedId = null);
        }
      }),
    );
  }

  /// The member's display handle, falling back to their email prefix.
  String get _myDisplayName {
    final name = _myName?.trim();
    if (name != null && name.isNotEmpty) return name;
    final email = widget.client?.auth.currentUser?.email;
    if (email != null && email.contains('@')) return email.split('@').first;
    return 'A student';
  }

  /// The formatted listing line shared to other apps and to Campy chats.
  String _listingShareText(_Listing listing) {
    final seller = listing.sellerName?.trim();
    final from = (seller != null && seller.isNotEmpty) ? ' from $seller' : '';
    return 'Check out "${listing.title}" — ${listing.priceLabel}$from at '
        '${listing.meetupLabel}, on Campy. Grab it before it\'s gone: '
        '${_listingShareUrl(listing.id)}';
  }

  void _shareListing(_Listing listing) {
    _openSystemShare(title: listing.title, text: _listingShareText(listing));
  }

  void _shareProfile() {
    final user = widget.client?.auth.currentUser;
    if (user == null) {
      _showMessage('Sign in to share your profile.');
      return;
    }
    final at = _myUniversityName.trim().isNotEmpty
        ? ' at $_myUniversityName'
        : '';
    _openSystemShare(
      title: '$_myDisplayName on Campy',
      text:
          'Check out $_myDisplayName$at on Campy — buy, sell and connect '
          'on campus. ${_profileShareUrl(user.id)}',
    );
  }

  /// Opens the device's native share sheet (Android Sharesheet / iOS share
  /// sheet) with the message and its link kept together in one payload, so
  /// every installed app appears with its own real icon.
  Future<void> _openSystemShare({
    required String title,
    required String text,
  }) async {
    try {
      await SharePlus.instance.share(ShareParams(text: text, subject: title));
    } catch (_) {
      if (mounted) _showMessage('Could not open the share sheet.');
    }
  }

  /// Drops a share link into one of the member's existing Campy chats.
  Future<void> _shareToChat(String text) async {
    final client = widget.client;
    final userId = client?.auth.currentUser?.id;
    if (client == null || userId == null) return;
    try {
      final rows = await client
          .from('conversations')
          .select('id,participant_a,participant_b')
          .order('created_at', ascending: false);
      final mine = rows
          .where(
            (row) =>
                row['participant_a'] == userId ||
                row['participant_b'] == userId,
          )
          .toList();
      if (!mounted) return;
      if (mine.isEmpty) {
        Navigator.of(context).pop();
        _showMessage(
          'No Campy chats yet. Start a chat from a member profile or product.',
        );
        return;
      }
      // Resolve each chat's peer name so the picker shows the person, not a
      // generic "order chat" label.
      for (final row in mine) {
        final peerId = _peerIdFor(row, userId);
        if (peerId != null) await _resolveChatPeer(peerId);
      }
      if (!mounted) return;
      final peerNames = <String, String>{};
      for (final row in mine) {
        final peerId = _peerIdFor(row, userId);
        peerNames[row['id'] as String] =
            (peerId == null ? null : _chatPeers[peerId]?.name) ??
            'Campus member';
      }
      final conversationId = await showModalBottomSheet<String>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        backgroundColor: Theme.of(context).colorScheme.surface,
        builder: (context) =>
            _ChatPickerSheet(conversations: mine, peerNames: peerNames),
      );
      if (conversationId == null) return;
      await client.from('messages').insert({
        'conversation_id': conversationId,
        'sender_id': userId,
        'body': text,
      });
      if (!mounted) return;
      Navigator.of(context).pop();
      _openConversation(client, conversationId);
    } catch (_) {
      if (mounted) _showMessage('Could not share to a chat. Please try again.');
    }
  }

  /// Opens a member's public profile: their campus details, the items they are
  /// selling, and a way to message them directly.
  Future<void> _openProfileById(String userId) async {
    final client = widget.client;
    if (client == null) return;
    if (userId == client.auth.currentUser?.id) {
      // Own profile: show the editable Profile tab instead of a read-only sheet.
      if (mounted) setState(() => _selectedTab = 4);
      return;
    }
    try {
      final profile = await client
          .from('public_profiles')
          .select(
            'id,name,username,photo_url,university_id,faculty,year_of_study,rating_avg,rating_count,is_verified,is_system_account',
          )
          .eq('id', userId)
          .maybeSingle();
      if (!mounted || profile == null) {
        if (mounted) _showMessage('That profile is not available.');
        return;
      }
      final universityId = profile['university_id'] as String?;
      var universityName = '';
      if (universityId != null) {
        final university = await client
            .from('universities')
            .select('name')
            .eq('id', universityId)
            .maybeSingle();
        universityName = university?['name'] as String? ?? '';
      }
      if (!mounted) return;
      final isOfficial = profile['is_system_account'] as bool? ?? false;
      final name = isOfficial
          ? 'Campy Support'
          : profile['name'] as String? ?? 'Campus member';
      showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        backgroundColor: Theme.of(context).colorScheme.surface,
        builder: (context) => _PublicProfileSheet(
          client: client,
          userId: userId,
          name: name,
          username: profile['username'] as String?,
          photoUrl: profile['photo_url'] == null
              ? null
              : _storage.publicUrl(profile['photo_url'] as String),
          universityName: universityName,
          faculty: profile['faculty'] as String?,
          yearOfStudy: (profile['year_of_study'] as num?)?.toInt(),
          ratingAvg: (profile['rating_avg'] as num?)?.toDouble() ?? 0,
          ratingCount: (profile['rating_count'] as num?)?.toInt() ?? 0,
          verified: isOfficial || (profile['is_verified'] as bool? ?? false),
          isOfficial: isOfficial,
          load: () => _loadProfileContent(userId),
          onShare: () => _openSystemShare(
            title: '$name on Campy',
            text:
                'Check out $name on Campy — buy, sell and connect on campus. '
                '${_profileShareUrl(userId)}',
          ),
          onMessage: () => _startDirectConversation(userId, name),
          onOpenListing: _openListingById,
        ),
      );
    } catch (_) {
      if (mounted) _showMessage('Could not open that profile.');
    }
  }

  Future<void> _openProfileByUsername(String username) async {
    final client = widget.client;
    final normalized = normalizeUsername(username);
    if (client == null || normalized.isEmpty) return;
    try {
      final profile = await client
          .from('public_profiles')
          .select('id')
          .eq('username', normalized)
          .maybeSingle();
      final userId = profile?['id'] as String?;
      if (!mounted) return;
      if (userId == null) {
        _showMessage('That username is no longer available.');
        return;
      }
      await _openProfileById(userId);
    } on PostgrestException catch (error) {
      if (mounted) _showMessage(error.message, isError: true);
    } catch (_) {
      if (mounted) _showMessage('Could not open that profile.');
    }
  }

  /// Opens the member's existing direct chat, starting one if needed.
  Future<void> _startDirectConversation(
    String otherUserId,
    String otherName,
  ) async {
    final client = widget.client;
    final me = client?.auth.currentUser;
    if (client == null) {
      _showMessage('Sign-in configuration is missing from this build.');
      return;
    }
    if (me == null) {
      _showMessage('Sign in to message $otherName.');
      unawaited(_promptSignIn());
      return;
    }
    if (otherUserId == me.id) return;
    try {
      String? conversationId = await _findDirectConversation(
        client,
        me.id,
        otherUserId,
      );
      conversationId ??= await _createDirectConversation(
        client,
        me.id,
        otherUserId,
      );
      if (conversationId == null || !mounted) {
        if (mounted) {
          _showMessage('Could not start the chat. Please try again.');
        }
        return;
      }
      Navigator.of(context).maybePop();
      _openConversation(client, conversationId);
    } catch (_) {
      if (mounted) _showMessage('Could not start the chat. Please try again.');
    }
  }

  Future<String?> _findDirectConversation(
    SupabaseClient client,
    String me,
    String other,
  ) async {
    final rows = await client
        .from('conversations')
        .select('id,participant_a,participant_b,listing_id,wanted_post_id')
        .or('participant_a.eq.$me,participant_b.eq.$me')
        .order('created_at', ascending: false)
        .limit(200);
    for (final row in rows) {
      final a = row['participant_a'];
      final b = row['participant_b'];
      final isDirect =
          row['listing_id'] == null && row['wanted_post_id'] == null;
      if (isDirect && ((a == me && b == other) || (a == other && b == me))) {
        return row['id'] as String?;
      }
    }
    return null;
  }

  Future<String?> _createDirectConversation(
    SupabaseClient client,
    String me,
    String other,
  ) async {
    try {
      final row = await client
          .from('conversations')
          .insert({'participant_a': me, 'participant_b': other})
          .select('id')
          .single();
      return row['id'] as String?;
    } on PostgrestException {
      // The pair likely already exists (unique index); look it up again.
      return _findDirectConversation(client, me, other);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _searchController.dispose();
    _homeSearchFocusNode.dispose();
    _wantedSearchController.dispose();
    _chatSearchController.dispose();
    _places.dispose();
    unawaited(_authSubscription?.cancel());
    unawaited(_notificationSubscription?.cancel());
    unawaited(_chatMessageSubscription?.cancel());
    unawaited(_officialMessageSubscription?.cancel());
    unawaited(_linkSubscription?.cancel());
    final presenceChannel = _onlinePresenceChannel;
    if (presenceChannel != null) {
      unawaited(_removeOnlinePresence(presenceChannel));
    }
    super.dispose();
  }

  Future<void> _loadMyCampus() async {
    final client = widget.client;
    final user = client?.auth.currentUser;
    if (client == null || user == null) return;
    await OfflineCache.warmUp();
    final cachedAccountType =
        OfflineCache.readMap(
              OfflineCacheKeys.accountTypeFor(user.id),
            )?['account_type']
            as String?;
    if (mounted && client.auth.currentUser?.id == user.id) {
      setState(() => _myAccountType = cachedAccountType);
    }
    unawaited(_loadMyShop());
    unawaited(_loadFavorites());
    unawaited(_loadAdminFlag());
    try {
      final profile = await client
          .from('profiles')
          .select(
            'university_id,university_name,photo_url,account_type,name,username,username_changed_at,is_verified',
          )
          .eq('id', user.id)
          .maybeSingle();
      final universityId = profile?['university_id'] as String?;
      final storedName = (profile?['university_name'] as String?)?.trim() ?? '';
      final photoPath = profile?['photo_url'] as String?;
      final accountType = profile?['account_type'] as String?;
      final displayName = profile?['name'] as String?;
      final username = profile?['username'] as String?;
      final usernameChangedAt = DateTime.tryParse(
        profile?['username_changed_at'] as String? ?? '',
      );

      // A free-text institution (no directory match, so no university_id) is
      // still part of the profile — carry its stored name through.
      var name = storedName;
      double? latitude;
      double? longitude;

      if (universityId != null) {
        final university = await client
            .from('universities')
            .select('name,latitude,longitude')
            .eq('id', universityId)
            .maybeSingle();
        final dbName = (university?['name'] as String?)?.trim();
        if (dbName != null && dbName.isNotEmpty) name = dbName;
        latitude = (university?['latitude'] as num?)?.toDouble();
        longitude = (university?['longitude'] as num?)?.toDouble();
      }

      // Match the saved institution against the bundled directory for its logo
      // and, when the campus pin is unset, for its map coordinates.
      final directory = await _universityDirectory;
      UniversityEntry? entry;
      if (name.isNotEmpty) {
        for (final candidate in directory) {
          if (candidate.name.toLowerCase() == name.toLowerCase()) {
            entry = candidate;
            break;
          }
        }
      }
      if ((latitude == null || longitude == null) && entry != null) {
        latitude = entry.latitude;
        longitude = entry.longitude;
      }

      if (!mounted || client.auth.currentUser?.id != user.id) return;
      unawaited(
        OfflineCache.put(OfflineCacheKeys.accountTypeFor(user.id), {
          'account_type': accountType,
        }),
      );
      setState(() {
        _myUniversityId = universityId;
        _myUniversityName = name;
        _myUniversityEntry = entry;
        _myPhotoPath = photoPath;
        _myName = displayName;
        _myUsername = username;
        _myUsernameChangedAt = usernameChangedAt;
        _myAccountType = accountType;
        _myVerified = profile?['is_verified'] as bool? ?? false;
        _myUniversityCenter = (latitude != null && longitude != null)
            ? LatLng(latitude, longitude)
            : null;
      });
      unawaited(
        OfflineCache.put(OfflineCacheKeys.myProfile, {
          'name': displayName,
          'username': username,
          'university_name': name,
          'photo_path': photoPath,
          'account_type': accountType,
          'is_verified': profile?['is_verified'] as bool? ?? false,
        }),
      );
    } on PostgrestException {
      // Campus info is best-effort; forms fall back to text entry.
    } catch (_) {
      // Ignore.
    }
  }

  /// True when the signed-in member is a Campy admin. Gates the admin hub.
  Future<void> _loadAdminFlag() async {
    final client = widget.client;
    if (client == null) return;
    try {
      final isAdmin = await VendorService(client: client).isAdmin();
      if (!mounted) return;
      setState(() => _isCampyAdmin = isAdmin);
    } catch (_) {
      // Non-admins simply never see the admin entry.
    }
  }

  Future<void> _openAdminHub() async {
    final client = widget.client;
    if (client == null) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(builder: (_) => AdminHubPage(client: client)),
    );
    unawaited(_loadAdminFlag());
  }

  /// Opens the Campy admin inbox from the Chats tab: message one member or
  /// broadcast to an audience. Admin-only (gated by `_isCampyAdmin`).
  Future<void> _openAdminInbox() async {
    final client = widget.client;
    if (client == null) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(builder: (_) => AdminInboxPage(client: client)),
    );
  }

  /// Loads the caller's storefront, if they have created one.
  Future<void> _loadMyShop() async {
    final client = widget.client;
    final userId = client?.auth.currentUser?.id;
    if (client == null || userId == null) return;
    try {
      final shop = await client
          .from('vendor_shops')
          .select('id,name')
          .eq('owner_id', userId)
          .maybeSingle();
      if (!mounted) return;
      setState(() {
        _myShopId = shop?['id'] as String?;
        _myShopName = shop?['name'] as String?;
      });
    } catch (_) {
      // A member who has not opened a store simply has none.
    }
  }

  /// Loads the caller's own live listings so they appear on their profile.
  Future<void> _loadMyListings() async {
    final client = widget.client;
    final userId = client?.auth.currentUser?.id;
    if (client == null || userId == null) {
      if (mounted) setState(() => _myListings = const []);
      return;
    }
    setState(() => _loadingMyListings = true);
    try {
      final content = await _loadProfileContent(userId);
      if (!mounted) return;
      setState(() {
        _myListings = content.listings;
        _loadingMyListings = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loadingMyListings = false);
    }
  }

  // --- Cart ---------------------------------------------------------------

  static const _cartPrefsKey = 'campy_cart_v1';

  /// Restores a cart saved on a previous run.
  Future<void> _loadCart() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_cartPrefsKey);
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is! List) return;
      final items = <String, _CartItem>{};
      for (final entry in decoded) {
        if (entry is! Map) continue;
        final item = _CartItem.fromJson(entry.cast<String, dynamic>());
        if (item.listing.id.isEmpty) continue;
        items[item.listing.id] = item;
      }
      if (!mounted) return;
      setState(() {
        _cart
          ..clear()
          ..addAll(items);
      });
    } catch (_) {
      // A corrupt cart is simply discarded.
    }
  }

  Future<void> _saveCart() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _cartPrefsKey,
        jsonEncode([for (final item in _cart.values) item.toJson()]),
      );
    } catch (_) {
      // Persistence is best-effort; the in-session cart still works.
    }
  }

  void _addToCart(_Listing listing, int quantity) {
    final currentUserId = widget.client?.auth.currentUser?.id;
    if (currentUserId != null && listing.sellerId == currentUserId) {
      _showMessage('This is your product.', isError: true);
      return;
    }
    setState(() {
      final existing = _cart[listing.id];
      if (existing == null) {
        _cart[listing.id] = _CartItem(listing: listing, quantity: quantity);
      } else {
        existing.quantity = (existing.quantity + quantity).clamp(
          1,
          listing.quantityAvailable,
        );
      }
    });
    unawaited(_saveCart());
    _showMessage('Added to cart.');
  }

  void _setCartQuantity(String listingId, int quantity) {
    final item = _cart[listingId];
    if (item == null) return;
    setState(() {
      if (quantity <= 0) {
        _cart.remove(listingId);
      } else {
        item.quantity = quantity.clamp(1, item.listing.quantityAvailable);
      }
    });
    unawaited(_saveCart());
  }

  void _removeFromCart(String listingId) {
    setState(() => _cart.remove(listingId));
    unawaited(_saveCart());
  }

  Future<void> _openCart() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => _CartPage(
          items: _cart.values.toList(),
          onQuantityChanged: _setCartQuantity,
          onRemove: _removeFromCart,
          onOpenListing: _openListingById,
          onCheckout: _checkoutCart,
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  /// Sends a purchase request for every line in the cart, then empties it.
  Future<void> _checkoutCart() async {
    final client = widget.client;
    if (client == null) {
      _showMessage('Sign-in configuration is missing from this build.');
      return;
    }
    if (client.auth.currentUser == null) {
      Navigator.of(context).pop();
      unawaited(_promptSignIn());
      return;
    }
    final items = _cart.values.toList();
    if (items.isEmpty) return;
    final currentUserId = client.auth.currentUser!.id;
    if (items.any((item) => item.listing.sellerId == currentUserId)) {
      _showMessage(
        items.length == 1
            ? 'This is your product.'
            : 'Remove your own product from the cart before paying.',
        isError: true,
      );
      return;
    }
    final paid = items.where((item) => item.subtotalUgx > 0).toList();
    final free = items.where((item) => item.subtotalUgx <= 0).toList();
    final total = paid.fold<int>(0, (sum, item) => sum + item.subtotalUgx);
    PaymentSelection? selection;
    String? pin;
    if (paid.isNotEmpty) {
      selection = await showPaymentMethodSheet(
        context,
        client: client,
        amountUgx: total,
        title: paid.length == 1 ? paid.first.listing.title : 'Your cart',
      );
      if (selection == null || !mounted) return;
      if (selection.method == PaymentMethod.wallet) {
        final ready = await ensureWalletPin(context, client: client);
        if (!ready || !mounted) return;
        pin = await promptWalletPin(
          context,
          client: client,
          purpose: 'Pay for your cart',
          amountUgx: total,
        );
        if (pin == null || !mounted) return;
      }
    }
    final payments = PaymentsService(client: client);
    var sent = 0;
    final failures = <String>[];
    final doneIds = <String>[];
    if (paid.isNotEmpty && selection!.method == PaymentMethod.mobileMoney) {
      // One mobile-money prompt for the whole cart. Each line is then recorded
      // against the same verified reference so the buyer is never charged twice.
      final reference = createPaymentReference();
      final payment = await campyPaymentGateway.charge(
        PaymentRequest(
          amountUgx: total,
          phone: selection.phone,
          name: '',
          reference: reference,
          description: 'Campy cart',
        ),
      );
      if (payment.pending) {
        failures.add(
          '${paid.length} paid item(s): ${payment.message ?? 'Your payment is processing. Do not retry yet.'}',
        );
      } else if (!payment.success) {
        failures.addAll(paid.map((item) => item.listing.title));
      } else {
        for (final item in paid) {
          try {
            await payments.recordListingMomo(
              listingId: item.listing.id,
              quantity: item.quantity,
              phone: selection.phone,
              reference: payment.providerReference ?? reference,
            );
            sent++;
            doneIds.add(item.listing.id);
          } catch (_) {
            failures.add(
              '${item.listing.title} (paid; reference ${payment.providerReference ?? reference})',
            );
          }
        }
      }
    }
    for (final item in free) {
      try {
        await client.rpc(
          'create_purchase_request',
          params: {
            'p_listing_id': item.listing.id,
            'p_quantity': item.quantity,
          },
        );
        sent++;
        doneIds.add(item.listing.id);
      } catch (_) {
        failures.add(item.listing.title);
      }
    }
    if (paid.isNotEmpty && selection!.method == PaymentMethod.wallet) {
      for (final item in paid) {
        try {
          await payments.payListingWithWallet(
            listingId: item.listing.id,
            quantity: item.quantity,
            pin: pin!,
          );
          sent++;
          doneIds.add(item.listing.id);
        } on PaymentPendingException catch (error) {
          failures.add('${item.listing.title} (${error.message})');
        } on PaymentDeclinedException catch (error) {
          failures.add('${item.listing.title} (${error.message})');
        } catch (_) {
          failures.add(item.listing.title);
        }
      }
    }
    if (!mounted) return;
    setState(() {
      for (final id in doneIds) {
        _cart.remove(id);
      }
    });
    unawaited(_saveCart());
    unawaited(_loadListings());
    if (failures.isEmpty) {
      Navigator.of(context).pop();
      _showMessage(
        sent == 1
            ? 'Payment received. The seller has been notified.'
            : '$sent payments received. The sellers have been notified.',
      );
    } else {
      _showMessage(
        'Paid $sent. Still in your cart: ${failures.join(', ')}.',
        isError: true,
      );
    }
  }

  // --- Accounts -----------------------------------------------------------

  static const _accountsPrefKey = 'campy_accounts_v1';
  static const _accountSessionsStorage = FlutterSecureStorage();
  static const _accountSessionPrefix = 'campy.account.session.';
  static const _accountUnreadPrefKey = 'campy_account_unread_v1';

  /// Restores the per-account unread counts saved on a previous run.
  Future<void> _loadAccountUnread() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_accountUnreadPrefKey);
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      if (!mounted) return;
      setState(() {
        _accountUnread = {
          for (final entry in decoded.entries)
            entry.key as String: (entry.value as num?)?.toInt() ?? 0,
        };
      });
    } catch (_) {
      // A corrupt store is simply ignored.
    }
  }

  /// Records the signed-in account (id + email) so it can be switched back to.
  Future<void> _rememberAccount() async {
    final user = widget.client?.auth.currentUser;
    if (user == null) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_accountsPrefKey);
      final list = <Map<String, dynamic>>[];
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          for (final entry in decoded) {
            if (entry is Map) list.add(entry.cast<String, dynamic>());
          }
        }
      }
      list.removeWhere((entry) => entry['id'] == user.id);
      list.insert(0, {'id': user.id, 'email': user.email ?? ''});
      await prefs.setString(_accountsPrefKey, jsonEncode(list));
      final session = widget.client?.auth.currentSession;
      final refreshToken = session?.refreshToken;
      if (refreshToken != null && refreshToken.isNotEmpty) {
        await _accountSessionsStorage.write(
          key: '$_accountSessionPrefix${user.id}',
          value: jsonEncode({
            'accessToken': session!.accessToken,
            'refreshToken': session.refreshToken,
          }),
        );
      }
    } catch (_) {
      // Remembering accounts is best-effort.
    }
  }

  /// The accounts seen on this device, most-recent first.
  Future<List<Map<String, dynamic>>> _savedAccounts() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_accountsPrefKey);
      if (raw == null || raw.isEmpty) return const [];
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return [
        for (final entry in decoded)
          if (entry is Map) entry.cast<String, dynamic>(),
      ];
    } catch (_) {
      return const [];
    }
  }

  /// Saves the current account's unread alert count for the profile bubble.
  Future<void> _persistUnread(int unread) async {
    final user = widget.client?.auth.currentUser;
    if (user == null) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final next = {..._accountUnread, user.id: unread};
      await prefs.setString(_accountUnreadPrefKey, jsonEncode(next));
    } catch (_) {
      // Best-effort only.
    }
  }

  /// Unread alerts from every known account, used for the profile bubble.
  int get _totalAccountUnread {
    final current = widget.client?.auth.currentUser?.id;
    var total = _unreadNotifications;
    _accountUnread.forEach((id, count) {
      if (id != current) total += count;
    });
    return total;
  }

  /// Loads the member's saved listing ids from the server.
  Future<void> _loadFavorites() async {
    final client = widget.client;
    final userId = client?.auth.currentUser?.id;
    if (client == null || userId == null) return;
    try {
      final rows = await client
          .from('favorites')
          .select('listing_id')
          .eq('user_id', userId);
      if (!mounted) return;
      setState(() {
        _favorites
          ..clear()
          ..addAll(rows.map((row) => row['listing_id'] as String));
      });
    } catch (_) {
      // Saved listings are best-effort; the session copy still works.
    }
  }

  /// Saves or removes a listing, mirroring the change to Supabase so the
  /// Saved listings page survives a restart.
  void _toggleFavorite(String listingId) {
    final wasSaved = _favorites.contains(listingId);
    setState(() {
      if (wasSaved) {
        _favorites.remove(listingId);
      } else {
        _favorites.add(listingId);
      }
    });
    final client = widget.client;
    final userId = client?.auth.currentUser?.id;
    if (client == null || userId == null) return;
    unawaited(() async {
      try {
        if (wasSaved) {
          await client
              .from('favorites')
              .delete()
              .eq('user_id', userId)
              .eq('listing_id', listingId);
        } else {
          await client.from('favorites').insert({
            'user_id': userId,
            'listing_id': listingId,
          });
        }
      } catch (_) {
        // The local set stays correct if the write fails.
      }
    }());
  }

  Future<void> _openSavedListings() async {
    if (_favorites.isEmpty) {
      _showMessage('You have not saved any listings yet.');
      return;
    }
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => _SavedListingsPage(
          load: _loadSavedListings,
          onOpen: _openPurchaseSheet,
          onShare: _shareListing,
          onRemoved: (id) {
            if (mounted && _favorites.contains(id)) {
              setState(() => _favorites.remove(id));
            }
          },
        ),
      ),
    );
  }

  /// Opens a storefront for the signed-in member.
  ///
  /// A campus member can be a student and a seller at the same time, so this
  /// never changes the account type: it only attaches a `vendor_shops` row to
  /// the existing profile. Posts made from the store and posts made as a
  /// student both live under the same account.
  Future<void> _openCreateStoreSheet() async {
    final client = widget.client;
    final user = client?.auth.currentUser;
    if (client == null || user == null) {
      _showMessage('Sign in to open a store.');
      return;
    }

    final nameController = TextEditingController(text: _myShopName ?? '');
    final aboutController = TextEditingController();
    final phoneController = TextEditingController();
    final whatsappController = TextEditingController();
    final hoursController = TextEditingController();
    var busy = false;

    final created = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      builder: (sheetContext) => StatefulBuilder(
        builder: (sheetContext, setSheetState) => Padding(
          padding: EdgeInsets.fromLTRB(
            20,
            20,
            20,
            MediaQuery.of(sheetContext).viewInsets.bottom + 20,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Open a store',
                  style: Theme.of(
                    sheetContext,
                  ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w900),
                ),
                const SizedBox(height: 4),
                Text(
                  'Sell from your own storefront while still posting as a '
                  'student.',
                  style: Theme.of(sheetContext).textTheme.bodyMedium,
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: nameController,
                  textCapitalization: TextCapitalization.words,
                  decoration: const InputDecoration(
                    labelText: 'Store name',
                    prefixIcon: Icon(Icons.storefront_outlined),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: aboutController,
                  maxLines: 3,
                  decoration: const InputDecoration(
                    labelText: 'About',
                    alignLabelWithHint: true,
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: phoneController,
                  keyboardType: TextInputType.phone,
                  decoration: const InputDecoration(labelText: 'Phone'),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: whatsappController,
                  keyboardType: TextInputType.phone,
                  decoration: const InputDecoration(labelText: 'WhatsApp'),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: hoursController,
                  decoration: const InputDecoration(
                    labelText: 'Opening hours',
                    hintText: 'e.g. Mon–Sat, 8am–6pm',
                  ),
                ),
                const SizedBox(height: 20),
                FilledButton(
                  onPressed: busy
                      ? null
                      : () async {
                          final name = nameController.text.trim();
                          if (name.length < 2) {
                            _showMessage(
                              'Enter a store name (at least 2 characters).',
                            );
                            return;
                          }
                          setSheetState(() => busy = true);
                          try {
                            await VendorService(client: client).upsertShop(
                              name: name,
                              about: aboutController.text.trim(),
                              phone: _nullIfEmpty(phoneController.text),
                              whatsapp: _nullIfEmpty(whatsappController.text),
                              hours: _nullIfEmpty(hoursController.text),
                              universityId: _myUniversityId,
                            );
                            if (sheetContext.mounted) {
                              Navigator.of(sheetContext).pop(true);
                            }
                          } catch (error) {
                            setSheetState(() => busy = false);
                            if (sheetContext.mounted) {
                              _showMessage('Could not open the store: $error');
                            }
                          }
                        },
                  child: Text(busy ? 'Please wait…' : 'Create store'),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    nameController.dispose();
    aboutController.dispose();
    phoneController.dispose();
    whatsappController.dispose();
    hoursController.dispose();

    if (created == true) {
      await _loadMyShop();
      if (mounted) _showMessage('Your store is ready.');
    }
  }

  /// Opens the member's storefront tools (shop details, products, promotions).
  Future<void> _openMyStore() async {
    final client = widget.client;
    final user = client?.auth.currentUser;
    if (client == null || user == null) {
      _showMessage('Sign in to manage your store.');
      return;
    }
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => Scaffold(
          appBar: AppBar(title: const Text('My store')),
          body: SafeArea(
            top: false,
            child: BusinessHub(
              client: client,
              universityId: _myUniversityId,
              universityName: _myUniversityName,
              onSell: _openSellForm,
            ),
          ),
        ),
      ),
    );
  }

  String? _nullIfEmpty(String value) {
    final trimmed = value.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  /// Fetches the member's saved listings. Ids that no longer resolve to an
  /// in-stock listing are returned separately so the page can badge them.
  Future<_SavedListingsResult> _loadSavedListings() async {
    final client = widget.client;
    final savedIds = _favorites.toList();
    if (client == null || savedIds.isEmpty) {
      return const _SavedListingsResult(available: [], unavailableIds: []);
    }
    final categories = await client.from('categories').select('id,name,slug');
    final categoryNames = {
      for (final row in categories) row['id'] as String: row['name'] as String,
    };
    final categorySlugs = {
      for (final row in categories)
        if (row['slug'] != null) row['id'] as String: row['slug'] as String,
    };
    final rows = await client
        .from('listings')
        .select(
          'id,title,description,price,promo_discount_percent,is_free,is_rent,item_condition,pickup_location,quantity_available,category_id,place_position,place_note,seller_id,places(name),listing_photos(storage_path,sort_order),payment_timing,item_format,digital_file_path,digital_file_name',
        )
        .inFilter('id', savedIds);
    final sellerNames = await _fetchSellerNames(
      rows.map((row) => row['seller_id'] as String?).whereType<String>(),
    );
    final listings = rows
        .map(
          (row) => _listingFromRow(
            row,
            categoryNames: categoryNames,
            categorySlugs: categorySlugs,
            sellerNames: sellerNames,
          ),
        )
        .toList();
    final available = listings
        .where((listing) => listing.quantityAvailable > 0)
        .toList();
    final availableIds = available.map((listing) => listing.id).toSet();
    final unavailableIds = savedIds
        .where((id) => !availableIds.contains(id))
        .toList();
    return _SavedListingsResult(
      available: available,
      unavailableIds: unavailableIds,
    );
  }

  /// Loads a member's active listings and storefront for their profile page.
  Future<_ProfileContent> _loadProfileContent(String userId) async {
    final client = widget.client;
    if (client == null) {
      return const _ProfileContent(
        listings: [],
        shopName: null,
        ratingAvg: 0,
        ratingCount: 0,
      );
    }
    final categories = await client.from('categories').select('id,name,slug');
    final categoryNames = {
      for (final row in categories) row['id'] as String: row['name'] as String,
    };
    final categorySlugs = {
      for (final row in categories)
        if (row['slug'] != null) row['id'] as String: row['slug'] as String,
    };
    final rows = await client
        .from('listings')
        .select(
          'id,title,description,price,promo_discount_percent,is_free,is_rent,item_condition,pickup_location,quantity_available,category_id,place_position,place_note,seller_id,places(name),listing_photos(storage_path,sort_order),payment_timing,item_format,digital_file_path,digital_file_name',
        )
        .eq('seller_id', userId)
        .eq('status', 'active')
        .order('created_at', ascending: false)
        .limit(60);
    final sellerNames = await _fetchSellerNames([userId]);
    final listings = rows
        .map(
          (row) => _listingFromRow(
            row,
            categoryNames: categoryNames,
            categorySlugs: categorySlugs,
            sellerNames: sellerNames,
          ),
        )
        .where((listing) => listing.quantityAvailable > 0)
        .toList();
    String? shopName;
    String? shopBannerUrl;
    double ratingAvg = 0;
    var ratingCount = 0;
    try {
      final shop = await client
          .from('vendor_shops')
          .select('name,banner_path')
          .eq('owner_id', userId)
          .maybeSingle();
      shopName = shop?['name'] as String?;
      final bannerPath = shop?['banner_path'] as String?;
      if (bannerPath != null && bannerPath.isNotEmpty) {
        shopBannerUrl = StorageService(client: client).publicUrl(bannerPath);
      }
    } catch (_) {
      // A member without a storefront simply has none.
    }
    try {
      final profile = await client
          .from('public_profiles')
          .select('rating_avg,rating_count')
          .eq('id', userId)
          .maybeSingle();
      ratingAvg = (profile?['rating_avg'] as num?)?.toDouble() ?? 0;
      ratingCount = (profile?['rating_count'] as num?)?.toInt() ?? 0;
    } catch (_) {
      // Ratings are optional.
    }
    return _ProfileContent(
      listings: listings,
      shopName: shopName,
      ratingAvg: ratingAvg,
      ratingCount: ratingCount,
      shopBannerUrl: shopBannerUrl,
    );
  }

  /// Opens the destination attached to a sponsored ad.
  void _openActiveAd(ActiveAd ad) {
    final eventId = ad.eventId;
    if (eventId != null) {
      unawaited(_openEventAd(eventId));
      return;
    }
    final listingId = ad.listingId;
    if (listingId != null) {
      for (final listing in _listings) {
        if (listing.id == listingId) {
          _openPurchaseSheet(listing);
          return;
        }
      }
      unawaited(_openListingById(listingId));
      return;
    }
    if (ad.vendorId.isNotEmpty) {
      _openStore(ad.vendorId);
      return;
    }
    _showMessage('${ad.shopName}: ${ad.title}');
  }

  Future<void> _openEventAd(String eventId) async {
    final client = widget.client;
    if (client == null) return;
    try {
      final event = await EventsService(client: client).eventById(eventId);
      if (!mounted) return;
      if (event == null) {
        _showMessage('This event is no longer available.');
        return;
      }
      await Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (_) => EventDetailPage(
            client: client,
            event: event,
            onSignInRequired: _promptSignIn,
          ),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      _showMessage(
        userFacingError(
          error,
          fallback: 'Could not open this event. Please try again.',
        ),
      );
    }
  }

  void _subscribeToNotifications(String userId) {
    final client = widget.client;
    if (client == null) return;
    unawaited(_notificationSubscription?.cancel());
    _notificationSubscription = client
        .from('notifications')
        .stream(primaryKey: ['id'])
        .eq('recipient_id', userId)
        .listen((rows) {
          if (!mounted) return;
          final unread = rows.where((row) => row['read_at'] == null);
          final unreadByConversation = <String, int>{};
          for (final notification in unread) {
            if (notification['kind'] != 'new_message') continue;
            final conversationId = notification['conversation_id'] as String?;
            if (conversationId == null) continue;
            unreadByConversation.update(
              conversationId,
              (count) => count + 1,
              ifAbsent: () => 1,
            );
          }
          setState(() {
            _unreadNotifications = unread.length;
            _unreadByConversation
              ..clear()
              ..addAll(unreadByConversation);
            _unreadMessages =
                unreadByConversation.values.fold<int>(0, (a, b) => a + b) +
                _unreadOfficialMessages;
          });
          unawaited(_persistUnread(unread.length));
        });
    unawaited(_chatMessageSubscription?.cancel());
    _chatMessageSubscription = client
        .from('messages')
        .stream(primaryKey: ['id'])
        .order('created_at', ascending: false)
        .limit(500)
        .listen(
          (messages) {
            if (!mounted || client.auth.currentUser?.id != userId) return;
            final revision = ++_chatSnapshotRevision;
            unawaited(_refreshLatestChatMessages(userId, messages, revision));
          },
          onError: (Object error, StackTrace stackTrace) {
            if (isNetworkError(error)) return;
            if (mounted && client.auth.currentUser?.id == userId) {
              _showMessage(
                userFacingError(
                  error,
                  fallback: 'Could not refresh chat previews.',
                ),
              );
            }
          },
        );
    unawaited(_officialMessageSubscription?.cancel());
    unawaited(_refreshOfficialUnread(userId));
    _officialMessageSubscription = client
        .from('campy_official_messages')
        .stream(primaryKey: ['id'])
        .order('created_at', ascending: false)
        .limit(1)
        .listen(
          (_) => unawaited(_refreshOfficialUnread(userId)),
          onError: (Object error, StackTrace stackTrace) {
            // Realtime streams reconnect on their own; never spam offline toasts.
            if (isNetworkError(error)) return;
            if (mounted && client.auth.currentUser?.id == userId) {
              _showMessage(
                userFacingError(
                  error,
                  fallback: 'Could not refresh Campy Official unread messages.',
                ),
              );
            }
          },
        );
  }

  Future<void> _refreshLatestChatMessages(
    String userId,
    List<Map<String, dynamic>> messages,
    int revision,
  ) async {
    final messageIds = messages
        .map((message) => message['id']?.toString())
        .whereType<String>()
        .toSet()
        .toList(growable: false);
    final hiddenIds = <String>{};
    final client = widget.client;
    if (client == null) return;
    if (messageIds.isNotEmpty) {
      try {
        final rows = await client
            .from('chat_message_hidden_for_users')
            .select('message_id')
            .eq('user_id', userId)
            .order('created_at', ascending: false)
            .limit(2000);
        hiddenIds.addAll(
          rows.map((row) => row['message_id'] as String).whereType<String>(),
        );
      } catch (error) {
        final missingMigration =
            error is PostgrestException &&
            (error.code == '42P01' || error.code == 'PGRST205');
        if (missingMigration) {
          debugPrint('Chat controls migration is not available yet: $error');
        } else if (mounted && client.auth.currentUser?.id == userId) {
          _showMessage(
            userFacingError(
              error,
              fallback: 'Could not refresh chat previews.',
            ),
          );
        }
      }
    }
    hiddenIds.addAll(_hiddenChatMessageIds);
    if (!mounted ||
        client.auth.currentUser?.id != userId ||
        revision != _chatSnapshotRevision) {
      return;
    }
    final latest = <String, Map<String, dynamic>>{};
    for (final message in messages) {
      final conversationId = message['conversation_id'] as String?;
      if (conversationId != null &&
          !hiddenIds.contains(message['id']?.toString())) {
        latest.putIfAbsent(conversationId, () => message);
      }
    }
    setState(() {
      _hiddenChatMessageIds.addAll(hiddenIds);
      _latestChatMessages
        ..clear()
        ..addAll(latest);
    });
  }

  void _rememberHiddenChatMessage(String conversationId, String messageId) {
    if (!mounted) return;
    final latest = _latestChatMessages[conversationId];
    final updatedThreads = _cachedChatThreads
        .map((thread) {
          if (thread['id'] == conversationId && latest?['id'] == messageId) {
            return {
              ...thread,
              'last_message_preview': 'Message deleted for you',
              'hidden_last_message_id': messageId,
            };
          }
          return thread;
        })
        .toList(growable: false);
    final userId = widget.client?.auth.currentUser?.id;
    setState(() {
      _hiddenChatMessageIds.add(messageId);
      _cachedChatThreads = updatedThreads;
    });
    if (userId != null) {
      unawaited(ChatOfflineCache.writeThreads(userId, updatedThreads));
    }
  }

  Future<void> _refreshOfficialUnread(String userId) async {
    final client = widget.client;
    if (client == null || client.auth.currentUser?.id != userId) return;
    try {
      if (_officialInboxOpen) {
        await client.rpc('mark_campy_official_read');
        if (!mounted || client.auth.currentUser?.id != userId) return;
        setState(() {
          _unreadOfficialMessages = 0;
          _unreadMessages = _unreadByConversation.values.fold<int>(
            0,
            (a, b) => a + b,
          );
        });
        return;
      }
      final result = await client.rpc('campy_official_unread_count');
      if (!mounted || client.auth.currentUser?.id != userId) return;
      final count = (result as num).toInt();
      setState(() {
        _unreadOfficialMessages = count;
        _unreadMessages =
            _unreadByConversation.values.fold<int>(0, (a, b) => a + b) + count;
      });
    } on PostgrestException catch (error) {
      if (isNetworkError(error)) return;
      debugPrint('Could not refresh Campy Official unread count: $error');
    } catch (error) {
      if (isNetworkError(error)) return;
      debugPrint('Could not refresh Campy Official unread messages: $error');
    }
  }

  List<_Listing> get _visibleListings {
    final query = _searchController.text.trim().toLowerCase();
    final matched = _listings.where((listing) {
      final categoryMatches =
          _selectedCategory == 'All' ||
          _selectedCategory == 'Events' ||
          (_selectedCategory == 'Free giveaways'
              ? listing.isFree
              : _selectedCategory == 'Rent'
              ? listing.isRent
              : listing.category == _selectedCategory);
      final priceMatches = switch (_priceFilter) {
        'Under max' =>
          !listing.isComplimentary &&
              listing.promotionalPriceUgx <= _maximumPrice.round(),
        _ => true,
      };
      final queryMatches =
          query.isEmpty ||
          '${listing.title} ${listing.category}'.toLowerCase().contains(query);
      return categoryMatches && priceMatches && queryMatches;
    }).toList();
    final arranged = _arrangeFeed(matched);
    if (query.isEmpty) return arranged;
    // Products from a store whose name matches the search float to the top so
    // searching "campus tech" surfaces that store's items first.
    final storeOwners = {
      for (final shop in _matchingShops)
        if (shop.ownerId.isNotEmpty) shop.ownerId,
    };
    if (storeOwners.isEmpty) return arranged;
    final fromStores = <_Listing>[];
    final rest = <_Listing>[];
    for (final listing in arranged) {
      final isStoreProduct =
          listing.sellerId != null && storeOwners.contains(listing.sellerId);
      (isStoreProduct ? fromStores : rest).add(listing);
    }
    return [...fromStores, ...rest];
  }

  /// Stores whose name or blurb matches the current search text. Empty when
  /// there is no query, so the store rail keeps its normal spot on the home
  /// page until the member actually searches.
  List<VendorShop> get _matchingShops {
    final query = _searchController.text.trim().toLowerCase();
    if (query.isEmpty) return const [];
    return [
      for (final shop in _shops)
        if ('${shop.name} ${shop.about}'.toLowerCase().contains(query)) shop,
    ];
  }

  /// Loads the campus stores once so a search can list them above listings.
  Future<void> _loadShops() async {
    final client = widget.client;
    if (client == null) return;
    try {
      final shops = await VendorService(client: client).featuredShops();
      final sorted = [...shops]
        ..sort((a, b) {
          final ratingCompare = b.ratingAvg.compareTo(a.ratingAvg);
          if (ratingCompare != 0) return ratingCompare;
          final countCompare = b.ratingCount.compareTo(a.ratingCount);
          if (countCompare != 0) return countCompare;
          if (a.isVerified != b.isVerified) return a.isVerified ? -1 : 1;
          return a.name.compareTo(b.name);
        });
      if (!mounted) return;
      setState(() => _shops = sorted);
    } catch (_) {
      // The rail still loads its own copy; search simply shows no stores.
    }
  }

  /// Campus proximity leads the feed; ratings break distance ties.
  List<_Listing> _arrangeFeed(List<_Listing> listings) {
    final origin = _myUniversityCenter;
    final myId = _myUniversityId;
    final originalOrder = {
      for (var index = 0; index < listings.length; index++)
        listings[index].id: index,
    };

    const nearbyKm = 35.0;
    final distance = const Distance();
    double? kmOf(_Listing listing) {
      if (listing.universityId != null && listing.universityId == myId) {
        return 0;
      }
      final campus = listing.universityId == null
          ? null
          : _campusCenters[listing.universityId!];
      if (origin == null || campus == null) return null;
      return distance.as(LengthUnit.Kilometer, origin, campus);
    }

    final ranked = [...listings]
      ..sort(
        (a, b) => compareCampusFeedListings(
          leftDistanceKm: kmOf(a),
          rightDistanceKm: kmOf(b),
          leftRatingCount: a.ratingCount,
          rightRatingCount: b.ratingCount,
          leftRatingAverage: a.ratingAvg,
          rightRatingAverage: b.ratingAvg,
          leftOriginalOrder: originalOrder[a.id]!,
          rightOriginalOrder: originalOrder[b.id]!,
        ),
      );

    if (_campusFilter != 'Nearby campuses' ||
        (origin == null && myId == null)) {
      return ranked;
    }
    return ranked.where((listing) {
      final km = kmOf(listing);
      return km != null && km <= nearbyKm;
    }).toList();
  }

  Future<void> _loadListings() async {
    final client = widget.client;
    if (client == null) return;
    if (mounted && !_isLoadingListings) {
      setState(() => _isLoadingListings = true);
    }
    try {
      final categories = await client.from('categories').select('id,name,slug');
      final categoryNames = {
        for (final row in categories)
          row['id'] as String: row['name'] as String,
      };
      final categorySlugs = {
        for (final row in categories)
          if (row['slug'] != null) row['id'] as String: row['slug'] as String,
      };
      final rows = await client
          .from('listings')
          .select(
            'id,title,description,price,promo_discount_percent,is_free,is_rent,item_condition,pickup_location,quantity_available,category_id,place_position,place_note,seller_id,university_id,rating_avg,rating_count,places(name),listing_photos(storage_path,sort_order),payment_timing,item_format,digital_file_path,digital_file_name',
          )
          .eq('status', 'active')
          .gt('quantity_available', 0)
          .order('created_at', ascending: false);
      final centers = <String, LatLng>{};
      try {
        final campusRows = await client
            .from('universities')
            .select('id,latitude,longitude');
        for (final campus in campusRows) {
          final lat = (campus['latitude'] as num?)?.toDouble();
          final lng = (campus['longitude'] as num?)?.toDouble();
          final id = campus['id'] as String?;
          if (id != null && lat != null && lng != null) {
            centers[id] = LatLng(lat, lng);
          }
        }
      } catch (_) {
        // Campus pins are only used to rank the feed. Listings still load.
      }
      final sellerNames = await _fetchSellerNames(
        rows.map((row) => row['seller_id'] as String?).whereType<String>(),
      );
      if (!mounted) return;
      setState(() {
        _isLoadingListings = false;
        _campusCenters
          ..clear()
          ..addAll(centers);
        _listings
          ..clear()
          ..addAll(
            rows.map(
              (row) => _listingFromRow(
                row,
                categoryNames: categoryNames,
                categorySlugs: categorySlugs,
                sellerNames: sellerNames,
              ),
            ),
          );
      });
      unawaited(_saveFeedCache());
      _maybeOpenPendingDeepLink();
    } on PostgrestException catch (error) {
      if (mounted) {
        setState(() => _isLoadingListings = false);
        _showMessage(error.message);
      }
    } catch (_) {
      if (mounted) {
        setState(() => _isLoadingListings = false);
        _showMessage('Could not load listings. Pull to retry.');
      }
    }
  }

  /// Loads the open requests shown on the Wanted tab.
  Future<void> _loadWantedPosts() async {
    final client = widget.client;
    if (client == null) return;
    if (mounted && !_isLoadingWanted) {
      setState(() => _isLoadingWanted = true);
    }
    try {
      final categories = await client.from('categories').select('id,name,slug');
      final categoryNames = {
        for (final row in categories)
          row['id'] as String: row['name'] as String,
      };
      final categorySlugs = {
        for (final row in categories)
          if (row['slug'] != null) row['id'] as String: row['slug'] as String,
      };
      final rows = await client
          .from('wanted_posts')
          .select(
            'id,title,description,budget_min,budget_max,category_id,user_id,university_id,place_id,place_position,place_note,status,post_type,share_count,created_at,places(name)',
          )
          .eq('status', 'open')
          .order('created_at', ascending: false)
          .limit(120);
      final authorIds = rows
          .map((row) => row['user_id'] as String?)
          .whereType<String>()
          .toSet()
          .toList();
      final authorById = <String, Map<String, dynamic>>{};
      if (authorIds.isNotEmpty) {
        try {
          final authors = await client
              .from('public_profiles')
              .select('id,name,username,photo_url,is_verified')
              .inFilter('id', authorIds);
          for (final author in authors) {
            final id = author['id'] as String?;
            if (id != null) authorById[id] = author;
          }
        } catch (_) {
          // Names are optional. The requests themselves still load.
        }
      }
      // Social counters. Optional: a database without the social migration
      // simply shows zeroes instead of failing the whole page.
      final postIds = rows
          .map((row) => row['id'] as String?)
          .whereType<String>()
          .toList();
      final myId = client.auth.currentUser?.id;
      final applicationCounts = <String, int>{};
      final selectedCounts = <String, int>{};
      final peopleNeededById = <String, int>{};
      final appliedByMeIds = <String>{};
      final ownedGigIds = <String>{};
      final likeCounts = <String, int>{};
      final commentCounts = <String, int>{};
      final likedIds = <String>{};
      if (postIds.isNotEmpty) {
        try {
          final gigIds = rows
              .where((row) => row['post_type'] == 'gig')
              .map((row) => row['id'] as String?)
              .whereType<String>()
              .toList();
          if (gigIds.isNotEmpty) {
            final summaries = await client.rpc(
              'gig_application_summaries',
              params: {'p_gig_post_ids': gigIds},
            );
            if (summaries is Map) {
              for (final entry in summaries.entries) {
                final gigId = entry.key.toString();
                final summary = entry.value;
                if (summary is! Map) continue;
                final count = summary['application_count'];
                final selected = summary['selected_count'];
                final peopleNeeded = summary['people_needed'];
                if (count is num) applicationCounts[gigId] = count.toInt();
                if (selected is num) {
                  selectedCounts[gigId] = selected.toInt();
                }
                if (peopleNeeded is num) {
                  peopleNeededById[gigId] = peopleNeeded.toInt();
                }
                if (summary['applied_by_me'] == true) {
                  appliedByMeIds.add(gigId);
                }
                if (summary['is_owner'] == true) ownedGigIds.add(gigId);
              }
            }
            for (final row in rows) {
              if (row['post_type'] == 'gig' && row['user_id'] == myId) {
                ownedGigIds.add(row['id'] as String);
              }
            }
          }
          final likes = await client
              .from('wanted_post_likes')
              .select('post_id,user_id')
              .inFilter('post_id', postIds);
          for (final like in likes) {
            final postId = like['post_id'] as String?;
            if (postId == null) continue;
            likeCounts[postId] = (likeCounts[postId] ?? 0) + 1;
            if (myId != null && like['user_id'] == myId) likedIds.add(postId);
          }
          final comments = await client
              .from('wanted_post_comments')
              .select('post_id')
              .inFilter('post_id', postIds);
          for (final comment in comments) {
            final postId = comment['post_id'] as String?;
            if (postId == null) continue;
            commentCounts[postId] = (commentCounts[postId] ?? 0) + 1;
          }
        } catch (_) {
          // Counters are cosmetic; show the posts anyway.
        }
      }
      if (!mounted) return;
      setState(() {
        _isLoadingWanted = false;
        _wantedPosts
          ..clear()
          ..addAll(
            rows.map((row) {
              final postId = row['id'] as String?;
              return _wantedFromRow(
                row,
                categoryNames: categoryNames,
                categorySlugs: categorySlugs,
                authorById: authorById,
                likeCounts: likeCounts,
                commentCounts: commentCounts,
                likedIds: likedIds,
                applicationCount: postId == null
                    ? 0
                    : applicationCounts[postId] ?? 0,
                selectedCount: postId == null ? 0 : selectedCounts[postId] ?? 0,
                peopleNeeded: postId == null
                    ? 1
                    : peopleNeededById[postId] ?? 1,
                appliedByMe: postId != null && appliedByMeIds.contains(postId),
                isGigOwner: postId != null && ownedGigIds.contains(postId),
              );
            }),
          );
      });
      unawaited(_saveWantedCache());
    } on PostgrestException catch (error) {
      if (mounted) {
        setState(() => _isLoadingWanted = false);
        _showMessage(error.message);
      }
      unawaited(_loadCachedWanted());
    } catch (_) {
      if (mounted) {
        setState(() => _isLoadingWanted = false);
        _showMessage('Could not load requests. Pull to retry.');
      }
      unawaited(_loadCachedWanted());
    }
  }

  /// Persists the visible wants/gigs so they survive a cold, offline start.
  Future<void> _saveWantedCache() async {
    try {
      await OfflineCache.put(OfflineCacheKeys.wantedPosts, [
        for (final post in _wantedPosts.take(60)) post.toCacheJson(),
      ]);
    } catch (_) {
      // Caching is best-effort.
    }
  }

  /// Fills the Wanted tab from the cache when the network is unavailable.
  Future<void> _loadCachedWanted() async {
    if (!mounted || _wantedPosts.isNotEmpty) return;
    try {
      final raw = OfflineCache.read(OfflineCacheKeys.wantedPosts);
      if (raw is! List) return;
      final cached = [
        for (final entry in raw)
          if (entry is Map)
            _WantedPost.fromCacheJson(entry.cast<String, dynamic>()),
      ].where((post) => post.id.isNotEmpty).toList();
      if (!mounted || cached.isEmpty || _wantedPosts.isNotEmpty) return;
      setState(() => _wantedPosts.addAll(cached));
    } catch (_) {
      // A corrupt cache is not worth surfacing.
    }
  }

  _WantedPost _wantedFromRow(
    Map<String, dynamic> row, {
    required Map<String, String> categoryNames,
    Map<String, String> categorySlugs = const {},
    required Map<String, Map<String, dynamic>> authorById,
    Map<String, int> likeCounts = const {},
    Map<String, int> commentCounts = const {},
    Set<String> likedIds = const {},
    int applicationCount = 0,
    int selectedCount = 0,
    int peopleNeeded = 1,
    bool appliedByMe = false,
    bool isGigOwner = false,
  }) {
    final categoryId = row['category_id'] as String?;
    final slug = categoryId == null ? null : categorySlugs[categoryId];
    final min = (row['budget_min'] as num?)?.round();
    final max = (row['budget_max'] as num?)?.round();
    final String budget;
    if (min != null && max != null && min != max) {
      budget = 'UGX ${_formatUgx(min)} – ${_formatUgx(max)}';
    } else if (max != null) {
      budget = 'Up to UGX ${_formatUgx(max)}';
    } else if (min != null) {
      budget = 'From UGX ${_formatUgx(min)}';
    } else {
      budget = 'Budget on request';
    }
    final authorId = row['user_id'] as String? ?? '';
    final author = authorById[authorId];
    final placePosition = (row['place_position'] as String?)?.trim();
    final placeNote = (row['place_note'] as String?)?.trim();
    final place = row['places'];
    final placeName = place is Map ? place['name'] as String? : null;
    final placeLabel =
        [
          if (placeName != null && placeName.trim().isNotEmpty)
            placeName.trim(),
          if (placePosition != null &&
              placePosition.isNotEmpty &&
              placePosition != 'at')
            placePositionLabel(placePosition),
          if (placeNote != null && placeNote.isNotEmpty) placeNote.trim(),
        ].isEmpty
        ? null
        : [
            if (placeName != null && placeName.trim().isNotEmpty)
              placeName.trim(),
            if (placePosition != null &&
                placePosition.isNotEmpty &&
                placePosition != 'at')
              placePositionLabel(placePosition),
            if (placeNote != null && placeNote.isNotEmpty) placeNote.trim(),
          ].join(' · ');
    final photoPath = author?['photo_url'] as String?;
    final postId = row['id'] as String;
    return _WantedPost(
      id: postId,
      title: row['title'] as String? ?? 'Request',
      category:
          _categoryDisplayBySlug[slug] ?? categoryNames[categoryId] ?? 'Other',
      budget: budget,
      description: row['description'] as String? ?? '',
      authorId: authorId,
      authorName: author?['name'] as String?,
      authorUsername: author?['username'] as String?,
      authorVerified: author?['is_verified'] as bool? ?? false,
      authorPhotoUrl: (photoPath == null || photoPath.isEmpty)
          ? null
          : _storage.publicUrl(photoPath),
      placeLabel: placeLabel,
      createdAt: DateTime.tryParse(row['created_at'] as String? ?? ''),
      postType: row['post_type'] as String? ?? 'wanted',
      applicationCount: applicationCount,
      selectedCount: selectedCount,
      peopleNeeded: peopleNeeded,
      appliedByMe: appliedByMe,
      isGigOwner: isGigOwner,
      likeCount: likeCounts[postId] ?? 0,
      commentCount: commentCounts[postId] ?? 0,
      shareCount: (row['share_count'] as num?)?.toInt() ?? 0,
      liked: likedIds.contains(postId),
    );
  }

  /// Looks up display names for listing sellers via the public view, which is
  /// the only profile surface visible to other members.
  Future<Map<String, String>> _fetchSellerNames(Iterable<String> ids) async {
    final client = widget.client;
    final unique = ids.toSet().toList();
    if (client == null || unique.isEmpty) return const {};
    try {
      final rows = await client
          .from('public_profiles')
          .select('id,name')
          .inFilter('id', unique);
      return {
        for (final row in rows)
          row['id'] as String: (row['name'] as String?) ?? 'Campus member',
      };
    } catch (_) {
      return const {};
    }
  }

  _Listing _listingFromRow(
    Map<String, dynamic> row, {
    required Map<String, String> categoryNames,
    Map<String, String> categorySlugs = const {},
    Map<String, String> sellerNames = const {},
  }) {
    final categoryId = row['category_id'] as String?;
    final place = row['places'];
    final placeName = place is Map ? (place['name'] as String?) : null;
    final photos = row['listing_photos'];
    final photoPaths = <String>[];
    if (photos is List) {
      final ordered = photos.whereType<Map>().toList()
        ..sort(
          (a, b) => ((a['sort_order'] as num?)?.toInt() ?? 0).compareTo(
            (b['sort_order'] as num?)?.toInt() ?? 0,
          ),
        );
      for (final photo in ordered) {
        final path = photo['storage_path'] as String?;
        if (path != null && path.isNotEmpty) photoPaths.add(path);
      }
    }
    final slug = categoryId == null ? null : categorySlugs[categoryId];
    final sellerId = row['seller_id'] as String?;
    final client = widget.client;
    return _Listing(
      id: row['id'] as String,
      title: row['title'] as String? ?? '',
      category:
          _categoryDisplayBySlug[slug] ?? categoryNames[categoryId] ?? 'Other',
      priceUgx: (row['price'] as num?)?.round() ?? 0,
      promoDiscountPercent: (row['promo_discount_percent'] as num?)?.toInt(),
      isFree: row['is_free'] as bool? ?? false,
      isRent: row['is_rent'] as bool? ?? false,
      quantityAvailable: (row['quantity_available'] as num?)?.toInt() ?? 1,
      location: row['pickup_location'] as String? ?? 'Campus pickup',
      condition: row['item_condition'] as String? ?? 'good',
      description: row['description'] as String? ?? '',
      photoUrls: [
        if (client != null)
          for (final path in photoPaths)
            client.storage.from(StorageService.bucket).getPublicUrl(path),
      ],
      placeName: placeName,
      placePosition: row['place_position'] as String?,
      placeNote: row['place_note'] as String?,
      sellerId: sellerId,
      sellerName: sellerId == null ? null : sellerNames[sellerId],
      universityId: row['university_id'] as String?,
      allowPayOnDelivery: row['payment_timing'] == 'on_delivery',
      bookFormat: row['item_format'] as String?,
      digitalFilePath: row['digital_file_path'] as String?,
      digitalFileName: row['digital_file_name'] as String?,
      ratingAvg: (row['rating_avg'] as num?)?.toDouble() ?? 0,
      ratingCount: (row['rating_count'] as num?)?.toInt() ?? 0,
    );
  }

  Future<void> _requestPurchase(_Listing listing, int quantity) async {
    final client = widget.client;
    if (client == null) {
      _showMessage('Sign-in configuration is missing from this build.');
      return;
    }
    if (client.auth.currentUser == null) {
      // Guests can browse freely, but placing an order needs an account.
      Navigator.of(context).pop();
      unawaited(_promptSignIn());
      return;
    }
    if (listing.sellerId == client.auth.currentUser!.id) {
      _showMessage('This is your product.', isError: true);
      return;
    }
    final total = listing.isComplimentary
        ? 0
        : listing.promotionalPriceUgx * quantity;
    // Pay-on-delivery listings are never charged up front: the order is sent
    // to the seller, who approves it, and a chat opens so they can arrange
    // hand-off and payment.
    final payOnDelivery = listing.allowPayOnDelivery && total > 0;
    try {
      if (total <= 0 || payOnDelivery) {
        await client.rpc(
          'create_purchase_request',
          params: {'p_listing_id': listing.id, 'p_quantity': quantity},
        );
      } else {
        final selection = await showPaymentMethodSheet(
          context,
          client: client,
          amountUgx: total,
          title: listing.title,
        );
        if (selection == null || !mounted) return;
        final payments = PaymentsService(client: client);
        if (selection.method == PaymentMethod.wallet) {
          final ready = await ensureWalletPin(context, client: client);
          if (!ready || !mounted) return;
          final pin = await promptWalletPin(
            context,
            client: client,
            purpose: listing.category == 'Tutoring'
                ? 'Pay your tutor'
                : 'Pay for ${listing.title}',
            amountUgx: total,
          );
          if (pin == null || !mounted) return;
          await payments.payListingWithWallet(
            listingId: listing.id,
            quantity: quantity,
            pin: pin,
          );
        } else {
          await payments.payListingWithMomo(
            listingId: listing.id,
            quantity: quantity,
            phone: selection.phone,
            reference: createPaymentReference(),
            amountUgx: total,
          );
        }
      }
      if (mounted) {
        if (payOnDelivery) {
          _showMessage('Order requested — pay the seller when you collect it.');
        } else {
          Navigator.of(context).pop();
          _showMessage(
            total <= 0
                ? 'Request sent. The seller has been notified.'
                : 'Payment received. The seller has been notified.',
          );
        }
        await _loadListings();
      }
      if (payOnDelivery && mounted) {
        final sellerId = listing.sellerId;
        if (sellerId != null && sellerId.isNotEmpty) {
          // Opens (or starts) the chat with the seller; this also dismisses
          // the purchase sheet.
          await _startDirectConversation(
            sellerId,
            listing.sellerName ?? 'the seller',
          );
        }
      }
    } on PaymentPendingException catch (error) {
      if (mounted) _showMessage(error.message, isError: true);
    } on PaymentDeclinedException catch (error) {
      if (mounted) _showMessage(error.message, isError: true);
    } on PostgrestException catch (error) {
      if (mounted) _showMessage(error.message);
    } catch (_) {
      if (mounted) _showMessage('Could not place the order. Please try again.');
    }
  }

  Future<bool> _createListing(_ListingDraft draft) async {
    final client = widget.client;
    final user = client?.auth.currentUser;
    if (client == null || user == null) {
      _showMessage('Sign in to publish your listing.');
      return false;
    }
    try {
      final profile = await client
          .from('profiles')
          .select('university_id')
          .eq('id', user.id)
          .maybeSingle();
      final category = await client
          .from('categories')
          .select('id')
          .eq('slug', _categorySlugs[draft.category] ?? 'other')
          .maybeSingle();
      final listingId =
          await client.rpc(
                'create_listing',
                params: {
                  'p_university_id': profile?['university_id'],
                  'p_category_id': category?['id'],
                  'p_title': draft.title,
                  'p_description': draft.description,
                  'p_price': draft.priceUgx,
                  'p_is_free': draft.isFree,
                  'p_is_negotiable': draft.isNegotiable,
                  'p_item_condition': draft.condition,
                  'p_pickup_location': draft.pickupLocation,
                  'p_pickup_latitude': null,
                  'p_pickup_longitude': null,
                  'p_pickup_place_id': null,
                  'p_quantity': draft.quantity,
                  'p_place_id': draft.placeId,
                  'p_place_position': draft.placePosition,
                  'p_place_note': draft.placeNote,
                  'p_tutor_course': draft.tutorCourse,
                  'p_is_rent': draft.isRent,
                  'p_payment_timing': draft.paymentTiming,
                  'p_item_format': draft.itemFormat,
                },
              )
              as String?;
      if (listingId != null && draft.photos.isNotEmpty) {
        await _uploadListingPhotos(client, user.id, listingId, draft.photos);
      }
      if (listingId != null &&
          draft.digitalFileBytes != null &&
          (draft.digitalFileName ?? '').isNotEmpty) {
        await _uploadListingDigitalFile(
          client,
          user.id,
          listingId,
          draft.digitalFileBytes!,
          draft.digitalFileName!,
        );
      }
      if (draft.placeId != null) unawaited(_recordPlaceUse(draft.placeId!));
      await _loadListings();
      if (mounted) _showMessage('Your listing is live.');
      return true;
    } on PostgrestException catch (error) {
      if (mounted) _showMessage(error.message);
    } catch (_) {
      if (mounted) {
        _showMessage('Could not publish the listing. Please try again.');
      }
    }
    return false;
  }

  Future<void> _createWantedPost(_ListingDraft draft) async {
    final client = widget.client;
    final user = client?.auth.currentUser;
    if (client == null || user == null) {
      _showMessage('Sign in to post a request.');
      return;
    }
    try {
      final category = await client
          .from('categories')
          .select('id')
          .eq('slug', _categorySlugs[draft.category] ?? 'other')
          .maybeSingle();
      await client.rpc(
        'create_wanted_post',
        params: {
          'p_university_id': _myUniversityId,
          'p_category_id': category?['id'],
          'p_title': draft.title,
          'p_description': draft.description,
          'p_budget_min': null,
          'p_budget_max': draft.isFree ? null : draft.priceUgx,
          'p_place_id': draft.placeId,
          'p_place_position': draft.placePosition,
          'p_place_note': draft.placeNote,
          'p_post_type': draft.postType,
          'p_gig_people_needed': draft.gigPeopleNeeded,
        },
      );
      if (draft.placeId != null) unawaited(_recordPlaceUse(draft.placeId!));
      unawaited(_loadWantedPosts());
      if (mounted) {
        _showMessage(
          draft.postType == 'gig'
              ? 'Your gig is live.'
              : 'Your request is live.',
        );
      }
    } on PostgrestException catch (error) {
      if (mounted) _showMessage(error.message);
    } catch (_) {
      if (mounted) {
        _showMessage('Could not post the request. Please try again.');
      }
    }
  }

  Future<void> _recordPlaceUse(String placeId) async {
    try {
      await _places.recordPlaceUse(placeId);
    } catch (_) {
      // Usage tracking is best-effort.
    }
  }

  /// Uploads the picked photos and records them against the new listing.
  /// A photo that fails to upload is skipped rather than losing the listing.
  Future<void> _uploadListingPhotos(
    SupabaseClient client,
    String userId,
    String listingId,
    List<Uint8List> photos,
  ) async {
    for (var index = 0; index < photos.length && index < 8; index++) {
      try {
        final path = _storage.buildPath(
          userId: userId,
          folder: 'listings/$listingId',
          name: '${index}_${DateTime.now().millisecondsSinceEpoch}.jpg',
        );
        await _storage.upload(
          path: path,
          bytes: photos[index],
          contentType: 'image/jpeg',
        );
        await client.from('listing_photos').insert({
          'listing_id': listingId,
          'storage_path': path,
          'sort_order': index,
        });
      } catch (_) {
        // Skip this photo and continue with the rest.
      }
    }
  }

  /// Uploads a soft-copy book file and records its path on the listing so a
  /// paying buyer can download it later. Failures never block publishing.
  Future<void> _uploadListingDigitalFile(
    SupabaseClient client,
    String userId,
    String listingId,
    Uint8List bytes,
    String fileName,
  ) async {
    try {
      final safeName = fileName.replaceAll(RegExp(r'[^\w.\-]'), '_');
      final path = _storage.buildPath(
        userId: userId,
        folder: 'digital/$listingId',
        name: '${DateTime.now().millisecondsSinceEpoch}_$safeName',
      );
      final contentType = safeName.toLowerCase().endsWith('.pdf')
          ? 'application/pdf'
          : 'application/octet-stream';
      await _storage.upload(path: path, bytes: bytes, contentType: contentType);
      await client.rpc(
        'set_listing_digital_file',
        params: {'p_listing_id': listingId, 'p_path': path, 'p_name': fileName},
      );
    } catch (_) {
      // The listing is still published as a soft copy without the file; the
      // seller can re-attach it by editing, so this stays silent.
    }
  }

  Future<void> _openPurchaseSheet(_Listing listing) async {
    // Resolve the seller's public store, when they have one, so the details
    // view can offer a "View store" shortcut.
    String? shopId;
    final client = widget.client;
    if (client != null && (listing.sellerId ?? '').isNotEmpty) {
      try {
        shopId = await VendorService(
          client: client,
        ).shopIdForListing(listing.id);
      } catch (_) {
        shopId = null;
      }
    }
    if (!mounted) return;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      builder: (context) => _PurchaseSheet(
        listing: listing,
        client: widget.client,
        onConfirm: (quantity) => _requestPurchase(listing, quantity),
        onAddToCart: (quantity) => _addToCart(listing, quantity),
        onReviewsChanged: () {
          unawaited(_loadListings());
          unawaited(_loadShops());
        },
        onSendInChat: widget.client?.auth.currentUser == null
            ? null
            : () => _shareToChat(_listingShareText(listing)),
        onDownloadSoftCopy: listing.isDigital
            ? () => _downloadSoftCopy(listing)
            : null,
        onMessageSeller: listing.sellerId == null
            ? null
            : () => _startDirectConversation(
                listing.sellerId!,
                listing.sellerName ?? 'Seller',
              ),
        onViewStore: shopId == null
            ? null
            : () {
                Navigator.of(context).pop();
                _openStore(shopId!);
              },
      ),
    );
  }

  /// Opens a public vendor store.
  void _openStore(String shopId, {VendorShop? shop}) {
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => StorePage(
          shopId: shopId,
          initialShop: shop,
          onOpenListing: _openListingById,
          onMessageSeller: (sellerId, sellerName) =>
              _startDirectConversation(sellerId, sellerName),
        ),
      ),
    );
  }

  /// Opens the downloadable soft-copy file for [listing] from product details.
  ///
  /// A free book downloads for anyone. A paid book only downloads once the
  /// signed-in buyer has a paid order for that listing (wallet or mobile
  /// money), which is what "available after payment" means in practice.
  Future<void> _downloadSoftCopy(_Listing listing) async {
    final client = widget.client;
    final path = listing.digitalFilePath;
    if (client == null || path == null || path.isEmpty) {
      _showMessage('This download is unavailable right now.');
      return;
    }
    final user = client.auth.currentUser;
    if (!listing.isComplimentary) {
      if (user == null) {
        _showMessage('Sign in and place a paid order to download this book.');
        return;
      }
      final entitled = await _hasDigitalEntitlement(
        client,
        listing.id,
        user.id,
      );
      if (!mounted) return;
      if (!entitled) {
        _showMessage('Complete your payment to download this book.');
        return;
      }
    }
    try {
      // A short-lived signed URL keeps the stored path from being a permanent
      // public link.
      final url = await client.storage
          .from(StorageService.bucket)
          .createSignedUrl(path, 120);
      if (!mounted) return;
      final opened = await launchUrl(
        Uri.parse(url),
        mode: LaunchMode.externalApplication,
      );
      if (!opened && mounted) {
        _showMessage('Could not open the file. Please try again.');
      }
    } catch (_) {
      if (mounted) _showMessage('Could not open the file. Please try again.');
    }
  }

  /// True when [userId] has paid (or completed) an order for [listingId].
  Future<bool> _hasDigitalEntitlement(
    SupabaseClient client,
    String listingId,
    String userId,
  ) async {
    try {
      final row = await client
          .from('deals')
          .select('id,paid_at,status')
          .eq('listing_id', listingId)
          .eq('buyer_id', userId)
          .limit(1)
          .maybeSingle();
      if (row == null) return false;
      return row['paid_at'] != null || row['status'] == 'completed';
    } catch (_) {
      return false;
    }
  }

  /// Surfaces a short message through the app-wide top toast rather than a
  /// snackbar at the bottom of the screen.
  void _showMessage(String message, {bool? isError}) {
    showCampyToast(
      context,
      message,
      isError: isError ?? _looksLikeError(message),
    );
  }

  void _openNotifications() {
    final client = widget.client;
    if (client == null || client.auth.currentUser == null) {
      _showMessage('Sign in to receive Campy alerts.');
      return;
    }
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      builder: (context) => _NotificationInbox(
        client: client,
        onOpenListing: _openListingById,
        onOpenConversation: (conversationId) =>
            _openConversation(client, conversationId),
        onOpenOfficialChannel: (messageId) =>
            _openOfficialChannel(client, initialMessageId: messageId),
      ),
    );
  }

  void _openOrderRequests() {
    final client = widget.client;
    final userId = client?.auth.currentUser?.id;
    if (client == null || userId == null) {
      _showMessage('Sign in to view order requests.');
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _OrderRequestsPage(
          client: client,
          onOpenChat: (buyerId, buyerName) async {
            final conversationId = await _findDirectConversation(
              client,
              userId,
              buyerId,
            );
            if (conversationId != null && mounted) {
              _openConversation(client, conversationId);
            } else if (mounted) {
              await _startDirectConversation(buyerId, buyerName);
            }
          },
        ),
      ),
    );
  }

  /// Opens a listing referenced by an alert (e.g. a tutor or new-listing ping).
  Future<void> _openListingById(String listingId) async {
    final client = widget.client;
    if (client == null) return;
    try {
      final row = await client
          .from('listings')
          .select(
            'id,title,description,price,promo_discount_percent,is_free,is_rent,item_condition,pickup_location,quantity_available,category_id,place_position,place_note,seller_id,places(name),listing_photos(storage_path,sort_order),payment_timing,item_format,digital_file_path,digital_file_name',
          )
          .eq('id', listingId)
          .eq('status', 'active')
          .gt('quantity_available', 0)
          .maybeSingle();
      if (!mounted) return;
      if (row == null) {
        _showMessage('That listing is no longer available.');
        return;
      }
      final categories = await client.from('categories').select('id,name,slug');
      final categoryNames = {
        for (final category in categories)
          category['id'] as String: category['name'] as String,
      };
      final categorySlugs = {
        for (final category in categories)
          if (category['slug'] != null)
            category['id'] as String: category['slug'] as String,
      };
      final sellerNames = await _fetchSellerNames([
        if (row['seller_id'] != null) row['seller_id'] as String,
      ]);
      if (!mounted) return;
      _openPurchaseSheet(
        _listingFromRow(
          row,
          categoryNames: categoryNames,
          categorySlugs: categorySlugs,
          sellerNames: sellerNames,
        ),
      );
    } catch (error) {
      if (mounted) {
        _showMessage(
          userFacingError(error, fallback: 'Could not open the listing.'),
        );
      }
    }
  }

  /// Asks members to pick a Student or Vendor account on first sign-in
  /// (including Google). Skipped entirely when a type is already set.
  Future<void> _maybePromptAccountType() async {
    final client = widget.client;
    final user = client?.auth.currentUser;
    if (client == null || user == null || !mounted || _accountTypePrompting) {
      return;
    }
    _accountTypePrompting = true;
    try {
      final profile = await client
          .from('profiles')
          .select('account_type')
          .eq('id', user.id)
          .maybeSingle();
      if (!mounted) return;
      if (profile?['account_type'] != null) return;

      final choice = await showDialog<String>(
        context: context,
        barrierDismissible: false,
        builder: (context) => AlertDialog(
          title: const Text('How will you use Campy?'),
          content: const Text(
            'Choose an account type so we can tailor your experience. Students '
            'can buy, sell, post requests and offer tutoring. Vendors run '
            'campus shops on the vendor package.',
          ),
          actions: [
            OutlinedButton.icon(
              onPressed: () => Navigator.pop(context, 'student'),
              icon: const Icon(Icons.school_outlined),
              label: const Text('Student'),
            ),
            FilledButton.icon(
              onPressed: () => Navigator.pop(context, 'vendor'),
              icon: const Icon(Icons.storefront_outlined),
              label: const Text('Vendor'),
            ),
          ],
        ),
      );
      if (choice == null) return;
      await client.rpc('set_account_type', params: {'p_account_type': choice});
      if (mounted) {
        setState(() => _myAccountType = choice);
        unawaited(
          OfflineCache.put(OfflineCacheKeys.accountTypeFor(user.id), {
            'account_type': choice,
          }),
        );
        _showMessage(
          choice == 'vendor'
              ? 'Vendor account ready.'
              : 'Student account ready.',
        );
      }
    } on PostgrestException catch (error) {
      if (mounted) _showMessage(error.message);
    } catch (_) {
      // Best-effort: the prompt reappears on the next sign-in.
    } finally {
      _accountTypePrompting = false;
    }
  }

  /// Lets a signed-in member pick and upload a profile photo.
  Future<void> _changeProfilePhoto() async {
    final client = widget.client;
    final user = client?.auth.currentUser;
    if (client == null || user == null) {
      _showMessage('Sign in to add a profile photo.');
      return;
    }
    try {
      final picked = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        maxWidth: 800,
        maxHeight: 800,
        imageQuality: 85,
      );
      if (picked == null) return;
      final bytes = await picked.readAsBytes();
      if (!mounted) return;
      final path = _storage.buildPath(
        userId: user.id,
        folder: 'avatar',
        name: '${DateTime.now().millisecondsSinceEpoch}.jpg',
      );
      await _storage.upload(
        path: path,
        bytes: bytes,
        contentType: 'image/jpeg',
      );
      await client
          .from('profiles')
          .update({'photo_url': path})
          .eq('id', user.id);
      if (!mounted) return;
      setState(() => _myPhotoPath = path);
      _showMessage('Profile photo updated.');
    } on PostgrestException catch (error) {
      if (mounted) _showMessage(error.message);
    } catch (_) {
      if (mounted) {
        _showMessage('Could not update your photo. Please try again.');
      }
    }
  }

  /// Shows the member's avatar at full size.
  void _viewProfilePhoto() {
    final path = _myPhotoPath;
    if (path == null) return;
    showDialog<void>(
      context: context,
      barrierColor: Colors.black,
      builder: (context) => _PhotoViewer(
        photos: [_storage.publicUrl(path)],
        initialIndex: 0,
        title: 'Profile photo',
      ),
    );
  }

  /// Lets the member edit their public display name.
  Future<void> _editDisplayName() async {
    final client = widget.client;
    final user = client?.auth.currentUser;
    if (client == null || user == null) return;
    final controller = TextEditingController(text: _myName ?? '');
    final value = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Your name'),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLength: 40,
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(
            labelText: 'Name',
            hintText: 'e.g. Brian Kato',
            helperText: 'Your public display name on Campy.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text.trim()),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (value == null) return;
    if (value.isEmpty) {
      _showMessage('Please enter a username.');
      return;
    }
    try {
      await client.from('profiles').update({'name': value}).eq('id', user.id);
      if (!mounted) return;
      setState(() => _myName = value);
      _showMessage('Name updated.');
    } on PostgrestException catch (error) {
      if (mounted) _showMessage(error.message);
    } catch (_) {
      if (mounted) _showMessage('Could not update your username.');
    }
  }

  Future<void> _editUsername() async {
    final client = widget.client;
    final user = client?.auth.currentUser;
    if (client == null || user == null) return;
    final changedAt = _myUsernameChangedAt;
    if (changedAt != null) {
      final nextChange = changedAt.toLocal().add(const Duration(days: 30));
      if (DateTime.now().isBefore(nextChange)) {
        final days = nextChange.difference(DateTime.now()).inDays + 1;
        _showMessage('You can change your username in $days days.');
        return;
      }
    }

    final controller = TextEditingController(text: _myUsername ?? '');
    String? usernameError;
    final value = await showDialog<String>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Your username'),
          content: TextField(
            controller: controller,
            autofocus: true,
            maxLength: 24,
            textCapitalization: TextCapitalization.none,
            autocorrect: false,
            onChanged: (value) => setDialogState(
              () => usernameError = usernameValidationError(value),
            ),
            decoration: InputDecoration(
              labelText: 'Username',
              prefixText: '@',
              hintText: 'e.g. brian.kato',
              helperText: 'Lowercase letters, numbers, periods, underscores.',
              errorText: usernameError,
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                final value = normalizeUsername(controller.text);
                usernameError = usernameValidationError(value);
                if (usernameError != null) {
                  setDialogState(() {});
                  return;
                }
                Navigator.pop(context, value);
              },
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
    controller.dispose();
    if (value == null) return;
    final validationError = usernameValidationError(value);
    if (validationError != null) {
      _showMessage(validationError, isError: true);
      return;
    }
    if (value == _myUsername) return;
    try {
      final changedAtResult = await client.rpc(
        'set_my_username',
        params: {'p_username': value},
      );
      if (!mounted) return;
      setState(() {
        _myUsername = value;
        _myUsernameChangedAt =
            DateTime.tryParse(changedAtResult.toString()) ?? DateTime.now();
      });
      _showMessage('Username updated.');
    } on PostgrestException catch (error) {
      if (mounted) {
        _showMessage(
          userFacingError(error, fallback: 'Could not update your username.'),
          isError: true,
        );
      }
    } catch (_) {
      if (mounted) _showMessage('Could not update your username.');
    }
  }

  Future<void> _signInWithGoogle() async {
    final client = widget.client;
    if (client == null) {
      _showMessage('Sign-in configuration is missing from this build.');
      return;
    }
    try {
      await client.auth.signInWithOAuth(
        OAuthProvider.google,
        redirectTo: kIsWeb
            ? Uri.base.origin
            : 'com.campy.app.campy://login-callback/',
      );
    } on AuthException catch (error) {
      _showMessage(error.message);
    } catch (_) {
      _showMessage('Google sign-in could not be started. Please try again.');
    }
  }

  void _openEmailAuth({String? initialEmail}) {
    final client = widget.client;
    if (client == null) {
      _showMessage('Sign-in configuration is missing from this build.');
      return;
    }
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      builder: (context) =>
          _EmailAuthSheet(client: client, initialEmail: initialEmail),
    );
  }

  /// Invites a signed-out visitor to sign in before an action that needs an
  /// account (checking out, saving a university). Offers the same Google and
  /// email choices as the profile page.
  Future<void> _promptSignIn() async {
    if (widget.client == null) {
      _showMessage('Sign-in configuration is missing from this build.');
      return;
    }
    final useGoogle = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Text('Sign in to continue'),
        content: const Text(
          'Create a free Campy account or sign in to finish this step.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Not now'),
          ),
          OutlinedButton.icon(
            onPressed: () => Navigator.pop(context, false),
            icon: const Icon(Icons.mail_outline_rounded, size: 18),
            label: const Text('Email'),
          ),
          FilledButton.icon(
            onPressed: () => Navigator.pop(context, true),
            icon: const Icon(Icons.login_rounded, size: 18),
            label: const Text('Google'),
          ),
        ],
      ),
    );
    if (!mounted || useGoogle == null) return;
    if (useGoogle) {
      await _signInWithGoogle();
    } else {
      _openEmailAuth();
    }
  }

  void _openRegister() {
    final client = widget.client;
    if (client == null) {
      _showMessage('Sign-in configuration is missing from this build.');
      return;
    }
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(builder: (_) => RegisterPage(client: client)),
    );
  }

  /// Opens account settings: appearance (theme) and account switching.
  Future<void> _openAddAccount() async {
    final useGoogle = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Add another account'),
        content: const Text('Sign in with Google or use email and password.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancel'),
          ),
          OutlinedButton.icon(
            onPressed: () => Navigator.pop(dialogContext, false),
            icon: const Icon(Icons.mail_outline_rounded),
            label: const Text('Email'),
          ),
          FilledButton.icon(
            onPressed: () => Navigator.pop(dialogContext, true),
            icon: const Icon(Icons.login_rounded),
            label: const Text('Google'),
          ),
        ],
      ),
    );
    if (!mounted || useGoogle == null) return;
    if (useGoogle) {
      await _signInWithGoogle();
    } else {
      _openEmailAuth();
    }
  }

  /// Opens account settings: appearance (theme) and account switching.
  Future<void> _openAccountSettings() async {
    final user = widget.client?.auth.currentUser;
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => _AccountSettingsPage(
          themeMode: widget.themeMode,
          onThemeModeChanged: widget.onThemeModeChanged,
          currentUserId: user?.id,
          currentEmail: user?.email ?? '',
          unreadByAccount: _accountUnread,
          currentUnread: _unreadNotifications,
          loadAccounts: _savedAccounts,
          onSwitchAccount: _switchAccount,
          onAddAccount: () {
            Navigator.of(context).pop();
            unawaited(_openAddAccount());
          },
          onSignOut: _signOut,
        ),
      ),
    );
  }

  /// Signs out of the current account and offers sign-in for another one.
  Future<void> _switchAccount(String accountId, String email) async {
    final client = widget.client;
    if (client == null) return;
    try {
      final encoded = await _accountSessionsStorage.read(
        key: '$_accountSessionPrefix$accountId',
      );
      if (encoded != null && encoded.isNotEmpty) {
        final saved = jsonDecode(encoded);
        if (saved is Map && saved['refreshToken'] is String) {
          await client.auth.setSession(saved['refreshToken'] as String);
          if (!mounted) return;
          setState(() => _selectedTab = 4);
          Navigator.of(context).pop();
          _showMessage('Switched account.');
          return;
        }
      }
    } catch (_) {
      // A saved session may expire or be revoked; fall back to sign-in.
    }
    if (!mounted) return;
    final previousUserId = client.auth.currentUser?.id;
    if (previousUserId != null) {
      await CampyPush.unregisterToken(previousUserId);
    }
    await client.auth.signOut();
    if (!mounted) return;
    setState(() => _selectedTab = 4);
    Navigator.of(context).pop();
    _openEmailAuth(initialEmail: email);
  }

  Future<void> _signOut() async {
    final client = widget.client;
    final userId = client?.auth.currentUser?.id;
    if (client == null) return;
    if (userId != null) await CampyPush.unregisterToken(userId);
    await client.auth.signOut();
  }

  /// Opens the wallet: money earned across products, events, tutoring, rentals.
  void _openWallet() {
    final client = widget.client;
    if (client == null || client.auth.currentUser == null) {
      _showMessage('Sign in to see your wallet.');
      _openEmailAuth();
      return;
    }
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(builder: (_) => WalletPage(client: client)),
    );
  }

  Future<void> _refreshEventShortcutVisibility(String userId) async {
    final cachedTickets = await EventOfflineCache.readBuyerTickets(userId);
    final cachedEvents = await EventOfflineCache.readHostedEvents(userId);
    if (!mounted || widget.client?.auth.currentUser?.id != userId) return;
    setState(() {
      _hasMyTickets = cachedTickets.isNotEmpty;
      _hasHostedEvents = cachedEvents.isNotEmpty;
    });

    final client = widget.client;
    if (client == null) return;
    final service = EventsService(client: client);
    try {
      final tickets = await service.myTickets();
      if (mounted && client.auth.currentUser?.id == userId) {
        setState(() => _hasMyTickets = tickets.isNotEmpty);
      }
      unawaited(
        EventOfflineCache.writeBuyerTickets(userId, [
          for (final ticket in tickets) ticket.toCacheJson(),
        ]),
      );
    } catch (_) {
      // The account-scoped saved tickets remain available offline.
    }

    try {
      final events = await service.hostedEvents();
      if (mounted && client.auth.currentUser?.id == userId) {
        setState(() => _hasHostedEvents = events.isNotEmpty);
      }
      unawaited(
        EventOfflineCache.writeHostedEvents(userId, [
          for (final event in events) event.toCacheJson(),
        ]),
      );
    } catch (_) {
      // The account-scoped saved events remain available offline.
    }
  }

  /// Opens the buyer's "Upcoming events" (their tickets).
  void _openUpcomingEvents() {
    final client = widget.client;
    if (client == null || client.auth.currentUser == null) {
      _showMessage('Sign in to see your tickets.');
      _openEmailAuth();
      return;
    }
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => BuyerUpcomingEventsPage(client: client),
      ),
    );
  }

  /// Opens the host's "Upcoming events" (sales monitoring + QR scanner).
  void _openHostEvents() {
    final client = widget.client;
    if (client == null || client.auth.currentUser == null) {
      _showMessage('Sign in to manage your events.');
      _openEmailAuth();
      return;
    }
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => HostUpcomingEventsPage(client: client),
      ),
    );
  }

  void _openSellForm() {
    final client = widget.client;
    if (client == null) {
      _showMessage('Sign-in is not configured in this build.');
      return;
    }
    if (client.auth.currentUser == null) {
      _showMessage('Sign in to list an item.');
      _openEmailAuth();
      return;
    }
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (context) => _SellPage(
          client: client,
          places: _places,
          universityId: _myUniversityId,
          universityName: _myUniversityName,
          universityCenter: _myUniversityCenter,
          onCreate: _createListing,
          onFeedChanged: _loadListings,
        ),
      ),
    );
  }

  void _openWantedForm({String initialPostType = 'wanted'}) {
    final isGig = initialPostType == 'gig';
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      builder: (context) => _DraftForm(
        title: isGig ? 'Post a gig' : 'Post a request',
        fieldLabel: isGig
            ? 'What gig are you offering?'
            : 'What are you looking for?',
        submitLabel: isGig ? 'Post gig' : 'Post request',
        showPickupLocation: false,
        showPlaceLocation: true,
        showPostType: true,
        client: widget.client,
        initialPostType: initialPostType,
        service: _places,
        universityId: _myUniversityId,
        universityName: _myUniversityName,
        universityCenter: _myUniversityCenter,
        onSubmit: _createWantedPost,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final client = widget.client;
    final isVendor = _myAccountType == 'vendor';
    final pages = [
      _buildHome(),
      (isVendor && client != null && !_vendorCommunityView)
          ? BusinessHub(
              client: client,
              universityId: _myUniversityId,
              universityName: _myUniversityName,
              onSell: _openSellForm,
              onOpenWants: () => setState(() => _vendorCommunityView = true),
            )
          : _buildWanted(),
      const SizedBox.shrink(),
      _buildChats(),
      _buildProfile(),
    ];
    return PopScope(
      // Keep the system back button inside the app: it walks back through the
      // tabs the member has visited and only closes the app from Home.
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        _handleSystemBack();
      },
      child: Scaffold(
        appBar: AppBar(
          toolbarHeight: 72,
          titleSpacing: _selectedTab == 0 ? 16 : null,
          title: _selectedTab == 0
              ? _homeSearchActive
                    ? Row(
                        children: [
                          Expanded(
                            child: _TopSearchField(
                              controller: _searchController,
                              focusNode: _homeSearchFocusNode,
                              onTap: _activateHomeSearch,
                              onChanged: () => setState(() {}),
                            ),
                          ),
                          IconButton(
                            tooltip: 'Close search',
                            onPressed: _closeHomeSearch,
                            icon: const Icon(Icons.close_rounded),
                          ),
                        ],
                      )
                    : Row(
                        children: [
                          const _BrandLockup(),
                          const SizedBox(width: 8),
                          Expanded(
                            child: _TopSearchField(
                              controller: _searchController,
                              focusNode: _homeSearchFocusNode,
                              onTap: _activateHomeSearch,
                              onChanged: () => setState(() {}),
                            ),
                          ),
                        ],
                      )
              : Text(
                  _selectedTab == 1
                      ? (isVendor && !_vendorCommunityView
                            ? 'Business'
                            : 'Wanted')
                      : _selectedTab == 3
                      ? 'Chats'
                      : 'Profile',
                ),
          actions: _homeSearchActive && _selectedTab == 0
              ? const []
              : [
                  IconButton(
                    tooltip: 'Cart',
                    onPressed: _openCart,
                    icon: Badge(
                      isLabelVisible: _cartCount > 0,
                      label: Text('$_cartCount'),
                      child: const Icon(Icons.shopping_cart_outlined),
                    ),
                  ),
                  PopupMenuButton<String>(
                    tooltip: 'Menu',
                    icon: const Icon(Icons.menu_rounded),
                    onSelected: (value) {
                      if (value == 'wallet') {
                        _openWallet();
                      } else if (value == 'settings') {
                        _openAccountSettings();
                      }
                    },
                    itemBuilder: (context) => const [
                      PopupMenuItem(
                        value: 'wallet',
                        child: ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: Icon(Icons.account_balance_wallet_outlined),
                          title: Text('Wallet'),
                        ),
                      ),
                      PopupMenuItem(
                        value: 'settings',
                        child: ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: Icon(Icons.settings_outlined),
                          title: Text('Settings'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(width: 8),
                ],
        ),
        body: SafeArea(
          top: false,
          child: IndexedStack(
            index: _selectedTab == 2 ? 0 : _selectedTab,
            children: pages,
          ),
        ),
        bottomNavigationBar: _homeSearchActive && _selectedTab == 0
            ? null
            : NavigationBar(
                selectedIndex: _selectedTab,
                onDestinationSelected: (index) {
                  if (index == 2) {
                    _closeHomeSearch();
                    _openSellForm();
                    return;
                  }
                  if (index == 3) {
                    final userId = client?.auth.currentUser?.id;
                    if (userId != null) {
                      unawaited(_refreshEventShortcutVisibility(userId));
                    }
                  }
                  setState(() {
                    _homeSearchActive = false;
                    _homeSearchFocusNode.unfocus();
                    if (index != _selectedTab) {
                      _tabHistory.add(_selectedTab);
                      if (_tabHistory.length > 24) _tabHistory.removeAt(0);
                    }
                    _selectedTab = index;
                  });
                },
                destinations: [
                  NavigationDestination(
                    icon: Icon(Icons.storefront_outlined),
                    selectedIcon: Icon(Icons.storefront_rounded),
                    label: 'Home',
                  ),
                  NavigationDestination(
                    icon: Icon(
                      isVendor
                          ? Icons.storefront_outlined
                          : Icons.campaign_outlined,
                    ),
                    selectedIcon: Icon(
                      isVendor
                          ? Icons.storefront_rounded
                          : Icons.campaign_rounded,
                    ),
                    label: isVendor ? 'Business' : 'Wanted',
                  ),
                  NavigationDestination(
                    icon: Icon(Icons.add_circle_outline_rounded),
                    selectedIcon: Icon(Icons.add_circle_rounded),
                    label: 'Sell',
                  ),
                  NavigationDestination(
                    icon: Badge(
                      isLabelVisible: _unreadMessages > 0,
                      label: Text('$_unreadMessages'),
                      child: const Icon(Icons.chat_bubble_outline_rounded),
                    ),
                    selectedIcon: Icon(Icons.chat_bubble_rounded),
                    label: 'Chats',
                  ),
                  NavigationDestination(
                    icon: Badge(
                      isLabelVisible: _totalAccountUnread > 0,
                      label: Text('$_totalAccountUnread'),
                      child: const Icon(Icons.person_outline_rounded),
                    ),
                    selectedIcon: Icon(Icons.person_rounded),
                    label: 'Profile',
                  ),
                ],
              ),
      ),
    );
  }

  /// Walks back through visited tabs, or to Home, and only leaves the app when
  /// the member is already on Home.
  void _handleSystemBack() {
    if (_selectedTab != 0) {
      final previous = _tabHistory.isNotEmpty ? _tabHistory.removeLast() : 0;
      setState(() => _selectedTab = previous);
      return;
    }
    unawaited(SystemNavigator.pop());
  }

  Widget _pageContent(Widget child) => Align(
    alignment: Alignment.topCenter,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 1050),
      child: child,
    ),
  );

  /// Store matches shown above the listings while a search is active, so a
  /// member can jump straight to a shop that sells what they typed.
  Widget _storeSearchResults(List<VendorShop> shops) => Card(
    margin: EdgeInsets.zero,
    clipBehavior: Clip.antiAlias,
    child: Column(
      children: [
        for (var i = 0; i < shops.length; i++) ...[
          ListTile(
            leading: CircleAvatar(
              backgroundColor: _orange.withValues(alpha: 0.12),
              child: const Icon(Icons.storefront_rounded, color: _orange),
            ),
            title: _VerifiedName(
              name: shops[i].name,
              verified: shops[i].isVerified,
              style: const TextStyle(fontWeight: FontWeight.w800),
            ),
            subtitle: shops[i].about.trim().isEmpty
                ? null
                : Text(
                    shops[i].about.trim(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => _openStore(shops[i].id, shop: shops[i]),
          ),
          if (i != shops.length - 1) const Divider(height: 1),
        ],
      ],
    ),
  );

  void _activateHomeSearch() {
    if (_selectedTab != 0 || _homeSearchActive) return;
    setState(() => _homeSearchActive = true);
  }

  void _closeHomeSearch() {
    _homeSearchFocusNode.unfocus();
    if (!mounted) return;
    setState(() {
      _homeSearchActive = false;
      _searchController.clear();
    });
  }

  Widget _buildHomeSearchSuggestions(ThemeData theme) {
    final query = _searchController.text.trim();
    final listings = _visibleListings.take(12).toList(growable: false);
    final shops = _matchingShops.take(5).toList(growable: false);
    return _pageContent(
      ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        children: [
          if (query.isEmpty) ...[
            Text(
              'Try searching',
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w800,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final suggestion in const ['Phone', 'Car', 'Book'])
                  ActionChip(
                    label: Text(suggestion),
                    onPressed: () {
                      _searchController.text = suggestion;
                      _searchController.selection = TextSelection.collapsed(
                        offset: suggestion.length,
                      );
                      setState(() {});
                    },
                  ),
              ],
            ),
          ],
          if (shops.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(
              'Shops',
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w900,
              ),
            ),
            const SizedBox(height: 4),
            _storeSearchResults(shops),
          ],
          if (listings.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(
              query.isEmpty ? 'Popular listings' : 'Suggestions',
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w900,
              ),
            ),
            for (final listing in listings)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: listing.photoUrls.isEmpty
                    ? CircleAvatar(
                        backgroundColor:
                            theme.colorScheme.surfaceContainerHighest,
                        child: Icon(
                          Icons.search_rounded,
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      )
                    : ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: SizedBox(
                          width: 44,
                          height: 44,
                          child: CampyImage(
                            listing.photoUrls.first,
                            fit: BoxFit.cover,
                            errorWidget: Icon(
                              Icons.image_outlined,
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ),
                title: Text(
                  listing.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  '${listing.category} · ${listing.priceLabel}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: Icon(
                  Icons.north_west_rounded,
                  size: 18,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
                onTap: () {
                  _homeSearchFocusNode.unfocus();
                  setState(() => _homeSearchActive = false);
                  _openPurchaseSheet(listing);
                },
              ),
          ],
          if (query.isNotEmpty && shops.isEmpty && listings.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 32),
              child: Center(
                child: Text(
                  'No suggestions for “$query”. Try another search.',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildHome() {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    if (_homeSearchActive) return _buildHomeSearchSuggestions(theme);
    final listings = _visibleListings;
    final searching = _searchController.text.trim().isNotEmpty;
    final storeMatches = _matchingShops;
    return _pageContent(
      ListView(
        padding: const EdgeInsets.fromLTRB(18, 8, 18, 28),
        children: [
          _CampusPicker(
            selected: _campusFilter,
            onChanged: (value) => setState(() => _campusFilter = value),
          ),
          const SizedBox(height: 16),
          if (searching && storeMatches.isNotEmpty) ...[
            const SizedBox(height: 18),
            Text(
              'Stores',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w900,
              ),
            ),
            const SizedBox(height: 10),
            _storeSearchResults(storeMatches),
          ],
          if (!searching && widget.client != null) ...[
            const SizedBox(height: 18),
            HomeSpotlight(
              client: widget.client!,
              universityId: _myUniversityId,
              onOpen: _openActiveAd,
              fallback: _WelcomeBanner(onSell: _openSellForm),
            ),
          ] else if (!searching)
            _WelcomeBanner(onSell: _openSellForm),
          if (_listings.isEmpty && _shops.isEmpty)
            _EmptyState(
              icon: Icons.storefront_outlined,
              title: 'No listings yet',
              message: 'No one has posted a listing here yet.',
              actionLabel: 'Start a listing',
              onAction: _openSellForm,
            )
          else ...[
            const SizedBox(height: 16),
            SizedBox(
              height: 42,
              child: ListView(
                scrollDirection: Axis.horizontal,
                children: [
                  for (final category
                      in _showAllFilters
                          ? _categories
                          : _categories.take(4)) ...[
                    ChoiceChip(
                      label: Text(category),
                      selected: _selectedCategory == category,
                      showCheckmark: false,
                      onSelected: (_) => setState(() {
                        _selectedCategory = category;
                      }),
                      backgroundColor: theme.colorScheme.surface,
                      selectedColor: _orange,
                      side: BorderSide(
                        color: _selectedCategory == category
                            ? _orange
                            : dark
                            ? const Color(0xFF354255)
                            : const Color(0xFFE6E4DF),
                      ),
                      labelStyle: TextStyle(
                        color: _selectedCategory == category
                            ? Colors.white
                            : theme.colorScheme.onSurface,
                        fontWeight: FontWeight.w800,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                    const SizedBox(width: 8),
                  ],
                  IconButton(
                    tooltip: _showAllFilters
                        ? 'Hide filters'
                        : 'Show all filters',
                    onPressed: () =>
                        setState(() => _showAllFilters = !_showAllFilters),
                    style: IconButton.styleFrom(
                      backgroundColor: theme.colorScheme.surface,
                      side: BorderSide(
                        color: dark
                            ? const Color(0xFF354255)
                            : const Color(0xFFE6E4DF),
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                    icon: Icon(
                      _showAllFilters
                          ? Icons.expand_less_rounded
                          : Icons.tune_rounded,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            SizedBox(
              height: 42,
              child: ListView(
                scrollDirection: Axis.horizontal,
                children: [
                  for (final price in const ['All prices', 'Under max']) ...[
                    ChoiceChip(
                      label: Text(price),
                      selected: _priceFilter == price,
                      showCheckmark: false,
                      onSelected: (_) => setState(() => _priceFilter = price),
                      backgroundColor: theme.colorScheme.surface,
                      selectedColor: _teal,
                      side: BorderSide(
                        color: _priceFilter == price
                            ? _teal
                            : theme.dividerColor,
                      ),
                      labelStyle: TextStyle(
                        color: _priceFilter == price
                            ? Colors.white
                            : theme.colorScheme.onSurface,
                        fontWeight: FontWeight.w800,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                    const SizedBox(width: 8),
                  ],
                ],
              ),
            ),
            if (_priceFilter == 'Under max') ...[
              const SizedBox(height: 6),
              Row(
                children: [
                  const Text('Maximum'),
                  Expanded(
                    child: Slider(
                      value: _maximumPrice,
                      min: 1000,
                      max: 1000000,
                      divisions: 999,
                      label: 'UGX ${_formatUgx(_maximumPrice.round())}',
                      onChanged: (value) =>
                          setState(() => _maximumPrice = value),
                    ),
                  ),
                  Text(
                    'UGX ${_formatUgx(_maximumPrice.round())}',
                    style: theme.textTheme.labelMedium,
                  ),
                ],
              ),
            ],
            const SizedBox(height: 16),
            if ((_selectedCategory == 'Events' || _selectedCategory == 'All') &&
                widget.client != null) ...[
              HomeEventsRail(
                client: widget.client!,
                universityId: _myUniversityId,
                maximumPriceUgx: _priceFilter == 'Under max'
                    ? _maximumPrice.round()
                    : null,
                onSignInRequired: _promptSignIn,
              ),
              const SizedBox(height: 16),
            ],
            _SectionHeading(
              title: _selectedCategory == 'All'
                  ? (_campusFilter == 'For you'
                        ? 'For you'
                        : _campusFilter == 'Nearby campuses'
                        ? 'Nearby campuses'
                        : 'Everywhere')
                  : 'Fresh in $_selectedCategory',
              action: 'Sort',
              onAction: () => _showMessage(
                'Listings closest to your campus appear first. Others are still in the feed.',
              ),
            ),
            const SizedBox(height: 12),
            if (_selectedCategory == 'Events')
              const SizedBox.shrink()
            else if (listings.isEmpty && _isLoadingListings)
              const _FeedSkeleton()
            else if (listings.isEmpty && _shops.isEmpty)
              _EmptyState(
                icon: Icons.search_off_rounded,
                title: 'No finds in this category',
                message: 'Try another category or clear your search.',
                actionLabel: 'Clear filters',
                onAction: () {
                  _searchController.clear();
                  setState(() => _selectedCategory = 'All');
                },
              )
            else
              _InterleavedListingFeed(
                listings: listings,
                allListings: _listings,
                shops: _shops,
                favorites: _favorites,
                onOpenListing: _openPurchaseSheet,
                onFavorite: _toggleFavorite,
                onShare: _shareListing,
                onOpenStore: (shop) => _openStore(shop.id, shop: shop),
              ),
          ],
        ],
      ),
    );
  }

  Widget _buildWanted() {
    final query = _wantedSearchController.text.trim().toLowerCase();
    Iterable<_WantedPost> scoped = _wantedPosts;
    if (_wantedFilter != 'all') {
      scoped = scoped.where((post) => post.postType == _wantedFilter);
    }
    final posts = query.isEmpty
        ? scoped.toList()
        : scoped.where((post) {
            final haystack = [
              post.title,
              post.description,
              post.category,
              post.budget,
              post.authorName ?? '',
              post.placeLabel ?? '',
            ].join(' ').toLowerCase();
            return haystack.contains(query);
          }).toList();

    return _pageContent(
      ListView(
        padding: const EdgeInsets.fromLTRB(18, 18, 18, 28),
        children: [
          if (_vendorCommunityView)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () => setState(() => _vendorCommunityView = false),
                icon: const Icon(Icons.arrow_back_rounded, size: 18),
                label: const Text('Business'),
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  minimumSize: const Size(0, 32),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
              ),
            ),
          Row(
            children: [
              Expanded(
                child: Text(
                  'Wants & Gigs',
                  style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
              FilledButton.icon(
                onPressed: _openWantedForm,
                icon: const Icon(Icons.add_rounded, size: 20),
                label: const Text('Post'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            'Ask your campus, or offer a gig. Find your thing.',
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _wantedSearchController,
            textInputAction: TextInputAction.search,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              hintText: 'Search requests',
              prefixIcon: const Icon(Icons.search_rounded),
              suffixIcon: _wantedSearchController.text.isEmpty
                  ? null
                  : IconButton(
                      icon: const Icon(Icons.close_rounded),
                      tooltip: 'Clear',
                      onPressed: () =>
                          setState(() => _wantedSearchController.clear()),
                    ),
            ),
          ),
          const SizedBox(height: 12),
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'wanted', label: Text('Wants')),
              ButtonSegment(value: 'gig', label: Text('Gigs')),
            ],
            selected: {_wantedFilter},
            onSelectionChanged: (value) =>
                setState(() => _wantedFilter = value.first),
          ),
          const SizedBox(height: 18),
          if (_isLoadingWanted && _wantedPosts.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 48),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (_wantedPosts.isEmpty)
            _EmptyState(
              icon: Icons.campaign_outlined,
              title: 'Nothing here yet',
              message: 'No wants or gigs have been posted here yet.',
              actionLabel: 'Post',
              onAction: _openWantedForm,
            )
          else if (posts.isEmpty)
            _EmptyState(
              icon: Icons.search_off_rounded,
              title: 'No matches',
              message: query.isEmpty
                  ? 'No ${_wantedFilter == 'gig' ? 'gigs' : 'wants'} yet.'
                  : 'Nothing matches "${_wantedSearchController.text.trim()}".',
            )
          else
            for (final post in posts) ...[
              _wantedCard(post),
              const SizedBox(height: 10),
            ],
        ],
      ),
    );
  }

  Widget _wantedCard(_WantedPost post) {
    final theme = Theme.of(context);
    final highlighted = _highlightWantedId == post.id;
    final isMine = widget.client?.auth.currentUser?.id == post.authorId;
    final name = (post.authorName?.trim().isNotEmpty ?? false)
        ? post.authorName!.trim()
        : 'A student';
    return AnimatedContainer(
      duration: const Duration(milliseconds: 300),
      decoration: BoxDecoration(
        color: highlighted
            ? _orange.withValues(alpha: 0.10)
            : theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: highlighted
              ? _orange
              : theme.dividerColor.withValues(alpha: 0.35),
          width: highlighted ? 1.6 : 1,
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: () => _openWantedPostSheet(post),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  _WantedAvatar(
                    post: post,
                    onTap: () => _openProfileById(post.authorId),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _VerifiedName(
                          name: name,
                          verified: post.authorVerified,
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                        if (post.authorUsername != null)
                          Text(
                            '@${post.authorUsername}',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: const Color(0xFF138A9E),
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        if (post.createdAt != null)
                          Text(
                            _relativeTime(post.createdAt!),
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                      ],
                    ),
                  ),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      _pill(
                        post.isGig ? 'Gig' : 'Want',
                        post.isGig ? _orange : _teal,
                      ),
                      const SizedBox(height: 4),
                      _pill(post.category, _navy),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                post.title,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w900,
                ),
              ),
              if (post.description.trim().isNotEmpty) ...[
                const SizedBox(height: 6),
                InteractiveText(
                  text: post.description,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium,
                  onOpenLink: (url) =>
                      unawaited(_openExternalLink(context, url)),
                  onOpenMention: (username) =>
                      unawaited(_openProfileByUsername(username)),
                ),
              ],
              const SizedBox(height: 10),
              Wrap(
                spacing: 14,
                runSpacing: 6,
                children: [
                  _iconLabel(Icons.payments_outlined, post.budget),
                  if (post.placeLabel != null)
                    _iconLabel(Icons.place_outlined, post.placeLabel!),
                  if (post.isGig)
                    _iconLabel(
                      Icons.people_outline_rounded,
                      '${post.applicationCount} applied · ${post.selectedCount}/${post.peopleNeeded} selected',
                    ),
                ],
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  _wantedAction(
                    icon: post.liked
                        ? Icons.favorite_rounded
                        : Icons.favorite_border_rounded,
                    label: '${post.likeCount}',
                    color: post.liked ? _orange : null,
                    onTap: () => _toggleWantedLike(post),
                  ),
                  _wantedAction(
                    icon: Icons.mode_comment_outlined,
                    label: '${post.commentCount}',
                    onTap: () => _openWantedPostSheet(post),
                  ),
                  _wantedAction(
                    icon: Icons.share_outlined,
                    label: '${post.shareCount}',
                    onTap: () => _shareWantedPost(post),
                  ),
                  const Spacer(),
                  if (isMine)
                    IconButton(
                      tooltip: post.isGig ? 'Delete gig' : 'Delete want',
                      visualDensity: VisualDensity.compact,
                      onPressed: () => unawaited(_confirmDeleteWantedPost(post)),
                      icon: Icon(
                        Icons.delete_outline_rounded,
                        color: theme.colorScheme.error,
                      ),
                    )
                  else
                    TextButton.icon(
                      onPressed: () => post.isGig
                          ? _applyToGig(post)
                          : _startDirectConversation(post.authorId, name),
                      icon: Icon(
                        post.isGig
                            ? Icons.assignment_turned_in_outlined
                            : Icons.chat_bubble_outline_rounded,
                        size: 18,
                      ),
                      label: Text(
                        post.isGig
                            ? (post.appliedByMe ? 'Applied' : 'Apply for gig')
                            : 'Message',
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Full detail of a request, with social actions and a comment thread.
  void _openWantedPostSheet(_WantedPost initial) {
    final theme = Theme.of(context);
    final client = widget.client;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: theme.colorScheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetContext) => StatefulBuilder(
        builder: (sheetContext, setSheetState) {
          // Re-read the latest copy so likes/shares made inside the sheet (or
          // on the card behind it) are reflected here.
          final post = _wantedPosts.firstWhere(
            (candidate) => candidate.id == initial.id,
            orElse: () => initial,
          );
          final name = (post.authorName?.trim().isNotEmpty ?? false)
              ? post.authorName!.trim()
              : 'A student';
          return Padding(
            padding: EdgeInsets.fromLTRB(
              20,
              20,
              20,
              MediaQuery.of(sheetContext).viewInsets.bottom + 24,
            ),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(
                        color: theme.dividerColor,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      _WantedAvatar(
                        post: post,
                        radius: 24,
                        onTap: () {
                          Navigator.of(sheetContext).pop();
                          unawaited(_openProfileById(post.authorId));
                        },
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _VerifiedName(
                              name: name,
                              verified: post.authorVerified,
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                            if (post.authorUsername != null)
                              Text(
                                '@${post.authorUsername}',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: const Color(0xFF138A9E),
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            if (post.createdAt != null)
                              Text(
                                _relativeTime(post.createdAt!),
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                              ),
                          ],
                        ),
                      ),
                      _pill(
                        post.isGig ? 'Gig' : 'Want',
                        post.isGig ? _orange : _teal,
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  Text(
                    post.title,
                    style: theme.textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                  const SizedBox(height: 6),
                  _pill(post.category, _navy),
                  const SizedBox(height: 12),
                  _iconLabel(Icons.payments_outlined, post.budget),
                  if (post.isGig) ...[
                    const SizedBox(height: 6),
                    _iconLabel(
                      Icons.people_outline_rounded,
                      '${post.applicationCount} ${post.applicationCount == 1 ? 'person' : 'people'} applied',
                    ),
                  ],
                  if (post.placeLabel != null) ...[
                    const SizedBox(height: 6),
                    _iconLabel(Icons.place_outlined, post.placeLabel!),
                  ],
                  if (post.description.trim().isNotEmpty) ...[
                    const SizedBox(height: 16),
                    InteractiveText(
                      text: post.description,
                      style: theme.textTheme.bodyLarge,
                      onOpenLink: (url) =>
                          unawaited(_openExternalLink(sheetContext, url)),
                      onOpenMention: (username) =>
                          unawaited(_openProfileByUsername(username)),
                    ),
                  ],
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Align(
                        alignment: Alignment.topLeft,
                        child: IconButton(
                          tooltip: 'Close',
                          onPressed: () => Navigator.of(sheetContext).pop(),
                          icon: const Icon(Icons.close_rounded),
                        ),
                      ),
                      const Spacer(),
                      _pill(
                        post.isGig ? 'Gig' : 'Want',
                        post.isGig ? _orange : _teal,
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      _wantedAction(
                        icon: post.liked
                            ? Icons.favorite_rounded
                            : Icons.favorite_border_rounded,
                        label: '${post.likeCount}',
                        color: post.liked ? _orange : null,
                        onTap: () async {
                          await _toggleWantedLike(post);
                          if (sheetContext.mounted) setSheetState(() {});
                        },
                      ),
                      _wantedAction(
                        icon: Icons.mode_comment_outlined,
                        label: '${post.commentCount}',
                        onTap: () => _openWantedComments(post),
                      ),
                      _wantedAction(
                        icon: Icons.share_outlined,
                        label: '${post.shareCount}',
                        onTap: () async {
                          await _shareWantedPost(post);
                          if (sheetContext.mounted) setSheetState(() {});
                        },
                      ),
                    ],
                  ),
                  if (client != null) ...[
                    const Divider(height: 28),
                    Row(
                      children: [
                        Text(
                          'Comments',
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                        const Spacer(),
                        Text(
                          '${post.commentCount}',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    _WantedComments(
                      client: client,
                      postId: post.id,
                      onOpenProfile: (id) => unawaited(_openProfileById(id)),
                      onOpenUsername: (username) =>
                          unawaited(_openProfileByUsername(username)),
                      onCountChanged: (count) {
                        final index = _wantedPosts.indexWhere(
                          (candidate) => candidate.id == post.id,
                        );
                        if (index >= 0 && mounted) {
                          setState(
                            () => _wantedPosts[index] = _wantedPosts[index]
                                .copyWith(commentCount: count),
                          );
                        }
                        if (sheetContext.mounted) setSheetState(() {});
                      },
                    ),
                  ],
                  const SizedBox(height: 22),
                  if (widget.client?.auth.currentUser?.id == post.authorId)
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: theme.colorScheme.error,
                          side: BorderSide(color: theme.colorScheme.error),
                        ),
                        onPressed: () async {
                          final deleted = await _confirmDeleteWantedPost(post);
                          if (deleted && sheetContext.mounted) {
                            Navigator.of(sheetContext).pop();
                          }
                        },
                        icon: const Icon(Icons.delete_outline_rounded),
                        label: Text(post.isGig ? 'Delete gig' : 'Delete want'),
                      ),
                    )
                  else
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: () {
                              Navigator.of(sheetContext).pop();
                              unawaited(_openProfileById(post.authorId));
                            },
                            icon: const Icon(Icons.person_outline_rounded),
                            label: const Text('View profile'),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: FilledButton.icon(
                            onPressed: () {
                              Navigator.of(sheetContext).pop();
                              if (post.isGig) {
                                unawaited(_applyToGig(post));
                              } else {
                                unawaited(
                                  _startDirectConversation(post.authorId, name),
                                );
                              }
                            },
                            icon: Icon(
                              post.isGig
                                  ? Icons.assignment_turned_in_outlined
                                  : Icons.chat_bubble_outline_rounded,
                            ),
                            label: Text(
                              post.isGig
                                  ? (post.appliedByMe
                                        ? 'Applied'
                                        : 'Apply for gig')
                                  : 'Message',
                            ),
                          ),
                        ),
                      ],
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Future<bool> _confirmDeleteWantedPost(_WantedPost post) async {
    final client = widget.client;
    final userId = client?.auth.currentUser?.id;
    if (client == null || userId == null || userId != post.authorId) {
      return false;
    }
    final kindLabel = post.isGig ? 'gig' : 'want';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('Delete this $kindLabel?'),
        content: Text(
          '"${post.title}" will be permanently removed for everyone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(dialogContext).colorScheme.error,
              foregroundColor: Theme.of(dialogContext).colorScheme.onError,
            ),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true) return false;
    try {
      await client
          .from('wanted_posts')
          .delete()
          .eq('id', post.id)
          .eq('user_id', userId);
      if (mounted) {
        setState(
          () => _wantedPosts.removeWhere((item) => item.id == post.id),
        );
        unawaited(_saveWantedCache());
        _showMessage(post.isGig ? 'Gig deleted.' : 'Want deleted.');
      }
      return true;
    } catch (error) {
      if (mounted) {
        _showMessage(
          userFacingError(
            error,
            fallback: 'Could not delete this $kindLabel. Please try again.',
          ),
          isError: true,
        );
      }
      return false;
    }
  }

  /// A compact icon + count action used on wanted cards and in the detail sheet.
  Widget _wantedAction({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
    Color? color,
  }) {
    final effective = color ?? Theme.of(context).colorScheme.onSurfaceVariant;
    return InkWell(
      borderRadius: BorderRadius.circular(20),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 18, color: effective),
            const SizedBox(width: 4),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: effective,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _applyToGig(_WantedPost post) async {
    final client = widget.client;
    if (client == null) return;
    if (client.auth.currentUser == null) {
      await _promptSignIn();
      return;
    }
    if (post.appliedByMe) {
      _showMessage('You already applied for this gig.');
      return;
    }
    if (post.isGigOwner) {
      _showMessage('This is your gig.');
      return;
    }

    final formKey = GlobalKey<FormState>();
    final nameController = TextEditingController();
    final skillsController = TextEditingController();
    final locationController = TextEditingController();
    Map<String, String>? details;
    try {
      details = await showDialog<Map<String, String>>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text('Apply for ${post.title}'),
          content: Form(
            key: formKey,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextFormField(
                    controller: nameController,
                    textCapitalization: TextCapitalization.words,
                    maxLength: 100,
                    decoration: const InputDecoration(
                      labelText: 'Full name',
                      counterText: '',
                    ),
                    validator: (value) =>
                        (value == null || value.trim().isEmpty)
                        ? 'Enter your full name.'
                        : null,
                  ),
                  TextFormField(
                    controller: skillsController,
                    textCapitalization: TextCapitalization.sentences,
                    maxLength: 1000,
                    maxLines: 4,
                    decoration: const InputDecoration(
                      labelText: 'Skills or experience',
                      alignLabelWithHint: true,
                    ),
                    validator: (value) =>
                        (value == null || value.trim().isEmpty)
                        ? 'Describe your relevant skills or experience.'
                        : null,
                  ),
                  TextFormField(
                    controller: locationController,
                    textCapitalization: TextCapitalization.words,
                    maxLength: 200,
                    decoration: const InputDecoration(
                      labelText: 'Location (optional)',
                      counterText: '',
                    ),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                if (!formKey.currentState!.validate()) return;
                Navigator.pop(dialogContext, {
                  'name': nameController.text.trim(),
                  'skills': skillsController.text.trim(),
                  'location': locationController.text.trim(),
                });
              },
              child: const Text('Submit application'),
            ),
          ],
        ),
      );
    } finally {
      nameController.dispose();
      skillsController.dispose();
      locationController.dispose();
    }
    if (details == null || !mounted) return;

    try {
      final result = await client.rpc(
        'apply_to_gig',
        params: {
          'p_gig_post_id': post.id,
          'p_applicant_name': details['name'],
          'p_applicant_skills': details['skills'],
          'p_applicant_location': details['location']?.isEmpty == true
              ? null
              : details['location'],
        },
      );
      if (result is Map && result['applied'] == false) {
        await _loadWantedPosts();
        if (mounted) {
          _showMessage(
            'This gig is full and is no longer accepting applications.',
          );
        }
        return;
      }
      final index = _wantedPosts.indexWhere(
        (candidate) => candidate.id == post.id,
      );
      if (index >= 0 && mounted) {
        setState(() {
          _wantedPosts[index] = _wantedPosts[index].copyWith(
            appliedByMe: true,
            applicationCount: _wantedPosts[index].applicationCount + 1,
          );
        });
      }
      if (mounted) _showMessage('Application sent.');
    } on PostgrestException catch (error) {
      if (mounted) {
        _showMessage(
          userFacingError(error, fallback: 'Could not apply for this gig.'),
        );
      }
    } catch (_) {
      if (mounted) _showMessage('Could not apply for this gig.');
    }
  }

  /// Toggles the signed-in member's like on a wanted post, optimistically.
  Future<void> _toggleWantedLike(_WantedPost post) async {
    final client = widget.client;
    if (client == null) return;
    if (client.auth.currentUser == null) {
      _showMessage('Sign in to like posts.');
      return;
    }
    final index = _wantedPosts.indexWhere(
      (candidate) => candidate.id == post.id,
    );
    if (index < 0) return;
    final before = _wantedPosts[index];
    setState(() {
      _wantedPosts[index] = before.copyWith(
        liked: !before.liked,
        likeCount: before.liked
            ? (before.likeCount - 1).clamp(0, 1 << 30)
            : before.likeCount + 1,
      );
    });
    try {
      final result = await client.rpc(
        'toggle_wanted_like',
        params: {'p_post_id': post.id},
      );
      if (!mounted) return;
      final map = result is Map ? Map<String, dynamic>.from(result) : null;
      final current = _wantedPosts.indexWhere(
        (candidate) => candidate.id == post.id,
      );
      if (map != null && current >= 0) {
        setState(() {
          _wantedPosts[current] = _wantedPosts[current].copyWith(
            liked: map['liked'] == true,
            likeCount:
                (map['like_count'] as num?)?.toInt() ??
                _wantedPosts[current].likeCount,
          );
        });
      }
    } catch (error) {
      if (!mounted) return;
      final current = _wantedPosts.indexWhere(
        (candidate) => candidate.id == post.id,
      );
      if (current >= 0) setState(() => _wantedPosts[current] = before);
      _showMessage(
        error is PostgrestException
            ? error.message
            : 'Could not update your like.',
      );
    }
  }

  /// Shares a wanted post through the device sheet and bumps its share count.
  Future<void> _shareWantedPost(_WantedPost post) async {
    final body = post.description.trim();
    await _openSystemShare(
      title: post.title,
      text: [
        post.isGig
            ? '${post.authorName?.trim().isNotEmpty == true ? post.authorName!.trim() : 'A campus member'} is offering ${post.title}'
            : '${post.authorName?.trim().isNotEmpty == true ? post.authorName!.trim() : 'A campus member'} is requesting ${post.title}',
        if (body.isNotEmpty) body,
        _wantedShareUrl(post.id),
      ].join('\n\n'),
    );
    final client = widget.client;
    if (client == null || client.auth.currentUser == null) return;
    try {
      await client.rpc('record_wanted_share', params: {'p_post_id': post.id});
      if (!mounted) return;
      final index = _wantedPosts.indexWhere(
        (candidate) => candidate.id == post.id,
      );
      if (index >= 0) {
        setState(
          () => _wantedPosts[index] = _wantedPosts[index].copyWith(
            shareCount: _wantedPosts[index].shareCount + 1,
          ),
        );
      }
    } catch (_) {
      // Sharing already succeeded; the counter is best-effort.
    }
  }

  /// Opens the comment thread for a post in its own sheet.
  void _openWantedComments(_WantedPost post) {
    final client = widget.client;
    if (client == null) return;
    final theme = Theme.of(context);
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: theme.colorScheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetContext) => Padding(
        padding: EdgeInsets.fromLTRB(
          20,
          16,
          20,
          MediaQuery.of(sheetContext).viewInsets.bottom + 20,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text(
                  'Comments',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w900,
                  ),
                ),
                const Spacer(),
                IconButton(
                  tooltip: 'Close',
                  onPressed: () => Navigator.of(sheetContext).pop(),
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              post.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 12),
            _WantedComments(
              client: client,
              postId: post.id,
              onOpenProfile: (id) => unawaited(_openProfileById(id)),
              onOpenUsername: (username) =>
                  unawaited(_openProfileByUsername(username)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _iconLabel(IconData icon, String label) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Icon(icon, size: 16, color: _teal),
      const SizedBox(width: 4),
      Text(label, style: Theme.of(context).textTheme.bodySmall),
    ],
  );

  Widget _pill(String label, Color color) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.12),
      borderRadius: BorderRadius.circular(20),
    ),
    child: Text(
      label,
      style: TextStyle(color: color, fontWeight: FontWeight.w700, fontSize: 12),
    ),
  );

  String _relativeTime(DateTime time) {
    final diff = DateTime.now().difference(time.toLocal());
    if (diff.inMinutes < 1) return 'Just now';
    if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
    if (diff.inHours < 24) return '${diff.inHours}h ago';
    if (diff.inDays < 7) return '${diff.inDays}d ago';
    if (diff.inDays < 30) return '${(diff.inDays / 7).floor()}w ago';
    if (diff.inDays < 365) return '${(diff.inDays / 30).floor()}mo ago';
    return '${(diff.inDays / 365).floor()}y ago';
  }

  Widget _buildChats() {
    final client = widget.client;
    final userId = client?.auth.currentUser?.id;
    return _pageContent(
      ListView(
        padding: const EdgeInsets.fromLTRB(18, 18, 18, 28),
        children: [
          Text(
            'Chats',
            style: Theme.of(
              context,
            ).textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w900),
          ),
          const SizedBox(height: 6),
          Text(
            'Keep the campus hand-off simple and safe.',
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 18),
          if (client != null && userId != null) ...[
            _OfficialChannelRow(
              unread: _unreadOfficialMessages,
              onTap: () {
                unawaited(_markOfficialChannelRead(userId));
                _openOfficialChannel(client);
              },
            ),
            const SizedBox(height: 10),
            _OrderRequestsRow(onTap: _openOrderRequests),
            const SizedBox(height: 10),
            _ChatShortcutRow(
              icon: Icons.notifications_none_rounded,
              color: _teal,
              title: 'Alerts',
              subtitle: 'Account updates and announcements',
              onTap: _openNotifications,
            ),
            if (_isCampyAdmin) ...[
              const SizedBox(height: 10),
              _ChatShortcutRow(
                icon: Icons.shield_outlined,
                color: _navy,
                title: 'Campy admin',
                subtitle: 'Message a member or broadcast to everyone',
                onTap: _openAdminInbox,
              ),
            ],
            const SizedBox(height: 10),
            if (_hasMyTickets) ...[
              _ChatShortcutRow(
                icon: Icons.confirmation_number_outlined,
                color: const Color(0xFFB5317E),
                title: 'My tickets',
                subtitle: 'Tickets you bought for upcoming events',
                onTap: _openUpcomingEvents,
              ),
              const SizedBox(height: 10),
            ],
            if (_hasHostedEvents) ...[
              _ChatShortcutRow(
                icon: Icons.qr_code_scanner_rounded,
                color: _orange,
                title: 'Upcoming events',
                subtitle: 'Manage your events and scan tickets at the gate',
                onTap: _openHostEvents,
              ),
              const SizedBox(height: 10),
            ],
            const SizedBox(height: 20),
            TextField(
              controller: _chatSearchController,
              textInputAction: TextInputAction.search,
              onChanged: (value) => setState(() => _chatSearchQuery = value),
              decoration: InputDecoration(
                hintText: 'Search chats by name',
                prefixIcon: const Icon(Icons.search_rounded),
                suffixIcon: _chatSearchQuery.isEmpty
                    ? null
                    : IconButton(
                        tooltip: 'Clear search',
                        icon: const Icon(Icons.close_rounded),
                        onPressed: () {
                          _chatSearchController.clear();
                          setState(() => _chatSearchQuery = '');
                        },
                      ),
              ),
            ),
            const SizedBox(height: 8),
          ],
          if (client == null || userId == null)
            _EmptyState(
              icon: Icons.chat_bubble_outline_rounded,
              title: 'Sign in to see chats',
              message: 'Your order conversations will appear here.',
              actionLabel: 'Sign in',
              onAction: _openEmailAuth,
            )
          else
            StreamBuilder<List<Map<String, dynamic>>>(
              stream: client
                  .from('conversations')
                  .stream(primaryKey: ['id'])
                  .order('created_at', ascending: false),
              builder: (context, snapshot) {
                final cachedById = {
                  for (final row in _cachedChatThreads)
                    if (row['id'] is String) row['id'] as String: row,
                };
                final live = (snapshot.data ?? const [])
                    .where(
                      (row) =>
                          row['participant_a'] == userId ||
                          row['participant_b'] == userId,
                    )
                    .map((row) {
                      final cached =
                          cachedById[row['id']] ?? const <String, dynamic>{};
                      final latest =
                          _latestChatMessages[row['id'] as String? ?? ''];
                      final body = latest?['body']?.toString().trim() ?? '';
                      final latestHidden =
                          latest != null &&
                          _hiddenChatMessageIds.contains(
                            latest['id']?.toString(),
                          );
                      return <String, dynamic>{
                        ...cached,
                        ...row,
                        if (latest != null) ...{
                          'last_message_preview': latestHidden
                              ? 'Message deleted for you'
                              : latest['image_path'] != null && body.isEmpty
                              ? 'Photo'
                              : body.isEmpty
                              ? 'Order request'
                              : body,
                          'last_message_at': latest['created_at'],
                        },
                      };
                    })
                    .toList();
                if (live.isNotEmpty) {
                  unawaited(ChatOfflineCache.writeThreads(userId, live));
                }
                // When the stream has nothing (offline / just started) fall
                // back to the last-known threads so Chats is not blank.
                final cached = live.isEmpty && _chatCacheUserId == userId
                    ? _cachedChatThreads
                    : const <Map<String, dynamic>>[];
                final conversations = live.isNotEmpty ? live : cached;
                final showingCached = live.isEmpty && cached.isNotEmpty;
                // Remember this snapshot so tapping a row opens the right peer
                // without another query, and so the search field has data.
                _conversations = conversations;
                if (snapshot.hasError && conversations.isEmpty) {
                  return isNetworkError(snapshot.error!)
                      ? const _OfflineSilhouette(
                          message:
                              'No internet connection. Chats will load automatically.',
                        )
                      : const _EmptyState(
                          icon: Icons.cloud_off_outlined,
                          title: 'Chats unavailable',
                          message: 'Please try again in a moment.',
                        );
                }
                if (conversations.isEmpty) {
                  return const _EmptyState(
                    icon: Icons.chat_bubble_outline_rounded,
                    title: 'No chats yet',
                    message:
                        'Message a member or send a product request to chat.',
                  );
                }
                // Warm peer profiles; the guards make repeated calls free.
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (!mounted) return;
                  for (final conversation in conversations) {
                    final peerId = _peerIdFor(conversation, userId);
                    if (peerId != null) unawaited(_resolveChatPeer(peerId));
                  }
                });
                final uniqueConversations = _uniquePeerConversations(
                  conversations,
                  userId,
                );
                final query = _chatSearchQuery.trim().toLowerCase();
                final visible =
                    uniqueConversations.where((conversation) {
                      if (query.isEmpty) return true;
                      final peerId = _peerIdFor(conversation, userId);
                      final name = _chatPeers[peerId]?.name.toLowerCase() ?? '';
                      return name.contains(query);
                    }).toList()..sort(
                      (a, b) => _conversationActivity(
                        b,
                      ).compareTo(_conversationActivity(a)),
                    );
                if (visible.isEmpty) {
                  return _EmptyState(
                    icon: Icons.search_off_rounded,
                    title: 'No matching chats',
                    message: 'No chat matches "$_chatSearchQuery".',
                  );
                }
                return Column(
                  children: [
                    if (showingCached)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: Row(
                          children: [
                            const Icon(
                              Icons.cloud_off_outlined,
                              size: 16,
                              color: _teal,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                "Showing saved chats — you're offline.",
                                style: Theme.of(context).textTheme.bodySmall
                                    ?.copyWith(
                                      color: Theme.of(
                                        context,
                                      ).colorScheme.onSurfaceVariant,
                                    ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    for (final conversation in visible)
                      _buildChatRow(
                        client,
                        conversation,
                        userId,
                        _unreadByConversation[conversation['id'] as String? ??
                                ''] ??
                            0,
                      ),
                  ],
                );
              },
            ),
          const SizedBox(height: 22),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surface,
              borderRadius: BorderRadius.circular(8),
            ),
            child: const Row(
              children: [
                Icon(Icons.shield_outlined, color: _teal),
                SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Meet in a public campus spot. Never send money in advance.',
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  void _openConversation(
    SupabaseClient client,
    String conversationId, {
    String? initialMessageId,
  }) {
    if (_unreadByConversation.remove(conversationId) != null && mounted) {
      setState(() {
        _unreadMessages =
            _unreadByConversation.values.fold<int>(0, (a, b) => a + b) +
            _unreadOfficialMessages;
      });
    }
    unawaited(_markConversationRead(client, conversationId));
    final otherId = _conversationPeerId(conversationId);
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _ChatPage(
          client: client,
          conversationId: conversationId,
          initialMessageId: initialMessageId,
          initialPeerName: otherId == null ? null : _chatPeers[otherId]?.name,
          initialPeerIsOfficial:
              otherId != null && (_chatPeers[otherId]?.isOfficial ?? false),
          onOpenProfile: (id) => unawaited(_openProfileById(id)),
          onOpenUsername: (username) =>
              unawaited(_openProfileByUsername(username)),
          onMessageHidden: _rememberHiddenChatMessage,
        ),
      ),
    );
  }

  Future<void> _markConversationRead(
    SupabaseClient client,
    String conversationId,
  ) async {
    final userId = client.auth.currentUser?.id;
    if (userId == null) return;
    try {
      await client
          .from('notifications')
          .update({'read_at': DateTime.now().toUtc().toIso8601String()})
          .eq('recipient_id', userId)
          .eq('conversation_id', conversationId)
          .eq('kind', 'new_message')
          .isFilter('read_at', null);
    } on PostgrestException catch (error) {
      if (mounted) {
        _showMessage(
          userFacingError(error, fallback: 'Could not mark this chat as read.'),
          isError: true,
        );
      }
    } catch (error) {
      if (mounted) {
        _showMessage(
          userFacingError(error, fallback: 'Could not mark this chat as read.'),
          isError: true,
        );
      }
    }
  }

  Future<void> _markOfficialChannelRead(String userId) async {
    final client = widget.client;
    if (client == null) return;
    if (mounted) {
      setState(() {
        _unreadOfficialMessages = 0;
        _unreadMessages = _unreadByConversation.values.fold<int>(
          0,
          (a, b) => a + b,
        );
      });
    }
    try {
      await client.rpc('mark_campy_official_read');
      await _refreshOfficialUnread(userId);
    } on PostgrestException catch (error) {
      if (mounted) {
        _showMessage(
          userFacingError(
            error,
            fallback: 'Could not mark Campy Official as read.',
          ),
          isError: true,
        );
      }
    } catch (error) {
      if (mounted) {
        _showMessage(
          userFacingError(
            error,
            fallback: 'Could not mark Campy Official as read.',
          ),
          isError: true,
        );
      }
    }
  }

  List<Map<String, dynamic>> _uniquePeerConversations(
    List<Map<String, dynamic>> conversations,
    String userId,
  ) {
    final byPeer = <String, List<Map<String, dynamic>>>{};
    for (final conversation in conversations) {
      final peerId = _peerIdFor(conversation, userId);
      if (peerId != null) {
        byPeer.putIfAbsent(peerId, () => []).add(conversation);
      }
    }
    return byPeer.values
        .map((threads) {
          threads.sort((a, b) {
            final aDirect =
                a['listing_id'] == null && a['wanted_post_id'] == null;
            final bDirect =
                b['listing_id'] == null && b['wanted_post_id'] == null;
            if (aDirect != bDirect) return aDirect ? -1 : 1;
            return _conversationActivity(b).compareTo(_conversationActivity(a));
          });
          return threads.first;
        })
        .toList(growable: false);
  }

  DateTime _conversationActivity(Map<String, dynamic> conversation) {
    final id = conversation['id'] as String?;
    final latest = id == null ? null : _latestChatMessages[id];
    return _chatTime(
      latest?['created_at'] ??
          conversation['last_message_at'] ??
          conversation['created_at'],
    );
  }

  /// The participant who is not [userId] on a conversation row.
  String? _peerIdFor(Map<String, dynamic> conversation, String userId) {
    final a = conversation['participant_a'];
    return (a == userId ? conversation['participant_b'] : a) as String?;
  }

  Future<void> _loadCachedChatThreads(String userId) async {
    final threads = await ChatOfflineCache.readThreads(userId);
    if (!mounted || widget.client?.auth.currentUser?.id != userId) return;
    setState(() {
      _cachedChatThreads = threads;
      _conversations = threads;
    });
  }

  /// The participant who is not the signed-in member, from the conversations we
  /// already stream into the Chats tab.
  String? _conversationPeerId(String conversationId) {
    final userId = widget.client?.auth.currentUser?.id;
    if (userId == null) return null;
    for (final row in _conversations) {
      if (row['id'] == conversationId) return _peerIdFor(row, userId);
    }
    return null;
  }

  /// One row in the Chats tab: the other member's avatar + verified name, with
  /// the listing title underneath. Tapping the avatar opens their profile;
  /// tapping the row opens the conversation.
  Widget _buildChatRow(
    SupabaseClient client,
    Map<String, dynamic> conversation,
    String userId,
    int unreadCount,
  ) {
    final peerId = _peerIdFor(conversation, userId);
    final peer = peerId == null ? null : _chatPeers[peerId];
    final conversationId = conversation['id'] as String? ?? '';
    final latest = _latestChatMessages[conversationId];
    final latestHidden = latest != null
        ? _hiddenChatMessageIds.contains(latest['id']?.toString())
        : conversation['hidden_last_message_id'] != null;
    final body = latest?['body']?.toString().trim() ?? '';
    final subtitle = latestHidden
        ? 'Message deleted for you'
        : latest == null
        ? conversation['last_message_preview'] as String? ?? 'No messages yet'
        : (latest['image_path'] != null && body.isEmpty
              ? 'Photo'
              : body.isEmpty
              ? 'Order request'
              : body);
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: GestureDetector(
        onTap: peerId == null
            ? null
            : () => unawaited(_openProfileById(peerId)),
        child: _PeerAvatar(peer: peer, radius: 22),
      ),
      title: _VerifiedName(
        name: peer?.name ?? 'Campus member',
        verified: peer?.verified ?? false,
        style: const TextStyle(fontWeight: FontWeight.w800),
      ),
      subtitle: Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis),
      trailing: unreadCount == 0
          ? null
          : Container(
              constraints: const BoxConstraints(minWidth: 22),
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
              decoration: const BoxDecoration(
                color: _orange,
                shape: BoxShape.circle,
              ),
              child: Text(
                unreadCount > 99 ? '99+' : '$unreadCount',
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 11,
                  fontWeight: FontWeight.w900,
                ),
              ),
            ),
      onTap: () => _openConversation(client, conversationId),
    );
  }

  /// Loads and caches a chat peer's name, avatar and verification status.
  Future<void> _resolveChatPeer(String userId) async {
    if (userId.isEmpty ||
        _chatPeers.containsKey(userId) ||
        _chatPeersLoading.contains(userId)) {
      return;
    }
    _chatPeersLoading.add(userId);
    try {
      final row = await widget.client!
          .from('public_profiles')
          .select('id,name,photo_url,is_verified,is_system_account')
          .eq('id', userId)
          .maybeSingle();
      if (row != null) {
        final name = (row['name'] as String?)?.trim();
        final path = row['photo_url'] as String?;
        final isOfficial = row['is_system_account'] as bool? ?? false;
        _chatPeers[userId] = _ChatPeer(
          id: userId,
          name: isOfficial
              ? 'Campy Support'
              : (name == null || name.isEmpty)
              ? 'Campus member'
              : name,
          photoUrl: path == null ? null : _storage.publicUrl(path),
          verified: isOfficial || (row['is_verified'] as bool? ?? false),
          isOfficial: isOfficial,
        );
      }
    } catch (_) {
      // Keep the placeholder; a later rebuild retries.
    } finally {
      _chatPeersLoading.remove(userId);
    }
    if (mounted) setState(() {});
  }

  /// Opens the shared Campy Official inbox, which is not a private chat thread.
  void _openOfficialChannel(SupabaseClient client, {String? initialMessageId}) {
    final userId = client.auth.currentUser?.id;
    if (userId == null) return;
    _officialInboxOpen = true;
    final route = Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _ChatPage(
          client: client,
          conversationId: 'campy-official',
          isOfficialInbox: true,
          initialMessageId: initialMessageId,
          initialPeerName: 'Campy Official',
          onOpenProfile: (id) => unawaited(_openProfileById(id)),
          onOpenUsername: (username) =>
              unawaited(_openProfileByUsername(username)),
        ),
      ),
    );
    unawaited(
      route.whenComplete(() {
        _officialInboxOpen = false;
        unawaited(_refreshOfficialUnread(userId));
      }),
    );
  }

  Widget _buildProfile() => _pageContent(
    ListView(
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 28),
      children: [
        Text(
          'Your profile',
          style: Theme.of(
            context,
          ).textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w900),
        ),
        const SizedBox(height: 20),
        Row(
          children: [
            InkWell(
              onTap: widget.client?.auth.currentUser == null
                  ? null
                  : (_myPhotoPath == null
                        ? _changeProfilePhoto
                        : () => _viewProfilePhoto()),
              customBorder: const CircleBorder(),
              child: Stack(
                alignment: Alignment.bottomRight,
                children: [
                  CircleAvatar(
                    radius: 32,
                    backgroundColor: const Color(0xFFFFE5D2),
                    foregroundColor: _navy,
                    backgroundImage: _myPhotoPath == null
                        ? null
                        : campyImageProvider(_storage.publicUrl(_myPhotoPath!)),
                    child: _myPhotoPath == null
                        ? const Icon(Icons.person_rounded, size: 32)
                        : null,
                  ),
                  if (widget.client?.auth.currentUser != null)
                    GestureDetector(
                      onTap: _changeProfilePhoto,
                      child: Container(
                        padding: const EdgeInsets.all(3),
                        decoration: const BoxDecoration(
                          color: _orange,
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(
                          Icons.photo_camera,
                          size: 13,
                          color: Colors.white,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          widget.client?.auth.currentUser == null
                              ? 'Guest'
                              : _myDisplayName,
                          style: const TextStyle(
                            fontWeight: FontWeight.w900,
                            fontSize: 18,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (widget.client?.auth.currentUser != null &&
                          _myVerified)
                        const Padding(
                          padding: EdgeInsets.only(left: 4),
                          child: _VerifiedBadge(size: 18),
                        ),
                      if (widget.client?.auth.currentUser != null)
                        IconButton(
                          tooltip: 'Edit name',
                          visualDensity: VisualDensity.compact,
                          onPressed: _editDisplayName,
                          icon: const Icon(Icons.edit_outlined, size: 18),
                        ),
                    ],
                  ),
                  if (widget.client?.auth.currentUser != null)
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            _myUsername == null
                                ? 'Choose a username'
                                : '@$_myUsername',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(
                                  color: Theme.of(
                                    context,
                                  ).colorScheme.onSurfaceVariant,
                                ),
                          ),
                        ),
                        IconButton(
                          tooltip: 'Edit username',
                          visualDensity: VisualDensity.compact,
                          onPressed: _editUsername,
                          icon: const Icon(Icons.alternate_email, size: 17),
                        ),
                      ],
                    ),
                  Text(
                    widget.client?.auth.currentUser?.email ??
                        'Sign in to continue',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            if (widget.client?.auth.currentUser != null)
              IconButton(
                tooltip: 'Share profile',
                onPressed: _shareProfile,
                icon: const Icon(Icons.share_outlined),
              ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          widget.client?.auth.currentUser == null
              ? 'Sign in to set up your campus profile.'
              : 'Tap your photo to view it, or the camera badge to change it.',
        ),
        const SizedBox(height: 20),
        _buildUniversitySection(),
        const SizedBox(height: 20),
        if (widget.client?.auth.currentUser == null) ...[
          FilledButton.icon(
            onPressed: _signInWithGoogle,
            icon: const Icon(Icons.login_rounded),
            label: const Text('Continue with Google'),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: _openEmailAuth,
            icon: const Icon(Icons.mail_outline_rounded),
            label: const Text('Continue with email'),
          ),
          const SizedBox(height: 4),
          TextButton(
            onPressed: _openRegister,
            child: const Text('New to Campy? Create account'),
          ),
        ],
        const SizedBox(height: 12),
        if (_myShopId != null)
          ListTile(
            leading: const Icon(Icons.storefront_outlined, color: _orange),
            title: Text(_myShopName ?? 'My store'),
            subtitle: const Text('Your campus storefront'),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: _openMyStore,
          ),
        if (widget.client?.auth.currentUser != null && _myShopId == null)
          ListTile(
            leading: const Icon(Icons.storefront_outlined, color: _orange),
            title: const Text('Open a store'),
            subtitle: const Text('Sell from your own storefront on campus'),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: _openCreateStoreSheet,
          ),
        ListTile(
          leading: const Icon(Icons.favorite_border_rounded, color: _teal),
          title: const Text('Saved listings'),
          subtitle: Text('${_favorites.length} saved'),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: _openSavedListings,
        ),
        if (_isCampyAdmin)
          ListTile(
            leading: const Icon(Icons.shield_outlined, color: _navy),
            title: const Text('Campy admin'),
            subtitle: const Text(
              'Verify members and vendors, platform analytics',
            ),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: _openAdminHub,
          ),
        if (widget.client?.auth.currentUser != null) ...[
          const SizedBox(height: 22),
          Text(
            'My products',
            style: Theme.of(
              context,
            ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w900),
          ),
          const SizedBox(height: 4),
          Text(
            _myListings.isEmpty
                ? 'The items you list for sale will show up here.'
                : 'Items you are selling on campus.',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 10),
          if (_loadingMyListings)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 20),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (_myListings.isEmpty)
            OutlinedButton.icon(
              onPressed: _openSellForm,
              icon: const Icon(Icons.add),
              label: const Text('List an item'),
            )
          else
            for (final listing in _myListings)
              _ProfileListingTile(
                listing: listing,
                onTap: () => _openPurchaseSheet(listing),
              ),
        ],
      ],
    ),
  );

  Widget _buildUniversitySection() {
    // Once an institution is saved it becomes part of the profile: the entry
    // field disappears and only the institution remains. "Change" brings the
    // picker back so the member can edit it deliberately.
    final signedIn = widget.client?.auth.currentUser != null;
    final saved = _myUniversityName.trim().isNotEmpty;
    if (signedIn && saved && !_editingUniversity) {
      return _buildSavedUniversityCard();
    }
    return _buildUniversityEditor();
  }

  Widget _buildSavedUniversityCard() {
    final theme = Theme.of(context);
    final entry = _myUniversityEntry;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'University or institution',
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w900,
          ),
        ),
        const SizedBox(height: 10),
        Container(
          padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
          decoration: BoxDecoration(
            color: theme.colorScheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            children: [
              UniversityLogo(
                name: _myUniversityName,
                slug: entry?.slug ?? _myUniversityId,
                abbreviation: entry?.abbreviation,
                logoPath: entry?.logoPath,
                hasLogo: entry?.hasLogo ?? false,
                size: 34,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  _myUniversityName,
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              TextButton(
                onPressed: () => setState(() {
                  _draftUniversityName = _myUniversityName;
                  _editingUniversity = true;
                }),
                child: const Text('Change'),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildUniversityEditor() => FutureBuilder<List<UniversityEntry>>(
    future: _universityDirectory,
    builder: (context, snapshot) {
      final institutions = snapshot.data ?? const <UniversityEntry>[];
      UniversityEntry? selected;
      for (final entry in institutions) {
        if (entry.name.toLowerCase() ==
            _draftUniversityName.trim().toLowerCase()) {
          selected = entry;
          break;
        }
      }

      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'University or institution',
            style: Theme.of(
              context,
            ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w900),
          ),
          const SizedBox(height: 6),
          Text(
            'Type any institution. Suggestions include logos and known locations.',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 10),
          UniversityPicker(
            institutions: institutions,
            initialValue: _draftUniversityName,
            onChanged: (value) => setState(() => _draftUniversityName = value),
          ),
          if (selected != null) ...[
            const SizedBox(height: 8),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: UniversityLogo(
                name: selected.name,
                slug: selected.slug,
                abbreviation: selected.abbreviation,
                logoPath: selected.logoPath,
                hasLogo: selected.hasLogo,
              ),
              title: Text(selected.name),
              subtitle: Text(selected.locationLabel),
            ),
          ] else if (_draftUniversityName.trim().isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              'Not in suggestions? Your entered name is still accepted.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  onPressed: _draftUniversityName.trim().isEmpty
                      ? null
                      : _saveUniversityName,
                  icon: const Icon(Icons.check_rounded),
                  label: Text(_editingUniversity ? 'Save changes' : 'Save'),
                ),
              ),
              if (_editingUniversity) ...[
                const SizedBox(width: 8),
                TextButton(
                  onPressed: () => setState(() => _editingUniversity = false),
                  child: const Text('Cancel'),
                ),
              ],
            ],
          ),
        ],
      );
    },
  );

  Future<void> _saveUniversityName() async {
    final client = widget.client;
    final user = client?.auth.currentUser;
    if (client == null) {
      _showMessage('Sign-in configuration is missing from this build.');
      return;
    }
    if (user == null) {
      // The university is stored on the account, so guests sign in first.
      unawaited(_promptSignIn());
      return;
    }
    try {
      final name = _draftUniversityName.trim();
      final entries = await _universityDirectory;
      UniversityEntry? selected;
      for (final entry in entries) {
        if (entry.name.toLowerCase() == name.toLowerCase()) {
          selected = entry;
          break;
        }
      }

      final updates = <String, dynamic>{'university_name': name};
      String? universityId;
      if (selected != null) {
        // Link the profile to the catalogue row so campus scoping works. The
        // slug is authoritative; fall back to the name if the catalogue row
        // has not been seeded with a slug.
        final bySlug = await client
            .from('universities')
            .select('id')
            .eq('slug', selected.slug)
            .maybeSingle();
        universityId = bySlug?['id'] as String?;
        if (universityId == null) {
          final byName = await client
              .from('universities')
              .select('id')
              .eq('name', selected.name)
              .maybeSingle();
          universityId = byName?['id'] as String?;
        }
        updates['university_id'] = universityId;
      } else {
        // Free-text institution: clear any earlier catalogue link so the
        // profile reflects exactly what was typed.
        updates['university_id'] = null;
      }
      await client.from('profiles').update(updates).eq('id', user.id);
      if (mounted) {
        setState(() {
          _myUniversityName = name;
          _myUniversityId = universityId;
          _myUniversityEntry = selected;
          _editingUniversity = false;
        });
      }
      // Refresh the campus pin and the feed scoped to the new institution.
      unawaited(_loadMyCampus());
      unawaited(_loadListings());
      _showMessage('University saved to your profile.');
    } on PostgrestException catch (error) {
      _showMessage(error.message);
    } catch (_) {
      _showMessage('Could not save your university. Please try again.');
    }
  }
}

/// Heuristic that decides whether a message should read as a failure. Keeps
/// the many existing `_showMessage` callers working without a signature change.
bool _looksLikeError(String message) {
  final text = message.toLowerCase();
  const markers = [
    'could not',
    "couldn't",
    'cannot',
    'failed',
    'failure',
    'unavailable',
    'no longer',
    'not available',
    'missing',
    'please try again',
    'sign in',
    'error',
    'invalid',
    'enter ',
    'add a ',
    'select ',
    'must ',
  ];
  return markers.any(text.contains);
}

/// Shows a brief, professional message pinned just below the app bar.
///
/// Errors and confirmations share one surface but differ by colour and icon so
/// every message reads as part of a single system, instead of raw snackbars
/// rising from the bottom of the screen.
void showCampyToast(
  BuildContext context,
  String message, {
  bool isError = false,
  bool useNative = false,
  Duration duration = const Duration(seconds: 3),
}) {
  // A system-level Android toast when explicitly requested; otherwise the
  // branded in-app toast below.
  if (useNative && NativeToast.isSupported) {
    NativeToast.show(message);
    return;
  }
  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  if (overlay == null) return;
  late OverlayEntry entry;
  var removed = false;
  void remove() {
    if (removed) return;
    removed = true;
    entry.remove();
  }

  entry = OverlayEntry(
    builder: (_) => _CampyToast(
      message: message,
      isError: isError,
      duration: duration,
      onDismissed: remove,
    ),
  );
  overlay.insert(entry);
}

class _CampyToast extends StatefulWidget {
  const _CampyToast({
    required this.message,
    required this.isError,
    required this.duration,
    required this.onDismissed,
  });

  final String message;
  final bool isError;
  final Duration duration;
  final VoidCallback onDismissed;

  @override
  State<_CampyToast> createState() => _CampyToastState();
}

class _CampyToastState extends State<_CampyToast>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 220),
  );
  late final Animation<Offset> _offset = Tween<Offset>(
    begin: const Offset(0, -1),
    end: Offset.zero,
  ).animate(CurvedAnimation(parent: _controller, curve: Curves.easeOutCubic));
  Timer? _timer;
  var _closing = false;

  @override
  void initState() {
    super.initState();
    _controller.forward();
    _timer = Timer(widget.duration, _dismiss);
  }

  Future<void> _dismiss() async {
    if (_closing) return;
    _closing = true;
    _timer?.cancel();
    if (mounted) await _controller.reverse();
    widget.onDismissed();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accent = widget.isError ? const Color(0xFFD93B3B) : _teal;
    return Positioned(
      top: MediaQuery.paddingOf(context).top + 10,
      left: 16,
      right: 16,
      child: SlideTransition(
        position: _offset,
        child: FadeTransition(
          opacity: _controller,
          child: Material(
            color: Colors.transparent,
            child: Container(
              padding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
              decoration: BoxDecoration(
                color: theme.colorScheme.surface,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: accent.withValues(alpha: 0.35)),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.18),
                    blurRadius: 18,
                    offset: const Offset(0, 6),
                  ),
                ],
              ),
              child: Row(
                children: [
                  Icon(
                    widget.isError
                        ? Icons.error_outline_rounded
                        : Icons.check_circle_outline_rounded,
                    color: accent,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      widget.message,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    tooltip: 'Dismiss',
                    onPressed: _dismiss,
                    icon: const Icon(Icons.close_rounded, size: 18),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _TopSearchField extends StatelessWidget {
  const _TopSearchField({
    required this.controller,
    required this.focusNode,
    required this.onTap,
    required this.onChanged,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final VoidCallback onTap;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SizedBox(
      height: 40,
      child: TextField(
        controller: controller,
        focusNode: focusNode,
        onTap: onTap,
        onChanged: (_) => onChanged(),
        onTapOutside: (_) => FocusManager.instance.primaryFocus?.unfocus(),
        textInputAction: TextInputAction.search,
        decoration: InputDecoration(
          hintText: 'Search Campy',
          hintStyle: TextStyle(
            color: theme.colorScheme.onSurfaceVariant,
            fontSize: 12,
          ),
          isDense: true,
          prefixIcon: const Icon(Icons.search_rounded, size: 18),
          prefixIconConstraints: const BoxConstraints(minWidth: 36),
          suffixIcon: controller.text.isEmpty
              ? null
              : IconButton(
                  tooltip: 'Clear search',
                  onPressed: () {
                    controller.clear();
                    onChanged();
                  },
                  icon: const Icon(Icons.close_rounded, size: 17),
                ),
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 8,
            vertical: 8,
          ),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(20),
            borderSide: BorderSide.none,
          ),
        ),
      ),
    );
  }
}

class _BrandLockup extends StatelessWidget {
  const _BrandLockup();

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
    decoration: BoxDecoration(
      color: const Color(0xFFFFF8F1),
      borderRadius: BorderRadius.circular(8),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Image.asset('images/badge.png', width: 29, height: 29),
        const SizedBox(width: 7),
        Image.asset('images/name.png', width: 75, height: 25),
      ],
    ),
  );
}

class _CampusPicker extends StatelessWidget {
  const _CampusPicker({required this.selected, required this.onChanged});

  final String selected;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      const Icon(Icons.location_on_outlined, color: _orange, size: 19),
      const SizedBox(width: 6),
      Text(
        'Showing',
        style: Theme.of(context).textTheme.bodySmall?.copyWith(
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
      ),
      const SizedBox(width: 5),
      PopupMenuButton<String>(
        initialValue: selected,
        onSelected: onChanged,
        itemBuilder: (context) => const [
          PopupMenuItem(value: 'For you', child: Text('For you')),
          PopupMenuItem(
            value: 'Nearby campuses',
            child: Text('Nearby campuses'),
          ),
          PopupMenuItem(value: 'Everywhere', child: Text('Everywhere')),
        ],
        child: Row(
          children: [
            Text(selected, style: const TextStyle(fontWeight: FontWeight.w900)),
            const Icon(Icons.keyboard_arrow_down_rounded, size: 20),
          ],
        ),
      ),
      const Spacer(),
      Text(
        '25 km',
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
      ),
    ],
  );
}

class _WelcomeBanner extends StatelessWidget {
  const _WelcomeBanner({required this.onSell});

  final VoidCallback onSell;

  @override
  Widget build(BuildContext context) => Container(
    height: 220,
    padding: const EdgeInsets.fromLTRB(16, 10, 4, 10),
    decoration: BoxDecoration(
      color: const Color(0xFFFFECDD),
      borderRadius: BorderRadius.circular(8),
    ),
    child: Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                'Good finds,\ncloser to home.',
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  color: _navy,
                  fontWeight: FontWeight.w900,
                  height: 1.08,
                ),
              ),
              const SizedBox(height: 4),
              const Text(
                'Buy, sell and find on campus.',
                style: TextStyle(color: _navy),
              ),
              const SizedBox(height: 8),
              TextButton.icon(
                onPressed: onSell,
                style: TextButton.styleFrom(
                  foregroundColor: Colors.white,
                  backgroundColor: _orange,
                  minimumSize: const Size(128, 44),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 9,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(7),
                  ),
                ),
                icon: const Icon(Icons.add_rounded, size: 18),
                label: const Text('Sell item', maxLines: 1, softWrap: false),
              ),
            ],
          ),
        ),
        Flexible(
          child: Image.asset('images/full_branding.png', width: 88, height: 88),
        ),
      ],
    ),
  );
}

class _SectionHeading extends StatelessWidget {
  const _SectionHeading({
    required this.title,
    required this.action,
    required this.onAction,
  });

  final String title;
  final String action;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: Text(
          title,
          style: Theme.of(
            context,
          ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w900),
        ),
      ),
      TextButton(onPressed: onAction, child: Text(action)),
    ],
  );
}

class _InterleavedListingFeed extends StatelessWidget {
  const _InterleavedListingFeed({
    required this.listings,
    required this.allListings,
    required this.shops,
    required this.favorites,
    required this.onOpenListing,
    required this.onFavorite,
    required this.onShare,
    required this.onOpenStore,
  });

  final List<_Listing> listings;
  final List<_Listing> allListings;
  final List<VendorShop> shops;
  final Set<String> favorites;
  final void Function(_Listing listing) onOpenListing;
  final void Function(String listingId) onFavorite;
  final void Function(_Listing listing) onShare;
  final void Function(VendorShop shop) onOpenStore;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final columns = constraints.maxWidth > 800
          ? 4
          : constraints.maxWidth > 560
          ? 3
          : 2;
      final itemsPerGroup = columns * 3;
      final groups = <Widget>[];
      void addStore(VendorShop shop) {
        groups.add(const SizedBox(height: 12));
        groups.add(
          _InterleavedStoreCard(
            shop: shop,
            listings: allListings
                .where((listing) => listing.sellerId == shop.ownerId)
                .take(12)
                .toList(growable: false),
            onTap: () => onOpenStore(shop),
            onOpenListing: onOpenListing,
          ),
        );
        groups.add(const SizedBox(height: 12));
      }

      var shownShops = 0;
      for (var start = 0; start < listings.length; start += itemsPerGroup) {
        final end = (start + itemsPerGroup) > listings.length
            ? listings.length
            : start + itemsPerGroup;
        final group = listings.sublist(start, end);
        groups.add(
          GridView.builder(
            itemCount: group.length,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: columns,
              crossAxisSpacing: 12,
              mainAxisSpacing: 12,
              childAspectRatio: 0.60,
            ),
            itemBuilder: (context, index) {
              final listing = group[index];
              return _ListingCard(
                listing: listing,
                isFavorite: favorites.contains(listing.id),
                onTap: () => onOpenListing(listing),
                onFavorite: () => onFavorite(listing.id),
                onShare: () => onShare(listing),
              );
            },
          ),
        );
        final rowsInBatch = (group.length + columns - 1) ~/ columns;
        final isLastBatch = end >= listings.length;
        // One store after every 3 full rows of products. When fewer than 3
        // rows remain at the end, the next store takes the following row
        // (e.g. 2 product rows -> store on row 3).
        final showStoreHere =
            shownShops < shops.length &&
            (rowsInBatch >= 3 || (isLastBatch && rowsInBatch > 0));
        if (showStoreHere) {
          addStore(shops[shownShops]);
          shownShops++;
        }
      }
      // More stores than products: show the remaining stores one after another
      // instead of hiding them behind an empty feed.
      while (shownShops < shops.length) {
        addStore(shops[shownShops]);
        shownShops++;
      }
      return Column(children: groups);
    },
  );
}

class _InterleavedStoreCard extends StatelessWidget {
  const _InterleavedStoreCard({
    required this.shop,
    required this.listings,
    required this.onTap,
    required this.onOpenListing,
  });

  final VendorShop shop;
  final List<_Listing> listings;
  final VoidCallback onTap;
  final void Function(_Listing listing) onOpenListing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: theme.colorScheme.surface,
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                CircleAvatar(
                  radius: 20,
                  backgroundColor: const Color(0xFFFFECDD),
                  backgroundImage: shop.logoPath?.isNotEmpty == true
                      ? campyImageProvider(
                          StorageService(
                            client: Supabase.instance.client,
                          ).publicUrl(shop.logoPath!),
                        )
                      : null,
                  child: shop.logoPath?.isNotEmpty == true
                      ? null
                      : const Icon(
                          Icons.storefront_rounded,
                          color: _navy,
                          size: 22,
                        ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              shop.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                          ),
                          if (shop.isVerified) ...[
                            const SizedBox(width: 5),
                            const Icon(
                              Icons.verified_rounded,
                              color: _verifiedGreen,
                              size: 16,
                            ),
                          ],
                        ],
                      ),
                      Text(
                        shop.ratingCount == 0
                            ? 'New store'
                            : '${shop.ratingAvg.toStringAsFixed(1)} · ${shop.ratingCount} reviews',
                        style: theme.textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
                TextButton(onPressed: onTap, child: const Text('View store')),
              ],
            ),
            const SizedBox(height: 10),
            SizedBox(
              height: 150,
              child: listings.isEmpty
                  ? const Center(child: Text('No products from this store yet'))
                  : ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: listings.length,
                      separatorBuilder: (_, _) => const SizedBox(width: 10),
                      itemBuilder: (context, index) {
                        final listing = listings[index];
                        final photos = listing.photoUrls;
                        return SizedBox(
                          width: 132,
                          child: InkWell(
                            onTap: () => onOpenListing(listing),
                            borderRadius: BorderRadius.circular(10),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(10),
                                  child: AspectRatio(
                                    aspectRatio: 4 / 3,
                                    child: photos.isEmpty
                                        ? Container(
                                            color: theme
                                                .colorScheme
                                                .surfaceContainerHighest,
                                            child: const Icon(
                                              Icons.storefront_outlined,
                                            ),
                                          )
                                        : CampyImage(
                                            photos.first,
                                            fit: BoxFit.cover,
                                            errorWidget: Container(
                                              color: theme
                                                  .colorScheme
                                                  .surfaceContainerHighest,
                                              child: const Icon(
                                                Icons.broken_image_outlined,
                                              ),
                                            ),
                                          ),
                                  ),
                                ),
                                const SizedBox(height: 5),
                                Text(
                                  listing.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                                Text(
                                  listing.priceLabel,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: _orange,
                                    fontWeight: FontWeight.w900,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ListingCard extends StatefulWidget {
  const _ListingCard({
    required this.listing,
    required this.isFavorite,
    required this.onTap,
    required this.onFavorite,
    required this.onShare,
  });

  final _Listing listing;
  final bool isFavorite;
  final VoidCallback onTap;
  final VoidCallback onFavorite;
  final VoidCallback onShare;

  @override
  State<_ListingCard> createState() => _ListingCardState();
}

class _ListingCardState extends State<_ListingCard> {
  final _photoController = PageController();
  int _photoIndex = 0;
  Timer? _shuffleTimer;

  @override
  void initState() {
    super.initState();
    _syncShuffleTimer();
  }

  @override
  void didUpdateWidget(covariant _ListingCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.listing.photoUrls.length != widget.listing.photoUrls.length) {
      _photoIndex = 0;
      _syncShuffleTimer();
    }
  }

  /// Rotates through a listing's photos so a multi-image card keeps moving.
  void _syncShuffleTimer() {
    _shuffleTimer?.cancel();
    if (widget.listing.photoUrls.length < 2) return;
    _shuffleTimer = Timer.periodic(const Duration(seconds: 4), (_) {
      if (!mounted || !_photoController.hasClients) return;
      final count = widget.listing.photoUrls.length;
      if (count < 2) return;
      _photoController.animateToPage(
        (_photoIndex + 1) % count,
        duration: const Duration(milliseconds: 450),
        curve: Curves.easeInOut,
      );
    });
  }

  @override
  void dispose() {
    _shuffleTimer?.cancel();
    _photoController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final listing = widget.listing;
    final photos = listing.photoUrls;
    final isOnPromotion = listing.isOnPromotion;
    final promotionBackground = theme.brightness == Brightness.dark
        ? const Color(0xFF1E3328)
        : _promotionBackground;
    final promotionPrice = theme.brightness == Brightness.dark
        ? const Color(0xFF8FE0AD)
        : _promotionGreen;
    return Material(
      color: isOnPromotion ? promotionBackground : theme.colorScheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color: isOnPromotion
              ? _promotionGreen.withValues(alpha: 0.45)
              : Colors.transparent,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: widget.onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Listings without a photo (common for tutoring) skip the image
            // area entirely instead of showing an empty placeholder.
            if (photos.isEmpty)
              Align(
                alignment: Alignment.centerRight,
                child: Padding(
                  padding: const EdgeInsets.only(top: 2, right: 2),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        tooltip: widget.isFavorite
                            ? 'Remove from saved'
                            : 'Save listing',
                        onPressed: widget.onFavorite,
                        iconSize: 18,
                        icon: Icon(
                          widget.isFavorite
                              ? Icons.favorite_rounded
                              : Icons.favorite_border_rounded,
                          color: _orange,
                        ),
                      ),
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        tooltip: 'Share',
                        onPressed: widget.onShare,
                        iconSize: 18,
                        icon: const Icon(Icons.share_outlined, color: _teal),
                      ),
                    ],
                  ),
                ),
              )
            else
              AspectRatio(
                aspectRatio: 4 / 3,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    PageView.builder(
                      controller: _photoController,
                      itemCount: photos.length,
                      onPageChanged: (value) =>
                          setState(() => _photoIndex = value),
                      itemBuilder: (context, index) => CampyImage(
                        photos[index],
                        fit: BoxFit.cover,
                        errorWidget: Container(
                          color: theme.colorScheme.surfaceContainerHighest,
                          child: Icon(
                            Icons.broken_image_outlined,
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ),
                    if (photos.length > 1)
                      Positioned(
                        bottom: 6,
                        left: 0,
                        right: 0,
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            for (var i = 0; i < photos.length; i++)
                              Container(
                                width: 6,
                                height: 6,
                                margin: const EdgeInsets.symmetric(
                                  horizontal: 2,
                                ),
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: i == _photoIndex
                                      ? _orange
                                      : Colors.white.withValues(alpha: 0.75),
                                ),
                              ),
                          ],
                        ),
                      ),
                    if (isOnPromotion)
                      Positioned(
                        top: 8,
                        left: 8,
                        child: _SaleBadge(
                          discountPercent: listing.promoDiscountPercent!,
                        ),
                      ),
                    Positioned(
                      top: 2,
                      right: 2,
                      child: Column(
                        children: [
                          Material(
                            color: theme.colorScheme.surface.withValues(
                              alpha: 0.85,
                            ),
                            shape: const CircleBorder(),
                            child: IconButton(
                              visualDensity: VisualDensity.compact,
                              tooltip: widget.isFavorite
                                  ? 'Remove from saved'
                                  : 'Save listing',
                              onPressed: widget.onFavorite,
                              iconSize: 18,
                              icon: Icon(
                                widget.isFavorite
                                    ? Icons.favorite_rounded
                                    : Icons.favorite_border_rounded,
                                color: _orange,
                              ),
                            ),
                          ),
                          const SizedBox(height: 2),
                          Material(
                            color: theme.colorScheme.surface.withValues(
                              alpha: 0.85,
                            ),
                            shape: const CircleBorder(),
                            child: IconButton(
                              visualDensity: VisualDensity.compact,
                              tooltip: 'Share',
                              onPressed: widget.onShare,
                              iconSize: 18,
                              icon: const Icon(
                                Icons.share_outlined,
                                color: _teal,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          listing.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w900),
                        ),
                      ),
                      if (listing.isRent) ...[
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: _teal.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: const Text(
                            'Rent',
                            style: TextStyle(
                              color: _teal,
                              fontSize: 10,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                        ),
                      ],
                      if (isOnPromotion && photos.isEmpty)
                        _SaleBadge(
                          discountPercent: listing.promoDiscountPercent!,
                        ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    '${listing.category} · ${listing.quantityAvailable} available',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall,
                  ),
                  const SizedBox(height: 3),
                  Row(
                    children: [
                      const Icon(Icons.place_outlined, size: 13, color: _teal),
                      const SizedBox(width: 3),
                      Expanded(
                        child: Text(
                          listing.meetupLabel,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      const Icon(
                        Icons.star_rounded,
                        size: 13,
                        color: Color(0xFFE3A008),
                      ),
                      const SizedBox(width: 3),
                      Text(
                        listing.ratingCount == 0
                            ? 'New'
                            : '${listing.ratingAvg.toStringAsFixed(1)} (${listing.ratingCount})',
                        style: theme.textTheme.bodySmall,
                      ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  if (isOnPromotion && !listing.isFree)
                    SizedBox(
                      width: double.infinity,
                      child: FittedBox(
                        alignment: Alignment.centerLeft,
                        fit: BoxFit.scaleDown,
                        child: Text(
                          'UGX ${_formatUgx(listing.priceUgx)}',
                          style: TextStyle(
                            color: theme.colorScheme.onSurfaceVariant,
                            fontSize: 11,
                            decoration: TextDecoration.lineThrough,
                          ),
                        ),
                      ),
                    ),
                  SizedBox(
                    width: double.infinity,
                    child: FittedBox(
                      alignment: Alignment.centerLeft,
                      fit: BoxFit.scaleDown,
                      child: Text(
                        listing.priceLabel,
                        style: TextStyle(
                          color: isOnPromotion ? promotionPrice : _orange,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SaleBadge extends StatelessWidget {
  const _SaleBadge({required this.discountPercent});

  final int discountPercent;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
    decoration: BoxDecoration(
      gradient: const LinearGradient(
        colors: [Color(0xFF34A853), _promotionGreen],
      ),
      borderRadius: BorderRadius.circular(20),
      boxShadow: [
        BoxShadow(
          color: _promotionGreen.withValues(alpha: 0.25),
          blurRadius: 8,
          offset: const Offset(0, 3),
        ),
      ],
    ),
    child: Text(
      '$discountPercent% OFF',
      style: const TextStyle(
        color: Colors.white,
        fontSize: 10,
        fontWeight: FontWeight.w900,
      ),
    ),
  );
}

/// A compact, icon-led fact chip used in the listing detail sheet.
class _InfoChip extends StatelessWidget {
  const _InfoChip({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 15, color: _teal),
          const SizedBox(width: 6),
          Text(
            label,
            style: theme.textTheme.labelLarge?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}

/// A labelled detail line (icon, caption and value) for the detail sheet.
class _InfoRow extends StatelessWidget {
  const _InfoRow({
    required this.icon,
    required this.label,
    required this.value,
  });

  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 18, color: _teal),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 1),
              Text(value, style: theme.textTheme.bodyMedium),
            ],
          ),
        ),
      ],
    );
  }
}

class _PurchaseSheet extends StatefulWidget {
  const _PurchaseSheet({
    required this.listing,
    required this.client,
    required this.onConfirm,
    required this.onAddToCart,
    this.onReviewsChanged,
    this.onSendInChat,
    this.onMessageSeller,
    this.onDownloadSoftCopy,
    this.onViewStore,
  });

  final _Listing listing;
  final SupabaseClient? client;
  final Future<void> Function(int) onConfirm;
  final ValueChanged<int> onAddToCart;
  final VoidCallback? onReviewsChanged;
  final Future<void> Function()? onSendInChat;
  final Future<void> Function()? onMessageSeller;

  /// Downloads the soft-copy file. Non-null only for listings that ship a
  /// downloadable PDF/Word book.
  final Future<void> Function()? onDownloadSoftCopy;

  /// Opens the seller's public store. Non-null only when the seller has one.
  final VoidCallback? onViewStore;

  @override
  State<_PurchaseSheet> createState() => _PurchaseSheetState();
}

class _PurchaseSheetState extends State<_PurchaseSheet> {
  int _quantity = 1;
  final _photoController = PageController();
  int _photoIndex = 0;
  late double _ratingAverage;
  late int _ratingCount;
  bool _placing = false;
  bool _downloading = false;

  @override
  void initState() {
    super.initState();
    _ratingAverage = widget.listing.ratingAvg;
    _ratingCount = widget.listing.ratingCount;
  }

  @override
  void dispose() {
    _photoController.dispose();
    super.dispose();
  }

  /// Places the order request while showing a spinner, so the tap never looks
  /// like it did nothing during the payment round-trip.
  Future<void> _placeOrder() async {
    if (_placing) return;
    setState(() => _placing = true);
    try {
      await widget.onConfirm(_quantity);
    } finally {
      if (mounted) setState(() => _placing = false);
    }
  }

  /// Downloads the soft-copy file with a spinner while the signed URL is
  /// fetched and the file is opened.
  Future<void> _download() async {
    if (_downloading) return;
    setState(() => _downloading = true);
    try {
      await widget.onDownloadSoftCopy?.call();
    } finally {
      if (mounted) setState(() => _downloading = false);
    }
  }

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    padding: const EdgeInsets.fromLTRB(20, 20, 20, 28),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Align(
          alignment: Alignment.topRight,
          child: IconButton(
            tooltip: 'Close checkout',
            onPressed: () => Navigator.of(context).pop(),
            icon: const Icon(Icons.close_rounded),
          ),
        ),
        if (widget.listing.photoUrls.isNotEmpty) ...[
          _buildPhotoCarousel(context),
          const SizedBox(height: 16),
        ],
        Text(
          widget.listing.title,
          style: Theme.of(
            context,
          ).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w900),
        ),
        const SizedBox(height: 6),
        if (widget.listing.isOnPromotion && !widget.listing.isFree)
          Text(
            'UGX ${_formatUgx(widget.listing.priceUgx)}',
            style: TextStyle(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
              decoration: TextDecoration.lineThrough,
            ),
          ),
        Text(
          widget.listing.priceLabel,
          style: const TextStyle(color: _orange, fontWeight: FontWeight.w900),
        ),
        const SizedBox(height: 4),
        Row(
          children: [
            if (_ratingCount > 0) ...[
              _ReviewStars(rating: _ratingAverage, size: 17),
              const SizedBox(width: 6),
              Text(
                '${_ratingAverage.toStringAsFixed(1)} · '
                '$_ratingCount ${_ratingCount == 1 ? 'review' : 'reviews'}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ] else
              Text(
                'No reviews yet',
                style: Theme.of(context).textTheme.bodySmall,
              ),
          ],
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            _InfoChip(
              icon: Icons.inventory_2_outlined,
              label: '${widget.listing.quantityAvailable} available',
            ),
            _InfoChip(
              icon: Icons.workspace_premium_outlined,
              label: _conditionLabel(widget.listing.condition),
            ),
            _InfoChip(
              icon: Icons.category_outlined,
              label: widget.listing.category,
            ),
            if (widget.listing.bookFormat == 'soft')
              const _InfoChip(
                icon: Icons.menu_book_outlined,
                label: 'Soft copy',
              )
            else if (widget.listing.bookFormat == 'hard')
              const _InfoChip(
                icon: Icons.menu_book_outlined,
                label: 'Hard copy',
              ),
          ],
        ),
        const SizedBox(height: 14),
        _InfoRow(
          icon: Icons.place_outlined,
          label: 'Pickup',
          value: widget.listing.location,
        ),
        if ((widget.listing.placeNote ?? '').trim().isNotEmpty) ...[
          const SizedBox(height: 10),
          _InfoRow(
            icon: Icons.sticky_note_2_outlined,
            label: 'Note',
            value: widget.listing.placeNote!.trim(),
          ),
        ],
        if (widget.listing.description.trim().isNotEmpty) ...[
          const SizedBox(height: 10),
          _InfoRow(
            icon: Icons.notes_outlined,
            label: 'Description',
            value: widget.listing.description.trim(),
          ),
        ],
        if (widget.listing.isRent) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: _teal.withValues(alpha: 0.10),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(Icons.badge_outlined, size: 18, color: _teal),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'This is a rental. Bring a valid student or national ID for '
                    'identification; the seller keeps it and returns it once the '
                    'item is handed back.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              ],
            ),
          ),
        ],
        if (widget.onDownloadSoftCopy != null) ...[
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: _orange.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(
                      Icons.menu_book_outlined,
                      size: 18,
                      color: _orange,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        widget.listing.isComplimentary
                            ? 'This book is a soft copy — download it right away.'
                            : 'This is a soft copy. Download it once your payment '
                                  'is complete.',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                FilledButton.icon(
                  onPressed: _downloading ? null : _download,
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(46),
                  ),
                  icon: _downloading
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.download_rounded, size: 18),
                  label: Text(
                    widget.listing.isComplimentary
                        ? 'Download book'
                        : 'Download soft copy',
                  ),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 16),
        Row(
          children: [
            const Expanded(child: Text('Quantity')),
            IconButton(
              tooltip: 'Decrease quantity',
              onPressed: _quantity > 1
                  ? () => setState(() => _quantity--)
                  : null,
              icon: const Icon(Icons.remove_circle_outline_rounded),
            ),
            Text(
              '$_quantity',
              style: const TextStyle(fontWeight: FontWeight.w900),
            ),
            IconButton(
              tooltip: 'Increase quantity',
              onPressed: _quantity < widget.listing.quantityAvailable
                  ? () => setState(() => _quantity++)
                  : null,
              icon: const Icon(Icons.add_circle_outline_rounded),
            ),
          ],
        ),
        const SizedBox(height: 10),
        FilledButton(
          onPressed: _placing ? null : _placeOrder,
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(50)),
          child: _placing
              ? const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Text(
                  widget.listing.isRent
                      ? 'Request rental'
                      : 'Confirm order request',
                ),
        ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: () {
            widget.onAddToCart(_quantity);
            Navigator.of(context).pop();
          },
          style: OutlinedButton.styleFrom(
            minimumSize: const Size.fromHeight(50),
          ),
          icon: const Icon(Icons.add_shopping_cart_rounded, size: 18),
          label: const Text('Add to cart'),
        ),
        const SizedBox(height: 8),
        Text(
          'The seller will be notified. Chat opens when they accept.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        if (widget.onMessageSeller != null) ...[
          const SizedBox(height: 4),
          OutlinedButton.icon(
            onPressed: () async {
              await widget.onMessageSeller?.call();
            },
            style: OutlinedButton.styleFrom(
              minimumSize: const Size.fromHeight(50),
            ),
            icon: const Icon(Icons.chat_bubble_outline_rounded, size: 18),
            label: const Text('Message seller'),
          ),
        ],
        if (widget.onSendInChat != null) ...[
          const SizedBox(height: 4),
          TextButton.icon(
            onPressed: widget.onSendInChat,
            icon: const Icon(Icons.send_rounded, size: 18),
            label: const Text('Send in a Campy chat'),
          ),
        ],
        if (widget.onViewStore != null) ...[
          const SizedBox(height: 4),
          TextButton.icon(
            onPressed: widget.onViewStore,
            icon: const Icon(Icons.storefront_rounded, size: 18),
            label: const Text('View store'),
          ),
        ],
        const SizedBox(height: 14),
        _ListingReviewsSection(
          client: widget.client,
          listingId: widget.listing.id,
          sellerId: widget.listing.sellerId,
          onRatingChanged: (average, count) {
            if (!mounted) return;
            setState(() {
              _ratingAverage = average;
              _ratingCount = count;
            });
          },
          onReviewSubmitted: widget.onReviewsChanged,
        ),
      ],
    ),
  );

  Widget _buildPhotoCarousel(BuildContext context) {
    final theme = Theme.of(context);
    final photos = widget.listing.photoUrls;
    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: AspectRatio(
        aspectRatio: 4 / 3,
        child: Stack(
          fit: StackFit.expand,
          children: [
            PageView.builder(
              controller: _photoController,
              itemCount: photos.length,
              onPageChanged: (value) => setState(() => _photoIndex = value),
              itemBuilder: (context, index) => GestureDetector(
                onTap: () => _openFullScreen(context, index),
                child: CampyImage(
                  photos[index],
                  fit: BoxFit.cover,
                  errorWidget: Container(
                    color: theme.colorScheme.surfaceContainerHighest,
                    child: Icon(
                      Icons.broken_image_outlined,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
            ),
            if (photos.length > 1)
              Positioned(
                bottom: 8,
                left: 0,
                right: 0,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    for (var i = 0; i < photos.length; i++)
                      Container(
                        width: 7,
                        height: 7,
                        margin: const EdgeInsets.symmetric(horizontal: 2.5),
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: i == _photoIndex
                              ? _orange
                              : Colors.white.withValues(alpha: 0.75),
                        ),
                      ),
                  ],
                ),
              ),
            Positioned(
              top: 8,
              right: 8,
              child: Material(
                color: Colors.black.withValues(alpha: 0.45),
                shape: const CircleBorder(),
                child: IconButton(
                  visualDensity: VisualDensity.compact,
                  tooltip: 'View full screen',
                  onPressed: () => _openFullScreen(context, _photoIndex),
                  iconSize: 18,
                  icon: const Icon(
                    Icons.fullscreen_rounded,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _openFullScreen(BuildContext context, int startIndex) {
    final photos = widget.listing.photoUrls;
    showDialog<void>(
      context: context,
      barrierColor: Colors.black,
      builder: (context) => _PhotoViewer(
        photos: photos,
        initialIndex: startIndex,
        title: widget.listing.title,
      ),
    );
  }
}

class _ListingReviewsSection extends StatefulWidget {
  const _ListingReviewsSection({
    required this.client,
    required this.listingId,
    required this.sellerId,
    required this.onRatingChanged,
    this.onReviewSubmitted,
  });

  final SupabaseClient? client;
  final String listingId;
  final String? sellerId;
  final void Function(double average, int count) onRatingChanged;
  final VoidCallback? onReviewSubmitted;

  @override
  State<_ListingReviewsSection> createState() => _ListingReviewsSectionState();
}

class _ListingReviewsSectionState extends State<_ListingReviewsSection> {
  final _commentController = TextEditingController();
  List<Map<String, dynamic>> _reviews = const [];
  int _selectedStars = 0;
  bool _isLoading = true;
  bool _isSubmitting = false;
  bool _canReview = false;
  String? _reviewsError;
  String? _eligibilityError;
  String _eligibilityMessage =
      'Sign in and complete a purchase to leave a review.';
  String? _submitError;

  @override
  void initState() {
    super.initState();
    unawaited(_loadReviews());
  }

  @override
  void dispose() {
    _commentController.dispose();
    super.dispose();
  }

  Future<void> _loadReviews() async {
    final client = widget.client;
    if (client == null) {
      if (mounted) setState(() => _isLoading = false);
      return;
    }

    if (mounted) {
      setState(() {
        _isLoading = true;
        _reviewsError = null;
        _eligibilityError = null;
      });
    }

    try {
      final rows = await client
          .from('listing_reviews_public')
          .select(
            'id,reviewer_id,reviewer_name,reviewer_photo_url,stars,comment,created_at',
          )
          .eq('listing_id', widget.listingId)
          .order('created_at', ascending: false);
      final reviews = List<Map<String, dynamic>>.from(rows);

      final listing = await client
          .from('listings')
          .select('rating_avg,rating_count')
          .eq('id', widget.listingId)
          .maybeSingle();
      final average = (listing?['rating_avg'] as num?)?.toDouble() ?? 0;
      final count = (listing?['rating_count'] as num?)?.toInt() ?? 0;

      var canReview = false;
      var eligibilityMessage =
          'Sign in and complete a purchase to leave a review.';
      String? eligibilityError;
      final userId = client.auth.currentUser?.id;
      if (userId != null) {
        if (widget.sellerId == userId) {
          eligibilityMessage = 'You cannot review your own product.';
        } else if (widget.sellerId == null) {
          eligibilityMessage = 'This product is not available for reviews.';
        } else {
          try {
            final ownReview = reviews.any(
              (review) => review['reviewer_id'] == userId,
            );
            if (ownReview) {
              eligibilityMessage = "You've already reviewed this product.";
            } else {
              final completedDeals = await client
                  .from('deals')
                  .select('id')
                  .eq('listing_id', widget.listingId)
                  .eq('buyer_id', userId)
                  .eq('status', 'completed')
                  .limit(1);
              canReview = completedDeals.isNotEmpty;
              eligibilityMessage = canReview
                  ? ''
                  : 'Complete a purchase of this product to leave a review.';
            }
          } catch (error) {
            eligibilityError = userFacingError(
              error,
              fallback:
                  'We could not check whether you can review this product. '
                  'Please try again.',
            );
          }
        }
      }

      if (!mounted) return;
      setState(() {
        _reviews = reviews;
        _isLoading = false;
        _canReview = canReview;
        _eligibilityMessage = eligibilityMessage;
        _eligibilityError = eligibilityError;
      });
      widget.onRatingChanged(average, count);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _reviewsError = userFacingError(
          error,
          fallback: 'Could not load product reviews. Please try again.',
        );
      });
    }
  }

  Future<void> _submitReview() async {
    if (_isSubmitting) return;
    final client = widget.client;
    final userId = client?.auth.currentUser?.id;
    if (client == null || userId == null) {
      setState(() => _submitError = 'Sign in before submitting a review.');
      return;
    }
    if (_selectedStars < 1 || _selectedStars > 5) {
      setState(() => _submitError = 'Choose a star rating first.');
      return;
    }
    final sellerId = widget.sellerId;
    if (sellerId == null) {
      setState(() => _submitError = 'This product cannot be reviewed.');
      return;
    }

    setState(() {
      _isSubmitting = true;
      _submitError = null;
    });
    try {
      final comment = _commentController.text.trim();
      await client.from('listing_reviews').insert({
        'listing_id': widget.listingId,
        'reviewer_id': userId,
        'reviewed_seller_id': sellerId,
        'stars': _selectedStars,
        'comment': comment.isEmpty ? null : comment,
      });
      _commentController.clear();
      _selectedStars = 0;
      await _loadReviews();
      widget.onReviewSubmitted?.call();
    } on PostgrestException catch (error) {
      if (!mounted) return;
      setState(() {
        _submitError = error.code == '23505'
            ? "You've already reviewed this product."
            : 'Could not submit your review. Make sure you have completed a '
                  'purchase, then try again.';
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _submitError = userFacingError(
          error,
          fallback: 'Could not submit your review. Please try again.',
        );
      });
    } finally {
      if (mounted) setState(() => _isSubmitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withValues(
          alpha: 0.45,
        ),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Product reviews',
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 10),
          if (_isLoading)
            const Center(
              child: Padding(
                padding: EdgeInsets.all(12),
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            )
          else if (_reviewsError != null)
            Row(
              children: [
                Expanded(
                  child: Text(
                    _reviewsError!,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.error,
                    ),
                  ),
                ),
                TextButton(onPressed: _loadReviews, child: const Text('Retry')),
              ],
            )
          else if (_reviews.isEmpty)
            Text(
              'Be the first to review this product.',
              style: theme.textTheme.bodySmall,
            )
          else
            for (var index = 0; index < _reviews.length; index++) ...[
              if (index > 0) const Divider(height: 18),
              _buildReview(context, _reviews[index]),
            ],
          const SizedBox(height: 14),
          if (_eligibilityError != null)
            Text(
              _eligibilityError!,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.error,
              ),
            )
          else if (_canReview)
            _buildReviewForm(context)
          else
            Text(
              _eligibilityMessage,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildReview(BuildContext context, Map<String, dynamic> review) {
    final theme = Theme.of(context);
    final client = widget.client;
    final photoPath = review['reviewer_photo_url'] as String?;
    final photoUrl = photoPath == null || photoPath.isEmpty || client == null
        ? null
        : client.storage.from(StorageService.bucket).getPublicUrl(photoPath);
    final reviewerName =
        (review['reviewer_name'] as String?)?.trim().isNotEmpty == true
        ? (review['reviewer_name'] as String).trim()
        : 'Campus member';
    final stars = (review['stars'] as num?)?.toInt() ?? 0;
    final comment = (review['comment'] as String?)?.trim() ?? '';
    final createdAt = DateTime.tryParse('${review['created_at']}')?.toLocal();

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        CircleAvatar(
          radius: 21,
          backgroundColor: theme.colorScheme.surfaceContainerHighest,
          child: ClipOval(
            child: photoUrl == null
                ? Icon(
                    Icons.person_outline_rounded,
                    color: theme.colorScheme.onSurfaceVariant,
                  )
                : Image.network(
                    photoUrl,
                    width: 42,
                    height: 42,
                    fit: BoxFit.cover,
                    errorBuilder: (context, error, stackTrace) => Icon(
                      Icons.person_outline_rounded,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      reviewerName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  if (createdAt != null)
                    Text(
                      '${createdAt.day}/${createdAt.month}/${createdAt.year}',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 2),
              _ReviewStars(rating: stars.toDouble(), size: 16),
              if (comment.isNotEmpty) ...[
                const SizedBox(height: 5),
                Text(comment, style: theme.textTheme.bodySmall),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildReviewForm(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Leave a review',
          style: theme.textTheme.titleSmall?.copyWith(
            fontWeight: FontWeight.w800,
          ),
        ),
        Row(
          children: [
            for (var star = 1; star <= 5; star++)
              IconButton(
                tooltip: '$star star${star == 1 ? '' : 's'}',
                onPressed: _isSubmitting
                    ? null
                    : () => setState(() {
                        _selectedStars = star;
                        _submitError = null;
                      }),
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 38, minHeight: 40),
                icon: Icon(
                  _selectedStars >= star
                      ? Icons.star_rounded
                      : Icons.star_outline_rounded,
                  color: _selectedStars >= star ? Colors.amber : null,
                  size: 30,
                ),
              ),
          ],
        ),
        TextField(
          controller: _commentController,
          maxLength: 2000,
          maxLines: 3,
          minLines: 2,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(
            hintText: 'Share a few words about the product (optional)',
            border: OutlineInputBorder(),
            counterText: '',
          ),
        ),
        if (_submitError != null) ...[
          const SizedBox(height: 6),
          Text(
            _submitError!,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.error,
            ),
          ),
        ],
        const SizedBox(height: 8),
        FilledButton(
          onPressed: _isSubmitting ? null : _submitReview,
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(44)),
          child: _isSubmitting
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('Submit review'),
        ),
      ],
    );
  }
}

class _ReviewStars extends StatelessWidget {
  const _ReviewStars({required this.rating, this.size = 18});

  final double rating;
  final double size;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      for (var star = 1; star <= 5; star++)
        Icon(
          rating >= star
              ? Icons.star_rounded
              : rating >= star - 0.5
              ? Icons.star_half_rounded
              : Icons.star_outline_rounded,
          color: rating >= star - 0.5
              ? Colors.amber
              : Theme.of(context).colorScheme.onSurfaceVariant,
          size: size,
        ),
    ],
  );
}

class _PhotoViewer extends StatefulWidget {
  const _PhotoViewer({
    required this.photos,
    required this.initialIndex,
    required this.title,
  });

  final List<String> photos;
  final int initialIndex;
  final String title;

  @override
  State<_PhotoViewer> createState() => _PhotoViewerState();
}

class _PhotoViewerState extends State<_PhotoViewer> {
  late final PageController _controller = PageController(
    initialPage: widget.initialIndex,
  );
  late int _index = widget.initialIndex;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Colors.black,
    appBar: AppBar(
      backgroundColor: Colors.black,
      foregroundColor: Colors.white,
      title: Text(
        widget.photos.length > 1
            ? '${widget.title} · ${_index + 1}/${widget.photos.length}'
            : widget.title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
    ),
    body: PageView.builder(
      controller: _controller,
      itemCount: widget.photos.length,
      onPageChanged: (value) => setState(() => _index = value),
      itemBuilder: (context, index) => InteractiveViewer(
        minScale: 1,
        maxScale: 4,
        child: Center(
          child: CampyImage(
            widget.photos[index],
            fit: BoxFit.contain,
            errorWidget: const Icon(
              Icons.broken_image_outlined,
              color: Colors.white54,
              size: 48,
            ),
          ),
        ),
      ),
    ),
  );
}

/// A single comment on a wanted post or gig.
class _WantedComment {
  const _WantedComment({
    required this.id,
    required this.body,
    required this.authorName,
    required this.authorUsername,
    required this.authorId,
    required this.authorVerified,
    required this.createdAt,
  });

  final String id;
  final String body;
  final String? authorName;
  final String? authorUsername;
  final String? authorId;
  final bool authorVerified;
  final DateTime? createdAt;
}

/// Loads and shows the comment thread for a wanted post or gig, with an inline
/// box to add a comment. Kept small and self-contained so it can be dropped
/// into either the post sheet or its own sheet.
class _WantedComments extends StatefulWidget {
  const _WantedComments({
    required this.client,
    required this.postId,
    required this.onOpenProfile,
    required this.onOpenUsername,
    this.onCountChanged,
  });

  final SupabaseClient client;
  final String postId;
  final ValueChanged<String> onOpenProfile;
  final ValueChanged<String> onOpenUsername;
  final ValueChanged<int>? onCountChanged;

  @override
  State<_WantedComments> createState() => _WantedCommentsState();
}

class _WantedCommentsState extends State<_WantedComments> {
  final _controller = TextEditingController();
  final _comments = <_WantedComment>[];
  bool _loading = true;
  bool _sending = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (mounted) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final rows = await widget.client
          .from('wanted_post_comments')
          .select('id,author_id,body,created_at')
          .eq('post_id', widget.postId)
          .order('created_at', ascending: true)
          .limit(200);
      final authorIds = rows
          .map((row) => row['author_id'] as String?)
          .whereType<String>()
          .toSet()
          .toList();
      final authors = <String, Map<String, dynamic>>{};
      if (authorIds.isNotEmpty) {
        try {
          final profiles = await widget.client
              .from('public_profiles')
              .select('id,name,username,is_verified')
              .inFilter('id', authorIds);
          for (final profile in profiles) {
            final id = profile['id'] as String?;
            if (id != null) authors[id] = profile;
          }
        } catch (_) {
          // Names are optional.
        }
      }
      if (!mounted) return;
      setState(() {
        _loading = false;
        _comments
          ..clear()
          ..addAll(
            rows.map(
              (row) => _WantedComment(
                id: row['id'] as String? ?? '',
                body: row['body'] as String? ?? '',
                authorName: authors[row['author_id']]?['name'] as String?,
                authorUsername:
                    authors[row['author_id']]?['username'] as String?,
                authorId: row['author_id'] as String?,
                authorVerified:
                    authors[row['author_id']]?['is_verified'] as bool? ?? false,
                createdAt: DateTime.tryParse(
                  row['created_at'] as String? ?? '',
                ),
              ),
            ),
          );
      });
      widget.onCountChanged?.call(_comments.length);
    } catch (_) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = 'Could not load comments.';
        });
      }
    }
  }

  Future<void> _send() async {
    final body = _controller.text.trim();
    if (body.isEmpty || _sending) return;
    if (widget.client.auth.currentUser == null) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Sign in to comment.')));
      }
      return;
    }
    setState(() => _sending = true);
    try {
      await widget.client.rpc(
        'add_wanted_comment',
        params: {'p_post_id': widget.postId, 'p_body': body},
      );
      _controller.clear();
      await _load();
    } on PostgrestException catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(error.message)));
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not post your comment.')),
        );
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  String _timeAgo(DateTime time) {
    final diff = DateTime.now().difference(time.toLocal());
    if (diff.inMinutes < 1) return 'Just now';
    if (diff.inMinutes < 60) return '${diff.inMinutes}m';
    if (diff.inHours < 24) return '${diff.inHours}h';
    if (diff.inDays < 7) return '${diff.inDays}d';
    return '${(diff.inDays / 7).floor()}w';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_loading)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 16),
            child: Center(child: CircularProgressIndicator()),
          )
        else if (_error != null)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    _error!,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.error,
                    ),
                  ),
                ),
                TextButton(onPressed: _load, child: const Text('Retry')),
              ],
            ),
          )
        else if (_comments.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text(
              'No comments yet. Start the conversation.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          )
        else
          for (final comment in _comments)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  CircleAvatar(
                    radius: 16,
                    backgroundColor: _orange.withValues(alpha: 0.15),
                    child: Text(
                      (comment.authorName?.trim().isNotEmpty ?? false)
                          ? comment.authorName!.trim()[0].toUpperCase()
                          : '?',
                      style: const TextStyle(
                        color: _orange,
                        fontWeight: FontWeight.w900,
                        fontSize: 12,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: InkWell(
                                onTap: comment.authorId == null
                                    ? null
                                    : () => widget.onOpenProfile(
                                        comment.authorId!,
                                      ),
                                child: _VerifiedName(
                                  name:
                                      (comment.authorName?.trim().isNotEmpty ??
                                          false)
                                      ? comment.authorName!.trim()
                                      : 'A student',
                                  verified: comment.authorVerified,
                                  style: theme.textTheme.bodyMedium?.copyWith(
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ),
                            ),
                            if (comment.authorUsername != null) ...[
                              const SizedBox(width: 6),
                              InkWell(
                                onTap: () => widget.onOpenUsername(
                                  comment.authorUsername!,
                                ),
                                child: Text(
                                  '@${comment.authorUsername}',
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: const Color(0xFF138A9E),
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ],
                            if (comment.createdAt != null) ...[
                              const SizedBox(width: 6),
                              Text(
                                _timeAgo(comment.createdAt!),
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 2),
                        InteractiveText(
                          text: comment.body,
                          style: theme.textTheme.bodyMedium,
                          onOpenLink: (url) =>
                              unawaited(_openExternalLink(context, url)),
                          onOpenMention: widget.onOpenUsername,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
        const SizedBox(height: 4),
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: MentionAutocompleteField(
                client: widget.client,
                controller: _controller,
                minLines: 1,
                maxLines: 4,
                textInputAction: TextInputAction.send,
                onSubmitted: (_) => _send(),
                decoration: const InputDecoration(
                  hintText: 'Add a comment',
                  isDense: true,
                ),
              ),
            ),
            IconButton(
              tooltip: 'Mention someone',
              onPressed: _sending
                  ? null
                  : () => unawaited(
                      _insertMention(context, widget.client, _controller),
                    ),
              icon: const Icon(Icons.alternate_email_rounded),
            ),
            const SizedBox(width: 8),
            IconButton.filled(
              tooltip: 'Post comment',
              onPressed: _sending ? null : _send,
              icon: _sending
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.send_rounded),
            ),
          ],
        ),
      ],
    );
  }
}

class _MentionPickerSheet extends StatefulWidget {
  const _MentionPickerSheet({required this.client});

  final SupabaseClient client;

  @override
  State<_MentionPickerSheet> createState() => _MentionPickerSheetState();
}

class _MentionPickerSheetState extends State<_MentionPickerSheet> {
  final _controller = TextEditingController();
  Timer? _debounce;
  Future<List<Map<String, dynamic>>>? _results;
  String _query = '';

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _search(String value) {
    _debounce?.cancel();
    final query = value.trim().toLowerCase().replaceAll(
      RegExp(r'[^a-z0-9._]'),
      '',
    );
    setState(() {
      _query = query;
      _results = null;
    });
    if (query.isEmpty) return;
    _debounce = Timer(const Duration(milliseconds: 250), () {
      if (!mounted || query != _query) return;
      setState(() {
        _results = widget.client
            .from('public_profiles')
            .select('id,name,username,photo_url')
            .ilike('username', '%$query%')
            .order('username')
            .limit(30);
      });
    });
  }

  @override
  Widget build(BuildContext context) => FractionallySizedBox(
    heightFactor: 0.78,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(18, 12, 18, 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Mention someone',
            style: Theme.of(
              context,
            ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w900),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _controller,
            autofocus: true,
            autocorrect: false,
            textCapitalization: TextCapitalization.none,
            onChanged: _search,
            decoration: const InputDecoration(
              prefixIcon: Icon(Icons.alternate_email_rounded),
              hintText: 'Search by username',
            ),
          ),
          const SizedBox(height: 12),
          Expanded(
            child: _query.isEmpty
                ? const Center(
                    child: Text('Type a username to find someone to mention.'),
                  )
                : _results == null
                ? const Center(child: CircularProgressIndicator())
                : FutureBuilder<List<Map<String, dynamic>>>(
                    future: _results,
                    builder: (context, snapshot) {
                      if (snapshot.hasError) {
                        return const Center(
                          child: Text('Could not search usernames. Try again.'),
                        );
                      }
                      if (!snapshot.hasData) {
                        return const Center(child: CircularProgressIndicator());
                      }
                      final profiles = snapshot.data!;
                      if (profiles.isEmpty) {
                        return const Center(
                          child: Text('No matching usernames found.'),
                        );
                      }
                      return ListView.separated(
                        itemCount: profiles.length,
                        separatorBuilder: (_, _) => const Divider(height: 1),
                        itemBuilder: (context, index) {
                          final profile = profiles[index];
                          final username = profile['username'] as String?;
                          if (username == null) return const SizedBox.shrink();
                          final photo = profile['photo_url'] as String?;
                          return ListTile(
                            leading: CircleAvatar(
                              backgroundImage: photo == null
                                  ? null
                                  : campyImageProvider(
                                      widget.client.storage
                                          .from(StorageService.bucket)
                                          .getPublicUrl(photo),
                                    ),
                              child: photo == null
                                  ? const Icon(Icons.person_outline_rounded)
                                  : null,
                            ),
                            title: Text(
                              profile['name'] as String? ?? 'Campus member',
                            ),
                            subtitle: Text('@$username'),
                            onTap: () => Navigator.of(context).pop(username),
                          );
                        },
                      );
                    },
                  ),
          ),
        ],
      ),
    ),
  );
}

/// Round avatar for a wanted-request author, tap-through to their profile.
class _WantedAvatar extends StatelessWidget {
  const _WantedAvatar({required this.post, this.radius = 20, this.onTap});

  final _WantedPost post;
  final double radius;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final photo = post.authorPhotoUrl;
    final name = post.authorName?.trim() ?? '';
    final initial = name.isNotEmpty ? name[0].toUpperCase() : '?';
    final showPhoto = photo != null && photo.isNotEmpty;
    return GestureDetector(
      onTap: onTap,
      child: CircleAvatar(
        radius: radius,
        backgroundColor: _orange.withValues(alpha: 0.15),
        backgroundImage: (photo != null && photo.isNotEmpty)
            ? campyImageProvider(photo)
            : null,
        child: showPhoto
            ? null
            : Text(
                initial,
                style: TextStyle(
                  color: _orange,
                  fontWeight: FontWeight.w900,
                  fontSize: radius * 0.8,
                ),
              ),
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({
    required this.icon,
    required this.title,
    required this.message,
    this.actionLabel,
    this.onAction,
  });

  final IconData icon;
  final String title;
  final String message;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 26, horizontal: 18),
    child: Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: Theme.of(context).dividerColor.withValues(alpha: 0.35),
        ),
      ),
      child: Column(
        children: [
          Icon(icon, size: 34, color: _teal),
          const SizedBox(height: 8),
          Text(
            title,
            style: Theme.of(
              context,
            ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w900),
          ),
          const SizedBox(height: 4),
          Text(message, textAlign: TextAlign.center),
          if (actionLabel != null && onAction != null) ...[
            const SizedBox(height: 12),
            OutlinedButton(onPressed: onAction, child: Text(actionLabel!)),
          ],
        ],
      ),
    ),
  );
}

class _ListingDraft {
  const _ListingDraft({
    required this.title,
    required this.description,
    required this.category,
    required this.priceUgx,
    required this.isFree,
    required this.isNegotiable,
    required this.quantity,
    required this.condition,
    required this.pickupLocation,
    this.photos = const [],
    this.placeId,
    this.placePosition = 'at',
    this.placeNote,
    this.tutorCourse,
    this.isRent = false,
    this.paymentTiming = 'on_delivery',
    this.itemFormat,
    this.digitalFileBytes,
    this.digitalFileName,
    this.postType = 'wanted',
    this.gigPeopleNeeded = 1,
  });

  final String title;
  final String description;
  final String category;
  final int priceUgx;
  final bool isFree;
  final bool isNegotiable;
  final int quantity;
  final String condition;
  final String pickupLocation;
  final List<Uint8List> photos;
  final String? placeId;
  final String placePosition;
  final String? placeNote;
  final String? tutorCourse;
  final bool isRent;

  /// 'on_purchase' (pay at checkout) or 'on_delivery' (pay when it arrives).
  final String paymentTiming;

  /// For book listings: 'hard' or 'soft' (soft copy ships a downloadable file).
  final String? itemFormat;

  /// Bytes of the PDF/Word file attached to a soft-copy book.
  final Uint8List? digitalFileBytes;
  final String? digitalFileName;

  /// For wanted posts: 'wanted' (looking for something) or 'gig' (offering a
  /// service).
  final String postType;
  final int gigPeopleNeeded;
}

class _DraftForm extends StatefulWidget {
  const _DraftForm({
    super.key,
    required this.title,
    required this.fieldLabel,
    required this.submitLabel,
    required this.showPickupLocation,
    required this.showPlaceLocation,
    required this.onSubmit,
    this.service,
    this.universityId,
    this.universityName = '',
    this.universityCenter,
    this.popOnSubmit = true,
    this.onEventTap,
    this.showPostType = false,
    this.initialPostType = 'wanted',
    this.client,
  });

  final String title;
  final String fieldLabel;
  final String submitLabel;
  final bool showPickupLocation;
  final bool showPlaceLocation;
  final Future<void> Function(_ListingDraft) onSubmit;
  final PlacesService? service;
  final String? universityId;
  final String universityName;
  final LatLng? universityCenter;

  /// When false the form stays open after publishing, so it can be embedded
  /// inside the standalone Sell page.
  final bool popOnSubmit;

  /// Opens the event form when the member taps the "Event" segment.
  final VoidCallback? onEventTap;

  /// Wanted posts only: shows a Want/Gig selector at the top of the form.
  final bool showPostType;

  /// Wanted posts only: which side of the selector starts selected.
  final String initialPostType;
  final SupabaseClient? client;

  @override
  State<_DraftForm> createState() => _DraftFormState();
}

class _DraftFormState extends State<_DraftForm> {
  final _titleController = TextEditingController();
  final _descriptionController = TextEditingController();
  final _priceController = TextEditingController();
  final _quantityController = TextEditingController(text: '1');
  final _gigWorkersController = TextEditingController(text: '1');
  final _pickupController = TextEditingController();
  final _noteController = TextEditingController();
  final _tutorCourseController = TextEditingController();
  String _category = 'Books';
  String _priceType = 'Price';
  String _gigPaymentMode = 'Salary';
  String _gigPeriod = 'Per day';
  String _condition = 'good';

  /// Wanted posts only: 'wanted' (looking for something) or 'gig'.
  late String _postType = widget.initialPostType;
  String? _placeId;
  String? _placeName;
  String _position = 'at';
  final List<Uint8List> _photos = [];

  /// A negotiable price is the old "Flexible" option, now a toggle.
  bool _negotiable = false;

  /// Pay at checkout (default) or pay on delivery.
  bool _payOnDelivery = false;

  /// Books only: 'hard' or 'soft'. A soft copy carries a downloadable file.
  String _bookFormat = 'hard';
  Uint8List? _digitalFileBytes;
  String? _digitalFileName;

  bool get _isBook => _category == 'Books';

  bool get _usesSavedPlaces =>
      widget.showPlaceLocation &&
      widget.service != null &&
      widget.universityId != null;

  @override
  void dispose() {
    _titleController.dispose();
    _descriptionController.dispose();
    _priceController.dispose();
    _quantityController.dispose();
    _gigWorkersController.dispose();
    _pickupController.dispose();
    _noteController.dispose();
    _tutorCourseController.dispose();
    super.dispose();
  }

  Future<void> _pickOnMap({String initialName = ''}) async {
    final service = widget.service;
    final universityId = widget.universityId;
    if (service == null || universityId == null) return;

    final place = await Navigator.of(context).push<Place>(
      MaterialPageRoute(
        builder: (context) => PlacePickerPage(
          service: service,
          universityId: universityId,
          universityName: widget.universityName,
          universityCenter: widget.universityCenter,
          initialName: initialName,
        ),
      ),
    );

    if (place != null && mounted) {
      setState(() {
        _placeId = place.id;
        _placeName = place.name;
      });
    }
  }

  void _clearPlace() {
    setState(() {
      _placeId = null;
      _placeName = null;
      _position = 'at';
      _noteController.clear();
    });
  }

  /// Explains the ID-for-safety rule the first time Rent is chosen.
  void _showRentNotice() {
    showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        icon: const Icon(Icons.badge_outlined, color: _orange),
        title: const Text('Renting out your item'),
        content: const Text(
          'For your safety, the person renting your product must show you a '
          'valid student or national ID for identification. Keep the ID while '
          'they have your item, and give it back to them once the product is '
          'returned.',
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('I understand'),
          ),
        ],
      ),
    );
  }

  Widget _rentNotice() => Container(
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: _orange.withValues(alpha: 0.08),
      borderRadius: BorderRadius.circular(10),
      border: Border.all(color: _orange.withValues(alpha: 0.35)),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Icon(Icons.badge_outlined, size: 18, color: _orange),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            'Ask the renter for a valid student or national ID before handing '
            'over the item, and return the ID once the product is returned.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
      ],
    ),
  );

  Widget _buildPlaceSection() {
    if (!_usesSavedPlaces) {
      return TextField(
        controller: _pickupController,
        decoration: InputDecoration(
          labelText: _postType == 'gig'
              ? 'Gig location'
              : 'Pickup area or meeting point',
          hintText: _postType == 'gig'
              ? 'For example, Central Market or Makerere campus'
              : 'For example, the library entrance',
          prefixIcon: Icon(Icons.place_outlined),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PlaceSuggestionField(
          service: widget.service!,
          universityId: widget.universityId!,
          onPlaceSelected: (suggestion) => setState(() {
            _placeId = suggestion.place.id;
            _placeName = suggestion.place.name;
          }),
          onCreatePlaceRequested: (typed) => _pickOnMap(initialName: typed),
          onChooseOnMap: () => _pickOnMap(),
        ),
        if (_placeName != null) ...[
          const SizedBox(height: 10),
          Card(
            margin: EdgeInsets.zero,
            child: ListTile(
              dense: true,
              leading: const Icon(Icons.check_circle, color: _teal),
              title: Text(
                _placeName!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(
                _postType == 'gig' ? 'Gig location' : 'Saved meetup location',
              ),
              trailing: TextButton(
                onPressed: _clearPlace,
                child: const Text('Change'),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Text(
            _postType == 'gig' ? 'Gig location details' : 'Where exactly?',
            style: Theme.of(context).textTheme.labelLarge,
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final position in kPlacePositions)
                ChoiceChip(
                  label: Text(placePositionLabel(position)),
                  selected: _position == position,
                  onSelected: (_) => setState(() => _position = position),
                ),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _noteController,
            maxLength: 100,
            decoration: InputDecoration(
              labelText: _postType == 'gig'
                  ? 'Gig location details (optional)'
                  : 'Note (optional)',
              hintText: _postType == 'gig'
                  ? 'e.g. second floor, room 4'
                  : 'e.g. by the main gate',
            ),
          ),
        ],
      ],
    );
  }

  Future<void> _pickPhotos() async {
    try {
      final picked = await ImagePicker().pickMultiImage(
        maxWidth: 1200,
        maxHeight: 1200,
        imageQuality: 85,
      );
      if (picked.isEmpty) return;
      final loaded = <Uint8List>[];
      for (final file in picked) {
        loaded.add(await file.readAsBytes());
      }
      if (!mounted) return;
      setState(() {
        for (final bytes in loaded) {
          if (_photos.length >= 8) break;
          _photos.add(bytes);
        }
      });
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not add photos. Please try again.'),
          ),
        );
      }
    }
  }

  /// Picks the PDF/Word file that ships with a soft-copy book listing.
  Future<void> _pickDigitalFile() async {
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['pdf', 'doc', 'docx'],
        withData: true,
      );
      final files = result?.files ?? const <PlatformFile>[];
      if (files.isEmpty) return;
      final file = files.first;
      final bytes = file.bytes;
      if (bytes == null) return;
      if (bytes.length > 20 * 1024 * 1024) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('That file is over 20 MB.')),
          );
        }
        return;
      }
      if (!mounted) return;
      setState(() {
        _digitalFileBytes = bytes;
        _digitalFileName = file.name;
      });
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not read that file. Please try again.'),
          ),
        );
      }
    }
  }

  /// Validates the form, then publishes the listing (or wanted post).
  Future<void> _submit() async {
    final parsedPrice = int.tryParse(
      _priceController.text.replaceAll(',', '').trim(),
    );
    final quantity = int.tryParse(_quantityController.text) ?? 0;
    if (_postType == 'gig' &&
        _placeName == null &&
        _pickupController.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Enter the location where the gig will take place.'),
        ),
      );
      return;
    }
    if (_priceType != 'Free' && (parsedPrice == null || parsedPrice < 0)) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Enter a valid UGX price.')));
      return;
    }
    if (widget.showPickupLocation && _category != 'Tutoring' && quantity < 1) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Enter at least one unit.')));
      return;
    }
    final note = _noteController.text.trim();
    final tutorCourse = _tutorCourseController.text.trim();
    if (_category == 'Tutoring' && tutorCourse.length < 2) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Add the course unit you tutor.')),
      );
      return;
    }
    if (widget.showPickupLocation &&
        _isBook &&
        _bookFormat == 'soft' &&
        _digitalFileBytes == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Attach the PDF or Word file for this soft copy.'),
        ),
      );
      return;
    }
    if (_postType == 'gig' &&
        (int.tryParse(_gigWorkersController.text.trim()) ?? 0) < 1) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Enter how many people are needed.')),
      );
      return;
    }
    final gigWorkers = int.tryParse(_gigWorkersController.text.trim()) ?? 1;
    final gigDescription = _postType == 'gig'
        ? [
            _descriptionController.text.trim(),
            'People needed: $gigWorkers',
            'Payment: $_gigPaymentMode',
            if (_gigPaymentMode != 'Single payment') 'Period: $_gigPeriod',
            'UGX ${_formatUgx(parsedPrice ?? 0)}',
          ].where((part) => part.isNotEmpty).join('\n')
        : _descriptionController.text.trim();
    final draft = _ListingDraft(
      title: _titleController.text.trim(),
      description: gigDescription,
      category: _category,
      priceUgx: _priceType == 'Free' ? 0 : parsedPrice ?? 0,
      isFree: _priceType == 'Free',
      isNegotiable: _negotiable,
      isRent: _priceType == 'Rent',
      paymentTiming: _payOnDelivery ? 'on_delivery' : 'on_purchase',
      itemFormat: widget.showPickupLocation && _isBook ? _bookFormat : null,
      digitalFileBytes:
          widget.showPickupLocation && _isBook && _bookFormat == 'soft'
          ? _digitalFileBytes
          : null,
      digitalFileName:
          widget.showPickupLocation && _isBook && _bookFormat == 'soft'
          ? _digitalFileName
          : null,
      quantity: widget.showPickupLocation && _category != 'Tutoring'
          ? quantity
          : 1,
      condition: _condition,
      pickupLocation: _placeName ?? _pickupController.text.trim(),
      photos: List.of(_photos),
      placeId: _placeId,
      placePosition: _position,
      placeNote: note.isEmpty ? null : note,
      tutorCourse: _category == 'Tutoring' ? tutorCourse : null,
      postType: widget.showPostType ? _postType : 'wanted',
      gigPeopleNeeded: _postType == 'gig' ? gigWorkers : 1,
    );
    if (widget.popOnSubmit) Navigator.pop(context);
    await widget.onSubmit(draft);
  }

  /// The soft-copy file attachment: shows the chosen file and a pick button.
  Widget _digitalFilePicker() {
    final theme = Theme.of(context);
    final name = _digitalFileName;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: theme.dividerColor),
      ),
      child: Row(
        children: [
          const Icon(Icons.attach_file_rounded),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              name ?? 'Attach the PDF or Word file buyers download',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall,
            ),
          ),
          if (name != null)
            IconButton(
              tooltip: 'Remove file',
              onPressed: () => setState(() {
                _digitalFileBytes = null;
                _digitalFileName = null;
              }),
              icon: const Icon(Icons.close_rounded),
            ),
          TextButton(
            onPressed: _pickDigitalFile,
            child: Text(name == null ? 'Choose' : 'Replace'),
          ),
        ],
      ),
    );
  }

  Widget _buildPhotoSection() {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Photos',
          style: theme.textTheme.labelLarge?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          'Add up to 8 photos. The first one is the cover.',
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 8),
        SizedBox(
          height: 88,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: _photos.length + (_photos.length < 8 ? 1 : 0),
            separatorBuilder: (_, _) => const SizedBox(width: 8),
            itemBuilder: (context, index) {
              if (index == _photos.length) {
                return InkWell(
                  onTap: _pickPhotos,
                  borderRadius: BorderRadius.circular(8),
                  child: Container(
                    width: 88,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: theme.dividerColor),
                    ),
                    child: const Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(Icons.add_a_photo_outlined),
                        SizedBox(height: 4),
                        Text('Add', style: TextStyle(fontSize: 12)),
                      ],
                    ),
                  ),
                );
              }
              return Stack(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: Image.memory(
                      _photos[index],
                      width: 88,
                      height: 88,
                      fit: BoxFit.cover,
                    ),
                  ),
                  if (index == 0)
                    Positioned(
                      left: 2,
                      bottom: 2,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 5,
                          vertical: 1,
                        ),
                        decoration: BoxDecoration(
                          color: _orange,
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: const Text(
                          'Cover',
                          style: TextStyle(fontSize: 10, color: Colors.white),
                        ),
                      ),
                    ),
                  Positioned(
                    top: 2,
                    right: 2,
                    child: InkWell(
                      onTap: () => setState(() => _photos.removeAt(index)),
                      child: Container(
                        padding: const EdgeInsets.all(2),
                        decoration: const BoxDecoration(
                          color: Colors.black54,
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(
                          Icons.close,
                          size: 14,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.viewInsetsOf(context).bottom;
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 12, 20, bottom + 20),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Align(
              alignment: Alignment.topRight,
              child: IconButton(
                tooltip: 'Close',
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Icons.close_rounded),
              ),
            ),
            Text(
              widget.title,
              style: Theme.of(
                context,
              ).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w900),
            ),
            const SizedBox(height: 14),
            if (widget.showPostType) ...[
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(
                    value: 'wanted',
                    label: Text('Wanted'),
                    icon: Icon(Icons.search_rounded),
                  ),
                  ButtonSegment(
                    value: 'gig',
                    label: Text('Gig'),
                    icon: Icon(Icons.work_outline_rounded),
                  ),
                ],
                selected: {_postType},
                onSelectionChanged: (value) =>
                    setState(() => _postType = value.first),
              ),
              const SizedBox(height: 12),
            ],
            _buildPhotoSection(),
            const SizedBox(height: 12),
            TextField(
              controller: _titleController,
              autofocus: true,
              decoration: InputDecoration(labelText: widget.fieldLabel),
            ),
            const SizedBox(height: 12),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: widget.showPostType && widget.client != null
                      ? MentionAutocompleteField(
                          client: widget.client!,
                          controller: _descriptionController,
                          maxLines: 3,
                          decoration: const InputDecoration(
                            labelText: 'Description',
                          ),
                        )
                      : TextField(
                          controller: _descriptionController,
                          maxLines: 3,
                          decoration: const InputDecoration(
                            labelText: 'Description',
                          ),
                        ),
                ),
                if (widget.showPostType && widget.client != null)
                  IconButton(
                    tooltip: 'Mention someone',
                    onPressed: () => unawaited(
                      _insertMention(
                        context,
                        widget.client!,
                        _descriptionController,
                      ),
                    ),
                    icon: const Icon(Icons.alternate_email_rounded),
                  ),
              ],
            ),
            if (widget.showPlaceLocation) ...[
              const SizedBox(height: 12),
              _buildPlaceSection(),
            ],
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              initialValue: _category,
              decoration: const InputDecoration(labelText: 'Category'),
              items:
                  const [
                        'Books',
                        'Tech',
                        'Room',
                        'Style',
                        'Food',
                        'Tutoring',
                        'Services',
                        'Other',
                      ]
                      .map(
                        (item) =>
                            DropdownMenuItem(value: item, child: Text(item)),
                      )
                      .toList(),
              onChanged: (value) =>
                  setState(() => _category = value ?? _category),
            ),
            if (_category == 'Tutoring') ...[
              const SizedBox(height: 12),
              TextField(
                controller: _tutorCourseController,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(
                  labelText: 'Course unit',
                  hintText: 'e.g. Engineering Mathematics',
                  prefixIcon: Icon(Icons.menu_book_outlined),
                  helperText:
                      'The unit you tutor. Students on the same unit are '
                      'notified when you post.',
                ),
              ),
            ],
            const SizedBox(height: 12),
            if (_postType == 'gig') ...[
              TextField(
                controller: _gigWorkersController,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Number of people needed',
                ),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: _gigPaymentMode,
                decoration: const InputDecoration(labelText: 'Payment type'),
                items: const [
                  DropdownMenuItem(value: 'Salary', child: Text('Salary')),
                  DropdownMenuItem(
                    value: 'Commission',
                    child: Text('Commission'),
                  ),
                  DropdownMenuItem(
                    value: 'Single payment',
                    child: Text('Single payment'),
                  ),
                ],
                onChanged: (value) =>
                    setState(() => _gigPaymentMode = value ?? 'Salary'),
              ),
              if (_gigPaymentMode != 'Single payment') ...[
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue: _gigPeriod,
                  decoration: const InputDecoration(labelText: 'Pay period'),
                  items: const [
                    DropdownMenuItem(value: 'Per day', child: Text('Per day')),
                    DropdownMenuItem(
                      value: 'Per week',
                      child: Text('Per week'),
                    ),
                    DropdownMenuItem(
                      value: 'Per month',
                      child: Text('Per month'),
                    ),
                  ],
                  onChanged: (value) =>
                      setState(() => _gigPeriod = value ?? 'Per day'),
                ),
              ],
            ],
            SegmentedButton<String>(
              segments: [
                const ButtonSegment(value: 'Price', label: Text('Price')),
                const ButtonSegment(value: 'Free', label: Text('Free')),
                if (widget.showPickupLocation) ...[
                  const ButtonSegment(value: 'Rent', label: Text('Rent')),
                  const ButtonSegment(value: 'Event', label: Text('Event')),
                ],
              ],
              selected: {_priceType},
              onSelectionChanged: (value) {
                final next = value.first;
                if (next == 'Event') {
                  widget.onEventTap?.call();
                  return;
                }
                setState(() => _priceType = next);
                if (next == 'Rent') _showRentNotice();
              },
            ),
            if (_priceType == 'Rent') ...[
              const SizedBox(height: 10),
              _rentNotice(),
            ],
            if (_priceType != 'Free') ...[
              const SizedBox(height: 12),
              TextField(
                controller: _priceController,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: _priceType == 'Rent'
                      ? 'Rent price in Ugandan shillings'
                      : widget.showPickupLocation
                      ? 'Price in Ugandan shillings'
                      : 'Budget in Ugandan shillings',
                  prefixText: 'UGX ',
                ),
              ),
              if (_postType != 'gig')
                // "Negotiable" is the old "Flexible" option, now a switch that
                // sits right under the price it applies to.
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _negotiable,
                  onChanged: (value) => setState(() => _negotiable = value),
                  title: const Text('Negotiable'),
                  subtitle: const Text('Buyers can make you an offer'),
                ),
            ],
            if (widget.showPickupLocation && _priceType != 'Free') ...[
              const SizedBox(height: 4),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: _payOnDelivery,
                onChanged: (value) => setState(() => _payOnDelivery = value),
                title: const Text('Allow pay on delivery'),
                subtitle: const Text(
                  'Buyer pays when you hand over the item instead of at checkout',
                ),
              ),
            ],
            if (widget.showPickupLocation && _isBook) ...[
              const SizedBox(height: 12),
              Text(
                'Book format',
                style: Theme.of(
                  context,
                ).textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 6),
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(
                    value: 'hard',
                    label: Text('Hard copy'),
                    icon: Icon(Icons.menu_book_outlined),
                  ),
                  ButtonSegment(
                    value: 'soft',
                    label: Text('Soft copy'),
                    icon: Icon(Icons.picture_as_pdf_outlined),
                  ),
                ],
                selected: {_bookFormat},
                onSelectionChanged: (value) =>
                    setState(() => _bookFormat = value.first),
              ),
              const SizedBox(height: 8),
              if (_bookFormat == 'soft')
                _digitalFilePicker()
              else
                Text(
                  'Buyers collect the printed book from your pickup point.',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
            ],

            // Tutors offer a service rather than stock, so the condition and
            // unit-count fields are hidden for the Tutoring category.
            if (widget.showPickupLocation && _category != 'Tutoring') ...[
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: _condition,
                decoration: const InputDecoration(labelText: 'Condition'),
                items: const [
                  DropdownMenuItem(value: 'new', child: Text('New')),
                  DropdownMenuItem(value: 'like_new', child: Text('Like new')),
                  DropdownMenuItem(value: 'good', child: Text('Good')),
                  DropdownMenuItem(value: 'fair', child: Text('Fair')),
                ],
                onChanged: (value) =>
                    setState(() => _condition = value ?? 'good'),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _quantityController,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'Units available'),
              ),
            ],
            const SizedBox(height: 18),
            CampyLoadingButton(
              label: widget.submitLabel,
              onPressed: _titleController.text.trim().isEmpty ? null : _submit,
            ),
          ],
        ),
      ),
    );
  }
}

/// Star-rating sheet shown after a completed order.
class _RatingSheet extends StatefulWidget {
  const _RatingSheet({required this.onSubmit});

  /// Persists the rating; returns true once it has been saved.
  final Future<bool> Function(int stars, String comment) onSubmit;

  @override
  State<_RatingSheet> createState() => _RatingSheetState();
}

class _RatingSheetState extends State<_RatingSheet> {
  final _commentController = TextEditingController();
  int _stars = 0;
  bool _busy = false;

  @override
  void dispose() {
    _commentController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_stars == 0) return;
    setState(() => _busy = true);
    final ok = await widget.onSubmit(_stars, _commentController.text.trim());
    if (!mounted) return;
    if (ok) {
      Navigator.of(context).pop(true);
    } else {
      setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(
        20,
        20,
        20,
        MediaQuery.of(context).viewInsets.bottom + 24,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Rate this order',
            style: theme.textTheme.titleLarge?.copyWith(
              fontWeight: FontWeight.w900,
            ),
          ),
          const SizedBox(height: 6),
          Text('How was your experience?', style: theme.textTheme.bodyMedium),
          const SizedBox(height: 16),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              for (var i = 1; i <= 5; i++)
                IconButton(
                  onPressed: _busy ? null : () => setState(() => _stars = i),
                  iconSize: 40,
                  icon: Icon(
                    i <= _stars
                        ? Icons.star_rounded
                        : Icons.star_border_rounded,
                    color: _orange,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _commentController,
            maxLines: 3,
            maxLength: 2000,
            decoration: const InputDecoration(
              labelText: 'Comment (optional)',
              alignLabelWithHint: true,
            ),
          ),
          const SizedBox(height: 8),
          FilledButton(
            onPressed: (_busy || _stars == 0) ? null : _submit,
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(50),
            ),
            child: Text(_busy ? 'Submitting…' : 'Submit rating'),
          ),
        ],
      ),
    );
  }
}

class _NotificationInbox extends StatefulWidget {
  const _NotificationInbox({
    required this.client,
    required this.onOpenListing,
    required this.onOpenConversation,
    required this.onOpenOfficialChannel,
  });

  final SupabaseClient client;
  final ValueChanged<String> onOpenListing;
  final ValueChanged<String> onOpenConversation;
  final ValueChanged<String?> onOpenOfficialChannel;

  @override
  State<_NotificationInbox> createState() => _NotificationInboxState();
}

class _NotificationInboxState extends State<_NotificationInbox> {
  late Future<List<Map<String, dynamic>>> _notifications;

  @override
  void initState() {
    super.initState();
    _notifications = _loadNotifications();
  }

  Future<List<Map<String, dynamic>>> _loadNotifications() async {
    final userId = widget.client.auth.currentUser?.id;
    if (userId == null) return const [];
    return widget.client
        .from('notifications')
        .select(
          'id,kind,title,body,read_at,created_at,data,listing_id,deal_id,conversation_id',
        )
        .eq('recipient_id', userId)
        .neq('kind', 'new_message')
        .order('created_at', ascending: false)
        .limit(50);
  }

  Future<void> _markRead(Map<String, dynamic> notification) async {
    if (notification['read_at'] != null) return;
    await widget.client
        .from('notifications')
        .update({'read_at': DateTime.now().toUtc().toIso8601String()})
        .eq('id', notification['id']);
    if (mounted) setState(() => _notifications = _loadNotifications());
  }

  /// Opens the star-rating sheet for a completed order.
  ///
  /// Either side of the deal can rate the other; the rating is stored against
  /// the product through `reviews`, which updates the member's average score.
  Future<void> _rate(Map<String, dynamic> notification) async {
    final me = widget.client.auth.currentUser;
    if (me == null) return;
    final data = notification['data'];
    final dealId =
        notification['deal_id'] as String? ??
        (data is Map ? data['deal_id'] as String? : null);
    if (dealId == null) {
      _toast('This order is no longer available to rate.', isError: true);
      return;
    }

    Map<String, dynamic>? deal;
    try {
      deal = await widget.client
          .from('deals')
          .select('buyer_id,seller_id,listing_id')
          .eq('id', dealId)
          .maybeSingle();
    } catch (_) {
      deal = null;
    }
    if (!mounted) return;

    final listingId = deal?['listing_id'] as String?;
    final buyerId = deal?['buyer_id'] as String?;
    final sellerId = deal?['seller_id'] as String?;
    final reviewedId = buyerId == me.id ? sellerId : buyerId;
    if (listingId == null || reviewedId == null || reviewedId == me.id) {
      _toast('This order is no longer available to rate.', isError: true);
      return;
    }

    try {
      final existing = await widget.client
          .from('reviews')
          .select('id')
          .eq('reviewer_id', me.id)
          .eq('listing_id', listingId)
          .maybeSingle();
      if (!mounted) return;
      if (existing != null) {
        _toast('You have already rated this order.');
        return;
      }
    } catch (_) {
      // If the check fails, let the insert surface the real error.
    }

    if (!mounted) return;
    await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      builder: (_) => _RatingSheet(
        onSubmit: (stars, comment) =>
            _submitRating(listingId, reviewedId, stars, comment),
      ),
    );
  }

  Future<bool> _submitRating(
    String listingId,
    String reviewedId,
    int stars,
    String comment,
  ) async {
    final me = widget.client.auth.currentUser;
    if (me == null) return false;
    try {
      await widget.client.from('reviews').insert({
        'reviewer_id': me.id,
        'reviewed_id': reviewedId,
        'listing_id': listingId,
        'stars': stars,
        if (comment.isNotEmpty) 'comment': comment,
      });
      if (mounted) _toast('Thanks! Your rating was submitted.');
      return true;
    } on PostgrestException catch (error) {
      if (mounted) _toast(error.message, isError: true);
      return false;
    } catch (_) {
      if (mounted) {
        _toast('Could not submit the rating. Please try again.', isError: true);
      }
      return false;
    }
  }

  void _toast(String message, {bool isError = false}) =>
      showCampyToast(context, message, isError: isError);

  /// Marks the alert read, then opens the listing or chat it points to.
  Future<void> _open(Map<String, dynamic> notification) async {
    final kind = notification['kind'] as String? ?? '';
    final conversationId = notification['conversation_id'] as String?;
    final data = notification['data'];
    final officialMessageId = data is Map
        ? data['official_message_id']?.toString()
        : null;
    final listingId =
        notification['listing_id'] as String? ??
        (data is Map ? data['listing_id'] as String? : null);

    await _markRead(notification);
    if (!mounted) return;

    if (officialMessageId != null) {
      Navigator.of(context).pop();
      widget.onOpenOfficialChannel(officialMessageId);
      return;
    }

    final opensChat =
        kind == 'order_accepted' ||
        kind == 'order_rejected' ||
        kind == 'purchase_request' ||
        kind == 'gig_application' ||
        kind == 'new_message' ||
        kind == 'mention_message';
    if (opensChat && conversationId != null) {
      Navigator.of(context).pop();
      widget.onOpenConversation(conversationId);
    } else if (listingId != null) {
      Navigator.of(context).pop();
      widget.onOpenListing(listingId);
    }
  }

  IconData _icon(String kind) => switch (kind) {
    'campy_announcement' => Icons.campaign_rounded,
    'campy_official_message' => Icons.campaign_rounded,
    'new_message' => Icons.chat_bubble_outline_rounded,
    'gig_application' => Icons.work_outline_rounded,
    'purchase_request' => Icons.shopping_bag_outlined,
    'tutor_available' => Icons.school_outlined,
    'new_listing' => Icons.storefront_outlined,
    'order_accepted' => Icons.check_circle_outline_rounded,
    'order_rejected' => Icons.cancel_outlined,
    'order_completed' => Icons.verified_outlined,
    'review_received' => Icons.star_outline_rounded,
    _ => Icons.notifications_active_outlined,
  };

  @override
  Widget build(BuildContext context) => FractionallySizedBox(
    heightFactor: 0.82,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(18, 12, 18, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Alerts',
            style: Theme.of(
              context,
            ).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w900),
          ),
          const SizedBox(height: 12),
          Expanded(
            child: FutureBuilder<List<Map<String, dynamic>>>(
              future: _notifications,
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return isNetworkError(snapshot.error!)
                      ? const _OfflineSilhouette()
                      : const Center(child: Text('Could not load alerts.'));
                }
                if (!snapshot.hasData) {
                  return const Center(child: _LoadingBadge(size: 56));
                }
                final notifications = snapshot.data!;
                if (notifications.isEmpty) {
                  return const Center(child: Text('You are all caught up.'));
                }
                return ListView.separated(
                  itemCount: notifications.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (context, index) {
                    final notification = notifications[index];
                    final kind = notification['kind'] as String? ?? '';
                    final isSupport = kind == 'campy_announcement';
                    return ListTile(
                      contentPadding: const EdgeInsets.symmetric(vertical: 6),
                      leading: isSupport
                          ? const _OfficialAvatar(radius: 20)
                          : CircleAvatar(
                              backgroundColor: Theme.of(
                                context,
                              ).colorScheme.surface,
                              child: Icon(_icon(kind), color: _teal),
                            ),
                      title: Row(
                        children: [
                          Expanded(
                            child: _VerifiedName(
                              name: isSupport
                                  ? 'Campy official'
                                  : notification['title'] as String? ?? 'Alert',
                              verified: isSupport,
                              style: const TextStyle(
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                          ),
                          if (notification['read_at'] == null)
                            const Padding(
                              padding: EdgeInsets.only(left: 8),
                              child: CircleAvatar(
                                radius: 4,
                                backgroundColor: _orange,
                              ),
                            ),
                        ],
                      ),
                      subtitle: Text(notification['body'] as String? ?? ''),
                      onTap: () => _open(notification),
                      trailing: kind == 'order_completed'
                          ? TextButton(
                              onPressed: () => _rate(notification),
                              child: const Text('Rate'),
                            )
                          : null,
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    ),
  );
}

class _OrderRequestsPage extends StatefulWidget {
  const _OrderRequestsPage({required this.client, required this.onOpenChat});

  final SupabaseClient client;
  final Future<void> Function(String buyerId, String buyerName) onOpenChat;

  @override
  State<_OrderRequestsPage> createState() => _OrderRequestsPageState();
}

class _OrderRequestsPageState extends State<_OrderRequestsPage> {
  List<Map<String, dynamic>> _orders = const [];
  Map<String, Map<String, dynamic>> _listings = const {};
  Map<String, Map<String, dynamic>> _buyers = const {};
  final Set<String> _workingOrderIds = {};
  bool _loading = true;
  bool _acceptingAll = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_loadOrders());
  }

  Future<void> _loadOrders() async {
    final sellerId = widget.client.auth.currentUser?.id;
    if (sellerId == null) {
      if (mounted) setState(() => _loading = false);
      return;
    }
    if (mounted) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final orders = await widget.client
          .from('deals')
          .select('id,listing_id,buyer_id,quantity,unit_price_ugx,created_at')
          .eq('seller_id', sellerId)
          .eq('status', 'pending')
          .order('created_at', ascending: false);
      final listingIds = orders
          .map((row) => row['listing_id'] as String?)
          .whereType<String>()
          .toSet()
          .toList();
      final buyerIds = orders
          .map((row) => row['buyer_id'] as String?)
          .whereType<String>()
          .toSet()
          .toList();
      final listings = listingIds.isEmpty
          ? <Map<String, dynamic>>[]
          : await widget.client
                .from('listings')
                .select('id,title')
                .inFilter('id', listingIds);
      final buyers = buyerIds.isEmpty
          ? <Map<String, dynamic>>[]
          : await widget.client
                .from('public_profiles')
                .select('id,name,photo_url,is_verified,is_system_account')
                .inFilter('id', buyerIds);
      if (!mounted) return;
      setState(() {
        _orders = orders;
        _listings = {
          for (final listing in listings) listing['id'] as String: listing,
        };
        _buyers = {for (final buyer in buyers) buyer['id'] as String: buyer};
        _loading = false;
      });
    } on PostgrestException catch (error) {
      if (mounted) {
        setState(() {
          _error = error.message;
          _loading = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _error = 'Could not load order requests. Please try again.';
          _loading = false;
        });
      }
    }
  }

  Future<void> _respond(String dealId, bool accept) async {
    if (_workingOrderIds.contains(dealId) || _acceptingAll) return;
    setState(() => _workingOrderIds.add(dealId));
    try {
      await widget.client.rpc(
        'respond_to_purchase_request',
        params: {'p_deal_id': dealId, 'p_accept': accept},
      );
      if (mounted) {
        _toast(accept ? 'Order accepted.' : 'Order declined.');
        await _loadOrders();
      }
    } on PostgrestException catch (error) {
      if (mounted) _toast(error.message, isError: true);
    } catch (_) {
      if (mounted) {
        _toast('Could not update this order. Please try again.', isError: true);
      }
    } finally {
      if (mounted) setState(() => _workingOrderIds.remove(dealId));
    }
  }

  Future<void> _acceptAll() async {
    if (_acceptingAll || _orders.isEmpty) return;
    setState(() => _acceptingAll = true);
    final failures = <String>[];
    var accepted = 0;
    for (final order in _orders) {
      final dealId = order['id'] as String;
      try {
        await widget.client.rpc(
          'respond_to_purchase_request',
          params: {'p_deal_id': dealId, 'p_accept': true},
        );
        accepted++;
      } on PostgrestException catch (error) {
        failures.add(error.message);
      } catch (error) {
        failures.add('$error');
      }
    }
    if (!mounted) return;
    await _loadOrders();
    if (!mounted) return;
    setState(() => _acceptingAll = false);
    if (failures.isEmpty) {
      _toast('Accepted $accepted ${accepted == 1 ? 'order' : 'orders'}.');
    } else {
      _toast(
        'Accepted $accepted; ${failures.length} failed: ${failures.first}',
        isError: true,
      );
    }
  }

  void _toast(String message, {bool isError = false}) {
    showCampyToast(context, message, isError: isError);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Order requests'),
        actions: [
          IconButton(
            tooltip: 'Refresh orders',
            onPressed: _loading ? null : _loadOrders,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: _LoadingBadge(size: 56))
          : _error != null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(_error!, textAlign: TextAlign.center),
                    const SizedBox(height: 12),
                    FilledButton(
                      onPressed: _loadOrders,
                      child: const Text('Try again'),
                    ),
                  ],
                ),
              ),
            )
          : _orders.isEmpty
          ? const _EmptyState(
              icon: Icons.receipt_long_outlined,
              title: 'No pending orders',
              message: 'New buyer requests will appear here.',
            )
          : RefreshIndicator(
              onRefresh: _loadOrders,
              child: ListView.separated(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
                itemCount: _orders.length,
                separatorBuilder: (_, _) => const SizedBox(height: 10),
                itemBuilder: (context, index) {
                  final order = _orders[index];
                  final buyerId = order['buyer_id'] as String;
                  final buyer = _buyers[buyerId];
                  final buyerName =
                      (buyer?['name'] as String?)?.trim().isNotEmpty == true
                      ? (buyer!['name'] as String).trim()
                      : 'Campus member';
                  final listing = _listings[order['listing_id']];
                  final title =
                      listing?['title'] as String? ?? 'Unavailable listing';
                  final quantity = (order['quantity'] as num?)?.toInt() ?? 1;
                  final unitPrice =
                      (order['unit_price_ugx'] as num?)?.round() ?? 0;
                  final dealId = order['id'] as String;
                  final working = _workingOrderIds.contains(dealId);
                  return Material(
                    color: theme.colorScheme.surface,
                    borderRadius: BorderRadius.circular(14),
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              _PeerAvatar(
                                peer: _chatPeerFromProfile(
                                  widget.client,
                                  buyerId,
                                  buyer,
                                ),
                                radius: 21,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  '$buyerName wants to buy this product',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w900,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          Text(
                            '$quantity × $title',
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'UGX ${_formatUgx(unitPrice)} each',
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                          const SizedBox(height: 12),
                          Row(
                            children: [
                              TextButton.icon(
                                onPressed: () =>
                                    widget.onOpenChat(buyerId, buyerName),
                                icon: const Icon(Icons.chat_bubble_outline),
                                label: const Text('Chat'),
                              ),
                              const Spacer(),
                              TextButton(
                                onPressed: working || _acceptingAll
                                    ? null
                                    : () => _respond(dealId, false),
                                child: const Text('Decline'),
                              ),
                              const SizedBox(width: 6),
                              FilledButton.icon(
                                onPressed: working || _acceptingAll
                                    ? null
                                    : () => _respond(dealId, true),
                                icon: working
                                    ? const SizedBox(
                                        width: 16,
                                        height: 16,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                        ),
                                      )
                                    : const Icon(Icons.check_rounded),
                                label: const Text('Accept'),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
      bottomNavigationBar: _orders.isEmpty || _loading || _error != null
          ? null
          : SafeArea(
              minimum: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: FilledButton.icon(
                onPressed: _acceptingAll || _workingOrderIds.isNotEmpty
                    ? null
                    : _acceptAll,
                icon: _acceptingAll
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.done_all_rounded),
                label: Text(
                  _acceptingAll
                      ? 'Accepting orders…'
                      : 'Accept all orders (${_orders.length})',
                ),
              ),
            ),
    );
  }
}

_ChatPeer? _chatPeerFromProfile(
  SupabaseClient client,
  String id,
  Map<String, dynamic>? profile,
) {
  if (profile == null) return null;
  final path = profile['photo_url'] as String?;
  final isOfficial = profile['is_system_account'] as bool? ?? false;
  return _ChatPeer(
    id: id,
    name: isOfficial
        ? 'Campy Support'
        : profile['name'] as String? ?? 'Campus member',
    photoUrl: path == null
        ? null
        : client.storage.from(StorageService.bucket).getPublicUrl(path),
    verified: isOfficial || (profile['is_verified'] as bool? ?? false),
    isOfficial: isOfficial,
  );
}

/// The other side of a conversation: whoever the signed-in member is not.
class _ChatPeer {
  const _ChatPeer({
    required this.id,
    required this.name,
    required this.photoUrl,
    required this.verified,
    required this.isOfficial,
  });

  final String id;
  final String name;
  final String? photoUrl;
  final bool verified;
  final bool isOfficial;
}

/// Parses a stored timestamp into local time, defaulting to now when missing.
DateTime _chatTime(Object? value) {
  final text = value?.toString();
  if (text == null || text.isEmpty) return DateTime.now();
  return DateTime.tryParse(text)?.toLocal() ?? DateTime.now();
}

/// Full-screen conversation page.
///
/// Opens from the chats list with a real back button and shows the other
/// member's name, avatar and verification badge in the header (tap it to open
/// their profile). Messages read like a normal phone chat: bubbles with tails
/// on the sender's side, grouped by speaker, newest always pinned at the bottom.
class _ChatPage extends StatefulWidget {
  const _ChatPage({
    required this.client,
    required this.conversationId,
    this.initialPeerName,
    this.initialPeerIsOfficial = false,
    this.initialMessageId,
    this.onOpenProfile,
    this.onOpenUsername,
    this.onMessageHidden,
    this.isOfficialInbox = false,
  });

  final SupabaseClient client;
  final String conversationId;
  final bool isOfficialInbox;
  final String? initialMessageId;

  /// Shown immediately while the full peer profile loads.
  final String? initialPeerName;
  final bool initialPeerIsOfficial;

  /// Opens the other member's public profile when the header is tapped.
  final void Function(String userId)? onOpenProfile;
  final ValueChanged<String>? onOpenUsername;
  final void Function(String conversationId, String messageId)? onMessageHidden;

  @override
  State<_ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<_ChatPage> with WidgetsBindingObserver {
  final _messageController = TextEditingController();
  final _scrollController = ScrollController();
  late final Stream<List<Map<String, dynamic>>> _messageStream;
  late final StreamSubscription<AuthState>? _authSubscription;

  _ChatPeer? _peer;
  RealtimeChannel? _presenceChannel;
  bool _peerOnline = false;
  final Map<String, _ChatPeer> _messageSenders = {};
  final Map<String, GlobalKey> _messageKeys = {};
  final Set<String> _hiddenMessageIds = {};
  final Set<String> _workingApplicationIds = {};
  final Set<String> _markingReadIds = {};
  List<Map<String, dynamic>> _cachedMessages = const [];
  List<Map<String, dynamic>> _pendingMessages = const [];
  String? _listingTitle;
  bool _sending = false;
  bool _flushingPending = false;
  String? _lastCachedMessageSignature;
  int _lastCount = 0;
  bool _initialJumpPending = false;
  String? _highlightedMessageId;
  late final String _accountId;

  String get _myId => widget.client.auth.currentUser?.id ?? '';

  Future<void> _loadOfflineMessages() async {
    final cached = await ChatOfflineCache.readMessages(
      _accountId,
      widget.conversationId,
    );
    final pending = await ChatOfflineCache.readPendingMessages(_accountId);
    if (!mounted || _myId != _accountId) return;
    setState(() {
      _cachedMessages = cached;
      _pendingMessages = pending
          .where((row) => row['thread_id'] == widget.conversationId)
          .toList(growable: false);
      for (final row in cached) {
        final senderId = row['sender_id'] as String?;
        final name = row['sender_name'] as String?;
        if (senderId != null && name != null) {
          _messageSenders[senderId] = _ChatPeer(
            id: senderId,
            name: name,
            photoUrl: row['sender_photo_url'] as String?,
            verified: row['sender_verified'] as bool? ?? false,
            isOfficial: false,
          );
        }
      }
    });
    unawaited(_flushPendingMessages());
  }

  Future<void> _flushPendingMessages() async {
    if (_flushingPending || _myId.isEmpty) return;
    _flushingPending = true;
    final rows = await ChatOfflineCache.readPendingMessages(_accountId);
    for (final row in rows) {
      if (row['thread_id'] != widget.conversationId) continue;
      try {
        await _insertMessage(
          body: row['body'] as String? ?? '',
          imagePath: null,
        );
        await ChatOfflineCache.removePendingMessage(
          _accountId,
          row['id'] as String,
        );
        if (mounted) {
          setState(() {
            _pendingMessages = _pendingMessages
                .where((pending) => pending['id'] != row['id'])
                .toList(growable: false);
          });
        }
      } catch (_) {
        break;
      }
    }
    _flushingPending = false;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _accountId = widget.client.auth.currentUser?.id ?? '';
    _initialJumpPending = widget.initialMessageId != null;
    _messageStream = widget.isOfficialInbox
        ? widget.client
              .from('campy_official_messages')
              .stream(primaryKey: ['id'])
              .order('created_at')
        : widget.client
              .from('messages')
              .stream(primaryKey: ['id'])
              .eq('conversation_id', widget.conversationId)
              .order('created_at');
    _authSubscription = widget.client.auth.onAuthStateChange.listen((state) {
      if (state.session?.user.id != _accountId && mounted) {
        setState(() {
          _cachedMessages = const [];
          _pendingMessages = const [];
        });
        Navigator.of(context).maybePop();
      }
    });
    unawaited(_loadOfflineMessages());
    if (!widget.isOfficialInbox) {
      unawaited(_loadHiddenMessageIds());
    }
    unawaited(_loadHeader());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_authSubscription?.cancel());
    final presenceChannel = _presenceChannel;
    if (presenceChannel != null) {
      unawaited(widget.client.removeChannel(presenceChannel));
    }
    _messageController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_flushPendingMessages());
    }
  }

  Future<void> _loadHiddenMessageIds() async {
    try {
      final rows = await widget.client
          .from('chat_message_hidden_for_users')
          .select('message_id')
          .eq('user_id', _myId)
          .eq('conversation_id', widget.conversationId);
      if (!mounted) return;
      setState(() {
        _hiddenMessageIds.addAll(
          rows.map((row) => row['message_id'] as String).whereType<String>(),
        );
      });
    } catch (error) {
      debugPrint('Could not load hidden chat messages: $error');
    }
  }

  void _startPresence() {
    if (_myId.isEmpty || widget.isOfficialInbox) return;
    final peerId = _peer?.id;
    if (peerId == null) return;
    final channel = widget.client.channel(
      'campy-user-presence:$peerId',
      opts: RealtimeChannelConfig(private: true, key: _myId),
    );
    _presenceChannel = channel;
    channel
      ..onPresenceSync((_) => _refreshPeerPresence())
      ..onPresenceJoin((_) => _refreshPeerPresence())
      ..onPresenceLeave((_) => _refreshPeerPresence())
      ..subscribe((status, error) {
        if (status == RealtimeSubscribeStatus.subscribed) {
          _refreshPeerPresence();
        } else if (status == RealtimeSubscribeStatus.channelError ||
            status == RealtimeSubscribeStatus.closed ||
            status == RealtimeSubscribeStatus.timedOut) {
          if (error != null) {
            debugPrint('Chat presence is unavailable: $error');
          }
          _setPeerOnline(false);
        }
      });
  }

  void _refreshPeerPresence() {
    final peerId = _peer?.id;
    final online =
        peerId != null &&
        (_presenceChannel?.presenceState().any(
              (state) => state.key == peerId,
            ) ??
            false);
    _setPeerOnline(online);
  }

  void _setPeerOnline(bool online) {
    if (mounted && _peerOnline != online) {
      setState(() => _peerOnline = online);
    }
  }

  Future<void> _loadHeader() async {
    if (widget.isOfficialInbox) {
      if (mounted) {
        setState(() {
          _peer = null;
          _listingTitle = null;
        });
      }
      return;
    }
    try {
      final conversation = await widget.client
          .from('conversations')
          .select('participant_a,participant_b,listing_id')
          .eq('id', widget.conversationId)
          .maybeSingle();
      if (conversation == null) return;
      final a = conversation['participant_a'] as String?;
      final b = conversation['participant_b'] as String?;
      final otherId = (a == _myId) ? b : a;
      if (otherId != null) {
        final profile = await widget.client
            .from('public_profiles')
            .select('id,name,photo_url,is_verified,is_system_account')
            .eq('id', otherId)
            .maybeSingle();
        if (mounted) {
          setState(() => _peer = _peerFromRow(otherId, profile));
          _startPresence();
        }
      }
      final listingId = conversation['listing_id'] as String?;
      if (listingId != null) {
        final listing = await widget.client
            .from('listings')
            .select('title')
            .eq('id', listingId)
            .maybeSingle();
        if (mounted) {
          setState(() => _listingTitle = listing?['title'] as String?);
        }
      }
    } catch (_) {
      // The header falls back to a plain label when the lookup fails.
    }
  }

  _ChatPeer _peerFromRow(String id, Map<String, dynamic>? row) {
    final name = (row?['name'] as String?)?.trim();
    final path = row?['photo_url'] as String?;
    final isOfficial = row?['is_system_account'] as bool? ?? false;
    return _ChatPeer(
      id: id,
      name: isOfficial
          ? 'Campy Support'
          : (name == null || name.isEmpty)
          ? 'Campus member'
          : name,
      photoUrl: path == null
          ? null
          : widget.client.storage
                .from(StorageService.bucket)
                .getPublicUrl(path),
      verified: isOfficial || (row?['is_verified'] as bool? ?? false),
      isOfficial: isOfficial,
    );
  }

  Future<void> _loadMessageSenders(List<Map<String, dynamic>> messages) async {
    final missing = messages
        .map((message) => message['sender_id'] as String?)
        .where((id) => id != null && !_messageSenders.containsKey(id))
        .toSet();
    if (missing.isEmpty) return;
    try {
      final rows = await widget.client
          .from('public_profiles')
          .select('id,name,photo_url,is_verified,is_system_account')
          .inFilter('id', missing.toList());
      if (!mounted) return;
      setState(() {
        for (final row in rows) {
          final id = row['id'] as String?;
          if (id != null) _messageSenders[id] = _peerFromRow(id, row);
        }
      });
    } catch (_) {
      // Cached sender details remain available when profile lookup is offline.
    }
  }

  Future<void> _cacheMessages(List<Map<String, dynamic>> messages) async {
    final visibleMessages = messages
        .where(
          (message) => !_hiddenMessageIds.contains(message['id']?.toString()),
        )
        .toList(growable: false);
    await _loadMessageSenders(visibleMessages);
    final enriched = <Map<String, dynamic>>[];
    for (final message in visibleMessages) {
      final sender = _messageSenders[message['sender_id']];
      final row = <String, dynamic>{
        ...message,
        if (sender != null) ...{
          'sender_name': sender.name,
          'sender_photo_url': sender.photoUrl,
          'sender_verified': sender.verified,
        },
      };
      final path = message['image_path'] as String?;
      final bucket = message['image_bucket'] as String?;
      if (path != null && bucket == _chatImageBucket) {
        try {
          row['image_cache_url'] = await widget.client.storage
              .from(bucket!)
              .createSignedUrl(path, 3600);
        } catch (_) {
          // Keep the last signed URL so cached media may still render offline.
        }
      }
      enriched.add(row);
    }
    await ChatOfflineCache.writeMessages(
      _accountId,
      widget.conversationId,
      enriched,
    );
    if (mounted) setState(() => _cachedMessages = enriched);
  }

  Future<void> _markIncomingMessagesRead(
    List<Map<String, dynamic>> messages,
  ) async {
    if (widget.isOfficialInbox) return;
    for (final message in messages) {
      final id = message['id']?.toString();
      if (id == null ||
          id.isEmpty ||
          message['sender_id'] == _myId ||
          message['read_at'] != null ||
          !_markingReadIds.add(id)) {
        continue;
      }
      try {
        await widget.client
            .from('messages')
            .update({'read_at': DateTime.now().toUtc().toIso8601String()})
            .eq('id', id)
            .isFilter('read_at', null);
      } catch (error) {
        debugPrint('Could not mark chat message as read: $error');
      } finally {
        _markingReadIds.remove(id);
      }
    }
  }

  Future<void> _saveChatImage(String bucket, String path) async {
    if (kIsWeb) {
      showCampyToast(context, 'Saving chat images is available on your phone.');
      return;
    }
    try {
      final permission = await PhotoManager.requestPermissionExtend();
      if (!permission.hasAccess) {
        if (mounted) {
          showCampyToast(
            context,
            'Allow photo access to save this image.',
            isError: true,
          );
        }
        return;
      }
      final bytes = await widget.client.storage.from(bucket).download(path);
      await PhotoManager.editor.saveImage(
        bytes,
        filename: 'campy_chat_${DateTime.now().millisecondsSinceEpoch}.jpg',
      );
      if (mounted) showCampyToast(context, 'Image saved to your gallery.');
    } catch (error) {
      if (mounted) {
        showCampyToast(
          context,
          userFacingError(error, fallback: 'Could not save this image.'),
          isError: true,
        );
      }
    }
  }

  Future<void> _insertMessage({
    required String body,
    required String? imagePath,
  }) async {
    final values = <String, dynamic>{
      'sender_id': _myId,
      'body': body.isEmpty ? null : body,
      'image_path': imagePath,
      'image_bucket': widget.isOfficialInbox || imagePath != null
          ? _chatImageBucket
          : StorageService.bucket,
    };
    if (widget.isOfficialInbox) {
      await widget.client.from('campy_official_messages').insert(values);
    } else {
      await widget.client.from('messages').insert({
        ...values,
        'conversation_id': widget.conversationId,
      });
    }
  }

  Future<void> _queueOfflineMessage(String body) async {
    final queued = <String, dynamic>{
      'id': DateTime.now().microsecondsSinceEpoch.toString(),
      'thread_id': widget.conversationId,
      'official_channel': widget.isOfficialInbox,
      'sender_id': _myId,
      'body': body,
      'created_at': DateTime.now().toUtc().toIso8601String(),
      'pending': true,
    };
    await ChatOfflineCache.queueMessage(_accountId, queued);
    if (mounted) {
      setState(() => _pendingMessages = [..._pendingMessages, queued]);
      _scrollToBottom();
    }
  }

  Future<void> _send() async {
    final body = _messageController.text.trim();
    if (_myId.isEmpty || body.isEmpty || _sending) return;
    setState(() => _sending = true);
    try {
      await _insertMessage(body: body, imagePath: null);
      if (_messageController.text.trim() == body) _messageController.clear();
      _scrollToBottom();
    } catch (error) {
      if (!isNetworkError(error)) {
        if (mounted) {
          showCampyToast(
            context,
            userFacingError(error, fallback: 'Could not send this message.'),
            isError: true,
          );
        }
        return;
      }
      await _queueOfflineMessage(body);
      if (_messageController.text.trim() == body) _messageController.clear();
      if (mounted) {
        showCampyToast(
          context,
          'No internet connection. Message saved and will retry when you reconnect.',
        );
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _openPhotoPicker() async {
    final supportsInlineGallery =
        !kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.android ||
            defaultTargetPlatform == TargetPlatform.iOS);
    if (supportsInlineGallery) {
      final selection = await showModalBottomSheet<Object>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (_) => const _ChatPhotoPickerSheet(),
      );
      if (selection is AssetEntity) {
        await _sendPhotoAsset(selection);
      } else if (selection == ImageSource.camera) {
        await _sendPhoto(ImageSource.camera);
      }
      return;
    }

    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.camera_alt_outlined),
                title: const Text('Take a photo'),
                onTap: () => Navigator.pop(sheetContext, ImageSource.camera),
              ),
              ListTile(
                leading: const Icon(Icons.photo_library_outlined),
                title: const Text('Choose from gallery'),
                onTap: () => Navigator.pop(sheetContext, ImageSource.gallery),
              ),
            ],
          ),
        ),
      ),
    );
    if (source != null) await _sendPhoto(source);
  }

  Future<void> _sendPhoto(ImageSource source) async {
    if (_myId.isEmpty || _sending) return;
    try {
      final photo = await ImagePicker().pickImage(
        source: source,
        maxWidth: 1280,
        maxHeight: 1280,
        imageQuality: 72,
      );
      if (photo == null || !mounted) return;
      await _uploadAndSendPhoto(await photo.readAsBytes());
    } catch (error) {
      if (mounted) {
        showCampyToast(
          context,
          userFacingError(
            error,
            fallback: 'Could not send the photo. Please try again.',
          ),
          isError: true,
        );
      }
    }
  }

  Future<void> _sendPhotoAsset(AssetEntity asset) async {
    if (_myId.isEmpty || _sending) return;
    try {
      final bytes = await asset.thumbnailDataWithSize(
        const ThumbnailSize(1280, 1280),
      );
      if (bytes == null) {
        if (mounted) showCampyToast(context, 'That photo is unavailable.');
        return;
      }
      await _uploadAndSendPhoto(bytes);
    } catch (_) {
      if (mounted) {
        showCampyToast(
          context,
          'Could not read that photo from your gallery.',
          isError: true,
        );
      }
    }
  }

  Future<void> _uploadAndSendPhoto(Uint8List bytes) async {
    if (_myId.isEmpty || _sending) return;
    setState(() => _sending = true);
    try {
      final storage = StorageService(client: widget.client);
      final path = storage.buildPath(
        userId: _myId,
        folder: 'chat',
        name: '${DateTime.now().microsecondsSinceEpoch}.jpg',
      );
      await widget.client.storage
          .from(_chatImageBucket)
          .uploadBinary(
            path,
            bytes,
            fileOptions: const FileOptions(
              contentType: 'image/jpeg',
              upsert: false,
            ),
          );
      try {
        await _insertMessage(
          body: _messageController.text.trim(),
          imagePath: path,
        );
      } catch (_) {
        await widget.client.storage.from(_chatImageBucket).remove([path]);
        rethrow;
      }
      _messageController.clear();
      _scrollToBottom();
    } catch (error) {
      if (mounted) {
        showCampyToast(
          context,
          userFacingError(
            error,
            fallback: 'Could not send the photo. Please try again.',
          ),
          isError: true,
        );
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _showMessageActions(Map<String, dynamic> message) async {
    final own = message['sender_id'] == _myId;
    final action = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!widget.isOfficialInbox)
              ListTile(
                leading: const Icon(Icons.delete_outline_rounded),
                title: const Text('Delete for me'),
                onTap: () => Navigator.pop(context, 'for_me'),
              ),
            if (own)
              ListTile(
                leading: const Icon(Icons.delete_forever_outlined),
                title: const Text('Delete for everyone'),
                onTap: () => Navigator.pop(context, 'for_everyone'),
              ),
          ],
        ),
      ),
    );
    if (action == 'for_me') {
      await _hideMessageForMe(message);
      return;
    }
    if (action != 'for_everyone' || !mounted) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete for everyone?'),
        content: Text(
          widget.isOfficialInbox
              ? 'This message will be removed for everyone in the channel.'
              : 'This message will be removed for everyone in the conversation.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed == true) await _deleteMessageForEveryone(message);
  }

  Future<void> _hideMessageForMe(Map<String, dynamic> message) async {
    final messageId = message['id']?.toString();
    if (messageId == null || messageId.isEmpty || _myId.isEmpty) return;
    try {
      await widget.client
          .from('chat_message_hidden_for_users')
          .upsert(
            {
              'user_id': _myId,
              'message_id': messageId,
              'conversation_id': widget.conversationId,
            },
            onConflict: 'user_id,message_id',
            ignoreDuplicates: true,
          );
      final cached = _cachedMessages
          .where((row) => row['id']?.toString() != messageId)
          .toList(growable: false);
      if (mounted) {
        setState(() {
          _hiddenMessageIds.add(messageId);
          _cachedMessages = cached;
        });
        widget.onMessageHidden?.call(widget.conversationId, messageId);
      }
      await ChatOfflineCache.writeMessages(
        _accountId,
        widget.conversationId,
        cached,
      );
    } catch (error) {
      if (mounted) {
        showCampyToast(
          context,
          userFacingError(error, fallback: 'Could not delete this message.'),
          isError: true,
        );
      }
    }
  }

  Future<void> _deleteMessageForEveryone(Map<String, dynamic> message) async {
    final messageId = message['id']?.toString();
    if (messageId == null || messageId.isEmpty) return;
    try {
      await widget.client.rpc(
        widget.isOfficialInbox
            ? 'delete_official_message_for_everyone'
            : 'delete_chat_message_for_everyone',
        params: {'p_message_id': messageId},
      );
      final deletedAt = DateTime.now().toUtc().toIso8601String();
      final cached = _cachedMessages
          .map((row) {
            if (row['id']?.toString() != messageId) return row;
            return {
              ...row,
              'body': 'This message was deleted',
              'image_path': null,
              'kind': 'text',
              'deleted_at': deletedAt,
            };
          })
          .toList(growable: false);
      if (mounted) {
        setState(() => _cachedMessages = cached);
        showCampyToast(context, 'Message deleted for everyone.');
      }
      await ChatOfflineCache.writeMessages(
        _accountId,
        widget.conversationId,
        cached,
      );
      final path = message['image_path'] as String?;
      if (path != null && path.isNotEmpty) {
        try {
          await widget.client.storage
              .from(message['image_bucket']?.toString() ?? _chatImageBucket)
              .remove([path]);
        } catch (error) {
          debugPrint('Could not remove deleted chat image: $error');
          if (mounted) {
            showCampyToast(
              context,
              'Message deleted, but its image could not be removed from storage.',
              isError: true,
            );
          }
        }
      }
    } catch (error) {
      if (mounted) {
        showCampyToast(
          context,
          userFacingError(error, fallback: 'Could not delete this message.'),
          isError: true,
        );
      }
    }
  }

  Future<void> _respondToOrder(String dealId, bool accept) async {
    try {
      await widget.client.rpc(
        'respond_to_purchase_request',
        params: {'p_deal_id': dealId, 'p_accept': accept},
      );
      if (mounted) {
        showCampyToast(context, accept ? 'Order approved.' : 'Order declined.');
      }
    } on PostgrestException catch (error) {
      if (mounted) {
        showCampyToast(
          context,
          userFacingError(error, fallback: 'Could not update the order.'),
          isError: true,
        );
      }
    } catch (_) {
      if (mounted) {
        showCampyToast(context, 'Could not update the order.', isError: true);
      }
    }
  }

  Future<void> _reviewGigApplication(String applicationId, bool approve) async {
    if (_workingApplicationIds.contains(applicationId)) return;
    setState(() => _workingApplicationIds.add(applicationId));
    try {
      final result = await widget.client.rpc(
        'review_gig_application',
        params: {
          'p_application_id': applicationId,
          'p_decision': approve ? 'approve' : 'reject',
        },
      );
      if (!mounted) return;
      final closed = result is Map && result['closed'] == true;
      final decision = result is Map ? result['decision']?.toString() : null;
      showCampyToast(
        context,
        decision == 'rejected'
            ? 'The gig is full; this application was declined.'
            : approve
            ? (closed
                  ? 'Applicant selected. The gig is full and remaining applications were declined.'
                  : 'Applicant selected.')
            : 'Application declined.',
      );
    } on PostgrestException catch (error) {
      if (mounted) {
        showCampyToast(
          context,
          userFacingError(
            error,
            fallback: 'Could not review this application.',
          ),
          isError: true,
        );
      }
    } catch (_) {
      if (mounted) {
        showCampyToast(
          context,
          'Could not review this application.',
          isError: true,
        );
      }
    } finally {
      if (mounted) setState(() => _workingApplicationIds.remove(applicationId));
    }
  }

  void _openActionConversation(String conversationId) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _ChatPage(
          client: widget.client,
          conversationId: conversationId,
          onOpenProfile: widget.onOpenProfile,
          onOpenUsername: widget.onOpenUsername,
          onMessageHidden: widget.onMessageHidden,
        ),
      ),
    );
  }

  void _scrollToBottom({bool animate = true}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.hasClients) return;
      final target = _scrollController.position.maxScrollExtent;
      if (animate) {
        _scrollController.animateTo(
          target,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
        );
      } else {
        _scrollController.jumpTo(target);
      }
    });
  }

  void _scrollToMessage(List<Map<String, dynamic>> messages, String id) {
    final index = messages.indexWhere(
      (message) => message['id']?.toString() == id,
    );
    if (index < 0) return;
    final key = _messageKeys.putIfAbsent(id, () => GlobalKey());
    final screenWidth = MediaQuery.sizeOf(context).width;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted || !_scrollController.hasClients) return;
      if (key.currentContext == null) {
        var estimate = 0.0;
        final width = screenWidth * 0.68;
        final charsPerLine = (width / 8).floor().clamp(20, 50);
        for (final message in messages.take(index)) {
          final body = message['body']?.toString() ?? '';
          final lines = (body.length / charsPerLine).ceil().clamp(1, 12);
          estimate += 48 + lines * 20;
          if (message['image_path'] != null) estimate += 160;
          if (message['kind'] == 'order_request') estimate += 54;
        }
        final maxScroll = _scrollController.position.maxScrollExtent;
        _scrollController.jumpTo(estimate.clamp(0.0, maxScroll).toDouble());
        await Future<void>.delayed(const Duration(milliseconds: 70));
        if (!mounted) return;
      }

      final targetContext = key.currentContext;
      if (targetContext == null || !targetContext.mounted) return;
      await Scrollable.ensureVisible(
        targetContext,
        alignment: 0.45,
        duration: const Duration(milliseconds: 280),
        curve: Curves.easeOut,
      );
      if (!mounted) return;
      setState(() => _highlightedMessageId = id);
      await Future<void>.delayed(const Duration(seconds: 2));
      if (mounted && _highlightedMessageId == id) {
        setState(() => _highlightedMessageId = null);
      }
    });
  }

  void _openPeer() {
    final peer = _peer;
    if (peer == null) return;
    widget.onOpenProfile?.call(peer.id);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final peerName = _peer?.name ?? widget.initialPeerName ?? 'Chat';
    final isSupportChat =
        widget.initialPeerIsOfficial || _peer?.isOfficial == true;
    final subtitle = isSupportChat
        ? 'One-way Campy Support inbox'
        : _listingTitle != null && _listingTitle!.trim().isNotEmpty
        ? 'About: ${_listingTitle!.trim()}'
        : 'Tap for profile';

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: widget.isOfficialInbox
            ? Row(
                children: [
                  const _OfficialAvatar(radius: 18),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _VerifiedName(
                          name: 'Campy Official',
                          verified: true,
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                        Text(
                          'Shared community inbox',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              )
            : InkWell(
                onTap: _openPeer,
                borderRadius: BorderRadius.circular(10),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    vertical: 4,
                    horizontal: 4,
                  ),
                  child: Row(
                    children: [
                      _PeerAvatar(
                        peer: _peer,
                        fallbackName: widget.initialPeerName,
                        radius: 18,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _VerifiedName(
                              name: peerName,
                              verified: _peer?.verified ?? false,
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                            Text(
                              subtitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
      ),
      body: Column(
        children: [
          Expanded(
            child: Stack(
              children: [
                const Positioned.fill(child: _ChatWallpaper()),
                Positioned.fill(
                  child: StreamBuilder<List<Map<String, dynamic>>>(
                    stream: _messageStream,
                    builder: (context, snapshot) {
                      List<Map<String, dynamic>> live = [
                        ...(snapshot.data ?? const <Map<String, dynamic>>[]),
                      ];
                      if (snapshot.hasData) {
                        unawaited(_markIncomingMessagesRead(live));
                      }
                      if (live.isNotEmpty) {
                        final signature = live
                            .map(
                              (message) =>
                                  '${message['id']}:${message['read_at']}:${message['deleted_at']}',
                            )
                            .join(',');
                        if (signature != _lastCachedMessageSignature) {
                          _lastCachedMessageSignature = signature;
                          unawaited(_cacheMessages(live));
                          unawaited(_flushPendingMessages());
                        }
                      } else {
                        live = _cachedMessages;
                      }
                      final messages =
                          [
                            ...live.where(
                              (message) => !_hiddenMessageIds.contains(
                                message['id']?.toString(),
                              ),
                            ),
                            ..._pendingMessages.where(
                              (pending) => !live.any(
                                (message) => message['id'] == pending['id'],
                              ),
                            ),
                          ]..sort(
                            (a, b) => _chatTime(
                              a['created_at'],
                            ).compareTo(_chatTime(b['created_at'])),
                          );
                      if (messages.isEmpty) {
                        return snapshot.hasError &&
                                isNetworkError(snapshot.error!)
                            ? const _OfflineSilhouette(
                                message:
                                    'No internet connection. Messages will load automatically.',
                              )
                            : const Center(
                                child: Text('Start the conversation.'),
                              );
                      }
                      if (messages.length != _lastCount) {
                        _lastCount = messages.length;
                        if (!_initialJumpPending) {
                          _scrollToBottom(animate: false);
                        }
                      }
                      final initialMessageId = widget.initialMessageId;
                      if (_initialJumpPending &&
                          snapshot.hasData &&
                          initialMessageId != null) {
                        if (messages.any(
                          (message) =>
                              message['id']?.toString() == initialMessageId,
                        )) {
                          _initialJumpPending = false;
                          _scrollToMessage(messages, initialMessageId);
                        } else {
                          _initialJumpPending = false;
                          _scrollToBottom(animate: false);
                        }
                      }
                      return ListView.builder(
                        controller: _scrollController,
                        padding: const EdgeInsets.fromLTRB(8, 10, 8, 10),
                        itemCount: messages.length,
                        itemBuilder: (context, index) {
                          final message = messages[index];
                          final own = message['sender_id'] == _myId;
                          final prev = index == 0 ? null : messages[index - 1];
                          final next = index == messages.length - 1
                              ? null
                              : messages[index + 1];
                          final senderKey = message['sender_id']?.toString();
                          final prevSenderKey = prev?['sender_id']?.toString();
                          final nextSenderKey = next?['sender_id']?.toString();
                          final startsGroup =
                              prev == null || prevSenderKey != senderKey;
                          final endsGroup =
                              next == null || nextSenderKey != senderKey;
                          final senderId = message['sender_id'] as String?;
                          final messageId = message['id']?.toString() ?? '';
                          final keyId = messageId.isEmpty
                              ? 'pending-$index'
                              : messageId;
                          final mentionedIds = message['mentioned_user_ids'];
                          final isMentioned =
                              mentionedIds is List &&
                              mentionedIds.any((id) => id.toString() == _myId);
                          final deleted = message['deleted_at'] != null;
                          final imagePath = deleted
                              ? null
                              : message['image_path']?.toString();
                          final replyData = message['reply_to'];
                          final replySender = deleted
                              ? null
                              : message['reply_sender_name']?.toString() ??
                                    message['reply_to_sender']?.toString() ??
                                    (replyData is Map
                                        ? replyData['sender_name']?.toString()
                                        : null);
                          final replyPreview = deleted
                              ? null
                              : message['reply_preview']?.toString() ??
                                    message['reply_to_body']?.toString() ??
                                    (replyData is Map
                                        ? replyData['body']?.toString()
                                        : null);
                          return KeyedSubtree(
                            key: _messageKeys.putIfAbsent(
                              keyId,
                              () => GlobalKey(),
                            ),
                            child: GestureDetector(
                              onLongPress:
                                  messageId.isEmpty ||
                                      message['pending'] == true ||
                                      deleted
                                  ? null
                                  : () => _showMessageActions(message),
                              child: _ChatBubble(
                                client: widget.client,
                                own: own,
                                text: deleted
                                    ? 'This message was deleted'
                                    : message['body']?.toString() ?? '',
                                createdAt: _chatTime(message['created_at']),
                                imagePath: imagePath,
                                imageBucket:
                                    message['image_bucket']?.toString() ??
                                    StorageService.bucket,
                                cachedImageUrl: message['image_cache_url']
                                    ?.toString(),
                                onSaveImage: imagePath == null
                                    ? null
                                    : () => _saveChatImage(
                                        message['image_bucket']?.toString() ??
                                            StorageService.bucket,
                                        imagePath,
                                      ),
                                sender: senderId == null
                                    ? null
                                    : _messageSenders[senderId],
                                onOpenProfile: senderId == null
                                    ? null
                                    : () =>
                                          widget.onOpenProfile?.call(senderId),
                                onOpenUsername: widget.onOpenUsername,
                                pending: message['pending'] == true,
                                delivered: own && _peerOnline,
                                read: own && message['read_at'] != null,
                                showTail: startsGroup,
                                endsGroup: endsGroup,
                                kind: deleted
                                    ? 'text'
                                    : message['kind']?.toString() ?? 'text',
                                dealId: message['deal_id']?.toString(),
                                onRespond: _respondToOrder,
                                gigApplicationId: message['gig_application_id']
                                    ?.toString(),
                                onReviewGigApplication: _reviewGigApplication,
                                reviewingApplication: _workingApplicationIds
                                    .contains(
                                      message['gig_application_id']?.toString(),
                                    ),
                                actionConversationId:
                                    message['action_conversation_id']
                                        ?.toString(),
                                onOpenActionConversation:
                                    _openActionConversation,
                                isMentioned: isMentioned,
                                onMentionJump: isMentioned
                                    ? () =>
                                          _scrollToMessage(messages, messageId)
                                    : null,
                                highlighted: _highlightedMessageId == messageId,
                                deleted: deleted,
                                showSenderInfo: widget.isOfficialInbox,
                                replySender: replySender,
                                replyPreview: replyPreview,
                              ),
                            ),
                          );
                        },
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
          if (isSupportChat && !widget.isOfficialInbox)
            _supportNoReplyNotice(theme)
          else
            _composer(theme),
        ],
      ),
    );
  }

  Widget _supportNoReplyNotice(ThemeData theme) => SafeArea(
    top: false,
    child: Container(
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 10),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            Icons.info_outline_rounded,
            size: 18,
            color: theme.colorScheme.onSurfaceVariant,
          ),
          const SizedBox(width: 8),
          Text(
            'You cannot reply to this channel.',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    ),
  );

  Widget _composer(ThemeData theme) => SafeArea(
    top: false,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          IconButton(
            tooltip: 'Add photo',
            onPressed: _sending ? null : _openPhotoPicker,
            icon: const Icon(Icons.camera_alt_outlined),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: MentionAutocompleteField(
              client: widget.client,
              controller: _messageController,
              textInputAction: TextInputAction.send,
              minLines: 1,
              maxLines: 5,
              onSubmitted: (_) => _send(),
              decoration: InputDecoration(
                hintText: 'Write a message',
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 12,
                ),
                fillColor: theme.colorScheme.surfaceContainerHighest,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(24),
                  borderSide: BorderSide.none,
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(24),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          IconButton.filled(
            tooltip: 'Send message',
            onPressed: _sending ? null : _send,
            icon: _sending
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.send_rounded),
          ),
        ],
      ),
    ),
  );
}

class _ChatPhotoPickerSheet extends StatefulWidget {
  const _ChatPhotoPickerSheet();

  @override
  State<_ChatPhotoPickerSheet> createState() => _ChatPhotoPickerSheetState();
}

class _ChatPhotoPickerSheetState extends State<_ChatPhotoPickerSheet> {
  static const _pageSize = 36;

  AssetPathEntity? _album;
  final List<AssetEntity> _assets = [];
  int _page = 0;
  bool _loading = true;
  bool _hasMore = true;
  bool _hasAccess = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_loadGallery());
  }

  Future<void> _loadGallery() async {
    try {
      final permission = await PhotoManager.requestPermissionExtend();
      if (!permission.hasAccess) {
        if (mounted) {
          setState(() {
            _hasAccess = false;
            _loading = false;
          });
        }
        return;
      }
      final albums = await PhotoManager.getAssetPathList(
        type: RequestType.image,
        onlyAll: true,
      );
      if (albums.isEmpty) {
        if (mounted) setState(() => _loading = false);
        return;
      }
      _album = albums.first;
      await _loadNextPage();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = '$error';
        _loading = false;
      });
    }
  }

  Future<void> _loadNextPage() async {
    final album = _album;
    if (album == null || _loading && _assets.isNotEmpty || !_hasMore) return;
    setState(() => _loading = true);
    try {
      final next = await album.getAssetListPaged(
        page: _page,
        size: _pageSize,
        type: RequestType.image,
      );
      if (!mounted) return;
      setState(() {
        _assets.addAll(next);
        _page++;
        _hasMore = next.length == _pageSize;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = '$error';
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    top: false,
    child: DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.38,
      minChildSize: 0.28,
      maxChildSize: 0.92,
      builder: (context, scrollController) => Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'Recent photos',
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Take a photo',
                  onPressed: () =>
                      Navigator.of(context).pop(ImageSource.camera),
                  icon: const Icon(Icons.camera_alt_outlined),
                ),
              ],
            ),
          ),
          Expanded(
            child: !_hasAccess
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text(
                          'Allow photo access to browse your gallery.',
                        ),
                        TextButton(
                          onPressed: PhotoManager.openSetting,
                          child: const Text('Open settings'),
                        ),
                      ],
                    ),
                  )
                : _error != null
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Text('Could not load your gallery: $_error'),
                    ),
                  )
                : NotificationListener<ScrollNotification>(
                    onNotification: (notification) {
                      if (notification.metrics.extentAfter < 240 &&
                          !_loading &&
                          _hasMore) {
                        unawaited(_loadNextPage());
                      }
                      return false;
                    },
                    child: GridView.builder(
                      controller: scrollController,
                      padding: const EdgeInsets.fromLTRB(3, 0, 3, 12),
                      gridDelegate:
                          const SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: 4,
                            crossAxisSpacing: 3,
                            mainAxisSpacing: 3,
                          ),
                      itemCount: _assets.length + (_loading ? 4 : 0),
                      itemBuilder: (context, index) {
                        if (index >= _assets.length) {
                          return const Center(
                            child: SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                          );
                        }
                        final asset = _assets[index];
                        return InkWell(
                          onTap: () => Navigator.of(context).pop(asset),
                          child: FutureBuilder<Uint8List?>(
                            future: asset.thumbnailDataWithSize(
                              const ThumbnailSize(240, 240),
                            ),
                            builder: (context, snapshot) {
                              final bytes = snapshot.data;
                              if (bytes == null) {
                                return Container(
                                  color: Theme.of(
                                    context,
                                  ).colorScheme.surfaceContainerHighest,
                                  child: const Icon(Icons.image_outlined),
                                );
                              }
                              return Image.memory(bytes, fit: BoxFit.cover);
                            },
                          ),
                        );
                      },
                    ),
                  ),
          ),
        ],
      ),
    ),
  );
}

/// Round avatar for a chat peer: their photo, the Campy badge for the official
/// account, or a monogram fallback.
class _ChatMessageImage extends StatefulWidget {
  const _ChatMessageImage({
    required this.client,
    required this.bucket,
    required this.path,
    this.cachedUrl,
    required this.width,
  });

  final SupabaseClient client;
  final String bucket;
  final String path;
  final String? cachedUrl;
  final double width;

  @override
  State<_ChatMessageImage> createState() => _ChatMessageImageState();
}

class _ChatMessageImageState extends State<_ChatMessageImage> {
  late Future<String> _url;

  @override
  void initState() {
    super.initState();
    _url = _loadUrl();
  }

  @override
  void didUpdateWidget(covariant _ChatMessageImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.bucket != widget.bucket ||
        oldWidget.path != widget.path ||
        oldWidget.cachedUrl != widget.cachedUrl) {
      _url = _loadUrl();
    }
  }

  Future<String> _loadUrl() async {
    if (widget.bucket == StorageService.bucket) {
      return widget.client.storage
          .from(widget.bucket)
          .getPublicUrl(widget.path);
    }
    try {
      return await widget.client.storage
          .from(widget.bucket)
          .createSignedUrl(widget.path, 3600);
    } catch (error) {
      final cachedUrl = widget.cachedUrl;
      if (cachedUrl != null && cachedUrl.isNotEmpty) return cachedUrl;
      rethrow;
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<String>(
    future: _url,
    builder: (context, snapshot) {
      final url = snapshot.data;
      if (url == null) {
        return SizedBox(
          width: widget.width,
          height: 140,
          child: Center(
            child: snapshot.hasError
                ? const Icon(Icons.broken_image_outlined)
                : const CircularProgressIndicator(strokeWidth: 2),
          ),
        );
      }
      return SizedBox(
        width: widget.width,
        child: AspectRatio(
          aspectRatio: 4 / 3,
          child: CampyImage(
            url,
            fit: BoxFit.cover,
            errorWidget: const Center(child: Icon(Icons.broken_image_outlined)),
          ),
        ),
      );
    },
  );
}

class _PeerAvatar extends StatelessWidget {
  const _PeerAvatar({required this.peer, this.radius = 18, this.fallbackName});

  final _ChatPeer? peer;
  final double radius;
  final String? fallbackName;

  @override
  Widget build(BuildContext context) {
    if (peer?.isOfficial == true) return _OfficialAvatar(radius: radius);
    final url = peer?.photoUrl;
    if (url != null && url.isNotEmpty) {
      return CircleAvatar(
        radius: radius,
        backgroundColor: const Color(0xFFFFECDD),
        backgroundImage: campyImageProvider(url),
      );
    }
    final name = (peer?.name ?? fallbackName ?? 'C').trim();
    return CircleAvatar(
      radius: radius,
      backgroundColor: const Color(0xFFFFECDD),
      child: Text(
        name.isEmpty ? 'C' : name[0].toUpperCase(),
        style: TextStyle(
          color: _navy,
          fontWeight: FontWeight.w900,
          fontSize: radius * 0.9,
        ),
      ),
    );
  }
}

/// A single chat bubble. [showTail] is true only for the first message in a run
/// from the same sender, so consecutive messages share one tail.
class _ChatBubble extends StatelessWidget {
  const _ChatBubble({
    required this.client,
    required this.own,
    required this.text,
    required this.showTail,
    required this.endsGroup,
    this.createdAt,
    this.imagePath,
    this.imageBucket = StorageService.bucket,
    this.cachedImageUrl,
    this.onSaveImage,
    this.sender,
    this.onOpenProfile,
    this.onOpenUsername,
    this.pending = false,
    this.delivered = false,
    this.read = false,
    this.deleted = false,
    this.kind = 'text',
    this.dealId,
    this.onRespond,
    this.gigApplicationId,
    this.onReviewGigApplication,
    this.reviewingApplication = false,
    this.actionConversationId,
    this.onOpenActionConversation,
    this.isMentioned = false,
    this.onMentionJump,
    this.highlighted = false,
    this.showSenderInfo = false,
    this.replySender,
    this.replyPreview,
  });

  final SupabaseClient client;
  final bool own;
  final String text;
  final bool showTail;
  final bool endsGroup;
  final DateTime? createdAt;
  final String? imagePath;
  final String imageBucket;
  final String? cachedImageUrl;
  final VoidCallback? onSaveImage;
  final _ChatPeer? sender;
  final VoidCallback? onOpenProfile;
  final ValueChanged<String>? onOpenUsername;
  final bool pending;
  final bool delivered;
  final bool read;
  final bool deleted;
  final String kind;
  final String? dealId;
  final Future<void> Function(String dealId, bool accept)? onRespond;
  final String? gigApplicationId;
  final Future<void> Function(String applicationId, bool approve)?
  onReviewGigApplication;
  final bool reviewingApplication;
  final String? actionConversationId;
  final ValueChanged<String>? onOpenActionConversation;
  final bool isMentioned;
  final VoidCallback? onMentionJump;
  final bool highlighted;
  final bool showSenderInfo;
  final String? replySender;
  final String? replyPreview;

  static const double _tailWidth = 7.0;
  static const double _avatarRadius = 13.0;
  static const double _avatarGap = 6.0;
  static const double _avatarSlot = (_avatarRadius * 2) + _avatarGap; // 32dp

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final bg = own ? scheme.primaryContainer : scheme.surfaceContainerHighest;
    final textColor = own ? scheme.onPrimaryContainer : scheme.onSurface;
    final metaColor = own
        ? scheme.onPrimaryContainer.withValues(alpha: 0.72)
        : scheme.onSurfaceVariant;
    final screenWidth = MediaQuery.sizeOf(context).width;
    final maxBubbleArea = screenWidth * 0.80;
    final hasText = text.trim().isNotEmpty;
    final timeLabel = createdAt == null
        ? null
        : MaterialLocalizations.of(context).formatTimeOfDay(
            TimeOfDay.fromDateTime(createdAt!.toLocal()),
            alwaysUse24HourFormat: MediaQuery.of(context).alwaysUse24HourFormat,
          );
    final showStatus = own && (pending || hasText || imagePath != null);
    final hasReply =
        (replyPreview?.trim().isNotEmpty ?? false) ||
        (replySender?.trim().isNotEmpty ?? false);

    // Group chats (including Campy Official) show the sender's own avatar
    // beside the tail and their name inside the bubble on the first message
    // of a received run. Own messages and 1:1 chats never show either.
    final showGroupSender = !own && showSenderInfo;
    final showGroupAvatar = showGroupSender && showTail;
    final bubbleMaxWidth =
        (maxBubbleArea - (showGroupSender ? _avatarSlot : 0.0) - _tailWidth)
            .clamp(120.0, screenWidth);

    // Horizontal insets keep visible bubble body edges perfectly aligned
    // between tailed first-in-run bubbles and tail-less follow-up bubbles.
    final padLeft = 10.0 + (!own && showTail ? _tailWidth : 0.0);
    final padRight = 10.0 + (own && showTail ? _tailWidth : 0.0);

    final metaStyle = theme.textTheme.labelSmall?.copyWith(
      color: metaColor,
      fontSize: 10.5,
      height: 1.0,
    );
    final metaWidget = (timeLabel != null || showStatus)
        ? Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (timeLabel != null) Text(timeLabel, style: metaStyle),
              if (showStatus) ...[
                const SizedBox(width: 3),
                Icon(
                  pending
                      ? Icons.schedule_rounded
                      : read
                      ? Icons.done_all_rounded
                      : delivered
                      ? Icons.done_all_rounded
                      : Icons.check_rounded,
                  size: 14,
                  color: pending
                      ? _orange
                      : read
                      ? const Color(0xFF229A55)
                      : metaColor,
                ),
              ],
            ],
          )
        : null;

    final bodyStyle = theme.textTheme.bodyLarge?.copyWith(
      color: textColor,
      height: 1.28,
      fontStyle: deleted ? FontStyle.italic : null,
    );

    final hasExtrasBelowText =
        isMentioned ||
        (kind == 'order_request' && !own && dealId != null) ||
        (kind == 'gig_application' && !own && gigApplicationId != null) ||
        (kind == 'gig_selected' && actionConversationId != null);

    // Measure whether the timestamp fits on the same line as the text so we
    // never need IntrinsicWidth around a LayoutBuilder.
    final maxTextWidth = (bubbleMaxWidth - 20.0).clamp(80.0, screenWidth);
    double metaWidth = 0;
    if (metaWidget != null) {
      if (timeLabel != null) {
        final mp = TextPainter(
          text: TextSpan(text: timeLabel, style: metaStyle),
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
        )..layout();
        metaWidth += mp.width;
      }
      if (showStatus) metaWidth += (timeLabel != null ? 3 : 0) + 14;
    }

    final inlineMeta = hasText && metaWidget != null && !hasExtrasBelowText;
    bool putMetaInlineRow = false;
    bool putMetaOverlay = false;
    bool isLongText = false;
    if (inlineMeta) {
      final tp = TextPainter(
        text: TextSpan(text: text, style: bodyStyle),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
      )..layout(maxWidth: maxTextWidth);
      isLongText = tp.height > _chatCollapsedMessageHeight;
      if (!isLongText) {
        final metrics = tp.computeLineMetrics();
        final lastLineWidth = metrics.isNotEmpty ? metrics.last.width : 0.0;
        if (metrics.length <= 1 &&
            lastLineWidth + 8.0 + metaWidth <= maxTextWidth) {
          putMetaInlineRow = true;
        } else if (metrics.length > 1 &&
            lastLineWidth + 8.0 + metaWidth <= maxTextWidth) {
          putMetaOverlay = true;
        }
      }
    }

    return Align(
      alignment: own ? Alignment.centerRight : Alignment.centerLeft,
      child: Padding(
        padding: EdgeInsets.only(
          top: showTail ? 8 : 2,
          bottom: endsGroup ? 2 : 0,
          left: own
              ? 0
              : showGroupSender
              ? (showTail ? 0 : _avatarSlot + _tailWidth)
              : (showTail ? 0 : _tailWidth),
          right: own ? (showTail ? 0 : _tailWidth) : 0,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (showGroupAvatar) ...[
              InkWell(
                onTap: onOpenProfile,
                customBorder: const CircleBorder(),
                child: sender?.isOfficial == true
                    ? const _OfficialAvatar(radius: _avatarRadius)
                    : _PeerAvatar(peer: sender, radius: _avatarRadius),
              ),
              const SizedBox(width: _avatarGap),
            ],
            ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: bubbleMaxWidth + (showTail ? _tailWidth : 0),
              ),
              child: CustomPaint(
                painter: _BubblePainter(
                  color: bg,
                  own: own,
                  showTail: showTail,
                  highlighted: highlighted,
                  highlightColor: scheme.primary,
                ),
                child: Padding(
                  padding: EdgeInsets.fromLTRB(padLeft, 6, padRight, 6),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (showGroupSender && showTail) ...[
                        InkWell(
                          onTap: onOpenProfile,
                          child: _VerifiedName(
                            name: sender?.name ?? 'Campus member',
                            verified: sender?.verified ?? false,
                            style: theme.textTheme.labelMedium?.copyWith(
                              color: scheme.primary,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                        const SizedBox(height: 2),
                      ],
                      if (hasReply) ...[
                        Container(
                          margin: const EdgeInsets.only(bottom: 5),
                          padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.06),
                            borderRadius: BorderRadius.circular(8),
                            border: Border(
                              left: BorderSide(
                                color: scheme.primary,
                                width: 3,
                              ),
                            ),
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              if (replySender?.trim().isNotEmpty ?? false)
                                Text(
                                  replySender!.trim(),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: scheme.primary,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              if (replyPreview?.trim().isNotEmpty ?? false)
                                Text(
                                  replyPreview!.trim(),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: textColor.withValues(alpha: 0.78),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],
                      if (imagePath != null) ...[
                        ClipRRect(
                          borderRadius: BorderRadius.circular(9),
                          child: Stack(
                            children: [
                              _ChatMessageImage(
                                client: client,
                                bucket: imageBucket,
                                path: imagePath!,
                                cachedUrl: cachedImageUrl,
                                width: maxTextWidth.clamp(140.0, 220.0),
                              ),
                              if (onSaveImage != null)
                                Positioned(
                                  right: 6,
                                  bottom: 6,
                                  child: Material(
                                    color: Colors.black54,
                                    shape: const CircleBorder(),
                                    child: IconButton(
                                      tooltip: 'Save image to device',
                                      visualDensity: VisualDensity.compact,
                                      constraints:
                                          const BoxConstraints.tightFor(
                                            width: 34,
                                            height: 34,
                                          ),
                                      padding: EdgeInsets.zero,
                                      onPressed: onSaveImage,
                                      icon: const Icon(
                                        Icons.download_rounded,
                                        color: Colors.white,
                                        size: 18,
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        if (hasText) const SizedBox(height: 4),
                      ],
                      if (kind == 'order_request' && !own) ...[
                        Text(
                          '${sender?.name ?? 'Buyer'} wants to buy this product',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: textColor,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        if (hasText) const SizedBox(height: 4),
                      ],
                      if (kind == 'gig_application' && !own)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 4),
                          child: Text(
                            'Gig application',
                            style: theme.textTheme.labelLarge?.copyWith(
                              color: _teal,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                        ),
                      if (hasText && putMetaInlineRow && metaWidget != null)
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Flexible(
                              child: _ExpandableChatText(
                                text: text,
                                style: bodyStyle,
                                maxWidth: maxTextWidth - metaWidth - 8.0,
                                onOpenLink: (url) =>
                                    unawaited(_openExternalLink(context, url)),
                                onOpenMention: onOpenUsername,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Padding(
                              padding: const EdgeInsets.only(bottom: 1),
                              child: metaWidget,
                            ),
                          ],
                        )
                      else if (hasText && putMetaOverlay && metaWidget != null)
                        Stack(
                          children: [
                            _ExpandableChatText(
                              text: text,
                              style: bodyStyle,
                              maxWidth: maxTextWidth,
                              onOpenLink: (url) =>
                                  unawaited(_openExternalLink(context, url)),
                              onOpenMention: onOpenUsername,
                            ),
                            Positioned(
                              right: 0,
                              bottom: 0,
                              child: metaWidget,
                            ),
                          ],
                        )
                      else if (hasText)
                        _ExpandableChatText(
                          text: text,
                          style: bodyStyle,
                          maxWidth: maxTextWidth,
                          onOpenLink: (url) =>
                              unawaited(_openExternalLink(context, url)),
                          onOpenMention: onOpenUsername,
                        ),
                      if (isMentioned)
                        Align(
                          alignment: Alignment.centerRight,
                          child: IconButton(
                            tooltip: 'Jump to your mention',
                            visualDensity: VisualDensity.compact,
                            constraints: const BoxConstraints(
                              minWidth: 30,
                              minHeight: 30,
                            ),
                            padding: EdgeInsets.zero,
                            iconSize: 17,
                            onPressed: onMentionJump,
                            icon: Icon(
                              Icons.alternate_email_rounded,
                              color: scheme.primary,
                            ),
                          ),
                        ),
                      if (kind == 'order_request' &&
                          !own &&
                          dealId != null) ...[
                        const SizedBox(height: 8),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            FilledButton.tonalIcon(
                              onPressed: () => onRespond?.call(dealId!, true),
                              icon: const Icon(Icons.check_rounded, size: 18),
                              label: const Text('Accept'),
                            ),
                            const SizedBox(width: 6),
                            OutlinedButton(
                              onPressed: () => onRespond?.call(dealId!, false),
                              child: const Text('Decline'),
                            ),
                          ],
                        ),
                      ],
                      if (kind == 'gig_application' &&
                          !own &&
                          gigApplicationId != null) ...[
                        const SizedBox(height: 8),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            FilledButton.tonalIcon(
                              onPressed: reviewingApplication
                                  ? null
                                  : () => onReviewGigApplication?.call(
                                      gigApplicationId!,
                                      true,
                                    ),
                              icon: const Icon(Icons.check_rounded, size: 18),
                              label: const Text('Approve'),
                            ),
                            const SizedBox(width: 6),
                            OutlinedButton(
                              onPressed: reviewingApplication
                                  ? null
                                  : () => onReviewGigApplication?.call(
                                      gigApplicationId!,
                                      false,
                                    ),
                              child: const Text('Reject'),
                            ),
                          ],
                        ),
                      ],
                      if (kind == 'gig_selected' &&
                          actionConversationId != null) ...[
                        const SizedBox(height: 6),
                        FilledButton.tonalIcon(
                          onPressed: () => onOpenActionConversation?.call(
                            actionConversationId!,
                          ),
                          icon: const Icon(Icons.chat_bubble_outline_rounded),
                          label: const Text('Message advertiser'),
                        ),
                      ],
                      if (metaWidget != null &&
                          !putMetaInlineRow &&
                          !putMetaOverlay)
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Align(
                            alignment: Alignment.bottomRight,
                            widthFactor: 1.0,
                            child: metaWidget,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

const double _chatCollapsedMessageHeight = 6 * 28.0;

class _ExpandableChatText extends StatefulWidget {
  const _ExpandableChatText({
    required this.text,
    required this.style,
    required this.maxWidth,
    this.onOpenLink,
    this.onOpenMention,
  });

  final String text;
  final TextStyle? style;
  final double maxWidth;
  final ValueChanged<String>? onOpenLink;
  final ValueChanged<String>? onOpenMention;

  @override
  State<_ExpandableChatText> createState() => _ExpandableChatTextState();
}

class _ExpandableChatTextState extends State<_ExpandableChatText> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final painter = TextPainter(
      text: TextSpan(text: widget.text, style: widget.style),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    )..layout(maxWidth: widget.maxWidth);
    final overflows = painter.height > _chatCollapsedMessageHeight;
    final message = InteractiveText(
      text: widget.text,
      style: widget.style,
      onOpenLink: widget.onOpenLink,
      onOpenMention: widget.onOpenMention,
      textWidthBasis: TextWidthBasis.longestLine,
    );
    if (!overflows || _expanded) return message;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ClipRect(
          child: SizedBox(
            height: _chatCollapsedMessageHeight,
            child: Align(
              alignment: Alignment.topLeft,
              widthFactor: 1,
              child: message,
            ),
          ),
        ),
        GestureDetector(
          onTap: () => setState(() => _expanded = true),
          child: const Padding(
            padding: EdgeInsets.only(top: 4),
            child: Text(
              'view more',
              style: TextStyle(
                color: Color(0xFF2E8E86),
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Paints a rounded bubble with a small tail on the sender's top corner.
class _BubblePainter extends CustomPainter {
  const _BubblePainter({
    required this.color,
    required this.own,
    required this.showTail,
    required this.highlighted,
    required this.highlightColor,
  });

  final Color color;
  final bool own;
  final bool showTail;
  final bool highlighted;
  final Color highlightColor;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..isAntiAlias = true;
    const r = 12.0;
    final radius = Radius.circular(r);
    final tailRadius = Radius.circular(4);
    const tailWidth = 7.0;
    final left = !own && showTail ? tailWidth : 0.0;
    final right = own && showTail ? size.width - tailWidth : size.width;
    final rrect = RRect.fromRectAndCorners(
      Rect.fromLTRB(left, 0, right, size.height),
      topLeft: (!own && showTail) ? tailRadius : radius,
      topRight: (own && showTail) ? tailRadius : radius,
      bottomLeft: radius,
      bottomRight: radius,
    );
    final path = Path()..addRRect(rrect);
    if (showTail) {
      final tip = Path();
      if (own) {
        tip.moveTo(size.width - tailWidth, 0);
        tip.lineTo(size.width, 0);
        tip.quadraticBezierTo(size.width - 1, 5, size.width - tailWidth, 9);
      } else {
        tip.moveTo(tailWidth, 0);
        tip.lineTo(0, 0);
        tip.quadraticBezierTo(1, 5, tailWidth, 9);
      }
      tip.close();
      path.addPath(tip, Offset.zero);
    }
    canvas.drawShadow(path, Colors.black.withValues(alpha: 0.16), 3, true);
    canvas.drawPath(path, paint);
    if (highlighted) {
      canvas.drawPath(
        path,
        Paint()
          ..color = highlightColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2,
      );
    }
  }

  @override
  bool shouldRepaint(_BubblePainter old) =>
      old.color != color ||
      old.own != own ||
      old.showTail != showTail ||
      old.highlighted != highlighted ||
      old.highlightColor != highlightColor;
}

class _ChatWallpaper extends StatelessWidget {
  const _ChatWallpaper();

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(
      context,
    ).colorScheme.onSurfaceVariant.withValues(alpha: 0.055);
    return IgnorePointer(
      child: RepaintBoundary(
        child: ClipRect(
          child: CustomPaint(
            painter: _ChatWallpaperPainter(color: color),
          ),
        ),
      ),
    );
  }
}

/// Tiles a dense, evenly spaced campus-themed doodle pattern (books, grad
/// caps, food, bags, phones, Wi-Fi, laptops, etc.) with varied sizes and
/// rotations across the viewport. Uses a fixed square tile size so the spacing
/// stays uniform on every screen ratio and never scrolls with messages.
class _ChatWallpaperPainter extends CustomPainter {
  const _ChatWallpaperPainter({required this.color});

  final Color color;

  static const _tileSize = 216.0;
  static const _tileCols = 6;
  static const _tileRows = 6;

  static const _icons = <IconData>[
    Icons.menu_book_outlined,
    Icons.school_outlined,
    Icons.fastfood_outlined,
    Icons.local_cafe_outlined,
    Icons.shopping_bag_outlined,
    Icons.backpack_outlined,
    Icons.phone_iphone_outlined,
    Icons.wifi_rounded,
    Icons.chat_bubble_outline_rounded,
    Icons.laptop_outlined,
    Icons.science_outlined,
    Icons.directions_bike_outlined,
    Icons.headphones_outlined,
    Icons.local_pizza_outlined,
    Icons.edit_outlined,
    Icons.calculate_outlined,
    Icons.sports_soccer_outlined,
    Icons.music_note_outlined,
    Icons.lightbulb_outline_rounded,
    Icons.camera_alt_outlined,
  ];

  // Deterministic pseudo-random values derived from tile cell coordinates.
  static double _hash(int col, int row, int salt) {
    int v = col * 2654435761 ^ row * 2246822519 ^ salt * 2166136261;
    v = ((v >> 16) ^ v) & 0x7FFFFFFF;
    return (v % 1000) / 1000.0;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final cellW = _tileSize / _tileCols;
    final cellH = _tileSize / _tileRows;

    // Pre-layout each glyph in the single repeating tile once for smooth repaints.
    final glyphs = <_TileGlyph>[];
    for (int row = 0; row < _tileRows; row++) {
      final rowOffset = row.isOdd ? cellW * 0.42 : 0.0;
      for (int col = 0; col < _tileCols; col++) {
        final idx = (col * 5 + row * 7 + (row.isOdd ? 3 : 0)) % _icons.length;
        final icon = _icons[idx];
        final iconSize = 14.0 + _hash(col, row, 1) * 10.0;
        final rotation =
            (_hash(col, row, 2) - 0.5) * 2 * (32 * 3.14159265 / 180);
        final jitterX = (_hash(col, row, 3) - 0.5) * 8.0;
        final jitterY = (_hash(col, row, 4) - 0.5) * 8.0;
        final cx = (col + 0.5) * cellW + rowOffset + jitterX;
        final cy = (row + 0.5) * cellH + jitterY;
        final tp = TextPainter(
          text: TextSpan(
            text: String.fromCharCode(icon.codePoint),
            style: TextStyle(
              fontFamily: icon.fontFamily,
              package: icon.fontPackage,
              fontSize: iconSize,
              color: color,
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        glyphs.add(_TileGlyph(cx % _tileSize, cy % _tileSize, rotation, tp));
      }
    }

    final tilesX = (size.width / _tileSize).ceil();
    final tilesY = (size.height / _tileSize).ceil();
    for (int ty = 0; ty < tilesY; ty++) {
      final dy = ty * _tileSize;
      for (int tx = 0; tx < tilesX; tx++) {
        final dx = tx * _tileSize;
        for (final g in glyphs) {
          final px = dx + g.x;
          final py = dy + g.y;
          if (px > size.width + 24 || py > size.height + 24) continue;
          canvas.save();
          canvas.translate(px, py);
          canvas.rotate(g.rotation);
          g.painter.paint(canvas, Offset(-g.painter.width / 2, -g.painter.height / 2));
          canvas.restore();
        }
      }
    }
  }

  @override
  bool shouldRepaint(_ChatWallpaperPainter old) => old.color != color;
}

class _TileGlyph {
  const _TileGlyph(this.x, this.y, this.rotation, this.painter);

  final double x;
  final double y;
  final double rotation;
  final TextPainter painter;
}

class _EmailAuthSheet extends StatefulWidget {
  const _EmailAuthSheet({required this.client, this.initialEmail});

  final SupabaseClient client;
  final String? initialEmail;

  @override
  State<_EmailAuthSheet> createState() => _EmailAuthSheetState();
}

class _EmailAuthSheetState extends State<_EmailAuthSheet> {
  late final _emailController = TextEditingController(
    text: widget.initialEmail ?? '',
  );
  final _passwordController = TextEditingController();
  bool _isBusy = false;

  @override
  void dispose() {
    _emailController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _signIn() async {
    final email = _emailController.text.trim();
    final password = _passwordController.text;
    if (email.isEmpty || password.length < 6) return;
    setState(() => _isBusy = true);
    try {
      await widget.client.auth.signInWithPassword(
        email: email,
        password: password,
      );
      if (mounted) Navigator.pop(context);
    } on AuthException catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(error.message)));
      }
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _openRegister() async {
    final registered = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => RegisterPage(client: widget.client),
      ),
    );
    if (!mounted || registered == null) return;
    // Signed in straight away, or a confirmation email was sent: either way the
    // sign-in sheet has done its job.
    Navigator.pop(context);
  }

  Future<void> _forgotPassword() async {
    final email = _emailController.text.trim();
    final reset = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => ForgotPasswordPage(
          client: widget.client,
          initialEmail: email.contains('@') ? email : null,
        ),
      ),
    );
    if (!mounted) return;
    if (reset == true) {
      // The recovery flow ends with a fresh session, so the sheet can close.
      Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.viewInsetsOf(context).bottom;
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 18, 20, bottom + 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Sign in to Campy',
            style: Theme.of(
              context,
            ).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w900),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _emailController,
            keyboardType: TextInputType.emailAddress,
            autofillHints: const [AutofillHints.email],
            decoration: const InputDecoration(
              labelText: 'Email',
              prefixIcon: Icon(Icons.mail_outline),
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _passwordController,
            obscureText: true,
            onSubmitted: (_) => _signIn(),
            decoration: const InputDecoration(
              labelText: 'Password',
              prefixIcon: Icon(Icons.lock_outline),
            ),
          ),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: _isBusy ? null : _forgotPassword,
              child: const Text('Forgot password?'),
            ),
          ),
          FilledButton(
            onPressed: _isBusy ? null : _signIn,
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(48),
            ),
            child: Text(_isBusy ? 'Please wait...' : 'Sign in'),
          ),
          const SizedBox(height: 4),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Text('New to Campy?'),
              TextButton(
                onPressed: _isBusy ? null : _openRegister,
                child: const Text('Create account'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// The Campy verification badge, sized to sit beside a name.
class _VerifiedBadge extends StatelessWidget {
  const _VerifiedBadge({this.size = 18});

  final double size;

  // The badge is the same outline glyph shown against "Status" on the business
  // page — a clean one-colour silhouette rather than a bitmap — so it reads
  // identically everywhere it trails a name.
  @override
  Widget build(BuildContext context) {
    final background = Theme.of(context).colorScheme.surface;
    return SizedBox.square(
      dimension: size,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Icon(Icons.verified_rounded, size: size, color: _verifiedGreen),
          Icon(Icons.check_rounded, size: size * 0.52, color: background),
        ],
      ),
    );
  }
}

/// A member's name with the Campy verified badge trailing it on one line.
///
/// The badge is drawn to match the cap height of the name — roughly the height
/// of a capital letter such as the "C" in "Campy official" — with a small gap,
/// so on a verified account it reads as part of the name instead of a separate
/// icon. The ambient text style is merged in so the size is correct even when
/// the caller only passes a weight.
class _VerifiedName extends StatelessWidget {
  const _VerifiedName({required this.name, required this.verified, this.style});

  final String name;
  final bool verified;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final ambient = DefaultTextStyle.of(context).style;
    final effective = style == null ? ambient : ambient.merge(style);
    final fontSize = effective.fontSize ?? 14;
    final label = Text(
      name,
      style: effective,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
    if (!verified) return label;
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Flexible(child: label),
        const SizedBox(width: 5),
        // The shield glyph only fills ~65% of its square canvas, so the badge
        // is drawn a touch larger than the font size to match the capital "C".
        _VerifiedBadge(size: fontSize * 1.15),
      ],
    );
  }
}

/// Round avatar for the Campy official account, hard-coded to the brand badge
/// so it never depends on an uploaded photo.
class _OfficialAvatar extends StatelessWidget {
  const _OfficialAvatar({this.radius = 20});

  final double radius;

  @override
  Widget build(BuildContext context) => CircleAvatar(
    radius: radius,
    backgroundColor: const Color(0xFFFFECDD),
    child: ClipOval(
      child: Image.asset(
        'images/badge.png',
        width: radius * 1.5,
        height: radius * 1.5,
        filterQuality: FilterQuality.high,
        errorBuilder: (_, _, _) =>
            Icon(Icons.storefront_rounded, size: radius, color: _orange),
      ),
    ),
  );
}

/// A pulsing brand silhouette shown wherever content is still loading, so the
/// user never stares at blank white space.
class _LoadingBadge extends StatelessWidget {
  const _LoadingBadge({this.size = 72});

  final double size;

  @override
  Widget build(BuildContext context) => _Pulse(
    child: Opacity(
      opacity: 0.35,
      child: Image.asset(
        'images/badge.png',
        width: size,
        height: size,
        errorBuilder: (_, _, _) => Icon(
          Icons.storefront_rounded,
          size: size * 0.7,
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
      ),
    ),
  );
}

/// Pulsing brand silhouette shown when the phone has no internet connection
/// and a screen needs live data. Replaces error spam with a calm placeholder.
class _OfflineSilhouette extends StatelessWidget {
  const _OfflineSilhouette({this.message = noInternetMessage});

  final String message;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(28),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _LoadingBadge(size: 72),
          const SizedBox(height: 14),
          Text(
            message,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    ),
  );
}

/// Drives the gentle fade used by the loading placeholders.
class _Pulse extends StatefulWidget {
  const _Pulse({required this.child});

  final Widget child;

  @override
  State<_Pulse> createState() => _PulseState();
}

class _PulseState extends State<_Pulse> with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(
    opacity: Tween<double>(
      begin: 0.45,
      end: 1,
    ).animate(CurvedAnimation(parent: _controller, curve: Curves.easeInOut)),
    child: widget.child,
  );
}

class _SkeletonBox extends StatelessWidget {
  const _SkeletonBox({this.width, this.height = 12, this.radius = 6});

  final double? width;
  final double height;
  final double radius;

  @override
  Widget build(BuildContext context) => Container(
    width: width,
    height: height,
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(radius),
    ),
  );
}

/// Skeleton grid shown while the campus feed loads.
class _FeedSkeleton extends StatelessWidget {
  const _FeedSkeleton();

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final columns = constraints.maxWidth > 800
          ? 4
          : constraints.maxWidth > 560
          ? 3
          : 2;
      final surface = Theme.of(context).colorScheme.surface;
      final skeleton = Theme.of(context).colorScheme.surfaceContainerHighest;
      return _Pulse(
        child: GridView.builder(
          itemCount: columns * 2,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            crossAxisSpacing: 12,
            mainAxisSpacing: 12,
            childAspectRatio: columns == 2 ? 0.68 : 0.70,
          ),
          itemBuilder: (context, index) => Material(
            color: surface,
            borderRadius: BorderRadius.circular(12),
            clipBehavior: Clip.antiAlias,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(flex: 3, child: Container(color: skeleton)),
                const Expanded(
                  flex: 2,
                  child: Padding(
                    padding: EdgeInsets.all(10),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _SkeletonBox(height: 12),
                        SizedBox(height: 8),
                        _SkeletonBox(width: 90, height: 10),
                        SizedBox(height: 8),
                        _SkeletonBox(width: 130, height: 10),
                        SizedBox(height: 8),
                        _SkeletonBox(width: 70, height: 14),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

/// Generic skeleton for text/field-heavy pages while they load.
class _PageSkeleton extends StatelessWidget {
  const _PageSkeleton({this.rows = 6});

  final int rows;

  @override
  Widget build(BuildContext context) => _Pulse(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _SkeletonBox(width: 170, height: 20),
        const SizedBox(height: 12),
        const _SkeletonBox(width: 230, height: 12),
        const SizedBox(height: 20),
        for (var i = 0; i < rows; i++) ...[
          const _SkeletonBox(height: 54, radius: 10),
          const SizedBox(height: 10),
        ],
      ],
    ),
  );
}

/// Pinned entry point for the shared Campy Official inbox.
class _OfficialChannelRow extends StatelessWidget {
  const _OfficialChannelRow({required this.unread, required this.onTap});

  final int unread;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: Theme.of(context).colorScheme.surface,
    borderRadius: BorderRadius.circular(12),
    child: ListTile(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      leading: Container(
        padding: const EdgeInsets.all(8),
        decoration: const BoxDecoration(
          color: Color(0xFFFFECDD),
          shape: BoxShape.circle,
        ),
        child: const _OfficialAvatar(radius: 16),
      ),
      title: const Row(
        children: [
          _VerifiedName(
            name: 'Campy official',
            verified: true,
            style: TextStyle(fontWeight: FontWeight.w900),
          ),
        ],
      ),
      subtitle: const Text('A shared inbox for campus issues and updates'),
      trailing: unread == 0 ? null : _UnreadBadge(count: unread),
      onTap: onTap,
    ),
  );
}

/// Entry point for pending seller orders.
class _OrderRequestsRow extends StatelessWidget {
  const _OrderRequestsRow({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: Theme.of(context).colorScheme.surface,
    borderRadius: BorderRadius.circular(12),
    child: ListTile(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      leading: Container(
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: _orange.withValues(alpha: 0.14),
          shape: BoxShape.circle,
        ),
        child: const Icon(Icons.receipt_long_outlined, color: _orange),
      ),
      title: const Text(
        'Order requests',
        style: TextStyle(fontWeight: FontWeight.w900),
      ),
      subtitle: const Text('Review and respond to buyers'),
      onTap: onTap,
    ),
  );
}

class _UnreadBadge extends StatelessWidget {
  const _UnreadBadge({required this.count});

  final int count;

  @override
  Widget build(BuildContext context) => Container(
    constraints: const BoxConstraints(minWidth: 22),
    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
    decoration: const BoxDecoration(color: _orange, shape: BoxShape.circle),
    child: Text(
      count > 99 ? '99+' : '$count',
      textAlign: TextAlign.center,
      style: const TextStyle(
        color: Colors.white,
        fontSize: 11,
        fontWeight: FontWeight.w900,
      ),
    ),
  );
}

/// A shortcut row in Chats (e.g. tickets and hosted-event management).
class _ChatShortcutRow extends StatelessWidget {
  const _ChatShortcutRow({
    required this.icon,
    required this.color,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final Color color;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: Theme.of(context).colorScheme.surface,
    borderRadius: BorderRadius.circular(12),
    child: ListTile(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      leading: Container(
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.14),
          shape: BoxShape.circle,
        ),
        child: Icon(icon, color: color),
      ),
      title: Text(title, style: const TextStyle(fontWeight: FontWeight.w900)),
      subtitle: Text(subtitle),
      onTap: onTap,
    ),
  );
}

/// Read-only channel that shows announcements sent by the Campy team.
class _OfficialChannelSheet extends StatefulWidget {
  const _OfficialChannelSheet({required this.client, required this.userId});

  final SupabaseClient client;
  final String userId;

  @override
  State<_OfficialChannelSheet> createState() => _OfficialChannelSheetState();
}

class _OfficialChannelSheetState extends State<_OfficialChannelSheet> {
  late Future<List<Map<String, dynamic>>> _announcements;

  @override
  void initState() {
    super.initState();
    _announcements = _load();
  }

  Future<List<Map<String, dynamic>>> _load() => widget.client
      .from('notifications')
      .select('id,title,body,created_at,read_at')
      .eq('recipient_id', widget.userId)
      .eq('kind', 'campy_announcement')
      .order('created_at', ascending: false)
      .limit(60);

  Future<void> _markAllRead() async {
    await widget.client
        .from('notifications')
        .update({'read_at': DateTime.now().toUtc().toIso8601String()})
        .eq('recipient_id', widget.userId)
        .eq('kind', 'campy_announcement')
        .isFilter('read_at', null);
    if (mounted) setState(() => _announcements = _load());
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return FractionallySizedBox(
      heightFactor: 0.85,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const _OfficialAvatar(radius: 20),
                const SizedBox(width: 8),
                _VerifiedName(
                  name: 'Campy official',
                  verified: true,
                  style: theme.textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w900,
                  ),
                ),
                const Spacer(),
                IconButton(
                  tooltip: 'Mark all read',
                  onPressed: _markAllRead,
                  icon: const Icon(Icons.done_all_rounded),
                ),
              ],
            ),
            Text(
              'Official announcements and updates from the Campy team.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 14),
            Expanded(
              child: FutureBuilder<List<Map<String, dynamic>>>(
                future: _announcements,
                builder: (context, snapshot) {
                  if (snapshot.hasError) {
                    return const Center(
                      child: Text('Could not load announcements.'),
                    );
                  }
                  if (!snapshot.hasData) {
                    return const Center(child: _LoadingBadge(size: 56));
                  }
                  final announcements = snapshot.data!;
                  if (announcements.isEmpty) {
                    return const Center(
                      child: Text('No announcements yet. Stay tuned.'),
                    );
                  }
                  return ListView.builder(
                    itemCount: announcements.length,
                    itemBuilder: (context, index) {
                      final item = announcements[index];
                      return Align(
                        alignment: Alignment.centerLeft,
                        child: Container(
                          constraints: const BoxConstraints(maxWidth: 320),
                          margin: const EdgeInsets.symmetric(vertical: 5),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 10,
                          ),
                          decoration: BoxDecoration(
                            color: theme.colorScheme.surface,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              if (item['title'] != null)
                                Text(
                                  item['title'] as String,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w900,
                                  ),
                                ),
                              Text(item['body'] as String? ?? ''),
                            ],
                          ),
                        ),
                      );
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Lets a member pick one of their chats to drop a share link into.
class _ChatPickerSheet extends StatelessWidget {
  const _ChatPickerSheet({
    required this.conversations,
    required this.peerNames,
  });

  final List<Map<String, dynamic>> conversations;

  /// Peer display name keyed by conversation id.
  final Map<String, String> peerNames;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return FractionallySizedBox(
      heightFactor: 0.6,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Send to a Campy chat',
              style: theme.textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.w900,
              ),
            ),
            const SizedBox(height: 12),
            Expanded(
              child: ListView.builder(
                itemCount: conversations.length,
                itemBuilder: (context, index) {
                  final conversation = conversations[index];
                  final id = conversation['id'] as String;
                  return ListTile(
                    leading: const CircleAvatar(
                      backgroundColor: Color(0xFFFFECDD),
                      child: Icon(
                        Icons.chat_bubble_outline_rounded,
                        color: _navy,
                      ),
                    ),
                    title: Text(
                      peerNames[id] ?? 'Campus member',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    onTap: () => Navigator.pop(context, id),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Shows the listings a member has saved, flagging any that are no longer
/// available so a dead tap never looks like a broken app.
class _SavedListingsPage extends StatefulWidget {
  const _SavedListingsPage({
    required this.load,
    required this.onOpen,
    required this.onShare,
    required this.onRemoved,
  });

  final Future<_SavedListingsResult> Function() load;
  final void Function(_Listing listing) onOpen;
  final void Function(_Listing listing) onShare;
  final void Function(String listingId) onRemoved;

  @override
  State<_SavedListingsPage> createState() => _SavedListingsPageState();
}

class _SavedListingsPageState extends State<_SavedListingsPage> {
  late Future<_SavedListingsResult> _future = widget.load();

  void _reload() => setState(() => _future = widget.load());

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Saved listings')),
      body: FutureBuilder<_SavedListingsResult>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          final result = snapshot.data;
          if (result == null ||
              (result.available.isEmpty && result.unavailableIds.isEmpty)) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.favorite_border_rounded,
                      size: 48,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'Nothing saved yet',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Tap the heart on a listing to keep it here.',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            );
          }
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
            children: [
              if (result.available.isNotEmpty) ...[
                _SavedSectionLabel('Available now'),
                for (final listing in result.available)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: _SavedListingRow(
                      listing: listing,
                      onTap: () => widget.onOpen(listing),
                      onShare: () => widget.onShare(listing),
                      onRemove: () {
                        widget.onRemoved(listing.id);
                        _reload();
                      },
                    ),
                  ),
              ],
              if (result.unavailableIds.isNotEmpty) ...[
                const SizedBox(height: 12),
                _SavedSectionLabel('Not available'),
                for (final id in result.unavailableIds)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: _UnavailableListingCard(
                      onRemove: () {
                        widget.onRemoved(id);
                        _reload();
                      },
                    ),
                  ),
              ],
            ],
          );
        },
      ),
    );
  }
}

class _SavedSectionLabel extends StatelessWidget {
  const _SavedSectionLabel(this.label);

  final String label;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: Text(
      label,
      style: Theme.of(
        context,
      ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w900),
    ),
  );
}

/// An available saved listing: photo, title and price, with share and remove.
class _SavedListingRow extends StatelessWidget {
  const _SavedListingRow({
    required this.listing,
    required this.onTap,
    required this.onShare,
    required this.onRemove,
  });

  final _Listing listing;
  final VoidCallback onTap;
  final VoidCallback onShare;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final photo = listing.photoUrls.isEmpty ? null : listing.photoUrls.first;
    return Card(
      clipBehavior: Clip.antiAlias,
      margin: EdgeInsets.zero,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: SizedBox(
                  width: 64,
                  height: 64,
                  child: photo == null
                      ? Container(
                          color: Theme.of(
                            context,
                          ).colorScheme.surfaceContainerHighest,
                          child: const Icon(Icons.image_outlined),
                        )
                      : CampyImage(photo, fit: BoxFit.cover),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      listing.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      listing.priceLabel,
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      listing.meetupLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Share',
                onPressed: onShare,
                icon: const Icon(Icons.share_outlined),
              ),
              IconButton(
                tooltip: 'Remove from saved',
                onPressed: onRemove,
                icon: const Icon(Icons.favorite_rounded, color: _orange),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A saved listing that has since sold out or been removed.
class _UnavailableListingCard extends StatelessWidget {
  const _UnavailableListingCard({required this.onRemove});

  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: Container(
                width: 64,
                height: 64,
                color: theme.colorScheme.surfaceContainerHighest,
                child: Icon(
                  Icons.image_not_supported_outlined,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: theme.colorScheme.errorContainer,
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Text(
                          'Not available',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            color: theme.colorScheme.onErrorContainer,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'This listing is sold out or was removed by the seller.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            IconButton(
              tooltip: 'Remove from saved',
              onPressed: onRemove,
              icon: const Icon(Icons.close_rounded),
            ),
          ],
        ),
      ),
    );
  }
}

/// The public profile of another member: who they are, what they are selling,
/// and a way to message them or check out an item straight from the page.
class _PublicProfileSheet extends StatefulWidget {
  const _PublicProfileSheet({
    required this.client,
    required this.userId,
    required this.name,
    required this.username,
    required this.photoUrl,
    required this.universityName,
    required this.faculty,
    required this.yearOfStudy,
    required this.ratingAvg,
    required this.ratingCount,
    this.verified = false,
    this.isOfficial = false,
    required this.load,
    required this.onShare,
    required this.onMessage,
    required this.onOpenListing,
  });

  final SupabaseClient client;
  final String userId;
  final String name;
  final String? username;
  final String? photoUrl;
  final String universityName;
  final String? faculty;
  final int? yearOfStudy;
  final double ratingAvg;
  final int ratingCount;

  /// Whether this member carries the Campy verified badge.
  final bool verified;

  /// Whether this is the Campy official account (uses the brand avatar).
  final bool isOfficial;
  final Future<_ProfileContent> Function() load;
  final VoidCallback onShare;
  final Future<void> Function() onMessage;
  final void Function(String listingId) onOpenListing;

  @override
  State<_PublicProfileSheet> createState() => _PublicProfileSheetState();
}

class _PublicProfileSheetState extends State<_PublicProfileSheet> {
  late final Future<_ProfileContent> _content = widget.load();
  bool _openingChat = false;

  /// Starts (or reuses) the direct chat while showing a spinner, so the tap
  /// never looks like it did nothing during the round-trip.
  Future<void> _message() async {
    if (_openingChat) return;
    setState(() => _openingChat = true);
    try {
      await widget.onMessage();
    } finally {
      if (mounted) setState(() => _openingChat = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final details = <String>[
      if (widget.universityName.trim().isNotEmpty) widget.universityName,
      if (widget.faculty != null && widget.faculty!.trim().isNotEmpty)
        widget.faculty!.trim(),
      if (widget.yearOfStudy != null) 'Year ${widget.yearOfStudy}',
    ];
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.72,
      minChildSize: 0.4,
      maxChildSize: 0.94,
      builder: (context, controller) => ListView(
        controller: controller,
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
        children: [
          Center(
            child: Container(
              width: 40,
              height: 4,
              margin: const EdgeInsets.only(bottom: 16),
              decoration: BoxDecoration(
                color: theme.colorScheme.outlineVariant,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              InkWell(
                customBorder: const CircleBorder(),
                onTap: widget.photoUrl == null
                    ? null
                    : () => showDialog<void>(
                        context: context,
                        barrierColor: Colors.black,
                        builder: (context) => _PhotoViewer(
                          photos: [widget.photoUrl!],
                          initialIndex: 0,
                          title: widget.name,
                        ),
                      ),
                child: widget.isOfficial
                    ? const _OfficialAvatar(radius: 38)
                    : CircleAvatar(
                        radius: 38,
                        backgroundColor: const Color(0xFFFFE5D2),
                        foregroundColor: _navy,
                        backgroundImage: widget.photoUrl == null
                            ? null
                            : campyImageProvider(widget.photoUrl!),
                        child: widget.photoUrl == null
                            ? const Icon(Icons.person_rounded, size: 38)
                            : null,
                      ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _VerifiedName(
                      name: widget.name,
                      verified: widget.verified,
                      style: theme.textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    if (widget.username != null) ...[
                      const SizedBox(height: 3),
                      Text(
                        '@${widget.username}',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: const Color(0xFF138A9E),
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                    if (details.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        details.join(' · '),
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                    const SizedBox(height: 6),
                    _RatingBadge(
                      average: widget.ratingAvg,
                      count: widget.ratingCount,
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          Row(
            children: [
              if (!widget.isOfficial)
                Expanded(
                  child: FilledButton.icon(
                    onPressed: _openingChat ? null : _message,
                    icon: _openingChat
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.chat_bubble_outline_rounded),
                    label: Text('Message ${widget.name.split(' ').first}'),
                  ),
                )
              else
                Expanded(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 13,
                    ),
                    decoration: BoxDecoration(
                      color: theme.colorScheme.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Text(
                      'Campy Support messages are not replyable.',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
              const SizedBox(width: 10),
              IconButton.filledTonal(
                onPressed: widget.onShare,
                tooltip: 'Share profile',
                icon: const Icon(Icons.share_outlined),
              ),
            ],
          ),
          const SizedBox(height: 22),
          FutureBuilder<_ProfileContent>(
            future: _content,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return const Padding(
                  padding: EdgeInsets.symmetric(vertical: 40),
                  child: Center(child: CircularProgressIndicator()),
                );
              }
              final content = snapshot.data;
              if (content == null) {
                return const Padding(
                  padding: EdgeInsets.symmetric(vertical: 24),
                  child: Text('Could not load this profile right now.'),
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (content.shopName != null &&
                      content.shopName!.trim().isNotEmpty)
                    Container(
                      width: double.infinity,
                      margin: const EdgeInsets.only(bottom: 16),
                      clipBehavior: Clip.antiAlias,
                      decoration: BoxDecoration(
                        color: const Color(0xFFFFECDD),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (content.shopBannerUrl != null)
                            AspectRatio(
                              aspectRatio: 3 / 1,
                              child: CampyImage(
                                content.shopBannerUrl!,
                                fit: BoxFit.cover,
                                errorWidget: const SizedBox.shrink(),
                              ),
                            ),
                          Padding(
                            padding: const EdgeInsets.all(12),
                            child: Row(
                              children: [
                                const Icon(
                                  Icons.storefront_rounded,
                                  color: _orange,
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        content.shopName!,
                                        style: theme.textTheme.titleSmall
                                            ?.copyWith(
                                              fontWeight: FontWeight.w900,
                                              color: _navy,
                                            ),
                                      ),
                                      const Text(
                                        'Campus storefront',
                                        style: TextStyle(
                                          color: _navy,
                                          fontSize: 12,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  _VerifiedName(
                    name: 'Items sold by ${widget.name}',
                    verified: widget.verified,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                  const SizedBox(height: 8),
                  if (content.listings.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      child: Text(
                        'No items listed right now.',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    )
                  else
                    for (final listing in content.listings)
                      _ProfileListingTile(
                        listing: listing,
                        onTap: () => widget.onOpenListing(listing.id),
                      ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

/// A compact, tappable row for one item on a seller's profile.
class _ProfileListingTile extends StatelessWidget {
  const _ProfileListingTile({required this.listing, required this.onTap});

  final _Listing listing;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final photo = listing.photoUrls.isEmpty ? null : listing.photoUrls.first;
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      clipBehavior: Clip.antiAlias,
      child: ListTile(
        onTap: onTap,
        leading: ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: SizedBox(
            width: 52,
            height: 52,
            child: photo == null
                ? Container(
                    color: Theme.of(
                      context,
                    ).colorScheme.surfaceContainerHighest,
                    child: const Icon(Icons.image_outlined),
                  )
                : CampyImage(photo, fit: BoxFit.cover),
          ),
        ),
        title: Text(
          listing.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
        subtitle: Text(listing.priceLabel),
        trailing: const Icon(Icons.chevron_right_rounded),
      ),
    );
  }
}

/// The cart: every listing the member has gathered for one checkout.
class _CartPage extends StatefulWidget {
  const _CartPage({
    required this.items,
    required this.onQuantityChanged,
    required this.onRemove,
    required this.onOpenListing,
    required this.onCheckout,
  });

  final List<_CartItem> items;
  final void Function(String listingId, int quantity) onQuantityChanged;
  final void Function(String listingId) onRemove;
  final Future<void> Function(String listingId) onOpenListing;
  final Future<void> Function() onCheckout;

  @override
  State<_CartPage> createState() => _CartPageState();
}

class _CartPageState extends State<_CartPage> {
  late final List<_CartItem> _items = List<_CartItem>.of(widget.items);
  bool _checkingOut = false;

  int get _subtotalUgx =>
      _items.fold(0, (total, item) => total + item.subtotalUgx);

  void _changeQuantity(_CartItem item, int quantity) {
    if (quantity <= 0) {
      _remove(item);
      return;
    }
    final clamped = quantity.clamp(1, item.listing.quantityAvailable);
    setState(() => item.quantity = clamped);
    widget.onQuantityChanged(item.listing.id, clamped);
  }

  void _remove(_CartItem item) {
    setState(() => _items.remove(item));
    widget.onRemove(item.listing.id);
  }

  Future<void> _checkout() async {
    if (_items.isEmpty || _checkingOut) return;
    setState(() => _checkingOut = true);
    await widget.onCheckout();
    if (mounted) setState(() => _checkingOut = false);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (_items.isEmpty) {
      return Scaffold(
        appBar: AppBar(title: const Text('Your cart')),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.shopping_cart_outlined,
                  size: 56,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
                const SizedBox(height: 12),
                Text(
                  'Your cart is empty',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  'Items you add while browsing will show up here.',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }
    return Scaffold(
      appBar: AppBar(title: Text('Your cart (${_items.length})')),
      body: ListView.separated(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
        itemCount: _items.length,
        separatorBuilder: (_, _) => const SizedBox(height: 10),
        itemBuilder: (context, index) {
          final item = _items[index];
          return _CartLine(
            item: item,
            onOpen: () => widget.onOpenListing(item.listing.id),
            onIncrease: item.quantity < item.listing.quantityAvailable
                ? () => _changeQuantity(item, item.quantity + 1)
                : null,
            onDecrease: () => _changeQuantity(item, item.quantity - 1),
            onRemove: () => _remove(item),
          );
        },
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Subtotal',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                  Text(
                    _subtotalUgx == 0
                        ? 'Free'
                        : 'UGX ${_formatUgx(_subtotalUgx)}',
                    style: const TextStyle(
                      fontWeight: FontWeight.w900,
                      fontSize: 16,
                      color: _orange,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              FilledButton.icon(
                onPressed: _checkingOut ? null : _checkout,
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(50),
                ),
                icon: _checkingOut
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.send_rounded, size: 18),
                label: Text(
                  _checkingOut ? 'Sending requests…' : 'Request all items',
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'Each seller is notified and a chat opens as they accept.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// One line in the cart: a thumbnail, price and a quantity stepper.
class _CartLine extends StatelessWidget {
  const _CartLine({
    required this.item,
    required this.onOpen,
    required this.onIncrease,
    required this.onDecrease,
    required this.onRemove,
  });

  final _CartItem item;
  final VoidCallback onOpen;
  final VoidCallback? onIncrease;
  final VoidCallback onDecrease;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final listing = item.listing;
    final photo = listing.photoUrls.isEmpty ? null : listing.photoUrls.first;
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            InkWell(
              onTap: onOpen,
              borderRadius: BorderRadius.circular(8),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: SizedBox(
                  width: 64,
                  height: 64,
                  child: photo == null
                      ? Container(
                          color: theme.colorScheme.surfaceContainerHighest,
                          child: const Icon(Icons.image_outlined),
                        )
                      : CampyImage(photo, fit: BoxFit.cover),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  GestureDetector(
                    onTap: onOpen,
                    child: Text(
                      listing.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    listing.priceLabel,
                    style: const TextStyle(
                      color: _orange,
                      fontWeight: FontWeight.w800,
                      fontSize: 13,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      _cartStepper(
                        icon: Icons.remove_rounded,
                        tooltip: 'Decrease quantity',
                        onPressed: onDecrease,
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        child: Text(
                          '${item.quantity}',
                          style: const TextStyle(fontWeight: FontWeight.w900),
                        ),
                      ),
                      _cartStepper(
                        icon: Icons.add_rounded,
                        tooltip: 'Increase quantity',
                        onPressed: onIncrease,
                      ),
                      const Spacer(),
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        tooltip: 'Remove from cart',
                        onPressed: onRemove,
                        icon: const Icon(Icons.delete_outline_rounded),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _cartStepper({
    required IconData icon,
    required String tooltip,
    required VoidCallback? onPressed,
  }) => IconButton.filledTonal(
    visualDensity: VisualDensity.compact,
    tooltip: tooltip,
    onPressed: onPressed,
    icon: Icon(icon, size: 18),
    constraints: const BoxConstraints.tightFor(width: 36, height: 36),
    padding: EdgeInsets.zero,
  );
}

/// Account settings: appearance (theme) and switching between accounts.
class _AccountSettingsPage extends StatefulWidget {
  const _AccountSettingsPage({
    required this.themeMode,
    required this.onThemeModeChanged,
    required this.currentUserId,
    required this.currentEmail,
    required this.unreadByAccount,
    required this.currentUnread,
    required this.loadAccounts,
    required this.onSwitchAccount,
    required this.onAddAccount,
    required this.onSignOut,
  });

  final ThemeMode themeMode;
  final ValueChanged<ThemeMode> onThemeModeChanged;
  final String? currentUserId;
  final String currentEmail;
  final Map<String, int> unreadByAccount;
  final int currentUnread;
  final Future<List<Map<String, dynamic>>> Function() loadAccounts;
  final Future<void> Function(String accountId, String email) onSwitchAccount;
  final VoidCallback onAddAccount;
  final Future<void>? Function() onSignOut;

  @override
  State<_AccountSettingsPage> createState() => _AccountSettingsPageState();
}

class _AccountSettingsPageState extends State<_AccountSettingsPage> {
  late ThemeMode _themeMode = widget.themeMode;
  List<Map<String, dynamic>> _accounts = const [];
  bool _loadingAccounts = true;

  @override
  void initState() {
    super.initState();
    unawaited(_loadAccounts());
  }

  Future<void> _loadAccounts() async {
    final accounts = await widget.loadAccounts();
    if (!mounted) return;
    setState(() {
      _accounts = accounts;
      _loadingAccounts = false;
    });
  }

  void _selectTheme(ThemeMode mode) {
    setState(() => _themeMode = mode);
    widget.onThemeModeChanged(mode);
  }

  int _unreadFor(String id) => id == widget.currentUserId
      ? widget.currentUnread
      : (widget.unreadByAccount[id] ?? 0);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final others = _accounts
        .where((account) => account['id'] != widget.currentUserId)
        .toList(growable: false);
    return Scaffold(
      appBar: AppBar(title: const Text('Account settings')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
        children: [
          if (widget.currentUserId != null) ...[
            _settingsHeader('Signed in as'),
            Card(
              margin: EdgeInsets.zero,
              child: ListTile(
                leading: const CircleAvatar(
                  child: Icon(Icons.person_outline_rounded),
                ),
                title: Text(
                  widget.currentEmail.isEmpty
                      ? 'Campy member'
                      : widget.currentEmail,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                trailing: Badge(
                  isLabelVisible: widget.currentUnread > 0,
                  label: Text('${widget.currentUnread}'),
                  child: const Icon(Icons.notifications_none_rounded),
                ),
              ),
            ),
            const SizedBox(height: 22),
          ],
          _settingsHeader('Appearance'),
          Card(
            margin: EdgeInsets.zero,
            child: Column(
              children: [
                for (final mode in ThemeMode.values)
                  ListTile(
                    onTap: () => _selectTheme(mode),
                    leading: Icon(
                      mode == ThemeMode.system
                          ? Icons.brightness_auto_outlined
                          : mode == ThemeMode.dark
                          ? Icons.dark_mode_outlined
                          : Icons.light_mode_outlined,
                    ),
                    title: Text(_themeModeLabel(mode)),
                    trailing: _themeMode == mode
                        ? const Icon(Icons.check_circle_rounded, color: _orange)
                        : const Icon(Icons.circle_outlined),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 22),
          _settingsHeader('Accounts'),
          if (_loadingAccounts)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 16),
              child: Center(child: CircularProgressIndicator()),
            )
          else
            Card(
              margin: EdgeInsets.zero,
              child: Column(
                children: [
                  for (final account in others) ...[
                    _AccountRow(
                      email: (account['email'] as String?) ?? '',
                      unread: _unreadFor(account['id'] as String),
                      onTap: () => widget.onSwitchAccount(
                        (account['id'] as String?) ?? '',
                        (account['email'] as String?) ?? '',
                      ),
                    ),
                    const Divider(height: 1),
                  ],
                  _AccountRow(
                    email: 'Add another account',
                    unread: 0,
                    leadingIcon: Icons.add_circle_outline_rounded,
                    onTap: widget.onAddAccount,
                  ),
                ],
              ),
            ),
          if (widget.currentUserId != null) ...[
            const SizedBox(height: 22),
            OutlinedButton.icon(
              onPressed: () async {
                final result = widget.onSignOut();
                if (result != null) await result;
              },
              style: OutlinedButton.styleFrom(
                minimumSize: const Size.fromHeight(48),
                foregroundColor: theme.colorScheme.error,
              ),
              icon: const Icon(Icons.logout_rounded, size: 18),
              label: const Text('Sign out'),
            ),
          ],
        ],
      ),
    );
  }

  Widget _settingsHeader(String label) => Padding(
    padding: const EdgeInsets.only(bottom: 8, left: 2),
    child: Text(
      label,
      style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 13),
    ),
  );
}

/// A tappable account row in settings, with an unread-alert bubble.
class _AccountRow extends StatelessWidget {
  const _AccountRow({
    required this.email,
    required this.unread,
    required this.onTap,
    this.leadingIcon = Icons.account_circle_outlined,
  });

  final String email;
  final int unread;
  final VoidCallback onTap;
  final IconData leadingIcon;

  @override
  Widget build(BuildContext context) => ListTile(
    onTap: onTap,
    leading: Icon(leadingIcon),
    title: Text(
      email.isEmpty ? 'Campy member' : email,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(fontWeight: FontWeight.w600),
    ),
    trailing: unread > 0
        ? Badge(label: Text('$unread'), child: const Icon(Icons.chevron_right))
        : const Icon(Icons.chevron_right),
  );
}

/// A compact star summary used on profile pages.
class _RatingBadge extends StatelessWidget {
  const _RatingBadge({required this.average, required this.count});

  final double average;
  final int count;

  @override
  Widget build(BuildContext context) {
    if (count == 0) {
      return Text(
        'No ratings yet',
        style: TextStyle(
          fontSize: 12,
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
      );
    }
    return Row(
      children: [
        const Icon(Icons.star_rounded, size: 16, color: _orange),
        const SizedBox(width: 4),
        Text(
          average.toStringAsFixed(1),
          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
        ),
        const SizedBox(width: 6),
        Text(
          '($count)',
          style: TextStyle(
            fontSize: 12,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}

/// A row in the "My listings" manager on the Sell page.
class _ManagedListing {
  const _ManagedListing({
    required this.id,
    required this.title,
    required this.priceLabel,
    required this.status,
    required this.photoUrl,
  });

  final String id;
  final String title;
  final String priceLabel;
  final String status;
  final String? photoUrl;
}

/// Standalone Sell page: publish a new listing and remove old ones.
class _SellPage extends StatefulWidget {
  const _SellPage({
    required this.client,
    required this.places,
    required this.universityId,
    required this.universityName,
    required this.universityCenter,
    required this.onCreate,
    required this.onFeedChanged,
  });

  final SupabaseClient client;
  final PlacesService places;
  final String? universityId;
  final String universityName;
  final LatLng? universityCenter;
  final Future<bool> Function(_ListingDraft draft) onCreate;
  final Future<void> Function() onFeedChanged;

  @override
  State<_SellPage> createState() => _SellPageState();
}

class _SellPageState extends State<_SellPage> {
  int _formNonce = 0;
  late Future<List<_ManagedListing>> _myListings = _loadMyListings();

  Future<List<_ManagedListing>> _loadMyListings() async {
    final userId = widget.client.auth.currentUser?.id;
    if (userId == null) return const [];
    final rows = await widget.client
        .from('listings')
        .select(
          'id,title,price,is_free,is_rent,status,created_at,listing_photos(storage_path,sort_order)',
        )
        .eq('seller_id', userId)
        .neq('status', 'deleted')
        .order('created_at', ascending: false);
    return [for (final row in rows) _managedListingFromRow(row)];
  }

  _ManagedListing _managedListingFromRow(Map<String, dynamic> row) {
    final isFree = row['is_free'] as bool? ?? false;
    final isRent = row['is_rent'] as bool? ?? false;
    final price = (row['price'] as num?)?.round() ?? 0;
    final photos = row['listing_photos'];
    String? photoUrl;
    if (photos is List && photos.isNotEmpty) {
      final ordered = photos.whereType<Map>().toList()
        ..sort(
          (a, b) => ((a['sort_order'] as num?)?.toInt() ?? 0).compareTo(
            (b['sort_order'] as num?)?.toInt() ?? 0,
          ),
        );
      final path = ordered.first['storage_path'] as String?;
      if (path != null && path.isNotEmpty) {
        photoUrl = widget.client.storage
            .from(StorageService.bucket)
            .getPublicUrl(path);
      }
    }
    return _ManagedListing(
      id: row['id'] as String,
      title: row['title'] as String? ?? 'Listing',
      priceLabel: isRent
          ? 'For rent · UGX ${_formatUgx(price)}'
          : (isFree || price == 0)
          ? 'Free'
          : 'UGX ${_formatUgx(price)}',
      status: row['status'] as String? ?? 'active',
      photoUrl: photoUrl,
    );
  }

  Future<void> _deleteListing(_ManagedListing listing) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Remove "${listing.title}"?'),
        content: const Text(
          'This listing will be removed from the campus feed for everyone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Keep'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await widget.client.from('listings').delete().eq('id', listing.id);
      if (!mounted) return;
      setState(() => _myListings = _loadMyListings());
      await widget.onFeedChanged();
      if (!mounted) return;
      _showPageMessage('Listing removed.');
    } catch (_) {
      if (mounted) _showPageMessage('Could not remove the listing.');
    }
  }

  void _showPageMessage(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  /// Opens the event form when the "Event" segment is tapped.
  void _openEventForm() {
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => EventFormPage(
          client: widget.client,
          universityId: widget.universityId,
        ),
      ),
    );
  }

  Future<void> _openAddListing() async {
    setState(() => _formNonce++);
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheetContext) => SizedBox(
        height: MediaQuery.sizeOf(sheetContext).height * 0.94,
        child: _buildAddForm(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Sell on Campy')),
      body: _buildListings(),
      floatingActionButton: FloatingActionButton(
        tooltip: 'Add listing',
        onPressed: _openAddListing,
        child: const Icon(Icons.add_rounded),
      ),
    );
  }

  Widget _buildAddForm() {
    return Column(
      children: [
        if (widget.universityId == null)
          Container(
            width: double.infinity,
            color: Theme.of(context).colorScheme.surfaceContainerHighest,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            child: Row(
              children: [
                const Icon(Icons.info_outline_rounded, size: 18, color: _teal),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    'Add your university on the Profile tab so buyers on your '
                    'campus can find this listing. You can still publish now.',
                    style: TextStyle(fontSize: 12),
                  ),
                ),
              ],
            ),
          ),
        Expanded(
          child: _DraftForm(
            key: ValueKey(_formNonce),
            title: 'List an item',
            fieldLabel: 'What are you selling?',
            submitLabel: 'Publish listing',
            showPickupLocation: true,
            showPlaceLocation: true,
            popOnSubmit: false,
            service: widget.places,
            universityId: widget.universityId,
            universityName: widget.universityName,
            universityCenter: widget.universityCenter,
            onEventTap: _openEventForm,
            onSubmit: (draft) async {
              final created = await widget.onCreate(draft);
              if (!mounted || !created) return;
              setState(() => _myListings = _loadMyListings());
              Navigator.of(context).pop();
            },
          ),
        ),
      ],
    );
  }

  Widget _buildListings() {
    final theme = Theme.of(context);
    return FutureBuilder<List<_ManagedListing>>(
      future: _myListings,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return const Center(child: Text('Could not load your listings.'));
        }
        if (!snapshot.hasData) {
          return const Padding(
            padding: EdgeInsets.all(20),
            child: _PageSkeleton(rows: 4),
          );
        }
        final listings = snapshot.data!;
        if (listings.isEmpty) {
          return const Center(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: Text(
                'You have no listings yet. Tap + to publish your first one.',
                textAlign: TextAlign.center,
              ),
            ),
          );
        }
        return ListView.separated(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
          itemCount: listings.length,
          separatorBuilder: (_, _) => const SizedBox(height: 8),
          itemBuilder: (context, index) {
            final listing = listings[index];
            return Card(
              margin: EdgeInsets.zero,
              child: ListTile(
                leading: ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: SizedBox(
                    width: 52,
                    height: 52,
                    child: listing.photoUrl == null
                        ? Container(
                            color: theme.colorScheme.surfaceContainerHighest,
                            child: const Icon(Icons.inventory_2_outlined),
                          )
                        : CampyImage(
                            listing.photoUrl!,
                            fit: BoxFit.cover,
                            errorWidget: Container(
                              color: theme.colorScheme.surfaceContainerHighest,
                              child: const Icon(Icons.broken_image_outlined),
                            ),
                          ),
                  ),
                ),
                title: Text(
                  listing.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text('${listing.priceLabel} · ${listing.status}'),
                trailing: IconButton(
                  tooltip: 'Remove listing',
                  onPressed: () => _deleteListing(listing),
                  icon: const Icon(
                    Icons.delete_outline_rounded,
                    color: Colors.red,
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }
}
