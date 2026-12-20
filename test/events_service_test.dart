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
  test('ticket expires 24 hours after the event starts', () {
    final now = DateTime.now();

    expect(_ticket(now.subtract(const Duration(hours: 23))).isExpired, isFalse);
    expect(_ticket(now.subtract(const Duration(hours: 25))).isExpired, isTrue);
  });
}
