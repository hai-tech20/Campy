import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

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
  ThemeMode _themeMode = ThemeMode.light;

  void _toggleTheme() {
    setState(() {
      _themeMode = _themeMode == ThemeMode.light
          ? ThemeMode.dark
          : ThemeMode.light;
    });
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Campy',
    debugShowCheckedModeBanner: false,
    theme: _campyTheme(Brightness.light),
    darkTheme: _campyTheme(Brightness.dark),
    themeMode: _themeMode,
    home: CampyHome(onToggleTheme: _toggleTheme, client: widget.client),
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
  });

  final String id;
  final String title;
  final String category;
  final int priceUgx;
  final bool isFree;
  final int quantityAvailable;
  final String location;
  final String condition;

  String get priceLabel => isFree || priceUgx == 0
      ? 'Free'
      : 'UGX ${_formatUgx(priceUgx)}';
}

String _formatUgx(int value) => value.toString().replaceAllMapped(
  RegExp(r'\B(?=(\d{3})+(?!\d))'),
  (_) => ',',
);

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
  const CampyHome({super.key, required this.onToggleTheme, this.client});

  final VoidCallback onToggleTheme;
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

  @override
  void initState() {
    super.initState();
    _universityDirectory = UniversityDirectory.load();
    final userId = widget.client?.auth.currentUser?.id;
    if (userId != null) {
      _subscribeToNotifications(userId);
      unawaited(_loadListings());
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
        });
      } else {
        _subscribeToNotifications(nextUserId);
        unawaited(_loadListings());
      }
    });
  }

  @override
  void dispose() {
    _searchController.dispose();
    unawaited(_authSubscription?.cancel());
    unawaited(_notificationSubscription?.cancel());
    super.dispose();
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
            'id,title,price,is_free,item_condition,pickup_location,quantity_available,category_id',
          )
          .eq('status', 'active')
          .gt('quantity_available', 0)
          .order('created_at', ascending: false);
      if (!mounted) return;
      setState(() {
        _listings
          ..clear()
          ..addAll(
            rows.map((row) {
              final categoryId = row['category_id'] as String?;
              return _Listing(
                id: row['id'] as String,
                title: row['title'] as String? ?? '',
                category: categoryNames[categoryId] ?? 'Other',
                priceUgx: (row['price'] as num?)?.round() ?? 0,
                isFree: row['is_free'] as bool? ?? false,
                quantityAvailable:
                    row['quantity_available'] as int? ?? 1,
                location: row['pickup_location'] as String? ?? 'Campus pickup',
                condition: row['item_condition'] as String? ?? 'good',
              );
            }),
          );
      });
    } on PostgrestException catch (error) {
      if (mounted) _showMessage(error.message);
    } catch (_) {
      if (mounted) _showMessage('Could not load listings. Pull to retry.');
    }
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
      const categorySlugs = {
        'Books': 'textbooks',
        'Tech': 'electronics',
        'Room': 'furniture-room',
        'Style': 'clothing',
        'Food': 'food',
        'Services': 'other-services',
        'Other': 'other',
      };
      final category = await client
          .from('categories')
          .select('id')
          .eq('slug', categorySlugs[draft.category] ?? 'other')
          .maybeSingle();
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
        },
      );
      await _loadListings();
      if (mounted) _showMessage('Your listing is live.');
    } on PostgrestException catch (error) {
      if (mounted) _showMessage(error.message);
    } catch (_) {
      if (mounted) _showMessage('Could not publish the listing. Please try again.');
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
      builder: (context) => _NotificationInbox(client: client),
    );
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
        onSubmit: (_) => _showMessage('Wanted requests are not enabled yet.'),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final pages = [
      _buildHome(),
      _buildWanted(),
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
          IconButton(
            tooltip: dark ? 'Switch to light mode' : 'Switch to dark mode',
            onPressed: widget.onToggleTheme,
            icon: Icon(
              dark ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
            ),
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
            icon: Icon(Icons.campaign_outlined),
            selectedIcon: Icon(Icons.campaign_rounded),
            label: 'Wanted',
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
          const SizedBox(height: 18),
          _WelcomeBanner(onSell: _openSellForm),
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
                      childAspectRatio: columns == 2 ? 0.70 : 0.76,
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
            CircleAvatar(
              radius: 32,
              backgroundColor: Color(0xFFFFE5D2),
              foregroundColor: _navy,
              child: Icon(Icons.person_rounded, size: 32),
            ),
            SizedBox(width: 14),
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
              : 'Your campus marketplace account.',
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

class _ListingCard extends StatelessWidget {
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
  Widget build(BuildContext context) => Material(
    color: Theme.of(context).colorScheme.surface,
    borderRadius: BorderRadius.circular(8),
    child: ListTile(
      onTap: onTap,
      title: Text(listing.title),
      subtitle: Text(
        '${listing.category} · ${listing.location} · ${listing.quantityAvailable} available',
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            listing.priceLabel,
            style: const TextStyle(color: _orange, fontWeight: FontWeight.w900),
          ),
          IconButton(
            tooltip: isFavorite ? 'Remove from saved' : 'Save listing',
            onPressed: onFavorite,
            icon: Icon(
              isFavorite
                  ? Icons.favorite_rounded
                  : Icons.favorite_border_rounded,
            ),
          ),
        ],
      ),
    ),
  );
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

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 20, 20, 28),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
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
          child: const Text('Confirm order request'),
        ),
        const SizedBox(height: 8),
        Text(
          'The seller will be notified. Chat opens when they accept.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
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
}

class _DraftForm extends StatefulWidget {
  const _DraftForm({
    required this.title,
    required this.fieldLabel,
    required this.submitLabel,
    required this.showPickupLocation,
    required this.onSubmit,
  });

  final String title;
  final String fieldLabel;
  final String submitLabel;
  final bool showPickupLocation;
  final ValueChanged<_ListingDraft> onSubmit;

  @override
  State<_DraftForm> createState() => _DraftFormState();
}

class _DraftFormState extends State<_DraftForm> {
  final _titleController = TextEditingController();
  final _descriptionController = TextEditingController();
  final _priceController = TextEditingController();
  final _quantityController = TextEditingController(text: '1');
  final _pickupController = TextEditingController();
  String _category = 'Books';
  String _priceType = 'Price';
  String _condition = 'good';

  @override
  void dispose() {
    _titleController.dispose();
    _descriptionController.dispose();
    _priceController.dispose();
    _quantityController.dispose();
    _pickupController.dispose();
    super.dispose();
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
            OutlinedButton.icon(
              onPressed: null,
              icon: const Icon(Icons.add_a_photo_outlined),
              label: const Text('Photo uploads after setup'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _titleController,
              autofocus: true,
              decoration: InputDecoration(labelText: widget.fieldLabel),
            ),
            if (widget.showPickupLocation) ...[
              const SizedBox(height: 12),
              TextField(
                controller: _descriptionController,
                maxLines: 3,
                decoration: const InputDecoration(labelText: 'Description'),
              ),
            ],
            if (widget.showPickupLocation) ...[
              const SizedBox(height: 12),
              TextField(
                controller: _pickupController,
                decoration: const InputDecoration(
                  labelText: 'Pickup area or meeting point',
                  hintText: 'For example, the library entrance',
                  prefixIcon: Icon(Icons.place_outlined),
                ),
              ),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: () => ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text(
                        'Google Maps place search needs a restricted API key. You can enter a pickup area above for now.',
                      ),
                    ),
                  ),
                  icon: const Icon(Icons.map_outlined, size: 18),
                  label: const Text('Choose on map'),
                ),
              ),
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
            const SizedBox(height: 12),
            SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'Price', label: Text('Price')),
                ButtonSegment(value: 'Flexible', label: Text('Flexible')),
                ButtonSegment(value: 'Free', label: Text('Free')),
              ],
              selected: {_priceType},
              onSelectionChanged: (value) =>
                  setState(() => _priceType = value.first),
            ),
            if (_priceType != 'Free') ...[
              const SizedBox(height: 12),
              TextField(
                controller: _priceController,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Price in Ugandan shillings',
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
                      Navigator.pop(context);
                      widget.onSubmit(
                        _ListingDraft(
                          title: _titleController.text.trim(),
                          description: _descriptionController.text.trim(),
                          category: _category,
                          priceUgx: _priceType == 'Free' ? 0 : parsedPrice ?? 0,
                          isFree: _priceType == 'Free',
                          isNegotiable: _priceType == 'Flexible',
                          quantity: widget.showPickupLocation ? quantity : 1,
                          condition: _condition,
                          pickupLocation: _pickupController.text.trim(),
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
  const _NotificationInbox({required this.client});

  final SupabaseClient client;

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
        .select('id,kind,title,body,read_at,created_at,data,deal_id,conversation_id')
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
                          isSupport
                              ? Icons.campaign_rounded
                              : kind == 'new_message'
                              ? Icons.chat_bubble_outline_rounded
                              : Icons.notifications_active_outlined,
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
                      onTap: () => _markRead(notification),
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
  bool _isSignUp = false;
  bool _isBusy = false;

  @override
  void dispose() {
    _emailController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final email = _emailController.text.trim();
    final password = _passwordController.text;
    if (email.isEmpty || password.length < 6) return;
    setState(() => _isBusy = true);
    try {
      if (_isSignUp) {
        await widget.client.auth.signUp(email: email, password: password);
      } else {
        await widget.client.auth.signInWithPassword(
          email: email,
          password: password,
        );
      }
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
            _isSignUp ? 'Create your Campy account' : 'Sign in to Campy',
            style: Theme.of(context).textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.w900,
            ),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _emailController,
            keyboardType: TextInputType.emailAddress,
            decoration: const InputDecoration(labelText: 'Email'),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _passwordController,
            obscureText: true,
            decoration: const InputDecoration(labelText: 'Password'),
          ),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: _isBusy ? null : _submit,
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
            child: Text(_isBusy ? 'Please wait...' : _isSignUp ? 'Create account' : 'Sign in'),
          ),
          TextButton(
            onPressed: () => setState(() => _isSignUp = !_isSignUp),
            child: Text(
              _isSignUp ? 'Already have an account? Sign in' : 'New to Campy? Create account',
            ),
          ),
        ],
      ),
    );
  }
}
