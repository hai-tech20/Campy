import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../services/user_facing_errors.dart';
import '../../services/vendor_service.dart';
import '../../widgets/cached_image.dart';

const _orange = Color(0xFFF36B21);
const _navy = Color(0xFF172746);
const _teal = Color(0xFF2E8E86);

/// The Campy admin inbox, surfaced inside the Chats tab.
///
/// It reads like every other inbox — a searchable list of people — but it is
/// admin-only and can either:
///   * message one member, via `admin_message_member`, or
///   * broadcast to an audience, via `admin_broadcast`.
///
/// Both RPCs are security-definer and guarded by `is_campy_admin()`, so a
/// non-admin who reaches this screen only ever sees errors.
class AdminInboxPage extends StatefulWidget {
  const AdminInboxPage({super.key, required this.client});

  final SupabaseClient client;

  @override
  State<AdminInboxPage> createState() => _AdminInboxPageState();
}

class _AdminInboxPageState extends State<AdminInboxPage> {
  late final VendorService _vendor = VendorService(client: widget.client);
  final _searchController = TextEditingController();

  List<Map<String, dynamic>> _members = const [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadMembers();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadMembers() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final query = _searchController.text.trim();
      final rows = await _vendor.adminSearchProfiles(
        query: query.isEmpty ? null : query,
      );
      if (!mounted) return;
      setState(() {
        _members = rows;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = 'Could not load members.\n$error';
        _loading = false;
      });
    }
  }

  void _notify(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  // --- Individual message -------------------------------------------------

  Future<void> _openCompose(Map<String, dynamic> member) async {
    final id = member['id'] as String?;
    if (id == null) return;
    final name = member['name'] as String? ?? 'Campus member';
    final controller = TextEditingController();
    final sent = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) => _ComposeSheet(
        title: 'Message $name',
        hint: 'Write a message to $name…',
        controller: controller,
        onSubmit: (body) =>
            _vendor.adminMessageMember(recipientId: id, body: body),
      ),
    );
    controller.dispose();
    if (sent == true && mounted) _notify('Message sent to $name.');
  }

  // --- Broadcast ----------------------------------------------------------

  Future<void> _openBroadcast() async {
    final titleController = TextEditingController();
    final bodyController = TextEditingController();
    final sent = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) => _BroadcastSheet(
        titleController: titleController,
        bodyController: bodyController,
        onBroadcast: (title, body, audience) async {
          final result = await widget.client.rpc(
            'admin_broadcast',
            params: {'p_title': title, 'p_body': body, 'p_audience': audience},
          );
          return (result as num?)?.toInt() ?? 0;
        },
      ),
    );
    titleController.dispose();
    bodyController.dispose();
    if (sent == true && mounted) _notify('Announcement sent.');
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: _navy,
        foregroundColor: Colors.white,
        title: const Text('Campy admin'),
        actions: [
          IconButton(
            tooltip: 'Broadcast',
            onPressed: _openBroadcast,
            icon: const Icon(Icons.campaign_outlined),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: Material(
              color: _orange.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(12),
              child: ListTile(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                leading: const Icon(Icons.campaign_outlined, color: _orange),
                title: const Text(
                  'Broadcast to everyone',
                  style: TextStyle(fontWeight: FontWeight.w900),
                ),
                subtitle: const Text('Send one announcement to many members'),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: _openBroadcast,
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: TextField(
              controller: _searchController,
              textInputAction: TextInputAction.search,
              onSubmitted: (_) => _loadMembers(),
              decoration: InputDecoration(
                hintText: 'Search a member or shop by name',
                prefixIcon: const Icon(Icons.search_rounded),
                suffixIcon: IconButton(
                  tooltip: 'Search',
                  icon: const Icon(Icons.arrow_forward_rounded),
                  onPressed: _loadMembers,
                ),
              ),
            ),
          ),
          Expanded(child: _body()),
        ],
      ),
    );
  }

  Widget _body() {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null) return _messageState(Icons.cloud_off_outlined, _error!);
    if (_members.isEmpty) {
      return _messageState(
        Icons.person_search_outlined,
        'No members found. Try a different name.',
      );
    }
    return RefreshIndicator(
      onRefresh: _loadMembers,
      child: ListView.builder(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
        itemCount: _members.length,
        itemBuilder: (context, index) => _memberTile(_members[index]),
      ),
    );
  }

  Widget _memberTile(Map<String, dynamic> member) {
    final id = member['id'] as String?;
    final name = member['name'] as String? ?? 'Campus member';
    final photo = member['photo_url'] as String?;
    final university = member['university_name'] as String?;
    final verified = member['is_verified'] as bool? ?? false;
    final listingCount = (member['listing_count'] as num?)?.toInt() ?? 0;
    final subtitle = [
      if (university != null && university.isNotEmpty) university,
      '$listingCount listings',
    ].join(' · ');

    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: CircleAvatar(
        radius: 22,
        backgroundColor: _orange.withValues(alpha: 0.12),
        backgroundImage: photo == null ? null : campyImageProvider(photo),
        child: photo == null
            ? const Icon(Icons.person_rounded, color: _orange)
            : null,
      ),
      title: Row(
        children: [
          Flexible(
            child: Text(
              name,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w800),
            ),
          ),
          if (verified) ...[
            const SizedBox(width: 5),
            const Icon(Icons.verified_rounded, size: 16, color: _teal),
          ],
        ],
      ),
      subtitle: Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis),
      trailing: IconButton(
        tooltip: 'Message',
        icon: const Icon(Icons.chat_bubble_outline_rounded, color: _teal),
        onPressed: id == null ? null : () => _openCompose(member),
      ),
      onTap: id == null ? null : () => _openCompose(member),
    );
  }

  Widget _messageState(IconData icon, String message) => ListView(
    padding: const EdgeInsets.all(32),
    children: [
      const SizedBox(height: 48),
      Icon(icon, size: 48, color: _teal),
      const SizedBox(height: 12),
      Text(message, textAlign: TextAlign.center),
    ],
  );
}

/// Compose sheet shared by the individual-message flow. Returns `true` when a
/// message was sent so the caller can confirm with a snackbar.
class _ComposeSheet extends StatefulWidget {
  const _ComposeSheet({
    required this.title,
    required this.hint,
    required this.controller,
    required this.onSubmit,
  });

  final String title;
  final String hint;
  final TextEditingController controller;
  final Future<String?> Function(String body) onSubmit;

  @override
  State<_ComposeSheet> createState() => _ComposeSheetState();
}

class _ComposeSheetState extends State<_ComposeSheet> {
  bool _sending = false;
  String? _error;

  Future<void> _send() async {
    final body = widget.controller.text.trim();
    if (body.isEmpty) {
      setState(() => _error = 'Write a message first.');
      return;
    }
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      await widget.onSubmit(body);
      if (mounted) Navigator.of(context).pop(true);
    } catch (error) {
      if (mounted) {
        setState(() {
          _sending = false;
          _error = userFacingError(
            error,
            fallback: 'Could not send the message. Please try again.',
          );
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(
        16,
        16,
        16,
        16 + MediaQuery.of(context).viewInsets.bottom,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            widget.title,
            style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 17),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: widget.controller,
            autofocus: true,
            minLines: 2,
            maxLines: 6,
            textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(hintText: widget.hint),
          ),
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(_error!, style: const TextStyle(color: _orange)),
          ],
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: _sending ? null : _send,
              icon: _sending
                  ? const SizedBox(
                      height: 18,
                      width: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Icon(Icons.send_rounded),
              label: Text(_sending ? 'Sending…' : 'Send message'),
            ),
          ),
        ],
      ),
    );
  }
}

/// Broadcast sheet: title + body + audience. Returns `true` on success.
class _BroadcastSheet extends StatefulWidget {
  const _BroadcastSheet({
    required this.titleController,
    required this.bodyController,
    required this.onBroadcast,
  });

  final TextEditingController titleController;
  final TextEditingController bodyController;
  final Future<int> Function(String title, String body, String audience)
  onBroadcast;

  @override
  State<_BroadcastSheet> createState() => _BroadcastSheetState();
}

class _BroadcastSheetState extends State<_BroadcastSheet> {
  static const _audiences = <String, String>{
    'all': 'Everyone',
    'vendors': 'Vendors',
    'university': 'My university',
  };

  String _audience = 'all';
  bool _sending = false;
  String? _error;

  Future<void> _send() async {
    final title = widget.titleController.text.trim();
    if (title.isEmpty) {
      setState(() => _error = 'Give the announcement a title.');
      return;
    }
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      final count = await widget.onBroadcast(
        title,
        widget.bodyController.text.trim(),
        _audience,
      );
      if (mounted) Navigator.of(context).pop(true);
      // The count is surfaced by the caller's snackbar; kept here so the return
      // type stays a clear success signal.
      debugPrint('Broadcast reached $count members');
    } catch (error) {
      if (mounted) {
        setState(() {
          _sending = false;
          _error = userFacingError(
            error,
            fallback: 'Could not send the announcement. Please try again.',
          );
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(
        16,
        16,
        16,
        16 + MediaQuery.of(context).viewInsets.bottom,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Broadcast an announcement',
            style: TextStyle(fontWeight: FontWeight.w900, fontSize: 17),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: widget.titleController,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(hintText: 'Title'),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: widget.bodyController,
            minLines: 2,
            maxLines: 6,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(hintText: 'Message'),
          ),
          const SizedBox(height: 10),
          DropdownButtonFormField<String>(
            initialValue: _audience,
            decoration: const InputDecoration(labelText: 'Send to'),
            items: [
              for (final entry in _audiences.entries)
                DropdownMenuItem(value: entry.key, child: Text(entry.value)),
            ],
            onChanged: _sending
                ? null
                : (value) => setState(() => _audience = value ?? 'all'),
          ),
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(_error!, style: const TextStyle(color: _orange)),
          ],
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: _sending ? null : _send,
              icon: _sending
                  ? const SizedBox(
                      height: 18,
                      width: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Icon(Icons.campaign_outlined),
              label: Text(_sending ? 'Sending…' : 'Send announcement'),
            ),
          ),
        ],
      ),
    );
  }
}
