import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../pages/events/event_detail_page.dart';
import '../services/events_service.dart';
import 'cached_image.dart';

const _orange = Color(0xFFF36B21);
const _navy = Color(0xFF172746);
const _teal = Color(0xFF2E8E86);

/// A horizontal rail of live events on the home page. Each poster opens the
/// event, where tickets can be bought. Hidden entirely when there are none.
class HomeEventsRail extends StatefulWidget {
  const HomeEventsRail({
    super.key,
    required this.client,
    this.universityId,
    this.maximumPriceUgx,
    this.onSignInRequired,
  });

  final SupabaseClient client;
  final String? universityId;
  final int? maximumPriceUgx;
  final Future<void> Function()? onSignInRequired;

  @override
  State<HomeEventsRail> createState() => _HomeEventsRailState();
}

class _HomeEventsRailState extends State<HomeEventsRail> {
  late Future<List<CampyEvent>> _events;

  @override
  void initState() {
    super.initState();
    _events = _load();
  }

  @override
  void didUpdateWidget(covariant HomeEventsRail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.universityId != widget.universityId ||
        oldWidget.maximumPriceUgx != widget.maximumPriceUgx) {
      _events = _load();
    }
  }

  Future<List<CampyEvent>> _load() async {
    final events = await EventsService(client: widget.client).upcomingEvents(
      universityId: widget.universityId,
      limit: 10,
      rankByRating: true,
    );
    final maximumPrice = widget.maximumPriceUgx;
    if (maximumPrice == null) return events;
    return events
        .where((event) => event.ticketPriceUgx <= maximumPrice)
        .toList(growable: false);
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<CampyEvent>>(
      future: _events,
      builder: (context, snapshot) {
        final events = snapshot.data ?? const <CampyEvent>[];
        if (events.isEmpty) return const SizedBox.shrink();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text(
                  'Discover campus events',
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w900,
                    color: Theme.of(context).colorScheme.onSurface,
                  ),
                ),
                const Spacer(),
                const Icon(
                  Icons.local_activity_rounded,
                  color: _orange,
                  size: 20,
                ),
              ],
            ),
            const SizedBox(height: 10),
            SizedBox(
              height: 210,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                clipBehavior: Clip.none,
                itemCount: events.length,
                separatorBuilder: (_, _) => const SizedBox(width: 12),
                itemBuilder: (context, index) => _EventPosterCard(
                  client: widget.client,
                  event: events[index],
                  onSignInRequired: widget.onSignInRequired,
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _EventPosterCard extends StatelessWidget {
  const _EventPosterCard({
    required this.client,
    required this.event,
    this.onSignInRequired,
  });

  final SupabaseClient client;
  final CampyEvent event;
  final Future<void> Function()? onSignInRequired;

  @override
  Widget build(BuildContext context) {
    final poster = eventPosterUrl(client, event.posterPath);
    return GestureDetector(
      onTap: () => Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (_) => EventDetailPage(
            client: client,
            event: event,
            onSignInRequired: onSignInRequired,
          ),
        ),
      ),
      child: Container(
        width: 252,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          color: _navy,
        ),
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (poster != null)
              CampyImage(poster, fit: BoxFit.cover, errorWidget: _fallback())
            else
              _fallback(),
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.transparent,
                    _navy.withValues(alpha: 0.55),
                    _navy.withValues(alpha: 0.92),
                  ],
                  stops: const [0.35, 0.72, 1.0],
                ),
              ),
            ),
            Positioned(
              left: 12,
              top: 12,
              child: _pill(eventTypeLabel(event.eventType)),
            ),
            if (event.soldOut)
              Positioned(
                right: 12,
                top: 12,
                child: _pill('Sold out', color: const Color(0xFFB5317E)),
              )
            else
              Positioned(
                right: 8,
                top: 8,
                child: Material(
                  color: Colors.black.withValues(alpha: 0.45),
                  shape: const CircleBorder(),
                  child: IconButton(
                    tooltip: 'Share event tickets',
                    visualDensity: VisualDensity.compact,
                    constraints: const BoxConstraints.tightFor(
                      width: 34,
                      height: 34,
                    ),
                    padding: EdgeInsets.zero,
                    onPressed: () {
                      final url =
                          'https://campy.skybuildtechnologies.com/event/${event.id}';
                      SharePlus.instance.share(
                        ShareParams(
                          subject: event.title,
                          text:
                              '${event.title} · ${formatEventDate(event.startsAt)} · '
                              'Tickets from ${formatUgx(event.ticketPriceUgx)}\n'
                              'Get your ticket on Campy: $url',
                        ),
                      );
                    },
                    icon: const Icon(
                      Icons.share_outlined,
                      color: Colors.white,
                      size: 18,
                    ),
                  ),
                ),
              ),
            Positioned(
              left: 14,
              right: 14,
              bottom: 12,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    event.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w900,
                      fontSize: 16,
                      height: 1.15,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    formatEventDate(event.startsAt),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.85),
                      fontWeight: FontWeight.w700,
                      fontSize: 11.5,
                    ),
                  ),
                  const SizedBox(height: 7),
                  Row(
                    children: [
                      const Icon(
                        Icons.star_rounded,
                        color: Color(0xFFFFC857),
                        size: 16,
                      ),
                      const SizedBox(width: 3),
                      Text(
                        event.ratingCount == 0
                            ? 'New'
                            : '${event.ratingAvg.toStringAsFixed(1)} · ${event.ratingCount}',
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w800,
                          fontSize: 11,
                        ),
                      ),
                      const Spacer(),
                      Flexible(
                        child: Align(
                          alignment: Alignment.centerRight,
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              formatUgx(event.ticketPriceUgx),
                              maxLines: 1,
                              textAlign: TextAlign.right,
                              style: const TextStyle(
                                color: _orange,
                                fontWeight: FontWeight.w900,
                                fontSize: 12,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'Tap to explore · Buy tickets',
                    style: TextStyle(
                      color: Colors.white70,
                      fontWeight: FontWeight.w700,
                      fontSize: 10.5,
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

  Widget _fallback() => const DecoratedBox(
    decoration: BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [_navy, _teal],
      ),
    ),
    child: Icon(Icons.celebration_rounded, color: Colors.white54, size: 48),
  );

  Widget _pill(String text, {Color color = _orange}) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
    decoration: BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(30),
    ),
    child: Text(
      text,
      style: const TextStyle(
        color: Colors.white,
        fontWeight: FontWeight.w800,
        fontSize: 10.5,
      ),
    ),
  );
}
