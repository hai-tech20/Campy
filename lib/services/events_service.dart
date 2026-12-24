import 'dart:math';
import 'dart:typed_data';

import 'package:supabase_flutter/supabase_flutter.dart';

import 'storage_service.dart';
import 'user_facing_errors.dart';

String createPaymentReference() {
  final random = Random.secure();
  final bytes = List<int>.generate(16, (_) => random.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final hex = bytes
      .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
      .join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
      '${hex.substring(12, 16)}-${hex.substring(16, 20)}-'
      '${hex.substring(20)}';
}

/// Groups the human label for each event type.
String eventTypeLabel(String value) => switch (value) {
  'party' => 'Party',
  'road_trip' => 'Road trip',
  'festival' => 'Festival',
  'concert' => 'Concert',
  'sports' => 'Sports',
  'conference' => 'Conference',
  _ => 'Event',
};

/// Every event type a host can pick, with the label shown in the UI.
const List<Map<String, String>> kEventTypes = [
  {'value': 'party', 'label': 'Party'},
  {'value': 'road_trip', 'label': 'Road trip'},
  {'value': 'festival', 'label': 'Festival'},
  {'value': 'concert', 'label': 'Concert'},
  {'value': 'sports', 'label': 'Sports'},
  {'value': 'conference', 'label': 'Conference'},
  {'value': 'other', 'label': 'Other'},
];

/// The ticket flavours a buyer can choose. [couple] covers two people.
const List<Map<String, String>> kTicketTypes = [
  {'value': 'individual', 'label': 'Individual'},
  {'value': 'early_bird', 'label': 'Early bird'},
  {'value': 'couple', 'label': 'Couple (2)'},
];

String ticketTypeLabel(String value) => switch (value) {
  'early_bird' => 'Early bird',
  'couple' => 'Couple',
  _ => 'Individual',
};

/// Turns a stored amount into the "UGX 5,000" label used across the app.
String formatUgx(num value) =>
    'UGX ${value.round().toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',')}';

/// Public URL for a stored event poster, or null when there is no poster.
String? eventPosterUrl(SupabaseClient client, String? posterPath) {
  if (posterPath == null || posterPath.isEmpty) return null;
  return client.storage.from(StorageService.bucket).getPublicUrl(posterPath);
}

/// Human date + time label, e.g. "Mar 5, 2026 · 6:30 PM".
String formatEventDate(DateTime d) {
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
  final hour = d.hour == 0 ? 12 : (d.hour > 12 ? d.hour - 12 : d.hour);
  final minute = d.minute.toString().padLeft(2, '0');
  final period = d.hour >= 12 ? 'PM' : 'AM';
  return '${months[d.month - 1]} ${d.day}, ${d.year} · $hour:$minute $period';
}

/// Short date label, e.g. "Mar 5".
String formatEventDay(DateTime d) {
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
  return '${months[d.month - 1]} ${d.day}';
}

/// A Campy event that can sell tickets.
class CampyEvent {
  const CampyEvent({
    required this.id,
    required this.hostId,
    required this.title,
    required this.eventType,
    required this.startsAt,
    required this.salesCloseAt,
    required this.ticketPriceUgx,
    required this.seatsSold,
    this.hostName,
    this.description = '',
    this.location,
    this.pickupLocation,
    this.posterPath,
    this.earlyBirdPriceUgx,
    this.earlyBirdUntil,
    this.couplesPriceUgx,
    this.maxTickets,
    this.ratingAvg = 0,
    this.ratingCount = 0,
    this.status = 'active',
  });

  final String id;
  final String hostId;
  final String? hostName;
  final String title;
  final String description;
  final String eventType;
  final String? location;
  final String? pickupLocation;
  final DateTime startsAt;
  final DateTime salesCloseAt;
  final String? posterPath;
  final int ticketPriceUgx;
  final int? earlyBirdPriceUgx;
  final DateTime? earlyBirdUntil;
  final int? couplesPriceUgx;
  final int? maxTickets;
  final int seatsSold;
  final double ratingAvg;
  final int ratingCount;
  final String status;

  bool get isLive =>
      status == 'active' && DateTime.now().isBefore(salesCloseAt);

  bool get earlyBirdActive =>
      earlyBirdPriceUgx != null &&
      earlyBirdUntil != null &&
      DateTime.now().isBefore(earlyBirdUntil!);

  int? get remaining =>
      maxTickets == null ? null : max(0, maxTickets! - seatsSold);

  bool get soldOut => remaining != null && remaining! < 1;

  factory CampyEvent.fromRow(Map<String, dynamic> row) {
    final host = row['profiles'];
    String? hostName;
    if (host is Map) hostName = host['name'] as String?;
    return CampyEvent(
      id: row['id'] as String,
      hostId: row['host_id'] as String,
      hostName: hostName,
      title: row['title'] as String? ?? 'Event',
      description: row['description'] as String? ?? '',
      eventType: row['event_type'] as String? ?? 'other',
      location: row['location'] as String?,
      pickupLocation: row['pickup_location'] as String?,
      startsAt:
          DateTime.tryParse(row['starts_at'] as String? ?? '')?.toLocal() ??
          DateTime.now(),
      salesCloseAt:
          DateTime.tryParse(
            row['sales_close_at'] as String? ?? '',
          )?.toLocal() ??
          DateTime.now(),
      posterPath: row['poster_path'] as String?,
      ticketPriceUgx: (row['ticket_price_ugx'] as num?)?.round() ?? 0,
      earlyBirdPriceUgx: (row['early_bird_price_ugx'] as num?)?.round(),
      earlyBirdUntil: DateTime.tryParse(
        row['early_bird_until'] as String? ?? '',
      )?.toLocal(),
      couplesPriceUgx: (row['couples_price_ugx'] as num?)?.round(),
      maxTickets: (row['max_tickets'] as num?)?.toInt(),
      seatsSold: (row['seats_sold'] as num?)?.toInt() ?? 0,
      ratingAvg: (row['rating_avg'] as num?)?.toDouble() ?? 0,
      ratingCount: (row['rating_count'] as num?)?.toInt() ?? 0,
      status: row['status'] as String? ?? 'active',
    );
  }

  /// The columns every event query needs; joined with the host's name.
  static const String selectColumns =
      'id,host_id,title,description,event_type,location,pickup_location,'
      'starts_at,sales_close_at,poster_path,ticket_price_ugx,'
      'early_bird_price_ugx,early_bird_until,couples_price_ugx,max_tickets,'
      'seats_sold,rating_avg,rating_count,status';

  CampyEvent copyWith({
    String? posterPath,
    double? ratingAvg,
    int? ratingCount,
  }) => CampyEvent(
    id: id,
    hostId: hostId,
    hostName: hostName,
    title: title,
    description: description,
    eventType: eventType,
    location: location,
    pickupLocation: pickupLocation,
    startsAt: startsAt,
    salesCloseAt: salesCloseAt,
    posterPath: posterPath ?? this.posterPath,
    ticketPriceUgx: ticketPriceUgx,
    earlyBirdPriceUgx: earlyBirdPriceUgx,
    earlyBirdUntil: earlyBirdUntil,
    couplesPriceUgx: couplesPriceUgx,
    maxTickets: maxTickets,
    seatsSold: seatsSold,
    ratingAvg: ratingAvg ?? this.ratingAvg,
    ratingCount: ratingCount ?? this.ratingCount,
    status: status,
  );

  /// Compact representation kept in the offline cache so the host dashboard
  /// stays visible on a poor connection.
  Map<String, dynamic> toCacheJson() => {
    'id': id,
    'host_id': hostId,
    'host_name': hostName,
    'title': title,
    'description': description,
    'event_type': eventType,
    'location': location,
    'pickup_location': pickupLocation,
    'starts_at': startsAt.toIso8601String(),
    'sales_close_at': salesCloseAt.toIso8601String(),
    'poster_path': posterPath,
    'ticket_price_ugx': ticketPriceUgx,
    'early_bird_price_ugx': earlyBirdPriceUgx,
    'early_bird_until': earlyBirdUntil?.toIso8601String(),
    'couples_price_ugx': couplesPriceUgx,
    'max_tickets': maxTickets,
    'seats_sold': seatsSold,
    'rating_avg': ratingAvg,
    'rating_count': ratingCount,
    'status': status,
  };

  static CampyEvent fromCacheJson(Map<String, dynamic> json) => CampyEvent(
    id: json['id'] as String? ?? '',
    hostId: json['host_id'] as String? ?? '',
    hostName: json['host_name'] as String?,
    title: json['title'] as String? ?? 'Event',
    description: json['description'] as String? ?? '',
    eventType: json['event_type'] as String? ?? 'other',
    location: json['location'] as String?,
    pickupLocation: json['pickup_location'] as String?,
    startsAt:
        DateTime.tryParse(json['starts_at'] as String? ?? '') ?? DateTime.now(),
    salesCloseAt:
        DateTime.tryParse(json['sales_close_at'] as String? ?? '') ??
        DateTime.now(),
    posterPath: json['poster_path'] as String?,
    ticketPriceUgx: (json['ticket_price_ugx'] as num?)?.round() ?? 0,
    earlyBirdPriceUgx: (json['early_bird_price_ugx'] as num?)?.round(),
    earlyBirdUntil: DateTime.tryParse(
      json['early_bird_until'] as String? ?? '',
    ),
    couplesPriceUgx: (json['couples_price_ugx'] as num?)?.round(),
    maxTickets: (json['max_tickets'] as num?)?.toInt(),
    seatsSold: (json['seats_sold'] as num?)?.toInt() ?? 0,
    ratingAvg: (json['rating_avg'] as num?)?.toDouble() ?? 0,
    ratingCount: (json['rating_count'] as num?)?.toInt() ?? 0,
    status: json['status'] as String? ?? 'active',
  );
}

/// A ticket owned by a buyer (and scanned by its host).
class CampyTicket {
  const CampyTicket({
    required this.id,
    required this.eventId,
    required this.hostId,
    required this.buyerId,
    required this.ticketType,
    required this.seats,
    required this.totalUgx,
    required this.buyerName,
    required this.buyerPhone,
    required this.qrCode,
    required this.status,
    required this.createdAt,
    required this.eventTitle,
    required this.eventStartsAt,
    this.eventLocation,
    this.posterPath,
    this.hostName,
    this.redeemedAt,
  });

  final String id;
  final String eventId;
  final String hostId;
  final String buyerId;
  final String ticketType;
  final int seats;
  final int totalUgx;
  final String buyerName;
  final String buyerPhone;
  final String qrCode;
  final String status; // valid | redeemed | refunded
  final DateTime createdAt;
  final String eventTitle;
  final DateTime eventStartsAt;
  final String? eventLocation;
  final String? posterPath;
  final String? hostName;
  final DateTime? redeemedAt;

  bool get isRedeemed => status == 'redeemed';
  bool get isExpired =>
      !DateTime.now().isBefore(eventStartsAt.add(const Duration(hours: 24)));

  factory CampyTicket.fromRow(Map<String, dynamic> row) {
    final event = row['events'];
    final host = row['profiles'];
    return CampyTicket(
      id: row['id'] as String,
      eventId: row['event_id'] as String,
      hostId: row['host_id'] as String,
      buyerId: row['buyer_id'] as String,
      ticketType: row['ticket_type'] as String? ?? 'individual',
      seats: (row['seats'] as num?)?.toInt() ?? 1,
      totalUgx: (row['total_ugx'] as num?)?.round() ?? 0,
      buyerName: row['buyer_name'] as String? ?? '',
      buyerPhone: row['buyer_phone'] as String? ?? '',
      qrCode: row['qr_code'] as String? ?? '',
      status: row['status'] as String? ?? 'valid',
      createdAt:
          DateTime.tryParse(row['created_at'] as String? ?? '')?.toLocal() ??
          DateTime.now(),
      eventTitle: event is Map
          ? (event['title'] as String? ?? 'Event')
          : 'Event',
      eventStartsAt: event is Map
          ? (DateTime.tryParse(
                  event['starts_at'] as String? ?? '',
                )?.toLocal() ??
                DateTime.now())
          : DateTime.now(),
      eventLocation: event is Map ? event['location'] as String? : null,
      posterPath: event is Map ? event['poster_path'] as String? : null,
      hostName: host is Map ? host['name'] as String? : null,
      redeemedAt: DateTime.tryParse(
        row['redeemed_at'] as String? ?? '',
      )?.toLocal(),
    );
  }

  static const String selectColumns =
      'id,event_id,host_id,buyer_id,ticket_type,seats,total_ugx,buyer_name,'
      'buyer_phone,qr_code,status,created_at,redeemed_at,'
      'events(title,starts_at,location,poster_path),profiles!host_id(name)';

  /// Compact representation kept in the offline cache so the buyer's tickets
  /// stay visible on a poor connection.
  Map<String, dynamic> toCacheJson() => {
    'id': id,
    'event_id': eventId,
    'host_id': hostId,
    'buyer_id': buyerId,
    'ticket_type': ticketType,
    'seats': seats,
    'total_ugx': totalUgx,
    'buyer_name': buyerName,
    'buyer_phone': buyerPhone,
    'qr_code': qrCode,
    'status': status,
    'created_at': createdAt.toIso8601String(),
    'event_title': eventTitle,
    'event_starts_at': eventStartsAt.toIso8601String(),
    'event_location': eventLocation,
    'poster_path': posterPath,
    'host_name': hostName,
    'redeemed_at': redeemedAt?.toIso8601String(),
  };

  static CampyTicket fromCacheJson(Map<String, dynamic> json) => CampyTicket(
    id: json['id'] as String? ?? '',
    eventId: json['event_id'] as String? ?? '',
    hostId: json['host_id'] as String? ?? '',
    buyerId: json['buyer_id'] as String? ?? '',
    ticketType: json['ticket_type'] as String? ?? 'individual',
    seats: (json['seats'] as num?)?.toInt() ?? 1,
    totalUgx: (json['total_ugx'] as num?)?.round() ?? 0,
    buyerName: json['buyer_name'] as String? ?? '',
    buyerPhone: json['buyer_phone'] as String? ?? '',
    qrCode: json['qr_code'] as String? ?? '',
    status: json['status'] as String? ?? 'valid',
    createdAt:
        DateTime.tryParse(json['created_at'] as String? ?? '') ??
        DateTime.now(),
    eventTitle: json['event_title'] as String? ?? 'Event',
    eventStartsAt:
        DateTime.tryParse(json['event_starts_at'] as String? ?? '') ??
        DateTime.now(),
    eventLocation: json['event_location'] as String?,
    posterPath: json['poster_path'] as String?,
    hostName: json['host_name'] as String?,
    redeemedAt: DateTime.tryParse(json['redeemed_at'] as String? ?? ''),
  );
}

// ---------------------------------------------------------------------------
// Payment gateway seam
// ---------------------------------------------------------------------------

/// What the gateway needs to charge a mobile-money number.
class PaymentRequest {
  const PaymentRequest({
    required this.amountUgx,
    required this.phone,
    required this.name,
    required this.reference,
    this.description = '',
    this.operationId,
  });

  final int amountUgx;
  final String phone;
  final String name;
  final String reference;
  final String description;
  final String? operationId;
}

/// The outcome of a charge attempt.
class PaymentResult {
  const PaymentResult({
    required this.success,
    this.pending = false,
    this.providerReference,
    this.message,
  });

  final bool success;
  final bool pending;
  final String? providerReference;
  final String? message;
}

/// Contract implemented by the configured mobile-money provider.
abstract class PaymentGateway {
  Future<PaymentResult> charge(PaymentRequest request);
}

/// Placeholder gateway used only when no real provider is configured.
/// Never reports a fake success: charging must go through ObPay.
class PlaceholderPaymentGateway implements PaymentGateway {
  const PlaceholderPaymentGateway();

  @override
  Future<PaymentResult> charge(PaymentRequest request) async {
    return const PaymentResult(
      success: false,
      message:
          'Mobile money payments are not configured yet. Please try again later.',
    );
  }
}

/// Server-backed ObPay gateway. Credentials stay in Supabase Edge secrets.
class ObPayGateway implements PaymentGateway {
  const ObPayGateway(this.client);

  final SupabaseClient client;

  @override
  Future<PaymentResult> charge(PaymentRequest request) async {
    final isWithdrawal = request.description.toLowerCase().contains('withdraw');
    final isWalletDeposit = request.operationId != null && !isWithdrawal;
    final isTrackedWalletPayment = isWithdrawal || isWalletDeposit;
    try {
      final response = await client.functions.invoke(
        'obpay-gateway',
        body: {
          'action': isWithdrawal
              ? 'withdraw'
              : isWalletDeposit
              ? 'wallet_deposit'
              : 'deposit',
          if (request.operationId != null) 'operationId': request.operationId,
          'externalReference': request.reference,
          'amount': request.amountUgx,
          'msisdn': request.phone,
          'name': request.name,
          'reason': request.description,
        },
      );
      final payload = response.data;
      if (payload is! Map) {
        return PaymentResult(
          success: false,
          pending: isTrackedWalletPayment,
          providerReference: request.reference,
          message: isTrackedWalletPayment
              ? 'We could not confirm your payment. Check its status before trying again.'
              : 'ObPay returned no response.',
        );
      }
      final result = payload['result'];
      if (result is! Map) {
        return const PaymentResult(
          success: false,
          pending: true,
          message:
              'We could not confirm the payment status. Check again before retrying.',
        );
      }
      final data = result['data'];
      final reference = data is Map ? data['reference']?.toString() : null;
      final status = data is Map ? data['transactionStatus']?.toString() : null;
      final message = data is Map ? data['failureReason']?.toString() : null;
      final promptSent = data is Map && data['promptSent'] == true;
      final checkoutUrl = data is Map ? data['checkoutUrl']?.toString() : null;
      if (status == 'SUCCEEDED') {
        return PaymentResult(success: true, providerReference: reference);
      }
      if (status == 'PENDING') {
        final hint = promptSent
            ? 'Approve the payment on your phone. '
            : (checkoutUrl != null && checkoutUrl.startsWith('https://'))
            ? 'Complete the payment in the secure checkout. '
            : '';
        return PaymentResult(
          success: false,
          pending: true,
          providerReference: request.reference,
          message: '$hint${message ?? ''}'.trim().isEmpty
              ? (isTrackedWalletPayment
                    ? 'Your wallet payment is processing. Check its status before retrying.'
                    : 'Your payment is processing. Do not retry it yet.')
              : '$hint${message ?? ''}'.trim(),
        );
      }
      return PaymentResult(
        success: false,
        message:
            message ??
            'ObPay could not complete the payment. Check the details and try again.',
      );
    } on FunctionException catch (error) {
      final details = error.details;
      final serverMessage = details is Map && details['error'] is String
          ? (details['error'] as String).trim()
          : null;
      final notSubmitted = details is Map && details['submitted'] == false;
      if (notSubmitted) {
        return PaymentResult(
          success: false,
          pending: false,
          message: (serverMessage != null && serverMessage.isNotEmpty)
              ? serverMessage
              : 'Could not start the payment. Please try again.',
        );
      }
      final unconfirmed =
          isTrackedWalletPayment ||
          error.status >= 500 ||
          isNetworkError(error);
      return PaymentResult(
        success: false,
        pending: unconfirmed,
        providerReference: unconfirmed ? request.reference : null,
        message: (serverMessage != null && serverMessage.isNotEmpty)
            ? serverMessage
            : isTrackedWalletPayment
            ? 'We could not confirm your payment. Check its status before trying again.'
            : unconfirmed
            ? 'We could not confirm payment ${request.reference}. Do not retry until its status is verified.'
            : isNetworkError(error)
            ? noInternetMessage
            : 'The payment service is temporarily unavailable. Please try again.',
      );
    } catch (error) {
      final unconfirmed = isTrackedWalletPayment || isNetworkError(error);
      return PaymentResult(
        success: false,
        pending: unconfirmed,
        providerReference: unconfirmed ? request.reference : null,
        message: isTrackedWalletPayment
            ? 'We could not confirm your payment. Check its status before trying again.'
            : unconfirmed
            ? 'We could not confirm payment ${request.reference}. Do not retry until its status is verified.'
            : userFacingError(
                error,
                fallback:
                    'Could not connect to the payment service. Please try again.',
              ),
      );
    }
  }
}

/// Server-backed Nylon Pay gateway. Credentials stay in Supabase Edge secrets.
class NylonPayGateway implements PaymentGateway {
  const NylonPayGateway(this.client);

  final SupabaseClient client;

  @override
  Future<PaymentResult> charge(PaymentRequest request) async {
    final isWithdrawal = request.description.toLowerCase().contains('withdraw');
    final isWalletDeposit = request.operationId != null && !isWithdrawal;
    final isTrackedWalletPayment = isWithdrawal || isWalletDeposit;
    try {
      final response = await client.functions.invoke(
        'nylonpay-gateway',
        body: {
          'action': isWithdrawal
              ? 'withdraw'
              : isWalletDeposit
              ? 'wallet_deposit'
              : 'deposit',
          if (request.operationId != null) 'operationId': request.operationId,
          'externalReference': request.reference,
          'amount': request.amountUgx,
          'msisdn': request.phone,
          'name': request.name,
          'reason': request.description,
        },
      );
      final payload = response.data;
      if (payload is! Map) {
        return PaymentResult(
          success: false,
          pending: isTrackedWalletPayment,
          providerReference: request.reference,
          message: isTrackedWalletPayment
              ? 'We could not confirm your payment. Check its status before trying again.'
              : 'Nylon Pay returned no response.',
        );
      }
      final result = payload['result'];
      if (result is! Map) {
        return const PaymentResult(
          success: false,
          pending: true,
          message:
              'We could not confirm the payment status. Check again before retrying.',
        );
      }
      final data = result['data'];
      final reference = data is Map ? data['reference']?.toString() : null;
      final status = data is Map ? data['transactionStatus']?.toString() : null;
      if (status == 'SUCCEEDED') {
        return PaymentResult(success: true, providerReference: reference);
      }
      if (status == 'PENDING') {
        return PaymentResult(
          success: false,
          pending: true,
          providerReference: request.reference,
          message: isTrackedWalletPayment
              ? 'Your wallet payment is processing. Check its status before retrying.'
              : 'Your payment is processing. Do not retry it yet.',
        );
      }
      return const PaymentResult(
        success: false,
        message:
            'Nylon Pay could not complete the payment. Check the details and try again.',
      );
    } on FunctionException catch (error) {
      final details = error.details;
      final serverMessage = details is Map && details['error'] is String
          ? (details['error'] as String).trim()
          : null;
      final notSubmitted = details is Map && details['submitted'] == false;
      if (notSubmitted) {
        return PaymentResult(
          success: false,
          pending: false,
          message: (serverMessage != null && serverMessage.isNotEmpty)
              ? serverMessage
              : 'Could not start the payment. Please try again.',
        );
      }
      final unconfirmed =
          isTrackedWalletPayment ||
          error.status >= 500 ||
          isNetworkError(error);
      return PaymentResult(
        success: false,
        pending: unconfirmed,
        providerReference: unconfirmed ? request.reference : null,
        message: (serverMessage != null && serverMessage.isNotEmpty)
            ? serverMessage
            : isTrackedWalletPayment
            ? 'We could not confirm your payment. Check its status before trying again.'
            : unconfirmed
            ? 'We could not confirm payment ${request.reference}. Do not retry until its status is verified.'
            : isNetworkError(error)
            ? noInternetMessage
            : 'The payment service is temporarily unavailable. Please try again.',
      );
    } catch (error) {
      final unconfirmed = isTrackedWalletPayment || isNetworkError(error);
      return PaymentResult(
        success: false,
        pending: unconfirmed,
        providerReference: unconfirmed ? request.reference : null,
        message: isTrackedWalletPayment
            ? 'We could not confirm your payment. Check its status before trying again.'
            : unconfirmed
            ? 'We could not confirm payment ${request.reference}. Do not retry until its status is verified.'
            : userFacingError(
                error,
                fallback:
                    'Could not connect to the payment service. Please try again.',
              ),
      );
    }
  }
}

/// The single gateway the app charges through.
PaymentGateway campyPaymentGateway = const PlaceholderPaymentGateway();

// ---------------------------------------------------------------------------
// Services
// ---------------------------------------------------------------------------

/// Read/write path for events, tickets and ticket verification.
class EventsService {
  EventsService({required this.client});

  final SupabaseClient client;

  /// Live events for the home page and the browse list.
  Future<List<CampyEvent>> upcomingEvents({
    String? universityId,
    int limit = 20,
    bool rankByRating = false,
  }) async {
    var query = client
        .from('events')
        .select(CampyEvent.selectColumns)
        .eq('status', 'active')
        .gte('sales_close_at', DateTime.now().toUtc().toIso8601String());
    if (universityId != null) {
      query = query.or('university_id.eq.$universityId,university_id.is.null');
    }
    final rows = rankByRating
        ? await query
              .order('rating_avg', ascending: false)
              .order('rating_count', ascending: false)
              .order('starts_at', ascending: true)
              .limit(limit)
        : await query.order('starts_at', ascending: true).limit(limit);
    return [for (final row in rows) CampyEvent.fromRow(row)];
  }

  Future<int?> myEventRating(String eventId) async {
    final result = await client.rpc(
      'my_event_rating',
      params: {'p_event_id': eventId},
    );
    return (result as num?)?.toInt();
  }

  Future<EventRatingSummary> rateEvent({
    required String eventId,
    required int stars,
  }) async {
    final result = await client.rpc(
      'rate_event',
      params: {'p_event_id': eventId, 'p_stars': stars},
    );
    return EventRatingSummary.fromMap((result as Map).cast<String, dynamic>());
  }

  Future<CampyEvent?> eventById(String eventId) async {
    final row = await client
        .from('events')
        .select(CampyEvent.selectColumns)
        .eq('id', eventId)
        .maybeSingle();
    return row == null ? null : CampyEvent.fromRow(row);
  }

  Future<String> advertiseEvent({
    required String eventId,
    required int? tierUgx,
    required bool includeSpotlight,
    required bool includePopup,
    required String pin,
  }) async {
    final result = await client.rpc(
      'advertise_event',
      params: {
        'p_event_id': eventId,
        'p_tier_ugx': tierUgx,
        'p_include_spotlight': includeSpotlight,
        'p_include_popup': includePopup,
        'p_pin': pin,
      },
    );
    return result as String;
  }

  /// Events the signed-in member is hosting, newest first.
  Future<List<CampyEvent>> hostedEvents() async {
    final userId = client.auth.currentUser?.id;
    if (userId == null) return const [];
    final rows = await client
        .from('events')
        .select(CampyEvent.selectColumns)
        .eq('host_id', userId)
        .order('starts_at', ascending: false);
    return [for (final row in rows) CampyEvent.fromRow(row)];
  }

  /// Tickets the signed-in member bought, newest event first.
  Future<List<CampyTicket>> myTickets() async {
    final userId = client.auth.currentUser?.id;
    if (userId == null) return const [];
    final rows = await client
        .from('event_tickets')
        .select(CampyTicket.selectColumns)
        .eq('buyer_id', userId)
        .order('created_at', ascending: false);
    return [for (final row in rows) CampyTicket.fromRow(row)];
  }

  /// Every ticket sold for one of the host's events (for monitoring).
  Future<List<CampyTicket>> ticketsForHost() async {
    final userId = client.auth.currentUser?.id;
    if (userId == null) return const [];
    final rows = await client
        .from('event_tickets')
        .select(CampyTicket.selectColumns)
        .eq('host_id', userId)
        .order('created_at', ascending: false);
    return [for (final row in rows) CampyTicket.fromRow(row)];
  }

  /// Creates an event and returns its new id.
  Future<String> createEvent({
    required String title,
    required String description,
    required String eventType,
    String? location,
    String? pickupLocation,
    required DateTime startsAt,
    required int ticketPriceUgx,
    int? earlyBirdPriceUgx,
    DateTime? earlyBirdUntil,
    int? couplesPriceUgx,
    int? maxTickets,
    String? universityId,
  }) async {
    final id = await client.rpc(
      'create_event',
      params: {
        'p_title': title,
        'p_description': description,
        'p_event_type': eventType,
        'p_location': location,
        'p_pickup_location': pickupLocation,
        'p_starts_at': startsAt.toUtc().toIso8601String(),
        'p_ticket_price': ticketPriceUgx,
        'p_early_bird_price': earlyBirdPriceUgx,
        'p_early_bird_until': earlyBirdUntil?.toUtc().toIso8601String(),
        'p_couples_price': couplesPriceUgx,
        'p_max_tickets': maxTickets,
        'p_university_id': universityId,
      },
    );
    return id as String;
  }

  /// Updates a hosted event without changing the existing ticket records.
  Future<void> updateEvent({
    required String eventId,
    required String title,
    required String description,
    required String eventType,
    String? location,
    String? pickupLocation,
    required DateTime startsAt,
    required int ticketPriceUgx,
    int? earlyBirdPriceUgx,
    DateTime? earlyBirdUntil,
    int? couplesPriceUgx,
    int? maxTickets,
  }) async {
    await client.rpc(
      'update_event',
      params: {
        'p_event_id': eventId,
        'p_title': title,
        'p_description': description,
        'p_event_type': eventType,
        'p_location': location,
        'p_pickup_location': pickupLocation,
        'p_starts_at': startsAt.toUtc().toIso8601String(),
        'p_ticket_price': ticketPriceUgx,
        'p_early_bird_price': earlyBirdPriceUgx,
        'p_early_bird_until': earlyBirdUntil?.toUtc().toIso8601String(),
        'p_couples_price': couplesPriceUgx,
        'p_max_tickets': maxTickets,
      },
    );
  }

  /// Uploads the poster and points the event at it.
  Future<String> uploadPoster({
    required String userId,
    required String eventId,
    required Uint8List bytes,
  }) async {
    final storage = StorageService(client: client);
    final path = storage.buildPath(
      userId: userId,
      folder: 'events/$eventId',
      name: 'poster_${DateTime.now().millisecondsSinceEpoch}.jpg',
    );
    await storage.upload(path: path, bytes: bytes, contentType: 'image/jpeg');
    await client.rpc(
      'set_event_poster',
      params: {'p_event_id': eventId, 'p_poster_path': path},
    );
    return path;
  }

  /// Live price / availability for one ticket type.
  Future<EventTicketQuote> quote(String eventId, String ticketType) async {
    final row = await client.rpc(
      'event_ticket_quote',
      params: {'p_event_id': eventId, 'p_ticket_type': ticketType},
    );
    return EventTicketQuote.fromRpc((row as Map).cast<String, dynamic>());
  }

  /// Charges through [campyPaymentGateway] and, on success, records the ticket.
  /// Returns the purchased ticket details.
  Future<CampyTicket> purchaseTicket({
    required CampyEvent event,
    required String ticketType,
    required String buyerName,
    required String buyerPhone,
  }) async {
    final quote = await this.quote(event.id, ticketType);
    final payment = await campyPaymentGateway.charge(
      PaymentRequest(
        amountUgx: quote.unitPriceUgx,
        phone: buyerPhone,
        name: buyerName,
        reference: createPaymentReference(),
        description: 'Ticket · ${event.title}',
      ),
    );
    if (payment.pending) {
      throw PaymentPendingException(
        payment.message ??
            'Your ticket payment is processing. Do not retry yet.',
        reference: payment.providerReference,
      );
    }
    if (!payment.success) {
      throw PaymentDeclinedException(
        payment.message ?? 'The payment was not completed.',
      );
    }
    final result = await client.rpc(
      'purchase_event_ticket',
      params: {
        'p_event_id': event.id,
        'p_ticket_type': ticketType,
        'p_buyer_name': buyerName,
        'p_buyer_phone': buyerPhone,
        'p_payment_ref': payment.providerReference ?? '',
      },
    );
    final map = (result as Map).cast<String, dynamic>();
    final ticketId = map['ticket_id'] as String;
    final rows = await client
        .from('event_tickets')
        .select(CampyTicket.selectColumns)
        .eq('id', ticketId)
        .limit(1);
    return CampyTicket.fromRow(rows.first);
  }

  /// Verifies one QR code at the gate. Creates the redemption on first scan.
  ///
  /// When [eventId] is given the gate is scoped to that event: a ticket for a
  /// different event is rejected as invalid, even if the host owns both.
  Future<ScanOutcome> scanTicket(String qrCode, {String? eventId}) async {
    final result = await client.rpc(
      'scan_event_ticket',
      params: {
        'p_qr_code': qrCode,
        if (eventId != null && eventId.isNotEmpty) 'p_event_id': eventId,
      },
    );
    return ScanOutcome.fromRpc((result as Map).cast<String, dynamic>());
  }
}

class EventRatingSummary {
  const EventRatingSummary({required this.average, required this.count});

  final double average;
  final int count;

  factory EventRatingSummary.fromMap(Map<String, dynamic> map) =>
      EventRatingSummary(
        average: (map['rating_avg'] as num?)?.toDouble() ?? 0,
        count: (map['rating_count'] as num?)?.toInt() ?? 0,
      );
}

/// Price/availability for a ticket type, as returned by `event_ticket_quote`.
class EventTicketQuote {
  const EventTicketQuote({
    required this.ticketType,
    required this.unitPriceUgx,
    required this.seats,
    required this.salesClosed,
    required this.soldOut,
    this.remaining,
  });

  final String ticketType;
  final int unitPriceUgx;
  final int seats;
  final bool salesClosed;
  final bool soldOut;
  final int? remaining;

  factory EventTicketQuote.fromRpc(Map<String, dynamic> row) =>
      EventTicketQuote(
        ticketType: row['ticket_type'] as String? ?? 'individual',
        unitPriceUgx: (row['unit_price_ugx'] as num?)?.round() ?? 0,
        seats: (row['seats'] as num?)?.toInt() ?? 1,
        salesClosed: row['sales_closed'] == true,
        soldOut: row['sold_out'] == true,
        remaining: (row['remaining'] as num?)?.toInt(),
      );
}

/// The result of scanning a ticket at the gate.
class ScanOutcome {
  const ScanOutcome({
    required this.status,
    required this.message,
    this.buyerName,
    this.ticketType,
    this.seats = 1,
    this.eventTitle,
    this.redeemedAt,
  });

  /// ok | redeemed | invalid
  final String status;
  final String message;
  final String? buyerName;
  final String? ticketType;
  final int seats;
  final String? eventTitle;
  final DateTime? redeemedAt;

  bool get isValid => status == 'ok';
  bool get isAlreadyRedeemed => status == 'redeemed';

  factory ScanOutcome.fromRpc(Map<String, dynamic> row) => ScanOutcome(
    status: row['status'] as String? ?? 'invalid',
    message: row['message'] as String? ?? '',
    buyerName: row['buyer_name'] as String?,
    ticketType: row['ticket_type'] as String?,
    seats: (row['seats'] as num?)?.toInt() ?? 1,
    eventTitle: row['event_title'] as String?,
    redeemedAt: DateTime.tryParse(
      row['redeemed_at'] as String? ?? '',
    )?.toLocal(),
  );
}

/// Raised when the payment gateway declines a charge.
class PaymentDeclinedException implements Exception {
  PaymentDeclinedException(this.message);
  final String message;
  @override
  String toString() => message;
}

class PaymentPendingException implements Exception {
  PaymentPendingException(this.message, {this.reference});
  final String message;
  final String? reference;

  @override
  String toString() => message;
}
