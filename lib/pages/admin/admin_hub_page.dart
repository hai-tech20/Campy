import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../services/vendor_service.dart';
import '../../widgets/cached_image.dart';
import '../vendor/admin_ads_page.dart';

const _orange = Color(0xFFF36B21);
const _navy = Color(0xFF172746);
const _teal = Color(0xFF2E8E86);

/// Campy admin hub: verify members and vendors, and watch the platform.
///
/// Everything here is served by security-definer RPCs in
/// `supabase/admin_platform_migration.sql` and `commerce_notifications_migration.sql`.
/// A non-admin who opens this screen simply gets errors, never data.
class AdminHubPage extends StatefulWidget {
  const AdminHubPage({super.key, required this.client});

  final SupabaseClient client;

  @override
  State<AdminHubPage> createState() => _AdminHubPageState();
}

class _AdminHubPageState extends State<AdminHubPage>
    with SingleTickerProviderStateMixin {
  late final VendorService _vendor = VendorService(client: widget.client);
  late final TabController _tabs = TabController(length: 4, vsync: this);

  final _searchController = TextEditingController();
  final _broadcastTitleController = TextEditingController();
  final _broadcastBodyController = TextEditingController();

  List<Map<String, dynamic>> _members = const [];
  Map<String, dynamic> _stats = const {};
  List<Map<String, dynamic>> _broadcasts = const [];
  bool _loadingMembers = true;
  bool _loadingStats = true;
  bool _loadingBroadcasts = true;
  String? _membersError;
  String? _statsError;
  String? _broadcastsError;
  String? _busyId;
  bool _sending = false;
  String _audience = 'all';

  @override
  void initState() {
    super.initState();
    _loadMembers();
    _loadStats();
    _loadBroadcasts();
  }

  @override
  void dispose() {
    _tabs.dispose();
    _searchController.dispose();
    _broadcastTitleController.dispose();
    _broadcastBodyController.dispose();
    super.dispose();
  }

  Future<void> _loadMembers() async {
    setState(() {
      _loadingMembers = true;
      _membersError = null;
    });
    try {
      final query = _searchController.text.trim();
      final rows = await _vendor.adminSearchProfiles(
        query: query.isEmpty ? null : query,
      );
      if (!mounted) return;
      setState(() {
        _members = rows;
        _loadingMembers = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _membersError = 'Could not load members.\n$error';
        _loadingMembers = false;
      });
    }
  }

  Future<void> _loadStats() async {
    setState(() {
      _loadingStats = true;
      _statsError = null;
    });
    try {
      final stats = await _vendor.adminPlatformStats();
      if (!mounted) return;
      setState(() {
        _stats = stats;
        _loadingStats = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _statsError = 'Could not load analytics.\n$error';
        _loadingStats = false;
      });
    }
  }

  /// Recent campy_announcement rows, newest first. Served by
  /// `admin_list_broadcasts` in `community_social_migration.sql`.
  Future<void> _loadBroadcasts() async {
    setState(() {
      _loadingBroadcasts = true;
      _broadcastsError = null;
    });
    try {
      final rows = await widget.client.rpc(
        'admin_list_broadcasts',
        params: {'p_limit': 50},
      );
      if (!mounted) return;
      final list = (rows as List<dynamic>)
          .map((row) => Map<String, dynamic>.from(row as Map))
          .toList();
      setState(() {
        _broadcasts = list;
        _loadingBroadcasts = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _broadcastsError = 'Could not load announcements.\n$error';
        _loadingBroadcasts = false;
      });
    }
  }

  /// Sends a campy_announcement to the selected audience via `admin_broadcast`.
  /// The RPC returns how many members it reached.
  Future<void> _sendAnnouncement() async {
    final title = _broadcastTitleController.text.trim();
    if (title.isEmpty) {
      _notify('Give the announcement a title first.');
      return;
    }
    setState(() => _sending = true);
    try {
      final result = await widget.client.rpc(
        'admin_broadcast',
        params: {
          'p_title': title,
          'p_body': _broadcastBodyController.text.trim(),
          'p_audience': _audience,
        },
      );
      if (!mounted) return;
      final count = (result as num?)?.toInt() ?? 0;
      _notify('Sent to $count member${count == 1 ? '' : 's'}.');
      _broadcastTitleController.clear();
      _broadcastBodyController.clear();
      await _loadBroadcasts();
    } on PostgrestException catch (error) {
      if (!mounted) return;
      _notify('Could not send: ${error.message}');
    } catch (error) {
      if (!mounted) return;
      _notify('Could not send: $error');
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  void _notify(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _setVerified(
    Map<String, dynamic> member, {
    required bool verified,
  }) async {
    final id = member['id'] as String?;
    if (id == null) return;
    setState(() => _busyId = id);
    try {
      await _vendor.setTrustFlags(
        userId: id,
        verified: verified,
        systemAccount: member['is_system_account'] as bool? ?? false,
      );
      if (!mounted) return;
      _notify(verified ? 'Verified. Badge is now live.' : 'Verification removed.');
      await _loadMembers();
    } catch (error) {
      if (!mounted) return;
      _notify('Action failed: $error');
    } finally {
      if (mounted) setState(() => _busyId = null);
    }
  }

  /// Marks (or unmarks) a member as the official Campy channel account. The
  /// app's "Campy official" channel opens on the profile with
  /// `is_system_account = true`, so this is what turns that channel on.
  Future<void> _setOfficial(
    Map<String, dynamic> member, {
    required bool official,
  }) async {
    final id = member['id'] as String?;
    if (id == null) return;
    setState(() => _busyId = id);
    try {
      await _vendor.setTrustFlags(
        userId: id,
        // The official account must also be verified to send official messages.
        verified: official || (member['is_verified'] as bool? ?? false),
        systemAccount: official,
      );
      if (!mounted) return;
      _notify(
        official
            ? 'This member is now the official Campy channel.'
            : 'Official status removed.',
      );
      await _loadMembers();
    } catch (error) {
      if (!mounted) return;
      _notify('Action failed: $error');
    } finally {
      if (mounted) setState(() => _busyId = null);
    }
  }

  Future<void> _setShopStatus(
    Map<String, dynamic> member,
    String status,
  ) async {
    final shopId = member['shop_id'] as String?;
    if (shopId == null) return;
    setState(() => _busyId = member['id'] as String?);
    try {
      await _vendor.adminSetShopStatus(shopId, status);
      if (!mounted) return;
      _notify('Shop status set to $status.');
      await _loadMembers();
    } catch (error) {
      if (!mounted) return;
      _notify('Action failed: $error');
    } finally {
      if (mounted) setState(() => _busyId = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: _navy,
        foregroundColor: Colors.white,
        title: const Text('Campy admin'),
        bottom: TabBar(
          controller: _tabs,
          indicatorColor: _orange,
          labelColor: Colors.white,
          unselectedLabelColor: Colors.white70,
          tabs: const [
            Tab(text: 'Members'),
            Tab(text: 'Ads'),
            Tab(text: 'Platform'),
            Tab(text: 'Broadcast'),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            onPressed: () {
              _loadMembers();
              _loadStats();
              _loadBroadcasts();
            },
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: TabBarView(
        controller: _tabs,
        children: [_membersTab(), _adsTab(), _platformTab(), _broadcastTab()],
      ),
    );
  }

  // --- Ads tab ------------------------------------------------------------

  /// Promotions vendors send for review. The queue is rendered inline so admins
  /// see and approve submissions without leaving the hub.
  Widget _adsTab() => AdminAdsPage(client: widget.client, embedded: true);

  // --- Members tab --------------------------------------------------------

  Widget _membersTab() {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          child: TextField(
            controller: _searchController,
            textInputAction: TextInputAction.search,
            onSubmitted: (_) => _loadMembers(),
            decoration: InputDecoration(
              hintText: 'Search a member or shop by name',
              prefixIcon: const Icon(Icons.search),
              suffixIcon: IconButton(
                tooltip: 'Search',
                icon: const Icon(Icons.arrow_forward),
                onPressed: _loadMembers,
              ),
            ),
          ),
        ),
        Expanded(child: _membersBody()),
      ],
    );
  }

  Widget _membersBody() {
    if (_loadingMembers) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_membersError != null) {
      return _errorState(_membersError!);
    }
    if (_members.isEmpty) {
      return _emptyState('No members found', 'Try a different name.');
    }
    return RefreshIndicator(
      onRefresh: _loadMembers,
      child: ListView.builder(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        itemCount: _members.length,
        itemBuilder: (context, index) => _memberCard(_members[index]),
      ),
    );
  }

  Widget _memberCard(Map<String, dynamic> member) {
    final theme = Theme.of(context);
    final id = member['id'] as String?;
    final name = member['name'] as String? ?? 'Campus member';
    final photo = member['photo_url'] as String?;
    final university = member['university_name'] as String?;
    final verified = member['is_verified'] as bool? ?? false;
    final official = member['is_system_account'] as bool? ?? false;
    final listingCount = (member['listing_count'] as num?)?.toInt() ?? 0;
    final soldCount = (member['sold_count'] as num?)?.toInt() ?? 0;
    final shopId = member['shop_id'] as String?;
    final shopName = member['shop_name'] as String?;
    final shopStatus = member['shop_status'] as String?;
    final busy = _busyId != null && _busyId == id;

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                CircleAvatar(
                  radius: 22,
                  backgroundColor: _orange.withValues(alpha: 0.12),
                  backgroundImage: photo == null
                      ? null
                      : campyImageProvider(photo),
                  child: photo == null
                      ? const Icon(Icons.person_rounded, color: _orange)
                      : null,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              name,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontWeight: FontWeight.w900,
                                fontSize: 16,
                              ),
                            ),
                          ),
                          if (verified) ...[
                            const SizedBox(width: 5),
                            const Icon(
                              Icons.verified_rounded,
                              size: 17,
                              color: _teal,
                            ),
                          ],
                        ],
                      ),
                      if (university != null && university.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(university, style: theme.textTheme.bodySmall),
                      ],
                      const SizedBox(height: 4),
                      Text(
                        '$listingCount listings · $soldCount sold',
                        style: theme.textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
                if (official)
                  const Padding(
                    padding: EdgeInsets.only(left: 6),
                    child: Chip(
                      label: Text('Official', style: TextStyle(fontSize: 11)),
                      visualDensity: VisualDensity.compact,
                      side: BorderSide.none,
                      backgroundColor: Color(0xFFFFECDD),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: verified
                      ? OutlinedButton.icon(
                          onPressed: busy
                              ? null
                              : () => _setVerified(member, verified: false),
                          icon: const Icon(Icons.remove_circle_outline),
                          label: const Text('Unverify'),
                        )
                      : FilledButton.icon(
                          onPressed: busy
                              ? null
                              : () => _setVerified(member, verified: true),
                          icon: const Icon(Icons.verified_outlined),
                          label: const Text('Verify'),
                        ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: official
                      ? OutlinedButton.icon(
                          onPressed: busy
                              ? null
                              : () => _setOfficial(member, official: false),
                          icon: const Icon(Icons.shield_outlined),
                          label: const Text('Official off'),
                        )
                      : TextButton.icon(
                          onPressed: busy
                              ? null
                              : () => _setOfficial(member, official: true),
                          icon: const Icon(Icons.shield_moon_outlined),
                          label: const Text('Make official'),
                        ),
                ),
              ],
            ),
            if (shopId != null && (shopName ?? '').isNotEmpty) ...[
              const Divider(height: 24),
              Row(
                children: [
                  const Icon(Icons.storefront_outlined, size: 18, color: _teal),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          shopName!,
                          style: const TextStyle(fontWeight: FontWeight.w800),
                        ),
                        Text(
                          'Shop: ${_shopStatusLabel(shopStatus)}',
                          style: theme.textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                  if (shopStatus != 'verified')
                    TextButton(
                      onPressed: busy
                          ? null
                          : () => _setShopStatus(member, 'verified'),
                      child: const Text('Verify shop'),
                    )
                  else
                    TextButton(
                      onPressed: busy
                          ? null
                          : () => _setShopStatus(member, 'suspended'),
                      child: const Text('Suspend'),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  // --- Platform tab -------------------------------------------------------

  Widget _platformTab() {
    if (_loadingStats) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_statsError != null) {
      return _errorState(_statsError!);
    }
    final members = _map(_stats['members']);
    final shops = _map(_stats['shops']);
    final listings = _map(_stats['listings']);
    final orders = _map(_stats['orders']);
    final perSeller = _map(_stats['per_seller']);
    final wanted = _map(_stats['wanted']);
    final reviews = _map(_stats['reviews']);

    return RefreshIndicator(
      onRefresh: _loadStats,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
        children: [
          _sectionTitle('Members'),
          _grid([
            _statCard('${_int(members['total'])}', 'Total users'),
            _statCard('${_int(members['verified'])}', 'Verified users'),
            _statCard('${_int(members['joined_7d'])}', 'Joined (7 days)'),
            _statCard('${_int(members['joined_30d'])}', 'Joined (30 days)'),
          ]),
          _sectionTitle('Products'),
          _grid([
            _statCard('${_int(listings['active'])}', 'Products available'),
            _statCard('${_int(listings['available_units'])}', 'Units in stock'),
            _statCard('${_int(listings['sold'])}', 'Products sold'),
            _statCard('${_int(listings['deleted'])}', 'Removed'),
          ]),
          _sectionTitle('Orders'),
          _grid([
            _statCard('${_int(orders['pending'])}', 'Pending'),
            _statCard('${_int(orders['accepted'])}', 'Accepted'),
            _statCard('${_int(orders['completed'])}', 'Completed'),
            _statCard('${_int(orders['sold_units'])}', 'Units sold'),
            _statCard('${_int(orders['rejected'])}', 'Rejected'),
            _statCard('${_int(orders['cancelled'])}', 'Cancelled'),
          ]),
          _sectionTitle('Seller spread (min / max per seller)'),
          _grid([
            _statCard('${_int(perSeller['min_sold'])}', 'Min products sold'),
            _statCard('${_int(perSeller['max_sold'])}', 'Max products sold'),
            _statCard('${_int(perSeller['min_available'])}', 'Min available'),
            _statCard('${_int(perSeller['max_available'])}', 'Max available'),
          ]),
          _sectionTitle('Marketplace'),
          _grid([
            _statCard('${_int(shops['total'])}', 'Shops'),
            _statCard('${_int(wanted['open'])}', 'Open wanted posts'),
            _statCard('${_int(wanted['total'])}', 'Total wanted posts'),
            _statCard('${_int(reviews['total'])}', 'Reviews'),
            _statCard(_num(reviews['average']), 'Average rating'),
          ]),
        ],
      ),
    );
  }

  Widget _sectionTitle(String title) => Padding(
    padding: const EdgeInsets.only(top: 8, bottom: 10),
    child: Text(
      title,
      style: const TextStyle(
        fontWeight: FontWeight.w900,
        fontSize: 16,
        color: _navy,
      ),
    ),
  );

  Widget _grid(List<Widget> cards) => Wrap(
    spacing: 12,
    runSpacing: 12,
    children: cards,
  );

  Widget _statCard(String value, String label) {
    final theme = Theme.of(context);
    return Container(
      width: 160,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: theme.colorScheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            value,
            style: theme.textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.w900,
              color: _orange,
            ),
          ),
          const SizedBox(height: 4),
          Text(label, style: theme.textTheme.bodySmall),
        ],
      ),
    );
  }

  // --- Broadcast tab ------------------------------------------------------

  /// Compose a Campy announcement and read recent ones back. Served by
  /// `admin_broadcast` / `admin_list_broadcasts` in
  /// `community_social_migration.sql`; both are admin-only.
  Widget _broadcastTab() {
    return RefreshIndicator(
      onRefresh: _loadBroadcasts,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
        children: [
          _sectionTitle('Compose announcement'),
          TextField(
            controller: _broadcastTitleController,
            textInputAction: TextInputAction.next,
            maxLength: 160,
            decoration: const InputDecoration(
              labelText: 'Title',
              hintText: 'e.g. Campus market is live',
              prefixIcon: Icon(Icons.campaign_outlined),
            ),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _broadcastBodyController,
            minLines: 3,
            maxLines: 6,
            maxLength: 1000,
            decoration: const InputDecoration(
              labelText: 'Message',
              hintText: 'Write what every member should know',
              alignLabelWithHint: true,
            ),
          ),
          const SizedBox(height: 8),
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(
                value: 'all',
                label: Text('Everyone'),
                icon: Icon(Icons.public),
              ),
              ButtonSegment(
                value: 'vendors',
                label: Text('Vendors'),
                icon: Icon(Icons.storefront_outlined),
              ),
              ButtonSegment(
                value: 'university',
                label: Text('My university'),
                icon: Icon(Icons.school_outlined),
              ),
            ],
            selected: {_audience},
            onSelectionChanged: _sending
                ? null
                : (value) => setState(() => _audience = value.first),
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: _sending ? null : _sendAnnouncement,
            style: FilledButton.styleFrom(backgroundColor: _orange),
            icon: _sending
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Icon(Icons.send_rounded),
            label: Text(_sending ? 'Sending…' : 'Send announcement'),
          ),
          const Divider(height: 40),
          Row(
            children: [
              Expanded(child: _sectionTitle('Recent announcements')),
              IconButton(
                tooltip: 'Refresh',
                onPressed: _loadingBroadcasts ? null : _loadBroadcasts,
                icon: const Icon(Icons.refresh),
              ),
            ],
          ),
          _broadcastsBody(),
        ],
      ),
    );
  }

  Widget _broadcastsBody() {
    if (_loadingBroadcasts) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 32),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    if (_broadcastsError != null) {
      return _errorState(_broadcastsError!);
    }
    if (_broadcasts.isEmpty) {
      return _emptyState(
        'No announcements yet',
        'Announcements you send will show up here.',
      );
    }
    return Column(
      children: [
        for (final broadcast in _broadcasts) _broadcastCard(broadcast),
      ],
    );
  }

  Widget _broadcastCard(Map<String, dynamic> broadcast) {
    final theme = Theme.of(context);
    final title = broadcast['title'] as String? ?? 'Announcement';
    final body = broadcast['body'] as String? ?? '';
    final createdAt = broadcast['created_at'] as String?;
    final audience = _audienceLabel(_map(broadcast['data'])['audience'] as String?);

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Text(
                    title,
                    style: const TextStyle(
                      fontWeight: FontWeight.w900,
                      fontSize: 15,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Chip(
                  label: Text(audience, style: const TextStyle(fontSize: 11)),
                  visualDensity: VisualDensity.compact,
                  side: BorderSide.none,
                  backgroundColor: const Color(0xFFFFECDD),
                ),
              ],
            ),
            if (body.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(body, style: theme.textTheme.bodyMedium),
            ],
            const SizedBox(height: 8),
            Row(
              children: [
                const Icon(Icons.schedule, size: 14, color: _teal),
                const SizedBox(width: 4),
                Text(_broadcastTime(createdAt), style: theme.textTheme.bodySmall),
              ],
            ),
          ],
        ),
      ),
    );
  }

  String _audienceLabel(String? audience) {
    switch (audience) {
      case 'vendors':
        return 'Vendors';
      case 'university':
        return 'My university';
      default:
        return 'Everyone';
    }
  }

  String _broadcastTime(String? iso) {
    if (iso == null) return '';
    final parsed = DateTime.tryParse(iso);
    if (parsed == null) return '';
    final diff = DateTime.now().difference(parsed.toLocal());
    if (diff.inMinutes < 1) return 'Just now';
    if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
    if (diff.inHours < 24) return '${diff.inHours}h ago';
    if (diff.inDays < 7) return '${diff.inDays}d ago';
    if (diff.inDays < 30) return '${(diff.inDays / 7).floor()}w ago';
    if (diff.inDays < 365) return '${(diff.inDays / 30).floor()}mo ago';
    return '${(diff.inDays / 365).floor()}y ago';
  }

  // --- Shared helpers -----------------------------------------------------

  Widget _errorState(String message) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Text(message, textAlign: TextAlign.center),
    ),
  );

  Widget _emptyState(String title, String message) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.group_outlined, size: 56, color: _teal),
            const SizedBox(height: 16),
            Text(
              title,
              style: theme.textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.w900,
                color: _navy,
              ),
            ),
            const SizedBox(height: 8),
            Text(message, textAlign: TextAlign.center),
          ],
        ),
      ),
    );
  }

  String _shopStatusLabel(String? status) {
    switch (status) {
      case 'verified':
        return 'Verified';
      case 'pending':
        return 'Pending review';
      case 'suspended':
        return 'Suspended';
      default:
        return 'Unverified';
    }
  }

  static Map<String, dynamic> _map(Object? value) =>
      value is Map ? value.cast<String, dynamic>() : const {};

  static int _int(Object? value) => (value as num?)?.toInt() ?? 0;

  static String _num(Object? value) {
    if (value is num) {
      final rounded = value.toDouble();
      return rounded == rounded.roundToDouble()
          ? rounded.toInt().toString()
          : rounded.toStringAsFixed(2);
    }
    return '0';
  }
}
