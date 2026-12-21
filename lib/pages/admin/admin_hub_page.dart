import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../services/vendor_service.dart';
import '../../widgets/cached_image.dart';
import '../vendor/admin_ads_page.dart';

const _orange = Color(0xFFF36B21);
const _navy = Color(0xFF172746);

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
  Map<String, dynamic> _revenueStats = const {};
  List<Map<String, dynamic>> _pendingPlatformPayouts = const [];
  List<Map<String, dynamic>> _broadcasts = const [];
  bool _loadingMembers = true;
  bool _loadingStats = true;
  bool _loadingRevenue = true;
  bool _loadingBroadcasts = true;
  String? _membersError;
  String? _statsError;
  String? _revenueError;
  String? _broadcastsError;
  String? _busyId;
  String? _checkingPayoutId;
  bool _sending = false;
  bool _platformBusy = false;
  String _audience = 'all';

  @override
  void initState() {
    super.initState();
    _loadMembers();
    _loadStats();
    _loadRevenue();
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

  Future<void> _loadRevenue() async {
    setState(() {
      _loadingRevenue = true;
      _revenueError = null;
    });
    try {
      final result = await Future.wait([
        _vendor.adminPlatformRevenueStats(),
        _vendor.adminPendingPlatformPayouts(),
      ]);
      if (!mounted) return;
      setState(() {
        _revenueStats = result[0] as Map<String, dynamic>;
        _pendingPlatformPayouts = result[1] as List<Map<String, dynamic>>;
        _loadingRevenue = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _revenueError =
            'Could not load platform revenue. Refresh to try again.';
        _loadingRevenue = false;
      });
    }
  }

  Future<void> _refreshPlatform() async {
    await Future.wait([_loadStats(), _loadRevenue()]);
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
      _notify(
        verified ? 'Verified. Badge is now live.' : 'Verification removed.',
      );
      await _loadMembers();
    } catch (error) {
      if (!mounted) return;
      _notify('Action failed: $error');
    } finally {
      if (mounted) setState(() => _busyId = null);
    }
  }

  Future<void> _messageMember(Map<String, dynamic> member) async {
    final id = member['id'] as String?;
    if (id == null) return;
    final controller = TextEditingController();
    final body = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('Message ${member['name'] as String? ?? 'member'}'),
        content: TextField(
          controller: controller,
          autofocus: true,
          minLines: 3,
          maxLines: 7,
          maxLength: 5000,
          decoration: const InputDecoration(
            hintText: 'Write a message from Campy Support',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.of(dialogContext).pop(controller.text.trim()),
            child: const Text('Send'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (body == null || body.isEmpty) return;

    setState(() => _busyId = id);
    try {
      await _vendor.adminMessageMember(recipientId: id, body: body);
      if (!mounted) return;
      _notify('Message sent from Campy Support.');
    } catch (error) {
      if (!mounted) return;
      _notify('Could not send message: $error');
    } finally {
      if (mounted) setState(() => _busyId = null);
    }
  }

  Future<void> _rejectShop(Map<String, dynamic> member) async {
    await _setShopStatus(member, 'rejected');
    final ownerId = member['id'] as String?;
    if (ownerId == null) return;
    try {
      await _vendor.adminMessageMember(
        recipientId: ownerId,
        body:
            'Your shop verification request was not approved this time. Please continue using your Campy wallet and transacting responsibly on Campy. This activity can increase your chances of being verified in the future.',
      );
    } catch (_) {
      // The shop status remains rejected even if the direct message fails.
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
              _loadRevenue();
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
                              color: Color(0xFF16A34A),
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
                  Padding(
                    padding: const EdgeInsets.only(left: 6),
                    child: Chip(
                      label: Text(
                        'Campy Support',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: theme.colorScheme.onSecondaryContainer,
                          fontSize: 11,
                        ),
                      ),
                      visualDensity: VisualDensity.compact,
                      side: BorderSide.none,
                      backgroundColor: theme.colorScheme.secondaryContainer,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: official
                      ? OutlinedButton.icon(
                          onPressed: null,
                          icon: Icon(Icons.verified_rounded),
                          label: Text('Verified'),
                        )
                      : verified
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
                  child: OutlinedButton.icon(
                    onPressed: busy || official
                        ? null
                        : () => _messageMember(member),
                    icon: const Icon(Icons.chat_bubble_outline_rounded),
                    label: const Text('Message'),
                  ),
                ),
              ],
            ),
            if (shopId != null && (shopName ?? '').isNotEmpty) ...[
              const Divider(height: 24),
              Row(
                children: [
                  Icon(
                    Icons.storefront_outlined,
                    size: 18,
                    color: theme.colorScheme.primary,
                  ),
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
                  if (shopStatus == 'pending')
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        TextButton(
                          onPressed: busy
                              ? null
                              : () => _setShopStatus(member, 'verified'),
                          child: const Text('Verify shop'),
                        ),
                        TextButton(
                          onPressed: busy ? null : () => _rejectShop(member),
                          style: TextButton.styleFrom(
                            foregroundColor: Colors.red,
                          ),
                          child: const Text('Reject'),
                        ),
                      ],
                    )
                  else if (shopStatus == 'verified')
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
    final members = _map(_stats['members']);
    final shops = _map(_stats['shops']);
    final listings = _map(_stats['listings']);
    final orders = _map(_stats['orders']);
    final perSeller = _map(_stats['per_seller']);
    final wanted = _map(_stats['wanted']);
    final reviews = _map(_stats['reviews']);

    return RefreshIndicator(
      onRefresh: _refreshPlatform,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
        children: [
          _platformRevenueSection(),
          if (_loadingStats)
            const Padding(
              padding: EdgeInsets.all(24),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (_statsError != null)
            _errorState(_statsError!)
          else ...[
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
              _statCard(
                '${_int(listings['available_units'])}',
                'Units in stock',
              ),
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
        ],
      ),
    );
  }

  Widget _platformRevenueSection() {
    final theme = Theme.of(context);
    if (_loadingRevenue) {
      return const Card(
        child: Padding(
          padding: EdgeInsets.all(20),
          child: Center(child: CircularProgressIndicator()),
        ),
      );
    }
    if (_revenueError != null) {
      return Card(
        child: ListTile(
          title: Text(_revenueError!),
          trailing: IconButton(
            tooltip: 'Retry',
            onPressed: _loadRevenue,
            icon: const Icon(Icons.refresh),
          ),
        ),
      );
    }

    final available = _int(_revenueStats['available_ugx']);
    final total = _int(_revenueStats['total_revenue_ugx']);
    final rawDaily = _revenueStats['daily'];
    final daily = rawDaily is List
        ? rawDaily.map((point) => _map(point)).toList()
        : const <Map<String, dynamic>>[];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _sectionTitle('Platform revenue'),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _platformUgx(available),
                  style: theme.textTheme.headlineSmall?.copyWith(
                    color: theme.colorScheme.primary,
                    fontSize: 26,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                const Text('Available to the platform'),
                const SizedBox(height: 8),
                Text('Total revenue earned: ${_platformUgx(total)}'),
                const SizedBox(height: 6),
                const Text('Daily revenue · last 14 days'),
                const SizedBox(height: 12),
                _RevenueChart(points: daily),
                const SizedBox(height: 14),
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  children: [
                    FilledButton.icon(
                      onPressed: _platformBusy || available < 500
                          ? null
                          : _startPlatformPayout,
                      icon: const Icon(Icons.account_balance_outlined),
                      label: const Text('Withdraw revenue'),
                      style: FilledButton.styleFrom(backgroundColor: _orange),
                    ),
                    OutlinedButton.icon(
                      onPressed: _platformBusy || available < 1
                          ? null
                          : _sendPlatformFunds,
                      icon: const Icon(Icons.send_rounded),
                      label: const Text('Send to Campy wallet'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        if (_pendingPlatformPayouts.isNotEmpty) ...[
          _sectionTitle('Payouts processing'),
          for (final payout in _pendingPlatformPayouts)
            Card(
              child: ListTile(
                title: Text(
                  '${_platformUgx(_int(payout['amount_ugx']))} to ${payout['phone'] ?? 'mobile money'}',
                ),
                subtitle: Text(
                  '${payout['network'] ?? 'Mobile money'} · ${payout['external_reference'] ?? ''}',
                ),
                trailing: IconButton(
                  tooltip: 'Check payout status',
                  onPressed: _checkingPayoutId == payout['id']
                      ? null
                      : () => _checkPlatformPayout(payout),
                  icon: _checkingPayoutId == payout['id']
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.refresh_rounded),
                ),
              ),
            ),
        ],
      ],
    );
  }

  Future<void> _startPlatformPayout() async {
    final available = _int(_revenueStats['available_ugx']);
    final input = await showDialog<_PlatformPayoutInput>(
      context: context,
      builder: (_) => _PlatformPayoutDialog(availableUgx: available),
    );
    if (input == null || !mounted) return;
    setState(() => _platformBusy = true);
    try {
      final result = await _vendor.adminPlatformPayout(
        amountUgx: input.amountUgx,
        phone: input.phone,
        network: input.network,
      );
      if (!mounted) return;
      final status = result['status'];
      _notify(
        status == 'SUCCEEDED'
            ? 'Platform payout completed.'
            : status == 'FAILED'
            ? 'Payout failed. The reserved revenue is available again.'
            : 'Payout is processing. Check its status before trying again.',
      );
      await _loadRevenue();
    } on PostgrestException catch (error) {
      if (!mounted) return;
      _notify(
        _friendlyAdminWalletError(
          error,
          fallback: 'Could not start the platform payout.',
        ),
      );
      await _loadRevenue();
    } catch (_) {
      if (!mounted) return;
      _notify(
        'Could not confirm the payout request. Check pending payouts before retrying.',
      );
      await _loadRevenue();
    } finally {
      if (mounted) setState(() => _platformBusy = false);
    }
  }

  Future<void> _checkPlatformPayout(Map<String, dynamic> payout) async {
    final id = payout['id']?.toString();
    final reference = payout['external_reference']?.toString();
    if (id == null || reference == null) return;
    setState(() => _checkingPayoutId = id);
    try {
      final status = await _vendor.checkPlatformPayoutStatus(reference);
      if (!mounted) return;
      _notify(
        status == 'SUCCEEDED'
            ? 'Platform payout completed.'
            : status == 'FAILED'
            ? 'Payout failed. The reserved revenue is available again.'
            : 'Payout is still processing. Do not retry it.',
      );
      await _loadRevenue();
    } catch (_) {
      if (!mounted) return;
      _notify('Could not check the payout status. Try again shortly.');
    } finally {
      if (mounted) setState(() => _checkingPayoutId = null);
    }
  }

  Future<void> _sendPlatformFunds() async {
    final available = _int(_revenueStats['available_ugx']);
    final input = await showDialog<_PlatformTransferInput>(
      context: context,
      builder: (_) => _PlatformTransferDialog(availableUgx: available),
    );
    if (input == null || !mounted) return;
    setState(() => _platformBusy = true);
    try {
      await _vendor.adminPlatformTransfer(
        accountNumber: input.accountNumber,
        amountUgx: input.amountUgx,
        note: input.note,
      );
      if (!mounted) return;
      _notify('Funds sent to the Campy wallet. No fee was charged.');
      await _loadRevenue();
    } on PostgrestException catch (error) {
      if (!mounted) return;
      _notify(
        _friendlyAdminWalletError(
          error,
          fallback: 'Could not send funds to that Campy wallet.',
        ),
      );
    } catch (_) {
      if (!mounted) return;
      _notify('Could not send funds to that Campy wallet.');
    } finally {
      if (mounted) setState(() => _platformBusy = false);
    }
  }

  Widget _sectionTitle(String title) => Padding(
    padding: const EdgeInsets.only(top: 8, bottom: 10),
    child: Text(
      title,
      style: Theme.of(context).textTheme.titleMedium?.copyWith(
        fontWeight: FontWeight.w900,
        color: Theme.of(context).colorScheme.onSurface,
      ),
    ),
  );

  Widget _grid(List<Widget> cards) =>
      Wrap(spacing: 12, runSpacing: 12, children: cards);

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
    final audience = _audienceLabel(
      _map(broadcast['data'])['audience'] as String?,
    );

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
                  label: Text(
                    audience,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.onSecondaryContainer,
                      fontSize: 11,
                    ),
                  ),
                  visualDensity: VisualDensity.compact,
                  side: BorderSide.none,
                  backgroundColor: theme.colorScheme.secondaryContainer,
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
                Icon(
                  Icons.schedule,
                  size: 14,
                  color: theme.colorScheme.primary,
                ),
                const SizedBox(width: 4),
                Text(
                  _broadcastTime(createdAt),
                  style: theme.textTheme.bodySmall,
                ),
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
            Icon(
              Icons.group_outlined,
              size: 56,
              color: theme.colorScheme.primary,
            ),
            const SizedBox(height: 16),
            Text(
              title,
              style: theme.textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.w900,
                color: theme.colorScheme.onSurface,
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

String _platformUgx(int value) {
  final digits = value.toString();
  final formatted = digits.replaceAllMapped(
    RegExp(r'\B(?=(\d{3})+(?!\d))'),
    (_) => ',',
  );
  return 'UGX $formatted';
}

String _friendlyAdminWalletError(
  PostgrestException error, {
  required String fallback,
}) {
  final message = error.message.toLowerCase();
  if (message.contains('balance is too low')) {
    return 'Platform revenue is not enough for that amount.';
  }
  if (message.contains('no campy account')) {
    return 'No Campy account matches that number.';
  }
  if (message.contains('withdraw between')) {
    return 'Enter an amount between UGX 5,000 and UGX 7,000,000.';
  }
  if (message.contains('mobile money number')) {
    return 'Enter a valid mobile money number.';
  }
  if (message.contains('choose mtn or airtel')) {
    return 'Choose MTN or Airtel.';
  }
  return fallback;
}

class _RevenueChart extends StatelessWidget {
  const _RevenueChart({required this.points});

  final List<Map<String, dynamic>> points;

  @override
  Widget build(BuildContext context) {
    final barColor = Theme.of(context).colorScheme.primary;
    final amounts = points
        .map((point) => (point['amount_ugx'] as num?)?.toDouble() ?? 0)
        .toList();
    final maxAmount = amounts.fold<double>(
      0,
      (maximum, amount) => amount > maximum ? amount : maximum,
    );
    if (points.isEmpty) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 14),
        child: Text('Revenue activity will appear here.'),
      );
    }

    return SizedBox(
      height: 110,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var index = 0; index < points.length; index++)
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2),
                child: Column(
                  children: [
                    Expanded(
                      child: Align(
                        alignment: Alignment.bottomCenter,
                        child: Container(
                          width: 12,
                          height: maxAmount == 0
                              ? 3.0
                              : (amounts[index] / maxAmount * 68)
                                    .clamp(3.0, 68.0)
                                    .toDouble(),
                          decoration: BoxDecoration(
                            color: barColor,
                            borderRadius: BorderRadius.circular(5),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 5),
                    Text(
                      (points[index]['day'] as String? ?? '').split('-').last,
                      style: const TextStyle(fontSize: 9),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _PlatformPayoutInput {
  const _PlatformPayoutInput({
    required this.amountUgx,
    required this.phone,
    required this.network,
  });

  final int amountUgx;
  final String phone;
  final String network;
}

class _PlatformPayoutDialog extends StatefulWidget {
  const _PlatformPayoutDialog({required this.availableUgx});

  final int availableUgx;

  @override
  State<_PlatformPayoutDialog> createState() => _PlatformPayoutDialogState();
}

class _PlatformPayoutDialogState extends State<_PlatformPayoutDialog> {
  final _formKey = GlobalKey<FormState>();
  final _amount = TextEditingController();
  final _phone = TextEditingController();
  String _network = 'MTN Mobile Money';

  @override
  void dispose() {
    _amount.dispose();
    _phone.dispose();
    super.dispose();
  }

  void _submit() {
    if (!_formKey.currentState!.validate()) return;
    Navigator.of(context).pop(
      _PlatformPayoutInput(
        amountUgx: int.parse(_amount.text.trim()),
        phone: _phone.text.trim(),
        network: _network,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Withdraw platform revenue'),
      content: Form(
        key: _formKey,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: Text('Available: ${_platformUgx(widget.availableUgx)}'),
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _amount,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'Amount (UGX)'),
                validator: (value) {
                  final amount = int.tryParse(value?.trim() ?? '');
                  if (amount == null || amount < 500 || amount > 7000000) {
                    return 'Enter UGX 500–7,000,000.';
                  }
                  if (amount > widget.availableUgx) {
                    return 'Amount exceeds available revenue.';
                  }
                  return null;
                },
              ),
              TextFormField(
                controller: _phone,
                keyboardType: TextInputType.phone,
                decoration: const InputDecoration(
                  labelText: 'Mobile money number',
                ),
                validator: (value) {
                  final digits = (value ?? '').replaceAll(RegExp(r'\D'), '');
                  return digits.length < 9 || digits.length > 12
                      ? 'Enter a valid mobile money number.'
                      : null;
                },
              ),
              DropdownButtonFormField<String>(
                initialValue: _network,
                decoration: const InputDecoration(labelText: 'Network'),
                items: const [
                  DropdownMenuItem(
                    value: 'MTN Mobile Money',
                    child: Text('MTN'),
                  ),
                  DropdownMenuItem(
                    value: 'Airtel Money',
                    child: Text('Airtel'),
                  ),
                ],
                onChanged: (value) {
                  if (value != null) setState(() => _network = value);
                },
              ),
              const SizedBox(height: 8),
              const Text(
                'Payouts are fee-free. Do not retry while a payout is processing.',
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: _submit, child: const Text('Withdraw')),
      ],
    );
  }
}

class _PlatformTransferInput {
  const _PlatformTransferInput({
    required this.accountNumber,
    required this.amountUgx,
    required this.note,
  });

  final String accountNumber;
  final int amountUgx;
  final String note;
}

class _PlatformTransferDialog extends StatefulWidget {
  const _PlatformTransferDialog({required this.availableUgx});

  final int availableUgx;

  @override
  State<_PlatformTransferDialog> createState() =>
      _PlatformTransferDialogState();
}

class _PlatformTransferDialogState extends State<_PlatformTransferDialog> {
  final _formKey = GlobalKey<FormState>();
  final _account = TextEditingController();
  final _amount = TextEditingController();
  final _note = TextEditingController();

  @override
  void dispose() {
    _account.dispose();
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  void _submit() {
    if (!_formKey.currentState!.validate()) return;
    Navigator.of(context).pop(
      _PlatformTransferInput(
        accountNumber: _account.text.trim(),
        amountUgx: int.parse(_amount.text.trim()),
        note: _note.text.trim(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Send to Campy wallet'),
      content: Form(
        key: _formKey,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: Text('Available: ${_platformUgx(widget.availableUgx)}'),
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _account,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Campy account number',
                ),
                validator: (value) {
                  final account = (value ?? '').trim();
                  return RegExp(r'^\d{6,14}$').hasMatch(account)
                      ? null
                      : 'Enter a valid Campy account number.';
                },
              ),
              TextFormField(
                controller: _amount,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'Amount (UGX)'),
                validator: (value) {
                  final amount = int.tryParse(value?.trim() ?? '');
                  if (amount == null || amount < 1) {
                    return 'Enter an amount greater than zero.';
                  }
                  if (amount > widget.availableUgx) {
                    return 'Amount exceeds available revenue.';
                  }
                  return null;
                },
              ),
              TextFormField(
                controller: _note,
                maxLength: 120,
                decoration: const InputDecoration(labelText: 'Note (optional)'),
              ),
              const SizedBox(height: 8),
              const Text('Campy admin transfers have no 3.5% fee.'),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: _submit, child: const Text('Send funds')),
      ],
    );
  }
}
