import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../services/storage_service.dart';
import '../../services/vendor_service.dart';
import '../../widgets/cached_image.dart';

const Color _orange = Color(0xFFF36B21);
const Color _navy = Color(0xFF172746);
const Color _teal = Color(0xFF2E8E86);

const Map<String, String> _surfaceLabels = {
  'boost': 'Sponsored listing',
  'banner': 'Home banner',
  'spotlight': 'Home spotlight',
  'popup': 'Popup',
  'featured_vendor': 'Featured shop',
  'category_pin': 'Category pin',
  'promo_notification': 'Promo notification',
};

String _surfaceLabel(String surface) => _surfaceLabels[surface] ?? surface;

const List<String> _months = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

String _formatUgx(num value) {
  final digits = value.round().toString();
  final buffer = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) buffer.write(',');
    buffer.write(digits[i]);
  }
  return buffer.toString();
}

String _formatDate(String? raw) {
  final parsed = DateTime.tryParse(raw ?? '');
  if (parsed == null) return '';
  final local = parsed.toLocal();
  return '${local.day} ${_months[local.month - 1]} ${local.year}';
}

/// Campy admin moderation screen for advertising submissions.
///
/// Lists every ad campaign awaiting review and lets a Campy admin approve or
/// reject it, optionally leaving a note for the vendor.
class AdminAdsPage extends StatefulWidget {
  const AdminAdsPage({super.key, required this.client, this.embedded = false});

  final SupabaseClient client;

  /// When true the page is hosted inside another screen (the admin hub), so it
  /// only renders its body — no app bar or Scaffold of its own.
  final bool embedded;

  @override
  State<AdminAdsPage> createState() => _AdminAdsPageState();
}

class _AdminAdsPageState extends State<AdminAdsPage> {
  List<Map<String, dynamic>> _queue = const [];
  bool _loading = true;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final queue = await VendorService(client: widget.client).adReviewQueue();
      if (!mounted) return;
      setState(() {
        _queue = queue;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = 'Could not load submissions.\n$error';
        _loading = false;
      });
    }
  }

  Future<void> _review(
    Map<String, dynamic> item, {
    required bool approve,
  }) async {
    final campaignId = item['campaign_id'] as String?;
    if (campaignId == null) return;

    var note = '';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(approve ? 'Approve submission' : 'Reject submission'),
        content: TextField(
          maxLines: 3,
          autofocus: true,
          onChanged: (value) => note = value,
          decoration: const InputDecoration(
            labelText: 'Note (optional)',
            hintText: 'Visible to the vendor',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: approve ? Colors.green : Colors.red,
            ),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(approve ? 'Approve' : 'Reject'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _busy = true);
    try {
      await VendorService(client: widget.client).reviewAd(
        campaignId,
        approve: approve,
        note: note.trim().isEmpty ? null : note.trim(),
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            approve ? 'Submission approved.' : 'Submission rejected.',
          ),
        ),
      );
      await _load();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Action failed: $error')),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final body = _buildBody();
    if (widget.embedded) return body;
    return Scaffold(
      appBar: AppBar(
        backgroundColor: _navy,
        foregroundColor: Colors.white,
        title: const Text('Ad submissions'),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            onPressed: _loading ? null : _load,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: body,
    );
  }

  Widget _buildBody() {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(_error!, textAlign: TextAlign.center),
        ),
      );
    }
    if (_queue.isEmpty) {
      return _buildEmptyState();
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView.builder(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
        itemCount: _queue.length,
        itemBuilder: (context, index) => _buildCard(_queue[index]),
      ),
    );
  }

  Widget _buildEmptyState() {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.check_circle_outline, size: 64, color: _teal),
            const SizedBox(height: 16),
            Text(
              'No submissions waiting',
              textAlign: TextAlign.center,
              style: theme.textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.w800,
                color: _navy,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Approved and rejected ad campaigns leave this queue.',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCard(Map<String, dynamic> item) {
    final theme = Theme.of(context);
    final shopName = item['shop_name'] as String? ?? 'Unknown shop';
    final status = item['status'] as String? ?? 'pending_review';
    final surface = item['surface'] as String? ?? '';
    final title = item['title'] as String? ?? '';
    final body = item['body'] as String? ?? '';
    final imagePath = item['image_path'] as String?;
    final budget = item['budget_ugx'] as num? ?? 0;
    final createdAt = item['created_at'] as String?;

    return Card(
      margin: const EdgeInsets.only(bottom: 16),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    shopName,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w900,
                      color: _navy,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Chip(
                  label: Text(status.replaceAll('_', ' ')),
                  backgroundColor: _orange.withValues(alpha: 0.14),
                  labelStyle: const TextStyle(
                    color: _orange,
                    fontWeight: FontWeight.w700,
                  ),
                  side: BorderSide.none,
                  visualDensity: VisualDensity.compact,
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                const Icon(Icons.campaign_outlined, size: 16, color: _teal),
                const SizedBox(width: 6),
                Text(
                  _surfaceLabel(surface),
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: _teal,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
            if (title.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(
                title,
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
            if (body.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(body, style: theme.textTheme.bodyMedium),
            ],
            if (imagePath != null && imagePath.isNotEmpty) ...[
              const SizedBox(height: 12),
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: CampyImage(
                  StorageService(client: widget.client).publicUrl(imagePath),
                  height: 140,
                  width: double.infinity,
                  fit: BoxFit.cover,
                  errorWidget: Container(
                    height: 140,
                    width: double.infinity,
                    color: Colors.black12,
                    alignment: Alignment.center,
                    child: const Icon(
                      Icons.broken_image_outlined,
                      color: Colors.black45,
                    ),
                  ),
                ),
              ),
            ],
            const SizedBox(height: 12),
            Row(
              children: [
                Text(
                  'Budget: UGX ${_formatUgx(budget)}',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const Spacer(),
                if (createdAt != null)
                  Text(
                    _formatDate(createdAt),
                    style: theme.textTheme.bodySmall,
                  ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: FilledButton(
                    onPressed: _busy ? null : () => _review(item, approve: true),
                    style: FilledButton.styleFrom(
                      backgroundColor: Colors.green,
                    ),
                    child: const Text('Approve'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: OutlinedButton(
                    onPressed: _busy ? null : () => _review(item, approve: false),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.red,
                      side: const BorderSide(color: Colors.red),
                    ),
                    child: const Text('Reject'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
