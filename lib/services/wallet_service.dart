import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'events_service.dart';

/// The mobile-money networks Campy supports in Uganda.
enum MomoNetwork { mtn, airtel, other }

/// Guesses the network from the phone number so the right brand shows up.
/// Buyers can still switch manually if the guess is wrong.
MomoNetwork detectMomoNetwork(String phone) {
  var digits = phone.replaceAll(RegExp(r'\D'), '');
  if (digits.startsWith('256')) digits = digits.substring(3);
  if (digits.startsWith('0')) digits = digits.substring(1);
  if (digits.length < 2) return MomoNetwork.other;
  final prefix = digits.substring(0, 2);
  if (const {'76', '77', '78', '39', '31'}.contains(prefix)) {
    return MomoNetwork.mtn;
  }
  if (const {'70', '74', '75', '20', '71'}.contains(prefix)) {
    return MomoNetwork.airtel;
  }
  return MomoNetwork.other;
}

String momoNetworkLabel(MomoNetwork network) => switch (network) {
  MomoNetwork.mtn => 'MTN Mobile Money',
  MomoNetwork.airtel => 'Airtel Money',
  MomoNetwork.other => 'Mobile money',
};

/// One line of the wallet ledger.
class WalletTransaction {
  const WalletTransaction({
    required this.id,
    required this.direction,
    required this.source,
    required this.amountUgx,
    required this.description,
    required this.createdAt,
  });

  final String id;
  final String direction; // credit | debit
  final String
  source; // product | event | tutoring | rent | withdrawal | adjustment | deposit | transfer
  final int amountUgx;
  final String description;
  final DateTime createdAt;

  factory WalletTransaction.fromRow(Map<String, dynamic> row) =>
      WalletTransaction(
        id: row['id'] as String,
        direction: row['direction'] as String? ?? 'credit',
        source: row['source'] as String? ?? 'adjustment',
        amountUgx: (row['amount_ugx'] as num?)?.round() ?? 0,
        description: row['description'] as String? ?? '',
        createdAt:
            DateTime.tryParse(row['created_at'] as String? ?? '')?.toLocal() ??
            DateTime.now(),
      );
}

/// How an order, ticket or deposit is settled.
enum PaymentMethod { mobileMoney, wallet }

String paymentMethodLabel(PaymentMethod method) => switch (method) {
  PaymentMethod.mobileMoney => 'Mobile money',
  PaymentMethod.wallet => 'Campy wallet',
};

/// A member's wallet card: the scannable account number and its balance.
class WalletAccount {
  const WalletAccount({
    required this.accountNumber,
    required this.balanceUgx,
    required this.hasPin,
    this.name,
  });

  final String accountNumber;
  final int balanceUgx;
  final bool hasPin;
  final String? name;

  factory WalletAccount.fromRpc(Map<String, dynamic> row) => WalletAccount(
    accountNumber: row['account_number'] as String? ?? '',
    balanceUgx: (row['balance_ugx'] as num?)?.round() ?? 0,
    hasPin: row['has_pin'] == true,
    name: row['name'] as String?,
  );
}

/// The result of looking up an account number before a transfer, used to show
/// the owner's name for verification.
class AccountLookup {
  const AccountLookup({
    required this.accountNumber,
    this.name,
    this.isSelf = false,
  });

  final String accountNumber;
  final String? name;
  final bool isSelf;

  factory AccountLookup.fromRpc(Map<String, dynamic> row) => AccountLookup(
    accountNumber: row['account_number'] as String? ?? '',
    name: row['name'] as String?,
    isSelf: row['is_self'] == true,
  );
}

/// A completed wallet-to-wallet transfer.
class TransferReceipt {
  const TransferReceipt({
    required this.balanceUgx,
    required this.accountNumber,
    this.recipientName,
  });

  final int balanceUgx;
  final String accountNumber;
  final String? recipientName;

  factory TransferReceipt.fromRpc(Map<String, dynamic> row) => TransferReceipt(
    balanceUgx: (row['balance_ugx'] as num?)?.round() ?? 0,
    accountNumber: row['account_number'] as String? ?? '',
    recipientName: row['recipient_name'] as String?,
  );
}

/// Live fee quote for withdrawing money from the Campy wallet via ObPay.
class WithdrawalQuote {
  const WithdrawalQuote({
    required this.amountUgx,
    required this.minimumUgx,
    required this.providerFeeUgx,
    required this.platformFeeUgx,
    required this.totalDebitUgx,
  });

  final int amountUgx;
  final int minimumUgx;
  final int providerFeeUgx;
  final int platformFeeUgx;
  final int totalDebitUgx;

  factory WithdrawalQuote.fallback(int amountUgx) {
    final platformFee = WalletService.feeUgx(amountUgx);
    final obpayFee = WalletService.estimatedObpayPayoutFeeUgx(amountUgx);
    return WithdrawalQuote(
      amountUgx: amountUgx,
      minimumUgx: WalletService.minWithdrawalUgx,
      providerFeeUgx: obpayFee,
      platformFeeUgx: platformFee,
      totalDebitUgx: amountUgx + obpayFee + platformFee,
    );
  }
}

/// Read/write path for a member's wallet: balance, ledger, deposits,
/// withdrawals, transfers, the PIN and the scannable account number.
class WalletService {
  WalletService({required this.client});

  final SupabaseClient client;

  Future<int> balance() async {
    final userId = client.auth.currentUser?.id;
    if (userId == null) return 0;
    final row = await client
        .from('wallets')
        .select('balance_ugx')
        .eq('user_id', userId)
        .maybeSingle();
    if (row != null) return (row['balance_ugx'] as num?)?.round() ?? 0;
    // No wallet row yet (e.g. an account created before the wallet trigger):
    // `wallet_my_account` creates it on first read, so the balance is real
    // instead of always showing an empty wallet.
    try {
      final account = await this.account();
      return account.balanceUgx;
    } catch (_) {
      return 0;
    }
  }

  Future<List<WalletTransaction>> transactions({int limit = 100}) async {
    final userId = client.auth.currentUser?.id;
    if (userId == null) return const [];
    final rows = await client
        .from('wallet_transactions')
        .select()
        .eq('user_id', userId)
        .order('created_at', ascending: false)
        .limit(limit);
    return [for (final row in rows) WalletTransaction.fromRow(row)];
  }

  /// Asks ObPay in parallel for the latest status of each reserved wallet
  /// payment. Returns true when at least one pending request was checked so
  /// callers can refresh the balance in the background without blocking load.
  Future<bool> reconcilePendingPayments() async {
    final results = await Future.wait<dynamic>([
      client.rpc('wallet_pending_withdrawals'),
      client.rpc('wallet_pending_deposits'),
    ]);
    final references = <String>[];
    for (final result in results) {
      if (result is! List) continue;
      for (final item in result) {
        if (item is Map && item['external_reference'] is String) {
          references.add(item['external_reference'] as String);
        }
      }
    }
    if (references.isEmpty) return false;

    await Future.wait(
      references.map((reference) async {
        try {
          await client.functions.invoke(
            'obpay-gateway',
            body: {'action': 'status', 'externalReference': reference},
          );
        } on FunctionException catch (error) {
          debugPrint(
            'Could not reconcile a pending wallet payment '
            '(HTTP ${error.status}).',
          );
        }
      }),
    );
    return true;
  }

  /// Marks the user's pending deposit request(s) as failed so they can
  /// immediately start a fresh deposit after cancelling.
  Future<bool> cancelPendingDeposit({String? reference}) async {
    final result = await client.rpc(
      'wallet_cancel_pending_deposit',
      params: {'p_external_reference': reference},
    );
    return result == true;
  }

  /// Releases an unsubmitted withdrawal immediately (returns amount + fees).
  Future<bool> cancelUnsubmittedWithdrawal() async {
    final result = await client.rpc('wallet_release_unsubmitted_withdrawal');
    return result == true;
  }

  /// The signed-in member's account card (creates the wallet on first call).
  Future<WalletAccount> account() async {
    final result = await client.rpc('wallet_my_account');
    return WalletAccount.fromRpc((result as Map).cast<String, dynamic>());
  }

  /// Looks up who owns an account number so the sender can verify the name.
  Future<AccountLookup> resolveAccount(String accountNumber) async {
    final result = await client.rpc(
      'wallet_resolve_account',
      params: {'p_account': accountNumber.trim()},
    );
    return AccountLookup.fromRpc((result as Map).cast<String, dynamic>());
  }

  /// Sets or replaces the four-digit wallet PIN.
  Future<void> setPin(String pin, {String? current}) async {
    await client.rpc(
      'wallet_set_pin',
      params: {'p_pin': pin, 'p_current': current},
    );
  }

  /// Confirms a PIN without moving money.
  Future<bool> checkPin(String pin) async {
    final result = await client.rpc('wallet_check_pin', params: {'p_pin': pin});
    return result == true;
  }

  /// Tops up the wallet from mobile money and returns the new balance.
  Future<int> deposit({
    required int amountUgx,
    required String phone,
    required String network,
  }) async {
    final reservation = await client.rpc(
      'wallet_begin_deposit',
      params: {'p_amount': amountUgx, 'p_phone': phone, 'p_network': network},
    );
    if (reservation is! Map) {
      throw const FormatException('Could not prepare your deposit.');
    }
    final request = Map<String, dynamic>.from(reservation);
    final operationId = request['id']?.toString();
    final reference = request['external_reference']?.toString();
    if (operationId == null || reference == null) {
      throw const FormatException('Could not prepare your deposit.');
    }

    final payment = await campyPaymentGateway.charge(
      PaymentRequest(
        amountUgx: amountUgx,
        phone: phone,
        name: '',
        reference: reference,
        operationId: operationId,
        description: 'Campy wallet deposit',
      ),
    );
    if (payment.pending) {
      throw PaymentPendingException(
        payment.message ??
            'Your deposit is processing. Check its status before retrying.',
        reference: payment.providerReference ?? reference,
      );
    }
    if (!payment.success) {
      throw PaymentDeclinedException(
        payment.message ?? 'The deposit was not completed.',
      );
    }
    return (await account()).balanceUgx;
  }

  /// Sends money from the wallet to mobile money and returns the new balance.
  Future<int> withdraw({
    required int amountUgx,
    required String phone,
    required String network,
    required String pin,
    required int providerFeeUgx,
  }) async {
    await client.rpc('wallet_release_unsubmitted_withdrawal');
    final reservation = await client.rpc(
      'wallet_begin_withdrawal',
      params: {
        'p_amount': amountUgx,
        'p_phone': phone,
        'p_network': network,
        'p_pin': pin,
        'p_provider_fee_ugx': providerFeeUgx,
      },
    );
    if (reservation is! Map) {
      throw const FormatException('Could not prepare your withdrawal.');
    }
    final request = Map<String, dynamic>.from(reservation);
    final operationId = request['id']?.toString();
    final reference = request['external_reference']?.toString();
    if (operationId == null || reference == null) {
      throw const FormatException('Could not prepare your withdrawal.');
    }

    final payment = await campyPaymentGateway.charge(
      PaymentRequest(
        amountUgx: amountUgx,
        phone: phone,
        name: '',
        reference: reference,
        operationId: operationId,
        description: 'Campy wallet withdrawal',
      ),
    );
    if (payment.pending) {
      throw PaymentPendingException(
        payment.message ??
            'Your withdrawal is processing. Check its status before retrying.',
        reference: payment.providerReference ?? reference,
      );
    }
    if (!payment.success) {
      throw PaymentDeclinedException(
        payment.message ??
            'ObPay could not complete the withdrawal. Please try again.',
      );
    }
    return (request['balance_ugx'] as num).round();
  }

  static const int minWithdrawalUgx = 2000;

  static int feeUgx(int amountUgx) => (amountUgx * 35 + 500) ~/ 1000;

  /// Local estimate matching ObPay's documented UGX payout fee rule
  /// (4.5%, floor UGX 1,000). The live quote from `obpay-gateway` overrides it.
  static int estimatedObpayPayoutFeeUgx(int amountUgx) {
    final percentFee = (amountUgx * 45 + 999) ~/ 1000;
    return percentFee < 1000 ? 1000 : percentFee;
  }

  /// Fetches the live ObPay UGX payout fee so the member sees and covers the
  /// exact total (`amount + ObPay fee + 3.5% Campy fee`) before confirming.
  Future<WithdrawalQuote> quoteWithdrawal(int amountUgx) async {
    try {
      final response = await client.functions.invoke(
        'obpay-gateway',
        body: {'action': 'payout_quote', 'amount': amountUgx},
      );
      final data = response.data;
      if (data is Map) {
        final providerFee = (data['providerFeeUgx'] as num?)?.round();
        final platformFee = (data['platformFeeUgx'] as num?)?.round();
        final minimum = (data['minimumUgx'] as num?)?.round();
        final total = (data['totalDebitUgx'] as num?)?.round();
        if (providerFee != null &&
            platformFee != null &&
            minimum != null &&
            total != null) {
          return WithdrawalQuote(
            amountUgx: amountUgx,
            minimumUgx: minimum,
            providerFeeUgx: providerFee,
            platformFeeUgx: platformFee,
            totalDebitUgx: total,
          );
        }
      }
    } catch (_) {
      // Fall back to the documented ObPay rule; the server still verifies live.
    }
    return WithdrawalQuote.fallback(amountUgx);
  }

  /// Moves money to another Campy account.
  Future<TransferReceipt> transfer({
    required String toAccount,
    required int amountUgx,
    required String pin,
    String note = '',
  }) async {
    final result = await client.rpc(
      'wallet_transfer',
      params: {
        'p_to_account': toAccount.trim(),
        'p_amount': amountUgx,
        'p_pin': pin,
        'p_note': note.trim(),
      },
    );
    return TransferReceipt.fromRpc((result as Map).cast<String, dynamic>());
  }
}

/// Buys listings and tickets, charging the wallet or mobile money.
class PaymentsService {
  PaymentsService({required this.client});

  final SupabaseClient client;

  /// Pays for a listing from the Campy wallet. The money is held by Campy
  /// until the deal completes and refunded if the seller declines.
  Future<String> payListingWithWallet({
    required String listingId,
    required int quantity,
    required String pin,
  }) async {
    final result = await client.rpc(
      'purchase_listing_wallet',
      params: {'p_listing_id': listingId, 'p_quantity': quantity, 'p_pin': pin},
    );
    return result as String;
  }

  /// Pays for a listing with mobile money (charged through the gateway first).
  Future<String> payListingWithMomo({
    required String listingId,
    required int quantity,
    required String phone,
    required String reference,
    required int amountUgx,
  }) async {
    final payment = await campyPaymentGateway.charge(
      PaymentRequest(
        amountUgx: amountUgx,
        phone: phone,
        name: '',
        reference: reference,
        description: 'Campy order',
      ),
    );
    if (payment.pending) {
      throw PaymentPendingException(
        payment.message ??
            'Your order payment is processing. Do not retry yet.',
        reference: payment.providerReference ?? reference,
      );
    }
    if (!payment.success) {
      throw PaymentDeclinedException(
        payment.message ?? 'The payment was not completed.',
      );
    }
    final result = await client.rpc(
      'purchase_listing_momo',
      params: {
        'p_listing_id': listingId,
        'p_quantity': quantity,
        'p_phone': phone,
        'p_ref': payment.providerReference ?? reference,
      },
    );
    return result as String;
  }

  /// Records a listing as paid by mobile money after the gateway has already
  /// been charged once (used when a cart is settled in a single prompt).
  Future<String> recordListingMomo({
    required String listingId,
    required int quantity,
    required String phone,
    required String reference,
  }) async {
    final result = await client.rpc(
      'purchase_listing_momo',
      params: {
        'p_listing_id': listingId,
        'p_quantity': quantity,
        'p_phone': phone,
        'p_ref': reference,
      },
    );
    return result as String;
  }

  /// Buys an event ticket straight from the wallet and returns the ticket.
  Future<CampyTicket> payTicketWithWallet({
    required CampyEvent event,
    required String ticketType,
    required String buyerName,
    required String buyerPhone,
    required String pin,
  }) async {
    final result = await client.rpc(
      'purchase_event_ticket_wallet',
      params: {
        'p_event_id': event.id,
        'p_ticket_type': ticketType,
        'p_buyer_name': buyerName,
        'p_buyer_phone': buyerPhone,
        'p_pin': pin,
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
}
