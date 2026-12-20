import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../services/events_service.dart';
import 'cached_image.dart';

const _orange = Color(0xFFF36B21);
const _navy = Color(0xFF172746);
const _teal = Color(0xFF2E8E86);

/// Small coloured chip describing a ticket type (Individual / Early bird /
/// Couple). Shared by the ticket card and the upcoming-events lists.
class TicketTypeBadge extends StatelessWidget {
  const TicketTypeBadge({
    super.key,
    required this.ticketType,
    this.compact = false,
  });

  final String ticketType;
  final bool compact;

  Color get _color => switch (ticketType) {
    'early_bird' => _teal,
    'couple' => const Color(0xFFB5317E),
    _ => _navy,
  };

  IconData get _icon => switch (ticketType) {
    'early_bird' => Icons.bolt_rounded,
    'couple' => Icons.favorite_rounded,
    _ => Icons.confirmation_number_rounded,
  };

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 8 : 10,
        vertical: compact ? 3 : 5,
      ),
      decoration: BoxDecoration(
        color: _color,
        borderRadius: BorderRadius.circular(30),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(_icon, size: compact ? 11 : 13, color: Colors.white),
          SizedBox(width: compact ? 3 : 5),
          Text(
            ticketTypeLabel(ticketType),
            style: TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.w800,
              fontSize: compact ? 10.5 : 12,
              letterSpacing: 0.2,
            ),
          ),
        ],
      ),
    );
  }
}

/// The full ticket as shown in Upcoming events: the host's poster blended into
/// the card, the buyer's details and the person's unique QR code.
class EventTicketCard extends StatelessWidget {
  const EventTicketCard({
    super.key,
    required this.ticket,
    required this.posterUrl,
    this.onTapQr,
  });

  final CampyTicket ticket;
  final String? posterUrl;

  /// Called when the QR is tapped, so the caller can show it full screen.
  final VoidCallback? onTapQr;

  String get _dateLabel {
    const months = [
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
    final d = ticket.eventStartsAt;
    final hour = d.hour == 0 ? 12 : (d.hour > 12 ? d.hour - 12 : d.hour);
    final minute = d.minute.toString().padLeft(2, '0');
    final period = d.hour >= 12 ? 'PM' : 'AM';
    return '${months[d.month - 1]} ${d.day}, ${d.year} · $hour:$minute $period';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: _navy.withValues(alpha: 0.08)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.08),
            blurRadius: 18,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _posterHeader(context),
          _perforation(context),
          _body(context),
        ],
      ),
    );
  }

  /// The poster, darkened at the bottom so the title always stays readable.
  Widget _posterHeader(BuildContext context) {
    return SizedBox(
      height: 190,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (posterUrl != null && posterUrl!.isNotEmpty)
            CampyImage(
              posterUrl!,
              fit: BoxFit.cover,
              errorWidget: _posterFallback(),
            )
          else
            _posterFallback(),
          // Blend the artwork into the card so the design never looks pasted on.
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Colors.transparent,
                  _navy.withValues(alpha: 0.15),
                  ticketSurfaceColor(context).withValues(alpha: 0.98),
                ],
                stops: const [0.0, 0.55, 1.0],
              ),
            ),
          ),
          Positioned(
            left: 16,
            top: 16,
            child: TicketTypeBadge(ticketType: ticket.ticketType),
          ),
          Positioned(
            left: 18,
            right: 18,
            bottom: 10,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  ticket.eventTitle,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: _navy,
                    fontWeight: FontWeight.w900,
                    fontSize: 20,
                    height: 1.1,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  _dateLabel,
                  style: TextStyle(
                    color: _navy.withValues(alpha: 0.7),
                    fontWeight: FontWeight.w700,
                    fontSize: 12.5,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _posterFallback() => DecoratedBox(
    decoration: const BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [_navy, _teal],
      ),
    ),
    child: Center(
      child: Icon(
        Icons.celebration_rounded,
        size: 56,
        color: Colors.white.withValues(alpha: 0.85),
      ),
    ),
  );

  /// A dashed line that reads like the tear-off edge of a real ticket.
  Widget _perforation(BuildContext context) {
    final color = _navy.withValues(alpha: 0.14);
    return SizedBox(
      height: 22,
      child: Row(
        children: [
          _notch(context, left: true),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                const dash = 6.0;
                final count = (constraints.maxWidth / (dash * 2)).floor();
                return Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    for (var i = 0; i < count; i++)
                      Container(width: dash, height: 1.4, color: color),
                  ],
                );
              },
            ),
          ),
          _notch(context, left: false),
        ],
      ),
    );
  }

  Widget _notch(BuildContext context, {required bool left}) => Container(
    width: 16,
    height: 22,
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      borderRadius: BorderRadius.horizontal(
        left: left ? const Radius.circular(20) : Radius.zero,
        right: left ? Radius.zero : const Radius.circular(20),
      ),
    ),
  );

  Widget _body(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 4, 18, 20),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: _details(context)),
          const SizedBox(width: 14),
          _qr(context),
        ],
      ),
    );
  }

  Widget _details(BuildContext context) {
    final rows = <Widget>[
      _detailRow('Attendee', ticket.buyerName),
      _detailRow('Mobile money', ticket.buyerPhone),
      _detailRow(
        'Tickets',
        '${ticket.seats} ${ticket.seats == 1 ? 'person' : 'people'} · '
            '${ticketTypeLabel(ticket.ticketType)}',
      ),
      if (ticket.eventLocation != null && ticket.eventLocation!.isNotEmpty)
        _detailRow('Venue', ticket.eventLocation!),
      _detailRow('Paid', formatUgx(ticket.totalUgx)),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'CAMPY E-TICKET',
          style: TextStyle(
            color: _orange,
            fontWeight: FontWeight.w900,
            fontSize: 11,
            letterSpacing: 1.4,
          ),
        ),
        const SizedBox(height: 10),
        ...rows,
        const SizedBox(height: 10),
        if (ticket.isRedeemed)
          _statusPill('Redeemed', _teal, Icons.verified_rounded)
        else if (ticket.isExpired)
          _statusPill(
            'Expired',
            ticketMutedColor(context),
            Icons.event_busy_rounded,
          )
        else
          _statusPill('Valid ticket', _teal, Icons.check_circle_rounded),
      ],
    );
  }

  Widget _detailRow(String label, String value) => Padding(
    padding: const EdgeInsets.only(bottom: 7),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label.toUpperCase(),
          style: TextStyle(
            color: _navy.withValues(alpha: 0.45),
            fontSize: 9.5,
            fontWeight: FontWeight.w800,
            letterSpacing: 0.6,
          ),
        ),
        Text(
          value,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            color: _navy,
            fontWeight: FontWeight.w800,
            fontSize: 13,
          ),
        ),
      ],
    ),
  );

  Widget _statusPill(String label, Color color, IconData icon) => Container(
    margin: const EdgeInsets.only(top: 2),
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.12),
      borderRadius: BorderRadius.circular(30),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 13, color: color),
        const SizedBox(width: 5),
        Text(
          label,
          style: TextStyle(
            color: color,
            fontWeight: FontWeight.w800,
            fontSize: 11.5,
          ),
        ),
      ],
    ),
  );

  Widget _qr(BuildContext context) {
    if (ticket.isRedeemed || ticket.isExpired) {
      final expired = ticket.isExpired;
      return SizedBox(
        width: 120,
        child: Column(
          children: [
            Icon(
              expired ? Icons.event_busy_rounded : Icons.verified_rounded,
              color: expired ? ticketMutedColor(context) : _teal,
              size: 38,
            ),
            const SizedBox(height: 8),
            Text(
              expired ? 'Expired' : 'Already scanned',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: expired ? ticketMutedColor(context) : _teal,
                fontSize: 11,
                fontWeight: FontWeight.w800,
              ),
            ),
          ],
        ),
      );
    }
    return GestureDetector(
      onTap: onTapQr,
      child: Column(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: _navy.withValues(alpha: 0.1)),
            ),
            child: QrImageView(
              data: ticket.qrCode,
              version: QrVersions.auto,
              size: 104,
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
          const SizedBox(height: 6),
          SizedBox(
            width: 120,
            child: Text(
              ticket.qrCode,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: _navy.withValues(alpha: 0.5),
                fontSize: 8.5,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.4,
              ),
            ),
          ),
          if (onTapQr != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                'Tap to enlarge',
                style: TextStyle(
                  color: _orange,
                  fontSize: 10,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

Color ticketSurfaceColor(BuildContext context) =>
    Theme.of(context).colorScheme.surface;
Color ticketMutedColor(BuildContext context) => const Color(0xFF8A8F98);
