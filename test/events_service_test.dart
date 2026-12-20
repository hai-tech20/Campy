import 'package:campy/services/events_service.dart';
import 'package:flutter_test/flutter_test.dart';

CampyTicket _ticket(DateTime eventStartsAt) => CampyTicket(
  id: 'ticket-1',
  eventId: 'event-1',
  hostId: 'host-1',
  buyerId: 'buyer-1',
  ticketType: 'individual',
  seats: 1,
  totalUgx: 10000,
  buyerName: 'Buyer',
  buyerPhone: '0700000000',
  qrCode: 'CAMPY-TEST',
  status: 'valid',
  createdAt: DateTime.now(),
  eventTitle: 'Campus event',
  eventStartsAt: eventStartsAt,
);

void main() {
  test('event ratings survive database parsing and offline caching', () {
    final event = CampyEvent.fromRow({
      'id': 'event-1',
      'host_id': 'host-1',
      'title': 'Campus event',
      'event_type': 'concert',
      'starts_at': '2030-06-01T18:00:00Z',
      'sales_close_at': '2030-06-02T00:00:00Z',
      'ticket_price_ugx': 10000,
      'seats_sold': 3,
      'rating_avg': 4.5,
      'rating_count': 2,
    });
    final cached = CampyEvent.fromCacheJson(event.toCacheJson());

    expect(event.ratingAvg, 4.5);
    expect(event.ratingCount, 2);
    expect(cached.ratingAvg, 4.5);
    expect(cached.ratingCount, 2);
  });

  test('rating summaries read the server aggregate', () {
    final summary = EventRatingSummary.fromMap({
      'rating_avg': 4.25,
      'rating_count': 4,
    });

    expect(summary.average, 4.25);
    expect(summary.count, 4);
  });

  test('ticket expires 24 hours after the event starts', () {
    final now = DateTime.now();

    expect(_ticket(now.subtract(const Duration(hours: 23))).isExpired, isFalse);
    expect(_ticket(now.subtract(const Duration(hours: 25))).isExpired, isTrue);
  });
}
