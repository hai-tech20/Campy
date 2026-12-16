import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../services/events_service.dart';
import '../../widgets/cached_image.dart';
import '../../widgets/event_ticket_card.dart';
import 'event_scanner_page.dart';
import 'event_ticket_page.dart';

const _orange = Color(0xFFF36B21);
const _navy = Color(0xFF172746);
const _teal = Color(0xFF2E8E86);

// ---------------------------------------------------------------------------
// Buyer side
// ---------------------------------------------------------------------------

/// The buyer's "Upcoming events": every ticket they hold, each opening to the
/// full ticket with its badge, QR code and PDF download.
class BuyerUpcomingEventsPage extends StatefulWidget {
  const BuyerUpcomingEventsPage({super.key, required this.client});

  final SupabaseClient client;

  @override
  State<BuyerUpcomingEventsPage> createState() => _BuyerUpcomingEventsPageState();
}

class _BuyerUpcomingEventsPageState extends State<BuyerUpcomingEventsPage> {
  late Future<List<CampyTicket>> _tickets = _load();

  Future<List<CampyTicket>> _load() =>
      EventsService(client: widget.client).myTickets();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Upcoming events')),
      body: RefreshIndicator(
        onRefresh: () async => setState(() => _tickets = _load()),
        child: FutureBuilder<List<CampyTicket>>(
          future: _tickets,
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return const _Message(
                icon: Icons.cloud_off_outlined,
                title: 'Tickets unavailable',
                message: 'Please try again in a moment.',
              );
            }
            if (!snapshot.hasData) {
              return const Center(child: CircularProgressIndicator());
            }
            final tickets = snapshot.data!;
            if (tickets.isEmpty) {
              return const _Message(
                icon: Icons.confirmation_number_outlined,
                title: 'No tickets yet',
                message: 'Tickets you buy will appear here.',
              );
            }
            return ListView.separated(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
              itemCount: tickets.length,
              separatorBuilder: (_, _) => const SizedBox(height: 12),
              itemBuilder: (context, index) => _BuyerTicketTile(
                client: widget.client,
                ticket: tickets[index],
                onOpen: () => _openTicket(tickets[index]),
              ),
            );
          },
        ),
      ),
    );
  }

  void _openTicket(CampyTicket ticket) {
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => EventTicketPage(client: widget.client, ticket: ticket),
      ),
    );
  }
}

class _BuyerTicketTile extends StatelessWidget {
  const _BuyerTicketTile({
    required this.client,
    required this.ticket,
    required this.onOpen,
  });

  final SupabaseClient client;
  final CampyTicket ticket;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final poster = eventPosterUrl(client, ticket.posterPath);
    return Material(
      color: theme.colorScheme.surface,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        onTap: onOpen,
        borderRadius: BorderRadius.circular(16),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: SizedBox(
                  width: 64,
                  height: 64,
                  child: poster == null
                      ? _thumbFallback()
                      : CampyImage(
                          poster,
                          fit: BoxFit.cover,
                          errorWidget: _thumbFallback(),
                        ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        TicketTypeBadge(ticketType: ticket.ticketType, compact: true),
                        const Spacer(),
                        if (ticket.isRedeemed)
                          const Icon(Icons.verified_rounded, size: 16, color: _teal)
                        else if (ticket.isExpired)
                          Icon(
                            Icons.event_busy_rounded,
                            size: 16,
                            color: _navy.withValues(alpha: 0.4),
                          ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      ticket.eventTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: _navy,
                        fontWeight: FontWeight.w900,
                        fontSize: 15,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      formatEventDate(ticket.eventStartsAt),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: _navy.withValues(alpha: 0.6),
                      ),
                    ),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right_rounded, color: _navy),
            ],
          ),
        ),
      ),
    );
  }

  Widget _thumbFallback() => const DecoratedBox(
    decoration: BoxDecoration(
      gradient: LinearGradient(colors: [_navy, _teal]),
    ),
    child: Icon(Icons.celebration_rounded, color: Colors.white),
  );
}

// ---------------------------------------------------------------------------
// Host side
// ---------------------------------------------------------------------------

/// The host's "Upcoming events": how their events are selling, what they have
/// earned, and the in-app scanner to verify buyers at the gate.
class HostUpcomingEventsPage extends StatefulWidget {
  const HostUpcomingEventsPage({super.key, required this.client});

  final SupabaseClient client;

  @override
  State<HostUpcomingEventsPage> createState() => _HostUpcomingEventsPageState();
}

class _HostUpcomingEventsPageState extends State<HostUpcomingEventsPage> {
  late Future<_HostEventsData> _data = _load();

  Future<_HostEventsData> _load() async {
    final service = EventsService(client: widget.client);
    final events = await service.hostedEvents();
    final tickets = await service.ticketsForHost();
    return _HostEventsData(events: events, tickets: tickets);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Upcoming events'),
        actions: [
          IconButton(
            tooltip: 'Scan a ticket',
            onPressed: _openScanner,
            icon: const Icon(Icons.qr_code_scanner_rounded),
          ),
          const SizedBox(width: 6),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _openScanner,
        backgroundColor: _orange,
        foregroundColor: Colors.white,
        icon: const Icon(Icons.qr_code_scanner_rounded),
        label: const Text('Scan ticket'),
      ),
      body: RefreshIndicator(
        onRefresh: () async => setState(() => _data = _load()),
        child: FutureBuilder<_HostEventsData>(
          future: _data,
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return const _Message(
                icon: Icons.cloud_off_outlined,
                title: 'Events unavailable',
                message: 'Please try again in a moment.',
              );
            }
            if (!snapshot.hasData) {
              return const Center(child: CircularProgressIndicator());
            }
            final data = snapshot.data!;
            if (data.events.isEmpty) {
              return const _Message(
                icon: Icons.event_outlined,
                title: 'No events yet',
                message: 'Post an event from the sell page to start selling tickets.',
              );
            }
            return ListView(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 100),
              children: [
                _summaryCard(context, data),
                const SizedBox(height: 18),
                for (final event in data.events)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: _HostEventTile(
                      client: widget.client,
                      event: event,
                      earnedUgx: data.earnedFor(event.id),
                      sold: data.soldFor(event.id),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }

  void _openScanner() {
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => EventScannerPage(client: widget.client),
      ),
    );
  }

  Widget _summaryCard(BuildContext context, _HostEventsData data) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [_navy, _teal],
        ),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Row(
        children: [
          Expanded(
            child: _summaryStat(
              theme,
              'Tickets sold',
              '${data.totalSold}',
              Icons.confirmation_number_rounded,
            ),
          ),
          Container(width: 1, height: 46, color: Colors.white24),
          const SizedBox(width: 18),
          Expanded(
            child: _summaryStat(
              theme,
              'Earned',
              formatUgx(data.totalEarned),
              Icons.account_balance_wallet_rounded,
            ),
          ),
        ],
      ),
    );
  }

  Widget _summaryStat(ThemeData theme, String label, String value, IconData icon) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, color: Colors.white70, size: 20),
        const SizedBox(height: 8),
        Text(
          value,
          style: const TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.w900,
            fontSize: 20,
          ),
        ),
        Text(
          label,
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.75),
            fontWeight: FontWeight.w700,
            fontSize: 12,
          ),
        ),
      ],
    );
  }
}

class _HostEventTile extends StatelessWidget {
  const _HostEventTile({
    required this.client,
    required this.event,
    required this.earnedUgx,
    required this.sold,
  });

  final SupabaseClient client;
  final CampyEvent event;
  final int earnedUgx;
  final int sold;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final poster = eventPosterUrl(client, event.posterPath);
    final remaining = event.remaining;
    final statusLabel = !event.isLive
        ? 'Sales closed'
        : event.soldOut
        ? 'Sold out'
        : remaining == null
        ? '$sold sold'
        : '$sold sold · $remaining left';

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _navy.withValues(alpha: 0.08)),
      ),
      child: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: SizedBox(
              width: 64,
              height: 64,
              child: poster == null
                  ? _thumbFallback()
                  : CampyImage(
                      poster,
                      fit: BoxFit.cover,
                      errorWidget: _thumbFallback(),
                    ),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  event.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: _navy,
                    fontWeight: FontWeight.w900,
                    fontSize: 15,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  formatEventDate(event.startsAt),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: _navy.withValues(alpha: 0.6),
                  ),
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: _orange.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(30),
                      ),
                      child: Text(
                        statusLabel,
                        style: const TextStyle(
                          color: _orange,
                          fontWeight: FontWeight.w800,
                          fontSize: 11,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                'Earned',
                style: TextStyle(
                  color: _navy.withValues(alpha: 0.45),
                  fontSize: 10,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.6,
                ),
              ),
              Text(
                formatUgx(earnedUgx),
                style: const TextStyle(
                  color: _navy,
                  fontWeight: FontWeight.w900,
                  fontSize: 14,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _thumbFallback() => const DecoratedBox(
    decoration: BoxDecoration(
      gradient: LinearGradient(colors: [_navy, _teal]),
    ),
    child: Icon(Icons.celebration_rounded, color: Colors.white),
  );
}

/// Everything the host dashboard needs in one pass.
class _HostEventsData {
  const _HostEventsData({required this.events, required this.tickets});

  final List<CampyEvent> events;
  final List<CampyTicket> tickets;

  int get totalSold => tickets.fold(0, (sum, t) => sum + t.seats);

  int get totalEarned => tickets.fold(0, (sum, t) => sum + t.totalUgx);

  int soldFor(String eventId) => tickets
      .where((t) => t.eventId == eventId)
      .fold(0, (sum, t) => sum + t.seats);

  int earnedFor(String eventId) => tickets
      .where((t) => t.eventId == eventId)
      .fold(0, (sum, t) => sum + t.totalUgx);
}

/// Small empty/error state shared by the two pages.
class _Message extends StatelessWidget {
  const _Message({
    required this.icon,
    required this.title,
    required this.message,
  });

  final IconData icon;
  final String title;
  final String message;

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(32, 80, 32, 32),
      children: [
        Icon(icon, size: 52, color: _navy.withValues(alpha: 0.25)),
        const SizedBox(height: 16),
        Text(
          title,
          textAlign: TextAlign.center,
          style: const TextStyle(
            color: _navy,
            fontWeight: FontWeight.w900,
            fontSize: 18,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          message,
          textAlign: TextAlign.center,
          style: TextStyle(color: _navy.withValues(alpha: 0.6)),
        ),
      ],
    );
  }
}
