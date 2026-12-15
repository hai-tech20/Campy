import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:image_picker/image_picker.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import 'pages/forgot_password_page.dart';
import 'pages/register_page.dart';
import 'pages/vendor/business_hub_page.dart';
import 'services/ads_service.dart';
import 'services/app_update_service.dart';
import 'services/places_service.dart';
import 'services/storage_service.dart';
import 'widgets/ad_surfaces.dart';
import 'widgets/app_install_prompt.dart';
import 'widgets/app_update_dialog.dart';
import 'widgets/place_picker_page.dart';
import 'widgets/place_suggestion_field.dart';
import 'widgets/university_logo.dart';
import 'widgets/university_picker.dart';

const _orange = Color(0xFFF36B21);
const _navy = Color(0xFF172746);
const _teal = Color(0xFF2E8E86);

/// Public site used for shareable deep links.
const _siteBaseUrl = 'https://campy.skybuildtechnologies.com';

/// Deep link that opens a single listing.
String _listingShareUrl(String listingId) => '$_siteBaseUrl/?listing=$listingId';

/// Deep link that opens a member's public profile.
String _profileShareUrl(String userId) => '$_siteBaseUrl/?u=$userId';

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
    } catch (_) {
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
    this.photoUrls = const [],
    this.placeName,
    this.placePosition,
    this.placeNote,
    this.isRent = false,
    this.sellerId,
    this.sellerName,
  });

  final String id;
  final String title;
  final String category;
  final int priceUgx;
  final bool isFree;
  final int quantityAvailable;
  final String location;
  final String condition;
  final List<String> photoUrls;
  final String? placeName;
  final String? placePosition;
  final String? placeNote;
  final bool isRent;
  final String? sellerId;
  final String? sellerName;

  String get priceLabel {
    if (isRent) return 'For rent · UGX ${_formatUgx(priceUgx)}';
    return isFree || priceUgx == 0 ? 'Free' : 'UGX ${_formatUgx(priceUgx)}';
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
    'is_free': isFree,
    'is_rent': isRent,
    'quantity': quantityAvailable,
    'location': location,
    'condition': condition,
    'photos': photoUrls,
    'place_name': placeName,
    'place_position': placePosition,
    'place_note': placeNote,
    'seller_id': sellerId,
    'seller_name': sellerName,
  };

  static _Listing fromCacheJson(Map<String, dynamic> json) => _Listing(
    id: json['id'] as String? ?? '',
    title: json['title'] as String? ?? '',
    category: json['category'] as String? ?? 'Other',
    priceUgx: (json['price'] as num?)?.round() ?? 0,
    isFree: json['is_free'] as bool? ?? false,
    isRent: json['is_rent'] as bool? ?? false,
    quantityAvailable: (json['quantity'] as num?)?.toInt() ?? 1,
    location: json['location'] as String? ?? 'Campus pickup',
    condition: json['condition'] as String? ?? 'good',
    photoUrls:
        (json['photos'] as List?)?.whereType<String>().toList(growable: false) ??
        const [],
    placeName: json['place_name'] as String?,
    placePosition: json['place_position'] as String?,
    placeNote: json['place_note'] as String?,
    sellerId: json['seller_id'] as String?,
    sellerName: json['seller_name'] as String?,
  );
}

String _formatUgx(int value) => value.toString().replaceAllMapped(
  RegExp(r'\B(?=(\d{3})+(?!\d))'),
  (_) => ',',
);

String _themeModeLabel(ThemeMode mode) => switch (mode) {
  ThemeMode.system => 'System default',
  ThemeMode.light => 'Light',
  ThemeMode.dark => 'Dark',
};

class _WantedPost {
  const _WantedPost({
    required this.title,
    required this.category,
    required this.budget,
  });

  final String title;
  final String category;
  final String budget;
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

class _CampyHomeState extends State<CampyHome> {
  final _searchController = TextEditingController();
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
  ];
  int _selectedTab = 0;
  String _selectedCategory = 'All';
  String _campusFilter = 'My campus';
  String _draftUniversityName = '';
  int _unreadMessages = 0;
  int _unreadNotifications = 0;
  bool _isLoadingListings = false;
  StreamSubscription<AuthState>? _authSubscription;
  StreamSubscription<List<Map<String, dynamic>>>? _notificationSubscription;

  /// Feed snapshot so the home grid is never blank on a weak connection.
  static const _feedCacheKey = 'campy_feed_cache_v1';

  /// A shared listing/profile link captured from the URL on launch.
  String? _pendingListingId;
  String? _pendingProfileId;

  late final PlacesService _places = PlacesService(client: widget.client);
  String? _myUniversityId;
  String _myUniversityName = '';
  LatLng? _myUniversityCenter;
  bool _accountTypePrompting = false;
  String? _myPhotoPath;
  String? _myName;
  String? _myAccountType;
  List<ActiveAd> _featuredAds = const [];

  StorageService get _storage => StorageService(client: widget.client!);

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
    _universityDirectory = UniversityDirectory.load();
    _captureDeepLink();
    unawaited(_loadCachedFeed());
    unawaited(_checkForAppUpdate());
    final client = widget.client;
    final userId = client?.auth.currentUser?.id;
    if (client != null) {
      // The marketplace feed and sponsored rail are visible to everyone,
      // signed in or not, so guests can explore before creating an account.
      unawaited(_loadListings());
      unawaited(_loadFeaturedAds());
    }
    if (client != null && userId != null) {
      _subscribeToNotifications(userId);
      unawaited(_loadMyCampus());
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
      final nextUserId = state.session?.user.id;
      if (!mounted) return;
      if (nextUserId == null) {
        unawaited(_notificationSubscription?.cancel());
        _notificationSubscription = null;
        setState(() {
          _unreadMessages = 0;
          _unreadNotifications = 0;
          _myUniversityId = null;
          _myUniversityName = '';
          _myUniversityCenter = null;
          _myPhotoPath = null;
          _myName = null;
          _myAccountType = null;
          _selectedTab = 0;
        });
        // The feed stays browsable after signing out; reload it as a guest.
        unawaited(_loadListings());
        unawaited(_loadFeaturedAds());
      } else {
        _subscribeToNotifications(nextUserId);
        unawaited(_loadListings());
        unawaited(_loadMyCampus());
        unawaited(_loadFeaturedAds());
        unawaited(_maybePromptAccountType());
      }
    });
  }

  /// Reads `?listing=` / `?u=` from the current URL so a shared link opens the
  /// right listing or profile once data has loaded.
  void _captureDeepLink() {
    if (!kIsWeb) return;
    final params = Uri.base.queryParameters;
    _pendingListingId = params['listing']?.trim();
    _pendingProfileId = params['u']?.trim();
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

  /// Checks the published version manifest and prompts the member to download
  /// a newer APK when one is available. No-op on web/desktop and when the
  /// check fails or the installed build is already up to date.
  Future<void> _checkForAppUpdate() async {
    final info = await checkForAppUpdate();
    if (info == null || !info.updateAvailable || !mounted) return;
    await showAppUpdateDialog(context, info);
  }

  /// Opens whatever a shared link pointed at, once the feed has loaded.
  void _maybeOpenPendingDeepLink() {
    final listingId = _pendingListingId;
    final profileId = _pendingProfileId;
    if (listingId == null && profileId == null) return;
    _pendingListingId = null;
    _pendingProfileId = null;
    if (listingId != null) {
      for (final listing in _listings) {
        if (listing.id == listingId) {
          unawaited(Future<void>.delayed(Duration.zero).then((_) {
            if (mounted) _openPurchaseSheet(listing);
          }));
          return;
        }
      }
      unawaited(_openListingById(listingId));
      return;
    }
    if (profileId != null) unawaited(_openProfileById(profileId));
  }

  /// The member's display handle, falling back to their email prefix.
  String get _myDisplayName {
    final name = _myName?.trim();
    if (name != null && name.isNotEmpty) return name;
    final email = widget.client?.auth.currentUser?.email;
    if (email != null && email.contains('@')) return email.split('@').first;
    return 'A student';
  }

  void _shareListing(_Listing listing) {
    final seller = listing.sellerName?.trim();
    final from = (seller != null && seller.isNotEmpty) ? ' from $seller' : '';
    final text =
        'Check out "${listing.title}" — ${listing.priceLabel}$from at '
        '${listing.meetupLabel}, on Campy. Grab it before it\'s gone: '
        '${_listingShareUrl(listing.id)}';
    _openShareSheet(
      title: listing.title,
      text: text,
      url: _listingShareUrl(listing.id),
    );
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
    _openShareSheet(
      title: '$_myDisplayName on Campy',
      text:
          'Check out $_myDisplayName$at on Campy — buy, sell and connect '
          'on campus. ${_profileShareUrl(user.id)}',
      url: _profileShareUrl(user.id),
    );
  }

  void _openShareSheet({
    required String title,
    required String text,
    required String url,
  }) {
    final client = widget.client;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      builder: (context) => _ShareSheet(
        title: title,
        text: text,
        url: url,
        onSendInChat: (client == null || client.auth.currentUser == null)
            ? null
            : () => _shareToChat(text),
      ),
    );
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
                row['participant_a'] == userId || row['participant_b'] == userId,
          )
          .toList();
      if (!mounted) return;
      if (mine.isEmpty) {
        Navigator.of(context).pop();
        _showMessage('No Campy chats yet. A chat opens when a deal is accepted.');
        return;
      }
      final conversationId = await showModalBottomSheet<String>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        backgroundColor: Theme.of(context).colorScheme.surface,
        builder: (context) => _ChatPickerSheet(conversations: mine),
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

  /// Opens a read-only public profile, used by profile share links.
  Future<void> _openProfileById(String userId) async {
    final client = widget.client;
    if (client == null) return;
    try {
      final profile = await client
          .from('public_profiles')
          .select('id,name,photo_url,university_id,faculty,year_of_study')
          .eq('id', userId)
          .maybeSingle();
      if (!mounted || profile == null) {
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
      final name = profile['name'] as String? ?? 'Campus member';
      showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        backgroundColor: Theme.of(context).colorScheme.surface,
        builder: (context) => _PublicProfileSheet(
          name: name,
          photoUrl: profile['photo_url'] == null
              ? null
              : _storage.publicUrl(profile['photo_url'] as String),
          universityName: universityName,
          faculty: profile['faculty'] as String?,
          yearOfStudy: (profile['year_of_study'] as num?)?.toInt(),
          onShare: () => _openShareSheet(
            title: '$name on Campy',
            text:
                'Check out $name on Campy — buy, sell and connect on campus. '
                '${_profileShareUrl(userId)}',
            url: _profileShareUrl(userId),
          ),
        ),
      );
    } catch (_) {
      if (mounted) _showMessage('Could not open that profile.');
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    _places.dispose();
    unawaited(_authSubscription?.cancel());
    unawaited(_notificationSubscription?.cancel());
    super.dispose();
  }

  Future<void> _loadMyCampus() async {
    final client = widget.client;
    final user = client?.auth.currentUser;
    if (client == null || user == null) return;
    try {
      final profile = await client
          .from('profiles')
          .select('university_id,photo_url,account_type,name')
          .eq('id', user.id)
          .maybeSingle();
      final universityId = profile?['university_id'] as String?;
      final photoPath = profile?['photo_url'] as String?;
      final accountType = profile?['account_type'] as String?;
      final displayName = profile?['name'] as String?;
      if (universityId == null) {
        if (mounted) {
          setState(() {
            _myUniversityId = null;
            _myUniversityName = '';
            _myUniversityCenter = null;
            _myPhotoPath = photoPath;
            _myAccountType = accountType;
            _myName = displayName;
          });
        }
        unawaited(_loadFeaturedAds());
        return;
      }

      final university = await client
          .from('universities')
          .select('name,latitude,longitude')
          .eq('id', universityId)
          .maybeSingle();
      final name = university?['name'] as String? ?? '';
      var latitude = (university?['latitude'] as num?)?.toDouble();
      var longitude = (university?['longitude'] as num?)?.toDouble();

      // Fall back to the bundled directory when the campus pin is unset.
      if ((latitude == null || longitude == null) && name.isNotEmpty) {
        final directory = await _universityDirectory;
        for (final entry in directory) {
          if (entry.name.toLowerCase() == name.toLowerCase() &&
              entry.latitude != null &&
              entry.longitude != null) {
            latitude = entry.latitude;
            longitude = entry.longitude;
            break;
          }
        }
      }

      if (!mounted) return;
      setState(() {
        _myUniversityId = universityId;
        _myUniversityName = name;
        _myPhotoPath = photoPath;
        _myName = displayName;
        _myAccountType = accountType;
        _myUniversityCenter = (latitude != null && longitude != null)
            ? LatLng(latitude, longitude)
            : null;
      });
      unawaited(_loadFeaturedAds());
    } on PostgrestException {
      // Campus info is best-effort; forms fall back to text entry.
    } catch (_) {
      // Ignore.
    }
  }

  /// Loads the sponsored vendor rail for the home feed. Best-effort.
  ///
  /// Ads are served through an RPC that works for guests too, so this runs
  /// even before the visitor has signed in.
  Future<void> _loadFeaturedAds() async {
    final client = widget.client;
    if (client == null) return;
    final ads = await AdsService(client: client).activeAds(
      'featured_vendor',
      universityId: _myUniversityId,
      limit: 10,
    );
    if (!mounted) return;
    setState(() => _featuredAds = ads);
  }

  /// Opens whatever an advertisement points to: the promoted listing when it
  /// exists locally, otherwise a lightweight summary of the shop offer.
  void _openActiveAd(ActiveAd ad) {
    final listingId = ad.listingId;
    if (listingId != null) {
      for (final listing in _listings) {
        if (listing.id == listingId) {
          _openPurchaseSheet(listing);
          return;
        }
      }
    }
    _showMessage('${ad.shopName}: ${ad.title}');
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
          setState(() {
            _unreadNotifications = unread.length;
            _unreadMessages = unread
                .where((row) => row['kind'] == 'new_message')
                .length;
          });
        });
  }

  List<_Listing> get _visibleListings {
    final query = _searchController.text.trim().toLowerCase();
    return _listings.where((listing) {
      final categoryMatches =
          _selectedCategory == 'All' || listing.category == _selectedCategory;
      final queryMatches =
          query.isEmpty ||
          '${listing.title} ${listing.category}'.toLowerCase().contains(query);
      return categoryMatches && queryMatches;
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
        for (final row in categories) row['id'] as String: row['name'] as String,
      };
      final categorySlugs = {
        for (final row in categories)
          if (row['slug'] != null) row['id'] as String: row['slug'] as String,
      };
      final rows = await client
          .from('listings')
          .select(
            'id,title,price,is_free,is_rent,item_condition,pickup_location,quantity_available,category_id,place_position,place_note,seller_id,places(name),listing_photos(storage_path,sort_order)',
          )
          .eq('status', 'active')
          .gt('quantity_available', 0)
          .order('created_at', ascending: false);
      final sellerNames = await _fetchSellerNames(
        rows.map((row) => row['seller_id'] as String?).whereType<String>(),
      );
      if (!mounted) return;
      setState(() {
        _isLoadingListings = false;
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
    final placeName = place is Map
        ? (place['name'] as String?)
        : null;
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
      isFree: row['is_free'] as bool? ?? false,
      isRent: row['is_rent'] as bool? ?? false,
      quantityAvailable: (row['quantity_available'] as num?)?.toInt() ?? 1,
      location: row['pickup_location'] as String? ?? 'Campus pickup',
      condition: row['item_condition'] as String? ?? 'good',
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
    try {
      await client.rpc(
        'create_purchase_request',
        params: {'p_listing_id': listing.id, 'p_quantity': quantity},
      );
      if (mounted) {
        Navigator.of(context).pop();
        _showMessage('Request sent. The seller has been notified.');
        await _loadListings();
      }
    } on PostgrestException catch (error) {
      if (mounted) _showMessage(error.message);
    } catch (_) {
      if (mounted) _showMessage('Could not place the order. Please try again.');
    }
  }

  Future<void> _createListing(_ListingDraft draft) async {
    final client = widget.client;
    final user = client?.auth.currentUser;
    if (client == null || user == null) {
      _showMessage('Sign in to publish your listing.');
      return;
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
      final listingId = await client.rpc(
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
        },
      ) as String?;
      if (listingId != null && draft.photos.isNotEmpty) {
        await _uploadListingPhotos(client, user.id, listingId, draft.photos);
      }
      if (draft.placeId != null) unawaited(_recordPlaceUse(draft.placeId!));
      await _loadListings();
      if (mounted) _showMessage('Your listing is live.');
    } on PostgrestException catch (error) {
      if (mounted) _showMessage(error.message);
    } catch (_) {
      if (mounted) _showMessage('Could not publish the listing. Please try again.');
    }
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
        },
      );
      if (draft.placeId != null) unawaited(_recordPlaceUse(draft.placeId!));
      if (mounted) _showMessage('Your request is live.');
    } on PostgrestException catch (error) {
      if (mounted) _showMessage(error.message);
    } catch (_) {
      if (mounted) _showMessage('Could not post the request. Please try again.');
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

  void _openPurchaseSheet(_Listing listing) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      builder: (context) => _PurchaseSheet(
        listing: listing,
        onConfirm: (quantity) => _requestPurchase(listing, quantity),
      ),
    );
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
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
            'id,title,price,is_free,is_rent,item_condition,pickup_location,quantity_available,category_id,place_position,place_note,seller_id,places(name),listing_photos(storage_path,sort_order)',
          )
          .eq('id', listingId)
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
      final sellerNames = await _fetchSellerNames(
        [if (row['seller_id'] != null) row['seller_id'] as String],
      );
      if (!mounted) return;
      _openPurchaseSheet(
        _listingFromRow(
          row,
          categoryNames: categoryNames,
          categorySlugs: categorySlugs,
          sellerNames: sellerNames,
        ),
      );
    } catch (_) {
      if (mounted) _showMessage('Could not open the listing.');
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
      if (mounted) _showMessage('Could not update your photo. Please try again.');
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

  /// Lets the member set the username shown on their listings and share links.
  Future<void> _editDisplayName() async {
    final client = widget.client;
    final user = client?.auth.currentUser;
    if (client == null || user == null) return;
    final controller = TextEditingController(text: _myName ?? '');
    final value = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Your username'),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLength: 40,
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(
            labelText: 'Username',
            hintText: 'e.g. Brian Kato',
            helperText: 'Shown on your listings and when you share.',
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
      _showMessage('Username updated.');
    } on PostgrestException catch (error) {
      if (mounted) _showMessage(error.message);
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

  void _openEmailAuth() {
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
      builder: (context) => _EmailAuthSheet(client: client),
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

  void _openWantedForm() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      builder: (context) => _DraftForm(
        title: 'Post a request',
        fieldLabel: 'What are you looking for?',
        submitLabel: 'Post request',
        showPickupLocation: false,
        showPlaceLocation: true,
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
      (isVendor && client != null)
          ? BusinessHub(
              client: client,
              universityId: _myUniversityId,
              universityName: _myUniversityName,
              onSell: _openSellForm,
            )
          : _buildWanted(),
      const SizedBox.shrink(),
      _buildChats(),
      _buildProfile(),
    ];
    return Scaffold(
      appBar: AppBar(
        toolbarHeight: 72,
        titleSpacing: 16,
        title: const _BrandLockup(),
        actions: [
          PopupMenuButton<ThemeMode>(
            tooltip: 'Appearance',
            initialValue: widget.themeMode,
            onSelected: widget.onThemeModeChanged,
            icon: Icon(
              widget.themeMode == ThemeMode.system
                  ? Icons.brightness_auto_outlined
                  : widget.themeMode == ThemeMode.dark
                  ? Icons.dark_mode_outlined
                  : Icons.light_mode_outlined,
            ),
            itemBuilder: (context) => [
              for (final mode in ThemeMode.values)
                CheckedPopupMenuItem<ThemeMode>(
                  value: mode,
                  checked: widget.themeMode == mode,
                  child: Text(_themeModeLabel(mode)),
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
      bottomNavigationBar: NavigationBar(
        selectedIndex: _selectedTab,
        onDestinationSelected: (index) {
          if (index == 2) {
            _openSellForm();
          } else {
            setState(() => _selectedTab = index);
          }
        },
        destinations: [
          NavigationDestination(
            icon: Icon(Icons.storefront_outlined),
            selectedIcon: Icon(Icons.storefront_rounded),
            label: 'Home',
          ),
          NavigationDestination(
            icon: Icon(
              isVendor ? Icons.storefront_outlined : Icons.campaign_outlined,
            ),
            selectedIcon: Icon(
              isVendor ? Icons.storefront_rounded : Icons.campaign_rounded,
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
            icon: Icon(Icons.person_outline_rounded),
            selectedIcon: Icon(Icons.person_rounded),
            label: 'Profile',
          ),
        ],
      ),
    );
  }

  Widget _pageContent(Widget child) => Align(
    alignment: Alignment.topCenter,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 1050),
      child: child,
    ),
  );

  Widget _buildHome() {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final listings = _visibleListings;
    return _pageContent(
      ListView(
        padding: const EdgeInsets.fromLTRB(18, 8, 18, 28),
        children: [
          _CampusPicker(
            selected: _campusFilter,
            onChanged: (value) => setState(() => _campusFilter = value),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _searchController,
            onChanged: (_) => setState(() {}),
            textInputAction: TextInputAction.search,
            decoration: InputDecoration(
              hintText: 'Search books, bikes, tutors...',
              prefixIcon: const Icon(Icons.search_rounded),
              suffixIcon: IconButton(
                tooltip: 'Clear search',
                onPressed: () {
                  _searchController.clear();
                  setState(() {});
                },
                icon: const Icon(Icons.tune_rounded),
              ),
            ),
          ),
          if (widget.client != null) ...[
            const SizedBox(height: 18),
            HomeBannerCarousel(
              client: widget.client!,
              universityId: _myUniversityId,
              onOpen: _openActiveAd,
            ),
          ],
          const SizedBox(height: 18),
          _WelcomeBanner(onSell: _openSellForm),
          if (_featuredAds.isNotEmpty) ...[
            const SizedBox(height: 20),
            FeaturedVendorRail(ads: _featuredAds, onOpen: _openActiveAd),
          ],
          if (_listings.isEmpty)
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
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: _categories.length,
                separatorBuilder: (_, _) => const SizedBox(width: 8),
                itemBuilder: (context, index) {
                  final category = _categories[index];
                  final selected = _selectedCategory == category;
                  return ChoiceChip(
                    label: Text(category),
                    selected: selected,
                    showCheckmark: false,
                    onSelected: (_) =>
                        setState(() => _selectedCategory = category),
                    backgroundColor: theme.colorScheme.surface,
                    selectedColor: _orange,
                    side: BorderSide(
                      color: selected
                          ? _orange
                          : dark
                          ? const Color(0xFF354255)
                          : const Color(0xFFE6E4DF),
                    ),
                    labelStyle: TextStyle(
                      color: selected
                          ? Colors.white
                          : theme.colorScheme.onSurface,
                      fontWeight: FontWeight.w800,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                  );
                },
              ),
            ),
            const SizedBox(height: 16),
            _SectionHeading(
              title: _selectedCategory == 'All'
                  ? 'Fresh on campus'
                  : 'Fresh in $_selectedCategory',
              action: 'Sort',
              onAction: () => _showMessage('Showing the newest campus finds.'),
            ),
            const SizedBox(height: 12),
            if (listings.isEmpty && _isLoadingListings)
              const _FeedSkeleton()
            else if (listings.isEmpty)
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
              LayoutBuilder(
                builder: (context, constraints) {
                  final columns = constraints.maxWidth > 800
                      ? 4
                      : constraints.maxWidth > 560
                      ? 3
                      : 2;
                  return GridView.builder(
                    itemCount: listings.length,
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: columns,
                      crossAxisSpacing: 12,
                      mainAxisSpacing: 12,
                      childAspectRatio: columns == 2 ? 0.68 : 0.70,
                    ),
                    itemBuilder: (context, index) => _ListingCard(
                      listing: listings[index],
                      isFavorite: _favorites.contains(listings[index].id),
                      onTap: () => _openPurchaseSheet(listings[index]),
                      onFavorite: () => setState(() {
                        final id = listings[index].id;
                        if (!_favorites.add(id)) _favorites.remove(id);
                      }),
                      onShare: () => _shareListing(listings[index]),
                    ),
                  );
                },
              ),
          ],
        ],
      ),
    );
  }

  Widget _buildWanted() => _pageContent(
    ListView(
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 28),
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Wanted',
                style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                  fontWeight: FontWeight.w900,
                ),
              ),
            ),
            FilledButton.icon(
              onPressed: _openWantedForm,
              icon: const Icon(Icons.add_rounded, size: 20),
              label: const Text('Post a request'),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          'Ask your campus. Find your thing.',
          style: Theme.of(context).textTheme.bodyMedium?.copyWith(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 20),
        if (_wantedPosts.isEmpty)
          _EmptyState(
            icon: Icons.campaign_outlined,
            title: 'No requests yet',
            message: 'No requests have been posted here yet.',
            actionLabel: 'Post a request',
            onAction: _openWantedForm,
          )
        else
          for (final post in _wantedPosts)
            ListTile(title: Text(post.title), subtitle: Text(post.category)),
      ],
    ),
  );

  Widget _buildChats() {
    final client = widget.client;
    final userId = client?.auth.currentUser?.id;
    return _pageContent(
      ListView(
        padding: const EdgeInsets.fromLTRB(18, 18, 18, 28),
        children: [
          Text(
            'Chats',
            style: Theme.of(context).textTheme.headlineMedium?.copyWith(
              fontWeight: FontWeight.w900,
            ),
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
              onTap: () => _openOfficialChannel(client, userId),
            ),
            const SizedBox(height: 10),
            _AlertsRow(unread: _unreadNotifications, onTap: _openNotifications),
            const SizedBox(height: 20),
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
                final conversations = (snapshot.data ?? const [])
                    .where((row) =>
                        row['participant_a'] == userId ||
                        row['participant_b'] == userId)
                    .toList();
                if (snapshot.hasError) {
                  return const _EmptyState(
                    icon: Icons.cloud_off_outlined,
                    title: 'Chats unavailable',
                    message: 'Please try again in a moment.',
                  );
                }
                if (conversations.isEmpty) {
                  return const _EmptyState(
                    icon: Icons.chat_bubble_outline_rounded,
                    title: 'No chats yet',
                    message: 'A chat opens when a seller accepts your order.',
                  );
                }
                return Column(
                  children: [
                    for (final conversation in conversations)
                      ListTile(
                        leading: const CircleAvatar(
                          backgroundColor: Color(0xFFFFECDD),
                          child: Icon(Icons.chat_bubble_outline_rounded, color: _navy),
                        ),
                        title: const Text('Campus order chat'),
                        subtitle: Text('Listing ${conversation['listing_id']}'),
                        onTap: () => _openConversation(
                          client,
                          conversation['id'] as String,
                        ),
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

  void _openConversation(SupabaseClient client, String conversationId) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      builder: (context) => _ConversationSheet(
        client: client,
        conversationId: conversationId,
      ),
    );
  }

  /// Opens the read-only "Campy official" channel.
  void _openOfficialChannel(SupabaseClient client, String userId) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      builder: (context) =>
          _OfficialChannelSheet(client: client, userId: userId),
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
                        : NetworkImage(_storage.publicUrl(_myPhotoPath!)),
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
                      if (widget.client?.auth.currentUser != null)
                        IconButton(
                          tooltip: 'Edit username',
                          visualDensity: VisualDensity.compact,
                          onPressed: _editDisplayName,
                          icon: const Icon(Icons.edit_outlined, size: 18),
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
        ] else
          OutlinedButton.icon(
            onPressed: () => widget.client!.auth.signOut(),
            icon: const Icon(Icons.logout_rounded),
            label: const Text('Sign out'),
          ),
        const SizedBox(height: 12),
        ListTile(
          leading: const Icon(Icons.favorite_border_rounded, color: _teal),
          title: const Text('Saved listings'),
          subtitle: Text('${_favorites.length} saved'),
        ),
      ],
    ),
  );

  Widget _buildUniversitySection() => FutureBuilder<List<UniversityEntry>>(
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
          OutlinedButton.icon(
            onPressed: _draftUniversityName.trim().isEmpty
                ? null
                : _saveUniversityName,
            icon: const Icon(Icons.check_rounded),
            label: const Text('Use this university'),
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
      if (selected != null) {
        final university = await client
            .from('universities')
            .select('id')
            .eq('slug', selected.slug)
            .maybeSingle();
        if (university != null) updates['university_id'] = university['id'];
      }
      await client.from('profiles').update(updates).eq('id', user.id);
      _showMessage('University saved to your profile.');
    } on PostgrestException catch (error) {
      _showMessage(error.message);
    } catch (_) {
      _showMessage('Could not save your university. Please try again.');
    }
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
          PopupMenuItem(value: 'My campus', child: Text('My campus')),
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
    constraints: const BoxConstraints(minHeight: 128),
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

  @override
  void dispose() {
    _photoController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final listing = widget.listing;
    final photos = listing.photoUrls;
    return Material(
      color: theme.colorScheme.surface,
      borderRadius: BorderRadius.circular(12),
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
                      itemBuilder: (context, index) => Image.network(
                        photos[index],
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) => Container(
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
                  Text(
                    listing.priceLabel,
                    style: const TextStyle(
                      color: _orange,
                      fontWeight: FontWeight.w900,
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

class _PurchaseSheet extends StatefulWidget {
  const _PurchaseSheet({required this.listing, required this.onConfirm});

  final _Listing listing;
  final ValueChanged<int> onConfirm;

  @override
  State<_PurchaseSheet> createState() => _PurchaseSheetState();
}

class _PurchaseSheetState extends State<_PurchaseSheet> {
  int _quantity = 1;
  final _photoController = PageController();
  int _photoIndex = 0;

  @override
  void dispose() {
    _photoController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 20, 20, 28),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (widget.listing.photoUrls.isNotEmpty) ...[
          _buildPhotoCarousel(context),
          const SizedBox(height: 16),
        ],
        Text(
          widget.listing.title,
          style: Theme.of(context).textTheme.headlineSmall?.copyWith(
            fontWeight: FontWeight.w900,
          ),
        ),
        const SizedBox(height: 6),
        Text(widget.listing.priceLabel, style: const TextStyle(color: _orange, fontWeight: FontWeight.w900)),
        const SizedBox(height: 4),
        Text('${widget.listing.quantityAvailable} available · ${widget.listing.location}'),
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
        const SizedBox(height: 16),
        Row(
          children: [
            const Expanded(child: Text('Quantity')),
            IconButton(
              tooltip: 'Decrease quantity',
              onPressed: _quantity > 1 ? () => setState(() => _quantity--) : null,
              icon: const Icon(Icons.remove_circle_outline_rounded),
            ),
            Text('$_quantity', style: const TextStyle(fontWeight: FontWeight.w900)),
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
          onPressed: () => widget.onConfirm(_quantity),
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(50)),
          child: Text(
            widget.listing.isRent ? 'Request rental' : 'Confirm order request',
          ),
        ),
        const SizedBox(height: 8),
        Text(
          'The seller will be notified. Chat opens when they accept.',
          style: Theme.of(context).textTheme.bodySmall,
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
                child: Image.network(
                  photos[index],
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) => Container(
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
          child: Image.network(
            widget.photos[index],
            fit: BoxFit.contain,
            errorBuilder: (_, _, _) => const Icon(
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
  });

  final String title;
  final String fieldLabel;
  final String submitLabel;
  final bool showPickupLocation;
  final bool showPlaceLocation;
  final ValueChanged<_ListingDraft> onSubmit;
  final PlacesService? service;
  final String? universityId;
  final String universityName;
  final LatLng? universityCenter;

  /// When false the form stays open after publishing, so it can be embedded
  /// inside the standalone Sell page.
  final bool popOnSubmit;

  @override
  State<_DraftForm> createState() => _DraftFormState();
}

class _DraftFormState extends State<_DraftForm> {
  final _titleController = TextEditingController();
  final _descriptionController = TextEditingController();
  final _priceController = TextEditingController();
  final _quantityController = TextEditingController(text: '1');
  final _pickupController = TextEditingController();
  final _noteController = TextEditingController();
  final _tutorCourseController = TextEditingController();
  String _category = 'Books';
  String _priceType = 'Price';
  String _condition = 'good';
  String? _placeId;
  String? _placeName;
  String _position = 'at';
  final List<Uint8List> _photos = [];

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
        decoration: const InputDecoration(
          labelText: 'Pickup area or meeting point',
          hintText: 'For example, the library entrance',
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
              title: Text(_placeName!, maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: const Text('Saved meetup location'),
              trailing: TextButton(
                onPressed: _clearPlace,
                child: const Text('Change'),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Text(
            'Where exactly?',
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
            decoration: const InputDecoration(
              labelText: 'Note (optional)',
              hintText: 'e.g. by the main gate',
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
          const SnackBar(content: Text('Could not add photos. Please try again.')),
        );
      }
    }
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
            Text(
              widget.title,
              style: Theme.of(
                context,
              ).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w900),
            ),
            const SizedBox(height: 14),
            _buildPhotoSection(),
            const SizedBox(height: 12),
            TextField(
              controller: _titleController,
              autofocus: true,
              decoration: InputDecoration(labelText: widget.fieldLabel),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _descriptionController,
              maxLines: 3,
              decoration: const InputDecoration(labelText: 'Description'),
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
            SegmentedButton<String>(
              segments: [
                const ButtonSegment(value: 'Price', label: Text('Price')),
                const ButtonSegment(value: 'Flexible', label: Text('Flexible')),
                const ButtonSegment(value: 'Free', label: Text('Free')),
                if (widget.showPickupLocation)
                  const ButtonSegment(value: 'Rent', label: Text('Rent')),
              ],
              selected: {_priceType},
              onSelectionChanged: (value) {
                final next = value.first;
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
                onChanged: (value) => setState(() => _condition = value ?? 'good'),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _quantityController,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'Units available'),
              ),
            ],
            const SizedBox(height: 18),
            FilledButton(
              onPressed: _titleController.text.trim().isEmpty
                  ? null
                  : () {
                      final parsedPrice = int.tryParse(
                        _priceController.text.replaceAll(',', '').trim(),
                      );
                      final quantity = int.tryParse(_quantityController.text) ?? 0;
                      if (_priceType != 'Free' &&
                          (parsedPrice == null || parsedPrice < 0)) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('Enter a valid UGX price.')),
                        );
                        return;
                      }
                      if (widget.showPickupLocation &&
                          _category != 'Tutoring' &&
                          quantity < 1) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('Enter at least one unit.')),
                        );
                        return;
                      }
                      final note = _noteController.text.trim();
                      final tutorCourse = _tutorCourseController.text.trim();
                      if (_category == 'Tutoring' && tutorCourse.length < 2) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('Add the course unit you tutor.'),
                          ),
                        );
                        return;
                      }
                      if (widget.popOnSubmit) Navigator.pop(context);
                      widget.onSubmit(
                        _ListingDraft(
                          title: _titleController.text.trim(),
                          description: _descriptionController.text.trim(),
                          category: _category,
                          priceUgx: _priceType == 'Free' ? 0 : parsedPrice ?? 0,
                          isFree: _priceType == 'Free',
                          isNegotiable: _priceType == 'Flexible',
                          isRent: _priceType == 'Rent',
                          quantity:
                              widget.showPickupLocation &&
                                  _category != 'Tutoring'
                              ? quantity
                              : 1,
                          condition: _condition,
                          pickupLocation:
                              _placeName ?? _pickupController.text.trim(),
                          photos: List.of(_photos),
                          placeId: _placeId,
                          placePosition: _position,
                          placeNote: note.isEmpty ? null : note,
                          tutorCourse:
                              _category == 'Tutoring' ? tutorCourse : null,
                        ),
                      );
                    },
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(50),
              ),
              child: Text(widget.submitLabel),
            ),
          ],
        ),
      ),
    );
  }
}

class _NotificationInbox extends StatefulWidget {
  const _NotificationInbox({
    required this.client,
    required this.onOpenListing,
    required this.onOpenConversation,
  });

  final SupabaseClient client;
  final ValueChanged<String> onOpenListing;
  final ValueChanged<String> onOpenConversation;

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

  Future<void> _respond(Map<String, dynamic> notification, bool accept) async {
    try {
      await widget.client.rpc(
        'respond_to_purchase_request',
        params: {'p_deal_id': notification['deal_id'], 'p_accept': accept},
      );
      await _markRead(notification);
    } on PostgrestException catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(error.message)),
        );
      }
    }
  }

  /// Marks the alert read, then opens the listing or chat it points to.
  Future<void> _open(Map<String, dynamic> notification) async {
    final kind = notification['kind'] as String? ?? '';
    final conversationId = notification['conversation_id'] as String?;
    final listingId =
        notification['listing_id'] as String? ??
        (notification['data'] is Map
            ? (notification['data'] as Map)['listing_id'] as String?
            : null);

    await _markRead(notification);
    if (!mounted) return;

    final opensChat = kind == 'order_accepted' || kind == 'new_message';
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
    'new_message' => Icons.chat_bubble_outline_rounded,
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
            style: Theme.of(context).textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.w900,
            ),
          ),
          const SizedBox(height: 12),
          Expanded(
            child: FutureBuilder<List<Map<String, dynamic>>>(
              future: _notifications,
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return const Center(child: Text('Could not load alerts.'));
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
                    final isPurchase = kind == 'purchase_request';
                    return ListTile(
                      contentPadding: const EdgeInsets.symmetric(vertical: 6),
                      leading: CircleAvatar(
                        backgroundColor: isSupport
                            ? const Color(0xFFFFECDD)
                            : Theme.of(context).colorScheme.surface,
                        child: Icon(
                          _icon(kind),
                          color: isSupport ? _orange : _teal,
                        ),
                      ),
                      title: Row(
                        children: [
                          Expanded(
                            child: Text(
                              isSupport
                                  ? 'Campy official'
                                  : notification['title'] as String? ?? 'Alert',
                              style: const TextStyle(fontWeight: FontWeight.w900),
                            ),
                          ),
                          if (isSupport)
                            const Padding(
                              padding: EdgeInsets.only(left: 6),
                              child: _VerifiedBadge(),
                            ),
                          if (notification['read_at'] == null)
                            const Padding(
                              padding: EdgeInsets.only(left: 8),
                              child: CircleAvatar(radius: 4, backgroundColor: _orange),
                            ),
                        ],
                      ),
                      subtitle: Text(notification['body'] as String? ?? ''),
                      onTap: isPurchase ? null : () => _open(notification),
                      trailing: isPurchase
                          ? Wrap(
                              spacing: 4,
                              children: [
                                IconButton(
                                  tooltip: 'Accept order',
                                  onPressed: () => _respond(notification, true),
                                  icon: const Icon(Icons.check_circle_outline_rounded, color: _teal),
                                ),
                                IconButton(
                                  tooltip: 'Decline order',
                                  onPressed: () => _respond(notification, false),
                                  icon: const Icon(Icons.cancel_outlined),
                                ),
                              ],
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

class _ConversationSheet extends StatefulWidget {
  const _ConversationSheet({
    required this.client,
    required this.conversationId,
  });

  final SupabaseClient client;
  final String conversationId;

  @override
  State<_ConversationSheet> createState() => _ConversationSheetState();
}

class _ConversationSheetState extends State<_ConversationSheet> {
  final _messageController = TextEditingController();
  late final Stream<List<Map<String, dynamic>>> _messageStream;

  @override
  void initState() {
    super.initState();
    _messageStream = widget.client
        .from('messages')
        .stream(primaryKey: ['id'])
        .eq('conversation_id', widget.conversationId)
        .order('created_at');
  }

  @override
  void dispose() {
    _messageController.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final userId = widget.client.auth.currentUser?.id;
    final body = _messageController.text.trim();
    if (userId == null || body.isEmpty) return;
    try {
      await widget.client.from('messages').insert({
        'conversation_id': widget.conversationId,
        'sender_id': userId,
        'body': body,
      });
      _messageController.clear();
    } on PostgrestException catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(error.message)),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final userId = widget.client.auth.currentUser?.id;
    return FractionallySizedBox(
      heightFactor: 0.86,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          16,
          16,
          16,
          16 + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Order chat',
              style: Theme.of(context).textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.w900,
              ),
            ),
            const SizedBox(height: 12),
            Expanded(
              child: StreamBuilder<List<Map<String, dynamic>>>(
                stream: _messageStream,
                builder: (context, snapshot) {
                  if (snapshot.hasError) {
                    return const Center(child: Text('Messages are unavailable.'));
                  }
                  final messages = snapshot.data ?? const [];
                  if (messages.isEmpty) {
                    return const Center(child: Text('Start the conversation.'));
                  }
                  return ListView.builder(
                    reverse: true,
                    itemCount: messages.length,
                    itemBuilder: (context, index) {
                      final message = messages[messages.length - index - 1];
                      final own = message['sender_id'] == userId;
                      return Align(
                        alignment: own ? Alignment.centerRight : Alignment.centerLeft,
                        child: Container(
                          constraints: const BoxConstraints(maxWidth: 280),
                          margin: const EdgeInsets.symmetric(vertical: 4),
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                          decoration: BoxDecoration(
                            color: own
                                ? _orange.withValues(alpha: 0.14)
                                : Theme.of(context).colorScheme.surface,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(message['body'] as String? ?? 'Photo message'),
                        ),
                      );
                    },
                  );
                },
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _messageController,
                    textInputAction: TextInputAction.send,
                    onSubmitted: (_) => _send(),
                    decoration: const InputDecoration(hintText: 'Write a message'),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.filled(
                  tooltip: 'Send message',
                  onPressed: _send,
                  icon: const Icon(Icons.send_rounded),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _EmailAuthSheet extends StatefulWidget {
  const _EmailAuthSheet({required this.client});

  final SupabaseClient client;

  @override
  State<_EmailAuthSheet> createState() => _EmailAuthSheetState();
}

class _EmailAuthSheetState extends State<_EmailAuthSheet> {
  final _emailController = TextEditingController();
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
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(error.message)),
        );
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
            style: Theme.of(context).textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.w900,
            ),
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
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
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
  const _VerifiedBadge({this.size = 16});

  final double size;

  @override
  Widget build(BuildContext context) => Image.asset(
    'images/verificaton-badge.png',
    width: size,
    height: size,
    filterQuality: FilterQuality.high,
    errorBuilder: (_, _, _) =>
        Icon(Icons.verified_rounded, size: size, color: _teal),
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
    opacity: Tween<double>(begin: 0.45, end: 1).animate(
      CurvedAnimation(parent: _controller, curve: Curves.easeInOut),
    ),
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

/// Pinned entry point for the read-only "Campy official" channel.
class _OfficialChannelRow extends StatelessWidget {
  const _OfficialChannelRow({required this.onTap});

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
        child: const _VerifiedBadge(size: 22),
      ),
      title: const Row(
        children: [
          Text('Campy official', style: TextStyle(fontWeight: FontWeight.w900)),
          SizedBox(width: 6),
          _VerifiedBadge(size: 14),
        ],
      ),
      subtitle: const Text('Announcements and updates from Campy'),
      trailing: const Icon(Icons.chevron_right_rounded),
      onTap: onTap,
    ),
  );
}

/// Entry point for order requests and account alerts.
class _AlertsRow extends StatelessWidget {
  const _AlertsRow({required this.unread, required this.onTap});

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
        decoration: BoxDecoration(
          color: _teal.withValues(alpha: 0.14),
          shape: BoxShape.circle,
        ),
        child: const Icon(Icons.receipt_long_outlined, color: _teal),
      ),
      title: const Text(
        'Order requests & alerts',
        style: TextStyle(fontWeight: FontWeight.w900),
      ),
      subtitle: const Text('Accept orders and see account updates'),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (unread > 0)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(
                color: _orange,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                '$unread',
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w900,
                  fontSize: 12,
                ),
              ),
            ),
          const Icon(Icons.chevron_right_rounded),
        ],
      ),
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
                const _VerifiedBadge(size: 24),
                const SizedBox(width: 8),
                Text(
                  'Campy official',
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

/// Bottom sheet offering the ways a listing or profile can be shared.
class _ShareSheet extends StatelessWidget {
  const _ShareSheet({
    required this.title,
    required this.text,
    required this.url,
    this.onSendInChat,
  });

  final String title;
  final String text;
  final String url;
  final Future<void> Function()? onSendInChat;

  Future<void> _copy(BuildContext context, String value, String label) async {
    await Clipboard.setData(ClipboardData(text: value));
    if (!context.mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text('$label copied.')));
  }

  Future<void> _launch(BuildContext context, Uri uri) async {
    try {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('Could not open that app.')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Share',
            style: theme.textTheme.titleLarge?.copyWith(
              fontWeight: FontWeight.w900,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: theme.colorScheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(text),
          ),
          const SizedBox(height: 16),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.link_rounded, color: _teal),
            title: const Text('Copy link'),
            subtitle: Text(url, maxLines: 1, overflow: TextOverflow.ellipsis),
            onTap: () => _copy(context, url, 'Link'),
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.copy_all_rounded, color: _teal),
            title: const Text('Copy message'),
            onTap: () => _copy(context, text, 'Message'),
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.chat_rounded, color: Color(0xFF25D366)),
            title: const Text('Share to WhatsApp'),
            onTap: () => _launch(
              context,
              Uri.parse('https://wa.me/?text=${Uri.encodeComponent(text)}'),
            ),
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.mail_outline_rounded, color: _orange),
            title: const Text('Share via email'),
            onTap: () => _launch(
              context,
              Uri.parse(
                'mailto:?subject=${Uri.encodeComponent(title)}'
                '&body=${Uri.encodeComponent(text)}',
              ),
            ),
          ),
          if (onSendInChat != null)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.send_rounded, color: _navy),
              title: const Text('Send in a Campy chat'),
              onTap: () => onSendInChat!(),
            ),
        ],
      ),
    );
  }
}

/// Lets a member pick one of their chats to drop a share link into.
class _ChatPickerSheet extends StatelessWidget {
  const _ChatPickerSheet({required this.conversations});

  final List<Map<String, dynamic>> conversations;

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
                  return ListTile(
                    leading: const CircleAvatar(
                      backgroundColor: Color(0xFFFFECDD),
                      child: Icon(
                        Icons.chat_bubble_outline_rounded,
                        color: _navy,
                      ),
                    ),
                    title: const Text('Campus order chat'),
                    onTap: () =>
                        Navigator.pop(context, conversation['id'] as String),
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

/// Read-only profile shown from a shared profile link.
class _PublicProfileSheet extends StatelessWidget {
  const _PublicProfileSheet({
    required this.name,
    required this.photoUrl,
    required this.universityName,
    required this.faculty,
    required this.yearOfStudy,
    required this.onShare,
  });

  final String name;
  final String? photoUrl;
  final String universityName;
  final String? faculty;
  final int? yearOfStudy;
  final VoidCallback onShare;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final details = <String>[
      if (universityName.trim().isNotEmpty) universityName,
      if (faculty != null && faculty!.trim().isNotEmpty) faculty!.trim(),
      if (yearOfStudy != null) 'Year $yearOfStudy',
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          InkWell(
            customBorder: const CircleBorder(),
            onTap: photoUrl == null
                ? null
                : () => showDialog<void>(
                    context: context,
                    barrierColor: Colors.black,
                    builder: (context) => _PhotoViewer(
                      photos: [photoUrl!],
                      initialIndex: 0,
                      title: name,
                    ),
                  ),
            child: CircleAvatar(
              radius: 44,
              backgroundColor: const Color(0xFFFFE5D2),
              foregroundColor: _navy,
              backgroundImage: photoUrl == null ? null : NetworkImage(photoUrl!),
              child: photoUrl == null
                  ? const Icon(Icons.person_rounded, size: 44)
                  : null,
            ),
          ),
          const SizedBox(height: 14),
          Text(
            name,
            style: theme.textTheme.titleLarge?.copyWith(
              fontWeight: FontWeight.w900,
            ),
          ),
          if (details.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              details.join(' · '),
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
          const SizedBox(height: 18),
          FilledButton.icon(
            onPressed: onShare,
            icon: const Icon(Icons.share_outlined),
            label: const Text('Share profile'),
          ),
        ],
      ),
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
  final Future<void> Function(_ListingDraft draft) onCreate;
  final Future<void> Function() onFeedChanged;

  @override
  State<_SellPage> createState() => _SellPageState();
}

class _SellPageState extends State<_SellPage> {
  int _tab = 0;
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

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Sell on Campy')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: SegmentedButton<int>(
              segments: const [
                ButtonSegment(
                  value: 0,
                  label: Text('New listing'),
                  icon: Icon(Icons.add_rounded),
                ),
                ButtonSegment(
                  value: 1,
                  label: Text('My listings'),
                  icon: Icon(Icons.inventory_2_outlined),
                ),
              ],
              selected: {_tab},
              onSelectionChanged: (value) =>
                  setState(() => _tab = value.first),
            ),
          ),
          Expanded(child: _tab == 0 ? _buildAddTab() : _buildManageTab()),
        ],
      ),
    );
  }

  Widget _buildAddTab() {
    if (widget.universityId == null) {
      return const Padding(
        padding: EdgeInsets.all(24),
        child: Center(
          child: Text(
            'Set your university on the Profile tab before listing an item.',
            textAlign: TextAlign.center,
          ),
        ),
      );
    }
    return _DraftForm(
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
      onSubmit: (draft) async {
        await widget.onCreate(draft);
        if (!mounted) return;
        setState(() {
          _formNonce++;
          _tab = 1;
          _myListings = _loadMyListings();
        });
      },
    );
  }

  Widget _buildManageTab() {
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
                'You have no listings yet. Use "New listing" to publish one.',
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
                        : Image.network(
                            listing.photoUrl!,
                            fit: BoxFit.cover,
                            errorBuilder: (_, _, _) => Container(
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
