import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../services/events_service.dart';
import '../../services/user_facing_errors.dart';
import '../../services/wallet_service.dart';
import '../../widgets/payment_ui.dart';

const _orange = Color(0xFFF36B21);
const _navy = Color(0xFF172746);
const _teal = Color(0xFF2E8E86);

/// Payload encoded in the wallet QR so a scan can be told apart from a ticket.
String campyWalletQr(String accountNumber) => 'campy:wallet:$accountNumber';

/// Pulls a Campy account number out of a typed value or a scanned QR.
String? parseCampyAccount(String raw) {
  final text = raw.trim();
  final tagged = RegExp(
    r'campy:wallet:(\d{6,14})',
    caseSensitive: false,
  ).firstMatch(text);
  if (tagged != null) return tagged.group(1);
  if (RegExp(r'^\d{6,14}$').hasMatch(text)) return text;
  return null;
}

/// The signed-in member's wallet: balance, a scannable account number,
/// deposit, withdraw, transfers, and the ledger.
class WalletPage extends StatefulWidget {
  const WalletPage({super.key, required this.client});

  final SupabaseClient client;

  @override
  State<WalletPage> createState() => _WalletPageState();
}

class _WalletPageState extends State<WalletPage> {
  late Future<_WalletData> _data = _load();

  WalletService get _wallet => WalletService(client: widget.client);

  Future<_WalletData> _load() async {
    // Load the balance and ledger in parallel immediately — never block the
    // wallet screen waiting on ObPay status polling. Reconcile any pending
    // payments in the background and refresh quietly if any existed.
    final accountFuture = _wallet.account();
    final transactionsFuture = _wallet.transactions();
    final data = _WalletData(
      account: await accountFuture,
      transactions: await transactionsFuture,
    );
    unawaited(_reconcileInBackground());
    return data;
  }

  Future<void> _reconcileInBackground() async {
    try {
      final checked = await _wallet.reconcilePendingPayments();
      if (checked && mounted) {
        final refreshed = _WalletData(
          account: await _wallet.account(),
          transactions: await _wallet.transactions(),
        );
        if (mounted) setState(() => _data = Future.value(refreshed));
      }
    } catch (error, stackTrace) {
      debugPrint('Wallet payment status reconciliation failed: $error');
      debugPrintStack(stackTrace: stackTrace);
    }
  }

  Future<void> _refresh() async {
    setState(() => _data = _load());
    await _data;
  }

  void _snack(String text, {bool error = false}) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(text),
          backgroundColor: error ? Theme.of(context).colorScheme.error : null,
        ),
      );
  }

  Future<void> _deposit() async {
    final ok = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) =>
            _MomoMovementPage(client: widget.client, kind: _MomoKind.deposit),
      ),
    );
    if (ok == true) {
      _snack('Deposit added to your wallet.');
      await _refresh();
    }
  }

  Future<void> _withdraw() async {
    final ready = await ensureWalletPin(context, client: widget.client);
    if (!ready || !mounted) return;
    final ok = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) =>
            _MomoMovementPage(client: widget.client, kind: _MomoKind.withdraw),
      ),
    );
    if (ok == true) {
      _snack('Withdrawal status updated. Check your transactions.');
      await _refresh();
    }
  }

  Future<void> _send() async {
    final ready = await ensureWalletPin(context, client: widget.client);
    if (!ready || !mounted) return;
    final ok = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => _TransferPage(client: widget.client),
      ),
    );
    if (ok == true) {
      _snack('Transfer sent.');
      await _refresh();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Wallet')),
      body: RefreshIndicator(
        onRefresh: _refresh,
        child: FutureBuilder<_WalletData>(
          future: _data,
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return const _Message(
                'Could not load your wallet. Pull to try again.',
              );
            }
            if (!snapshot.hasData) {
              return const Center(child: CircularProgressIndicator());
            }
            final data = snapshot.data!;
            return ListView(
              padding: const EdgeInsets.fromLTRB(18, 18, 18, 32),
              children: [
                _balanceCard(data.account),
                const SizedBox(height: 14),
                _actions(),
                const SizedBox(height: 18),
                _accountCard(data.account),
                const SizedBox(height: 24),
                Text(
                  'Transactions',
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w900,
                    color: Theme.of(context).colorScheme.onSurface,
                  ),
                ),
                const SizedBox(height: 8),
                if (data.transactions.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 28),
                    child: Text(
                      'Deposits, transfers, sales and withdrawals will show up here.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  )
                else
                  for (final tx in data.transactions) _transactionTile(tx),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _balanceCard(WalletAccount account) {
    return Container(
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [_navy, _teal],
        ),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.account_balance_wallet_rounded,
                color: Colors.white70,
                size: 20,
              ),
              const SizedBox(width: 8),
              Text(
                'Wallet balance',
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.8),
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Text(
            formatUgx(account.balanceUgx),
            style: const TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.w900,
              fontSize: 30,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            account.hasPin
                ? 'Protected with your wallet PIN.'
                : 'Set a PIN before you pay, send or withdraw.',
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.75),
              fontSize: 12,
            ),
          ),
        ],
      ),
    );
  }

  Widget _actions() {
    return Row(
      children: [
        Expanded(
          child: _ActionButton(
            icon: Icons.south_west_rounded,
            label: 'Deposit',
            onTap: _deposit,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _ActionButton(
            icon: Icons.north_east_rounded,
            label: 'Withdraw',
            onTap: _withdraw,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _ActionButton(
            icon: Icons.send_rounded,
            label: 'Send',
            onTap: _send,
          ),
        ),
      ],
    );
  }

  Widget _accountCard(WalletAccount account) {
    final number = account.accountNumber;
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Row(
        children: [
          if (number.isNotEmpty)
            Container(
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(12),
              ),
              child: QrImageView(
                data: campyWalletQr(number),
                size: 92,
                padding: EdgeInsets.zero,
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
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Account number',
                  style: TextStyle(
                    color: scheme.onSurfaceVariant,
                    fontWeight: FontWeight.w700,
                    fontSize: 12,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  number.isEmpty ? '—' : _spaced(number),
                  style: TextStyle(
                    color: scheme.onSurface,
                    fontWeight: FontWeight.w900,
                    fontSize: 18,
                    letterSpacing: 0.4,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  'Someone can scan this code to confirm it is yours before they send money.',
                  style: TextStyle(
                    color: scheme.onSurfaceVariant,
                    fontSize: 12,
                    height: 1.35,
                  ),
                ),
                const SizedBox(height: 8),
                TextButton.icon(
                  onPressed: number.isEmpty
                      ? null
                      : () async {
                          await Clipboard.setData(ClipboardData(text: number));
                          _snack('Account number copied.');
                        },
                  icon: const Icon(Icons.copy_rounded, size: 16),
                  label: const Text('Copy number'),
                  style: TextButton.styleFrom(foregroundColor: scheme.primary),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _transactionTile(WalletTransaction tx) {
    final credit = tx.direction == 'credit';
    final scheme = Theme.of(context).colorScheme;
    final color = credit ? scheme.primary : scheme.error;
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Row(
        children: [
          CircleAvatar(
            radius: 20,
            backgroundColor: color.withValues(alpha: 0.12),
            child: Icon(_sourceIcon(tx.source), size: 20, color: color),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  tx.description.isEmpty
                      ? _sourceLabel(tx.source)
                      : tx.description,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: scheme.onSurface,
                    fontWeight: FontWeight.w800,
                    fontSize: 13.5,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '${_sourceLabel(tx.source)} · ${formatEventDay(tx.createdAt)}',
                  style: TextStyle(
                    color: scheme.onSurfaceVariant,
                    fontSize: 11.5,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Text(
            '${credit ? '+' : '-'}${formatUgx(tx.amountUgx)}',
            style: TextStyle(
              color: color,
              fontWeight: FontWeight.w900,
              fontSize: 14,
            ),
          ),
        ],
      ),
    );
  }

  IconData _sourceIcon(String source) => switch (source) {
    'product' => Icons.sell_outlined,
    'event' => Icons.celebration_outlined,
    'tutoring' => Icons.school_outlined,
    'rent' => Icons.key_outlined,
    'withdrawal' => Icons.north_east_rounded,
    'deposit' => Icons.south_west_rounded,
    'transfer' => Icons.swap_horiz_rounded,
    _ => Icons.tune_rounded,
  };

  String _sourceLabel(String source) => switch (source) {
    'product' => 'Sale',
    'event' => 'Event ticket',
    'tutoring' => 'Tutoring',
    'rent' => 'Rental',
    'withdrawal' => 'Withdrawal',
    'deposit' => 'Deposit',
    'transfer' => 'Transfer',
    _ => 'Adjustment',
  };
}

String _spaced(String number) {
  final buffer = StringBuffer();
  for (var i = 0; i < number.length; i++) {
    if (i > 0 && i % 3 == 0) buffer.write(' ');
    buffer.write(number[i]);
  }
  return buffer.toString();
}

class _WalletData {
  const _WalletData({required this.account, required this.transactions});

  final WalletAccount account;
  final List<WalletTransaction> transactions;
}

class _ActionButton extends StatelessWidget {
  const _ActionButton({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 14),
          child: Column(
            children: [
              Icon(icon, color: scheme.onSurface, size: 20),
              const SizedBox(height: 6),
              Text(
                label,
                style: TextStyle(
                  color: scheme.onSurface,
                  fontWeight: FontWeight.w800,
                  fontSize: 13,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Message extends StatelessWidget {
  const _Message(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ListView(
      padding: const EdgeInsets.fromLTRB(32, 80, 32, 32),
      children: [
        Icon(
          Icons.account_balance_wallet_outlined,
          size: 52,
          color: scheme.onSurfaceVariant.withValues(alpha: 0.65),
        ),
        const SizedBox(height: 16),
        Text(
          text,
          textAlign: TextAlign.center,
          style: TextStyle(color: scheme.onSurfaceVariant),
        ),
      ],
    );
  }
}

enum _MomoKind { deposit, withdraw }

/// Deposit from mobile money, or withdraw to mobile money.
class _MomoMovementPage extends StatefulWidget {
  const _MomoMovementPage({required this.client, required this.kind});

  final SupabaseClient client;
  final _MomoKind kind;

  @override
  State<_MomoMovementPage> createState() => _MomoMovementPageState();
}

class _MomoMovementPageState extends State<_MomoMovementPage> {
  final _amount = TextEditingController();
  final _phone = TextEditingController();
  MomoNetwork? _network;
  bool _busy = false;
  bool _cancelling = false;
  String? _error;
  String? _pendingReference;
  WithdrawalQuote? _quote;
  int? _quotedAmount;
  Timer? _quoteDebounce;
  int _attemptId = 0;

  bool get _deposit => widget.kind == _MomoKind.deposit;

  @override
  void dispose() {
    _quoteDebounce?.cancel();
    _amount.dispose();
    _phone.dispose();
    super.dispose();
  }

  void _refreshQuote() {
    if (_deposit) return;
    _quoteDebounce?.cancel();
    final amount = int.tryParse(_amount.text.replaceAll(RegExp(r'\D'), ''));
    if (amount == null || amount < WalletService.minWithdrawalUgx) {
      setState(() {
        _quote = null;
        _quotedAmount = null;
      });
      return;
    }
    setState(() {
      _quote = WithdrawalQuote.fallback(amount);
      _quotedAmount = amount;
    });
    _quoteDebounce = Timer(const Duration(milliseconds: 300), () async {
      final live = await WalletService(
        client: widget.client,
      ).quoteWithdrawal(amount);
      if (!mounted || _quotedAmount != amount) return;
      setState(() => _quote = live);
    });
  }

  Future<void> _cancelTransaction() async {
    if (!_busy || _cancelling) return;
    final activeRef = _pendingReference;
    // Invalidate the in-flight charge attempt so any late response is ignored.
    _attemptId++;
    setState(() => _cancelling = true);
    try {
      final service = WalletService(client: widget.client);
      if (_deposit) {
        await service.cancelPendingDeposit(reference: activeRef);
        if (!mounted) return;
        setState(() {
          _busy = false;
          _cancelling = false;
          _pendingReference = null;
          _error = 'Deposit cancelled. You can start a new deposit anytime.';
        });
      } else {
        final refunded = await service.cancelUnsubmittedWithdrawal();
        if (!mounted) return;
        setState(() {
          _busy = false;
          _cancelling = false;
          _pendingReference = null;
          _error = refunded
              ? 'Withdrawal cancelled and your balance was returned. You can try again.'
              : 'Cancelled waiting. If ObPay rejects the payout, your wallet will be refunded automatically.';
        });
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _cancelling = false;
        _pendingReference = null;
        _error = 'Transaction cancelled. You can try again.';
      });
    }
  }

  MomoNetwork get _resolved {
    if (_network != null) return _network!;
    return detectMomoNetwork(_phone.text);
  }

  Future<void> _submit() async {
    final amount = int.tryParse(_amount.text.replaceAll(RegExp(r'\D'), ''));
    final phone = _phone.text.trim();
    final minimum = _deposit ? 500 : WalletService.minWithdrawalUgx;
    if (amount == null || amount < minimum) {
      setState(
        () => _error = _deposit
            ? 'Enter at least UGX 500.'
            : 'Withdraw at least UGX 2,000.',
      );
      return;
    }
    if (!_deposit && amount > 7000000) {
      setState(
        () => _error = 'You can withdraw up to UGX 7,000,000 at a time.',
      );
      return;
    }
    if (phone.replaceAll(RegExp(r'\D'), '').length < 9) {
      setState(() => _error = 'Enter the mobile money number.');
      return;
    }
    final network = _resolved;
    final attempt = ++_attemptId;
    setState(() {
      _busy = true;
      _cancelling = false;
      _error = null;
    });
    try {
      final service = WalletService(client: widget.client);
      if (_deposit) {
        await service.deposit(
          amountUgx: amount,
          phone: phone,
          network: momoNetworkLabel(network),
        );
      } else {
        final quote = await service.quoteWithdrawal(amount);
        if (!mounted || attempt != _attemptId) return;
        setState(() {
          _quote = quote;
          _quotedAmount = amount;
        });
        if (amount < quote.minimumUgx) {
          setState(() {
            _busy = false;
            _error = 'Withdraw at least ${formatUgx(quote.minimumUgx)}.';
          });
          return;
        }
        final pin = await promptWalletPin(
          context,
          client: widget.client,
          purpose: 'Withdraw to ${momoNetworkLabel(network)}',
          amountUgx: quote.totalDebitUgx,
        );
        if (pin == null || attempt != _attemptId) {
          if (mounted && attempt == _attemptId) setState(() => _busy = false);
          return;
        }
        await service.withdraw(
          amountUgx: amount,
          phone: phone,
          network: momoNetworkLabel(network),
          pin: pin,
          providerFeeUgx: quote.providerFeeUgx,
        );
      }
      if (mounted && attempt == _attemptId) Navigator.of(context).pop(true);
    } on PaymentPendingException catch (error) {
      if (mounted && attempt == _attemptId) {
        setState(() {
          _busy = false;
          _pendingReference = error.reference;
          _error = error.message;
        });
      }
    } on PaymentDeclinedException catch (error) {
      if (mounted && attempt == _attemptId) {
        setState(() {
          _busy = false;
          _error = error.message;
        });
      }
    } on PostgrestException catch (error) {
      if (mounted && attempt == _attemptId) {
        setState(() {
          _busy = false;
          _error = _friendlyWalletError(
            error,
            fallback: _deposit
                ? 'Could not complete the deposit. Please check the details.'
                : 'Could not complete the withdrawal. Please check your balance and details.',
          );
        });
      }
    } catch (error) {
      if (mounted && attempt == _attemptId) {
        setState(() {
          _busy = false;
          _error = userFacingError(
            error,
            fallback: _deposit
                ? 'The deposit did not go through.'
                : 'The withdrawal did not go through.',
          );
        });
      }
    }
  }

  Future<void> _checkPendingStatus() async {
    final reference = _pendingReference;
    if (reference == null || _busy) return;
    setState(() => _busy = true);
    try {
      var checkFailed = false;
      try {
        await widget.client.functions.invoke(
          'obpay-gateway',
          body: {'action': 'status', 'externalReference': reference},
        );
      } on FunctionException {
        checkFailed = true;
      }
      final pending = await widget.client.rpc(
        _deposit ? 'wallet_pending_deposits' : 'wallet_pending_withdrawals',
      );
      if (pending is! List) {
        throw const FormatException('Could not read payment status.');
      }
      final stillPending = pending.any(
        (row) => row is Map && row['external_reference'] == reference,
      );
      if (!mounted) return;
      if (!stillPending) {
        if (_deposit) {
          final depositStatus = await widget.client.rpc(
            'wallet_deposit_status',
            params: {'p_external_reference': reference},
          );
          if (!mounted) return;
          if (depositStatus == 'failed') {
            setState(() {
              _busy = false;
              _pendingReference = null;
              _error = 'Your deposit was declined. You can try again.';
            });
            return;
          }
          if (depositStatus != 'succeeded') {
            setState(() {
              _busy = false;
              _error =
                  'Could not confirm the deposit outcome. Do not retry it yet.';
            });
            return;
          }
        }
        Navigator.of(context).pop(true);
        return;
      }
      setState(() {
        _busy = false;
        _error = checkFailed
            ? 'Could not check the status just now. Try again shortly.'
            : 'Your ${_deposit ? 'deposit' : 'withdrawal'} is still processing. Do not retry it yet.';
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = 'Could not check the status just now. Try again shortly.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final network = _resolved;
    final scheme = Theme.of(context).colorScheme;
    final amount = int.tryParse(_amount.text);
    final activeQuote = (!_deposit && amount != null && amount > 0)
        ? (_quote != null && _quotedAmount == amount
              ? _quote!
              : WithdrawalQuote.fallback(amount))
        : null;
    return Scaffold(
      appBar: AppBar(title: Text(_deposit ? 'Deposit' : 'Withdraw')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(18, 18, 18, 28),
        children: [
          Text(
            _deposit
                ? 'Add money from MTN or Airtel. ObPay’s mobile-money fee is deducted from the deposit before it is added to your wallet.'
                : 'Send money from your Campy wallet to MTN or Airtel (min UGX 2,000). Your balance must cover the amount, ObPay fee, and Campy’s 3.5% fee.',
            style: TextStyle(color: scheme.onSurfaceVariant, height: 1.4),
          ),
          const SizedBox(height: 18),
          TextField(
            controller: _amount,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            onChanged: (_) {
              setState(() {});
              if (!_deposit) _refreshQuote();
            },
            decoration: const InputDecoration(
              labelText: 'Amount (UGX)',
              prefixIcon: Icon(Icons.payments_outlined),
            ),
          ),
          if (activeQuote != null) ...[
            const SizedBox(height: 10),
            _FeeBreakdown(
              amount: activeQuote.amountUgx,
              providerFee: activeQuote.providerFeeUgx,
              fee: activeQuote.platformFeeUgx,
              total: activeQuote.totalDebitUgx,
            ),
          ],
          const SizedBox(height: 12),
          TextField(
            controller: _phone,
            keyboardType: TextInputType.phone,
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp(r'[0-9+\s]')),
            ],
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
              labelText: 'Mobile money number',
              hintText: 'e.g. 0772 000 000',
              prefixIcon: Icon(Icons.phone_iphone_rounded),
            ),
          ),
          const SizedBox(height: 16),
          Text(
            'Network',
            style: TextStyle(
              color: scheme.onSurfaceVariant,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              _NetworkChoice(
                network: MomoNetwork.mtn,
                selected: network == MomoNetwork.mtn,
                onTap: () => setState(() => _network = MomoNetwork.mtn),
              ),
              const SizedBox(width: 10),
              _NetworkChoice(
                network: MomoNetwork.airtel,
                selected: network == MomoNetwork.airtel,
                onTap: () => setState(() => _network = MomoNetwork.airtel),
              ),
            ],
          ),
          if (_error != null) ...[
            const SizedBox(height: 14),
            Text(
              _error!,
              style: TextStyle(
                color: Theme.of(context).colorScheme.error,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
          if (_pendingReference != null) ...[
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: _busy ? null : _checkPendingStatus,
              icon: const Icon(Icons.refresh_rounded),
              label: Text(
                'Check ${_deposit ? 'deposit' : 'withdrawal'} status',
              ),
            ),
          ],
          const SizedBox(height: 22),
          FilledButton(
            onPressed: _busy || (!_deposit && _pendingReference != null)
                ? null
                : _submit,
            style: FilledButton.styleFrom(
              backgroundColor: _orange,
              minimumSize: const Size.fromHeight(50),
            ),
            child: _busy
                ? const SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : Text(
                    _deposit && _pendingReference != null
                        ? 'Deposit again'
                        : (_deposit ? 'Deposit' : 'Withdraw'),
                  ),
          ),
          if (_busy) ...[
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: _cancelling ? null : _cancelTransaction,
              style: OutlinedButton.styleFrom(
                foregroundColor: Theme.of(context).colorScheme.error,
                side: BorderSide(color: Theme.of(context).colorScheme.error),
                minimumSize: const Size.fromHeight(48),
              ),
              icon: _cancelling
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.close_rounded),
              label: Text(_cancelling ? 'Cancelling…' : 'Cancel'),
            ),
          ],
        ],
      ),
    );
  }
}

String _friendlyWalletError(Object error, {required String fallback}) {
  if (error is! PostgrestException) {
    return userFacingError(error, fallback: fallback);
  }
  final message = error.message.toLowerCase();
  if (message.contains('pin')) return 'That PIN is incorrect. Try again.';
  if (message.contains('balance') || message.contains('insufficient')) {
    return 'Your wallet balance is not enough for this amount and fee.';
  }
  if (message.contains('already processing')) {
    return 'A wallet payment is already processing. Check its status before trying again.';
  }
  if (message.contains('yourself')) {
    return 'You cannot send money to your own account.';
  }
  if (message.contains('no campy account')) {
    return 'No Campy account matches that number.';
  }
  if (message.contains('mobile money number')) {
    return 'Enter a valid mobile money number.';
  }
  if (message.contains('choose mtn or airtel')) {
    return 'Choose MTN or Airtel.';
  }
  if (message.contains('withdraw between')) {
    return 'Withdraw between UGX 2,000 and UGX 7,000,000.';
  }
  return userFacingError(error, fallback: fallback);
}

class _FeeBreakdown extends StatelessWidget {
  const _FeeBreakdown({
    required this.amount,
    required this.fee,
    required this.total,
    this.providerFee,
  });

  final int amount;
  final int fee;
  final int total;
  final int? providerFee;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: scheme.secondaryContainer,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Amount: ${formatUgx(amount)}'),
          if (providerFee != null) ...[
            const SizedBox(height: 4),
            Text('ObPay fee: ${formatUgx(providerFee!)}'),
          ],
          const SizedBox(height: 4),
          Text('Campy fee (3.5%): ${formatUgx(fee)}'),
          const Divider(height: 16),
          Text(
            'Total deducted: ${formatUgx(total)}',
            style: const TextStyle(fontWeight: FontWeight.w900),
          ),
        ],
      ),
    );
  }
}

class _NetworkChoice extends StatelessWidget {
  const _NetworkChoice({
    required this.network,
    required this.selected,
    required this.onTap,
  });

  final MomoNetwork network;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Expanded(
      child: Material(
        color: selected ? _orange.withValues(alpha: 0.08) : Colors.transparent,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(14),
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: selected ? _orange : scheme.outlineVariant,
                width: selected ? 2 : 1,
              ),
            ),
            child: Row(
              children: [
                MomoLogo(network: network, size: 36),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    network == MomoNetwork.mtn ? 'MTN' : 'Airtel',
                    style: TextStyle(
                      color: scheme.onSurface,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Send wallet funds to another Campy account. The recipient's name is shown
/// after the number is entered or scanned, before any money moves.
class _TransferPage extends StatefulWidget {
  const _TransferPage({required this.client});

  final SupabaseClient client;

  @override
  State<_TransferPage> createState() => _TransferPageState();
}

class _TransferPageState extends State<_TransferPage> {
  final _account = TextEditingController();
  final _amount = TextEditingController();
  final _note = TextEditingController();
  AccountLookup? _lookup;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _account.dispose();
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _scan() async {
    final raw = await Navigator.of(context).push<String>(
      MaterialPageRoute<String>(builder: (_) => const _AccountScanPage()),
    );
    if (raw == null || !mounted) return;
    final account = parseCampyAccount(raw);
    if (account == null) {
      setState(() => _error = 'That code is not a Campy account.');
      return;
    }
    _account.text = account;
    await _resolve();
  }

  Future<void> _resolve() async {
    final account = parseCampyAccount(_account.text) ?? '';
    if (account.isEmpty) {
      setState(() {
        _lookup = null;
        _error = 'Enter the 10-digit Campy account number.';
      });
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _lookup = null;
    });
    try {
      final lookup = await WalletService(
        client: widget.client,
      ).resolveAccount(account);
      if (!mounted) return;
      setState(() {
        _busy = false;
        _lookup = lookup;
        _error = lookup.isSelf ? 'That account is yours.' : null;
      });
    } on PostgrestException catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = _friendlyWalletError(
          error,
          fallback: 'Could not look up that account.',
        );
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = 'Could not look up that account.';
      });
    }
  }

  Future<void> _send() async {
    final lookup = _lookup;
    if (lookup == null || lookup.isSelf) {
      setState(() => _error = 'Verify the account before sending.');
      return;
    }
    final amount = int.tryParse(_amount.text.replaceAll(RegExp(r'\D'), ''));
    if (amount == null || amount < 1) {
      setState(() => _error = 'Enter an amount to send.');
      return;
    }
    final pin = await promptWalletPin(
      context,
      client: widget.client,
      purpose: 'Send to ${lookup.name ?? 'Campy member'}',
      amountUgx: amount,
    );
    if (pin == null || !mounted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await WalletService(client: widget.client).transfer(
        toAccount: lookup.accountNumber,
        amountUgx: amount,
        pin: pin,
        note: _note.text,
      );
      if (mounted) Navigator.of(context).pop(true);
    } on PostgrestException catch (error) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = _friendlyWalletError(
            error,
            fallback:
                'The transfer could not be completed. Check your balance and try again.',
          );
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = 'The transfer did not go through.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final lookup = _lookup;
    final verified = lookup != null && !lookup.isSelf;
    final amount = int.tryParse(_amount.text);
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Send money')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(18, 18, 18, 28),
        children: [
          Text(
            'Scan their wallet code or type the account number. Campy shows the owner’s name so you can confirm it before the money leaves.',
            style: TextStyle(color: scheme.onSurfaceVariant, height: 1.4),
          ),
          const SizedBox(height: 18),
          TextField(
            controller: _account,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            onChanged: (_) {
              if (_lookup != null) setState(() => _lookup = null);
            },
            decoration: InputDecoration(
              labelText: 'Account number',
              prefixIcon: const Icon(Icons.tag_rounded),
              suffixIcon: IconButton(
                tooltip: 'Scan account',
                onPressed: _busy ? null : _scan,
                icon: const Icon(Icons.qr_code_scanner_rounded),
              ),
            ),
          ),
          const SizedBox(height: 10),
          OutlinedButton.icon(
            onPressed: _busy ? null : _resolve,
            icon: const Icon(Icons.verified_outlined),
            label: const Text('Verify name'),
          ),
          if (lookup != null) ...[
            const SizedBox(height: 14),
            _RecipientCard(lookup: lookup),
          ],
          const SizedBox(height: 16),
          TextField(
            controller: _amount,
            enabled: verified,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
              labelText: 'Amount (UGX)',
              prefixIcon: Icon(Icons.payments_outlined),
            ),
          ),
          if (verified && amount != null && amount > 0) ...[
            const SizedBox(height: 10),
            _FeeBreakdown(
              amount: amount,
              fee: WalletService.feeUgx(amount),
              total: amount + WalletService.feeUgx(amount),
            ),
          ],
          const SizedBox(height: 12),
          TextField(
            controller: _note,
            enabled: verified,
            textCapitalization: TextCapitalization.sentences,
            maxLength: 120,
            decoration: const InputDecoration(
              labelText: 'Note (optional)',
              prefixIcon: Icon(Icons.notes_outlined),
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: 14),
            Text(
              _error!,
              style: TextStyle(
                color: Theme.of(context).colorScheme.error,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
          const SizedBox(height: 22),
          FilledButton(
            onPressed: _busy || !verified ? null : _send,
            style: FilledButton.styleFrom(
              backgroundColor: _orange,
              minimumSize: const Size.fromHeight(50),
            ),
            child: _busy
                ? const SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Text('Send'),
          ),
        ],
      ),
    );
  }
}

class _RecipientCard extends StatelessWidget {
  const _RecipientCard({required this.lookup});

  final AccountLookup lookup;

  @override
  Widget build(BuildContext context) {
    final name = (lookup.name ?? '').trim();
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: lookup.isSelf
            ? scheme.errorContainer
            : scheme.secondaryContainer,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          CircleAvatar(
            backgroundColor: Colors.white,
            child: Icon(
              lookup.isSelf ? Icons.person_off_outlined : Icons.person_rounded,
              color: lookup.isSelf
                  ? scheme.onErrorContainer
                  : scheme.onSecondaryContainer,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  lookup.isSelf
                      ? 'This is your account'
                      : (name.isEmpty ? 'Campy member' : name),
                  style: TextStyle(
                    color: scheme.onSurface,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  _spaced(lookup.accountNumber),
                  style: TextStyle(color: scheme.onSurfaceVariant),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _AccountScanPage extends StatefulWidget {
  const _AccountScanPage();

  @override
  State<_AccountScanPage> createState() => _AccountScanPageState();
}

class _AccountScanPageState extends State<_AccountScanPage> {
  final _controller = MobileScannerController(
    detectionSpeed: DetectionSpeed.noDuplicates,
    formats: const [BarcodeFormat.qrCode],
  );
  bool _handled = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _onDetect(BarcodeCapture capture) {
    if (_handled) return;
    final raw = capture.barcodes.isEmpty
        ? null
        : capture.barcodes.first.rawValue;
    if (raw == null || raw.trim().isEmpty) return;
    _handled = true;
    Navigator.of(context).pop(raw.trim());
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        foregroundColor: Colors.white,
        title: const Text('Scan account'),
      ),
      body: Stack(
        fit: StackFit.expand,
        children: [
          MobileScanner(controller: _controller, onDetect: _onDetect),
          Align(
            alignment: Alignment.bottomCenter,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 36),
              child: Text(
                'Point the camera at their Campy wallet code. Their name appears next so you can confirm who you are paying.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.92),
                  fontWeight: FontWeight.w700,
                  height: 1.35,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
