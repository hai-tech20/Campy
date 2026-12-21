import 'package:campy/services/events_service.dart';
import 'package:campy/services/wallet_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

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

class _PendingPaymentGateway implements PaymentGateway {
  @override
  Future<PaymentResult> charge(PaymentRequest request) async => PaymentResult(
    success: false,
    pending: true,
    providerReference: request.reference,
  );
}

void main() {
  test('payment references are unique and do not contain customer data', () {
    final references = List.generate(20, (_) => createPaymentReference());

    expect(references.toSet(), hasLength(references.length));
    expect(
      references,
      everyElement(
        matches(
          RegExp(
            r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
          ),
        ),
      ),
    );
  });

  test('pending mobile-money orders are not recorded as paid', () async {
    final previousGateway = campyPaymentGateway;
    campyPaymentGateway = _PendingPaymentGateway();
    try {
      final service = PaymentsService(
        client: SupabaseClient('https://example.supabase.co', 'test-key'),
      );
      await expectLater(
        service.payListingWithMomo(
          listingId: 'listing-1',
          quantity: 1,
          phone: '0700000000',
          reference: createPaymentReference(),
          amountUgx: 10000,
        ),
        throwsA(isA<PaymentPendingException>()),
      );
    } finally {
      campyPaymentGateway = previousGateway;
    }
  });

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
