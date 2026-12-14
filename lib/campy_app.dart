import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:image_picker/image_picker.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'pages/forgot_password_page.dart';
import 'pages/register_page.dart';
import 'pages/vendor/business_hub_page.dart';
import 'services/ads_service.dart';
import 'services/places_service.dart';
import 'services/storage_service.dart';
import 'widgets/ad_surfaces.dart';
import 'widgets/app_install_prompt.dart';
import 'widgets/place_picker_page.dart';
import 'widgets/place_suggestion_field.dart';
import 'widgets/university_logo.dart';
import 'widgets/university_picker.dart';

const _orange = Color(0xFFF36B21);
const _navy = Color(0xFF172746);
const _teal = Color(0xFF2E8E86);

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
  final _categories = const ['All', 'Books', 'Tech', 'Room', 'Style', 'Food'];
  int _selectedTab = 0;
  String _selectedCategory = 'All';
  String _campusFilter = 'My campus';
  String _draftUniversityName = '';
  int _unreadMessages = 0;
  int _unreadNotifications = 0;
  StreamSubscription<AuthState>? _authSubscription;
  StreamSubscription<List<Map<String, dynamic>>>? _notificationSubscription;

  late final PlacesService _places = PlacesService(client: widget.client);
  String? _myUniversityId;
  String _myUniversityName = '';
  LatLng? _myUniversityCenter;
  bool _accountTypePrompting = false;
  String? _myPhotoPath;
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

  @override
  void initState() {
    super.initState();
    _universityDirectory = UniversityDirectory.load();
    final client = widget.client;
    final userId = client?.auth.currentUser?.id;
    if (client != null && userId != null) {
      _subscribeToNotifications(userId);
      unawaited(_loadListings());
      unawaited(_loadMyCampus());
      unawaited(_loadFeaturedAds());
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
          _listings.clear();
          _myUniversityId = null;
          _myUniversityName = '';
          _myUniversityCenter = null;
          _myPhotoPath = null;
          _myAccountType = null;
          _featuredAds = const [];
          _selectedTab = 0;
        });
      } else {
        _subscribeToNotifications(nextUserId);
        unawaited(_loadListings());
        unawaited(_loadMyCampus());
        unawaited(_loadFeaturedAds());
        unawaited(_maybePromptAccountType());
      }
    });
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
          .select('university_id,photo_url,account_type')
          .eq('id', user.id)
          .maybeSingle();
      final universityId = profile?['university_id'] as String?;
      final photoPath = profile?['photo_url'] as String?;
      final accountType = profile?['account_type'] as String?;
      if (universityId == null) {
        if (mounted) {
          setState(() {
            _myUniversityId = null;
            _myUniversityName = '';
            _myUniversityCenter = null;
            _myPhotoPath = photoPath;
            _myAccountType = accountType;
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
  Future<void> _loadFeaturedAds() async {
    final client = widget.client;
    if (client == null || client.auth.currentUser == null) return;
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
    if (client == null || client.auth.currentUser == null) return;
    try {
      final categories = await client.from('categories').select('id,name');
      final categoryNames = {
        for (final row in categories)
          row['id'] as String: row['name'] as String,
      };
      final rows = await client
          .from('listings')
          .select(
            'id,title,price,is_free,is_rent,item_condition,pickup_location,quantity_available,category_id,place_position,place_note,places(name),listing_photos(storage_path,sort_order)',
          )
          .eq('status', 'active')
          .gt('quantity_available', 0)
          .order('created_at', ascending: false);
      if (!mounted) return;
      setState(() {
        _listings
          ..clear()
          ..addAll(rows.map((row) => _listingFromRow(row, categoryNames)));
      });
    } on PostgrestException catch (error) {
      if (mounted) _showMessage(error.message);
    } catch (_) {
      if (mounted) _showMessage('Could not load listings. Pull to retry.');
    }
  }

  _Listing _listingFromRow(
    Map<String, dynamic> row,
    Map<String, String> categoryNames,
  ) {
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
    final client = widget.client;
    return _Listing(
      id: row['id'] as String,
      title: row['title'] as String? ?? '',
      category: categoryNames[categoryId] ?? 'Other',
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
    );
  }

  Future<void> _requestPurchase(_Listing listing, int quantity) async {
    final client = widget.client;
    if (client == null || client.auth.currentUser == null) {
      _showMessage('Sign in before placing an order.');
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
            'id,title,price,is_free,is_rent,item_condition,pickup_location,quantity_available,category_id,place_position,place_note,places(name),listing_photos(storage_path,sort_order)',
          )
          .eq('id', listingId)
          .maybeSingle();
      if (!mounted) return;
      if (row == null) {
        _showMessage('That listing is no longer available.');
        return;
      }
      final categories = await client.from('categories').select('id,name');
      final categoryNames = {
        for (final category in categories)
          category['id'] as String: category['name'] as String,
      };
      if (!mounted) return;
      _openPurchaseSheet(_listingFromRow(row, categoryNames));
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
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      builder: (context) => _DraftForm(
        title: 'List an item',
        fieldLabel: 'What are you selling?',
        submitLabel: 'Publish listing',
        showPickupLocation: true,
        showPlaceLocation: true,
        service: _places,
        universityId: _myUniversityId,
        universityName: _myUniversityName,
        universityCenter: _myUniversityCenter,
        onSubmit: _createListing,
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
          IconButton(
            tooltip: 'Notifications',
            onPressed: _openNotifications,
            icon: Badge(
              isLabelVisible: _unreadNotifications > 0,
              label: Text('$_unreadNotifications'),
              child: const Icon(Icons.notifications_none_rounded),
            ),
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
            if (listings.isEmpty)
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
                  : _changeProfilePhoto,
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
                    Container(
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
                ],
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Text(
                widget.client?.auth.currentUser?.email ?? 'Guest',
                style: const TextStyle(fontWeight: FontWeight.w900),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          widget.client?.auth.currentUser == null
              ? 'Sign in to set up your campus profile.'
              : 'Your campus marketplace account. Tap your photo to change it.',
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
    if (client == null || user == null) {
      _showMessage('Sign in to save your university.');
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
  });

  final _Listing listing;
  final bool isFavorite;
  final VoidCallback onTap;
  final VoidCallback onFavorite;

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
            AspectRatio(
              aspectRatio: 4 / 3,
              child: photos.isEmpty
                  ? Container(
                      color: theme.colorScheme.surfaceContainerHighest,
                      child: Icon(
                        Icons.image_outlined,
                        size: 34,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    )
                  : Stack(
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
                          child: Material(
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
                  labelText: 'Course you tutor',
                  hintText: 'e.g. BSc Computer Science',
                  prefixIcon: Icon(Icons.menu_book_outlined),
                  helperText:
                      'Students on the same course are notified when you post.',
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
            if (widget.showPickupLocation) ...[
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
                      if (widget.showPickupLocation && quantity < 1) {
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
                            content: Text('Add the course you are tutoring.'),
                          ),
                        );
                        return;
                      }
                      Navigator.pop(context);
                      widget.onSubmit(
                        _ListingDraft(
                          title: _titleController.text.trim(),
                          description: _descriptionController.text.trim(),
                          category: _category,
                          priceUgx: _priceType == 'Free' ? 0 : parsedPrice ?? 0,
                          isFree: _priceType == 'Free',
                          isNegotiable: _priceType == 'Flexible',
                          isRent: _priceType == 'Rent',
                          quantity: widget.showPickupLocation ? quantity : 1,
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
                  return const Center(child: CircularProgressIndicator());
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
                                  ? 'Campy Support'
                                  : notification['title'] as String? ?? 'Alert',
                              style: const TextStyle(fontWeight: FontWeight.w900),
                            ),
                          ),
                          if (isSupport)
                            const Icon(Icons.verified_rounded, color: _teal, size: 18),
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
