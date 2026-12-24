import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:share_plus/share_plus.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../services/events_service.dart';
import '../../widgets/event_ticket_card.dart';
import '../../widgets/ticket_pdf.dart';

const _orange = Color(0xFFF36B21);
const _navy = Color(0xFF172746);

/// One buyer's ticket: the card (poster + details + QR) with tap-to-enlarge,
/// and a download-as-PDF action.
class EventTicketPage extends StatefulWidget {
  const EventTicketPage({
    super.key,
    required this.client,
    required this.ticket,
    this.posterUrl,
  });

  final SupabaseClient client;
  final CampyTicket ticket;
  final String? posterUrl;

  @override
  State<EventTicketPage> createState() => _EventTicketPageState();
}

class _EventTicketPageState extends State<EventTicketPage> {
  bool _downloading = false;

  String? get _posterUrl =>
      widget.posterUrl ??
      eventPosterUrl(widget.client, widget.ticket.posterPath);

  Future<void> _download() async {
    if (_downloading) return;
    setState(() => _downloading = true);
    try {
      await downloadTicketPdf(widget.ticket, posterUrl: _posterUrl);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not create the PDF ticket.')),
        );
      }
    } finally {
      if (mounted) setState(() => _downloading = false);
    }
  }

  Future<void> _shareEvent() async {
    final url =
        'https://campy.skybuildtechnologies.com/event/${widget.ticket.eventId}';
    try {
      await SharePlus.instance.share(
        ShareParams(
          subject: widget.ticket.eventTitle,
          text:
              'Join me at ${widget.ticket.eventTitle}!\n'
              'Get your ticket on Campy: $url',
        ),
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not open the share sheet.')),
        );
      }
    }
  }

  void _openQr() {
    showDialog<void>(
      context: context,
      builder: (context) => _QrDialog(ticket: widget.ticket),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Your ticket'),
        actions: [
          IconButton(
            tooltip: 'Share event so friends can buy tickets',
            onPressed: _shareEvent,
            icon: const Icon(Icons.share_outlined),
          ),
          IconButton(
            tooltip: 'Download as PDF',
            onPressed: _downloading ? null : _download,
            icon: _downloading
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.picture_as_pdf_outlined),
          ),
          const SizedBox(width: 6),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(18, 18, 18, 32),
        children: [
          EventTicketCard(
            ticket: widget.ticket,
            posterUrl: _posterUrl,
            onTapQr: _openQr,
          ),
          const SizedBox(height: 18),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: _navy.withValues(alpha: 0.04),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(Icons.qr_code_2_rounded, color: _navy, size: 20),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Show the QR code at the gate. It stays valid until all '
                    'ticket seats are scanned or 24 hours after the event starts.',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: _navy.withValues(alpha: 0.7),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),
          OutlinedButton.icon(
            onPressed: _downloading ? null : _download,
            style: OutlinedButton.styleFrom(
              minimumSize: const Size.fromHeight(50),
              foregroundColor: _orange,
              side: const BorderSide(color: _orange),
            ),
            icon: const Icon(Icons.download_rounded, size: 18),
            label: const Text('Download ticket as PDF'),
          ),
          const SizedBox(height: 10),
          FilledButton.icon(
            onPressed: _shareEvent,
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(50),
              backgroundColor: _orange,
            ),
            icon: const Icon(Icons.share_outlined, size: 18),
            label: const Text('Share event for tickets'),
          ),
        ],
      ),
    );
  }
}

/// The QR shown full-screen, bright and large enough to scan.
class _QrDialog extends StatelessWidget {
  const _QrDialog({required this.ticket});

  final CampyTicket ticket;

  @override
  Widget build(BuildContext context) {
    return Dialog(
      insetPadding: const EdgeInsets.all(24),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              ticket.eventTitle,
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: _navy,
                fontWeight: FontWeight.w900,
                fontSize: 18,
              ),
            ),
            const SizedBox(height: 4),
            TicketTypeBadge(ticketType: ticket.ticketType),
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: _navy.withValues(alpha: 0.1)),
              ),
              child: QrImageView(
                data: ticket.qrCode,
                version: QrVersions.auto,
                size: 260,
                gapless: true,
                eyeStyle: const QrEyeStyle(
                  eyeShape: QrEyeShape.square,
                  color: _navy,
                ),
                dataModuleStyle: const QrDataModuleStyle(
                  dataModuleShape: QrDataModuleShape.square,
                  color: _navy,
                ),
              ),
            ),
            const SizedBox(height: 12),
            Text(
              ticket.qrCode,
              style: TextStyle(
                color: _navy.withValues(alpha: 0.6),
                fontSize: 11,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.6,
              ),
            ),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(),
              style: FilledButton.styleFrom(backgroundColor: _orange),
              child: const Text('Done'),
            ),
          ],
        ),
      ),
    );
  }
}
