import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../services/events_service.dart';
import '../services/wallet_service.dart';

const _orange = Color(0xFFF36B21);
const _navy = Color(0xFF172746);
const _teal = Color(0xFF2E8E86);

/// The MTN or Airtel mark, shown wherever a buyer picks a network.
class MomoLogo extends StatelessWidget {
  const MomoLogo({super.key, required this.network, this.size = 40});

  final MomoNetwork network;
  final double size;

  @override
  Widget build(BuildContext context) {
    final asset = switch (network) {
      MomoNetwork.mtn => 'images/brands/mtn.png',
      MomoNetwork.airtel => 'images/brands/airtel.png',
      MomoNetwork.other => null,
    };
    if (asset == null) {
      return Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: _navy.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(size * 0.22),
        ),
        child: Icon(
          Icons.smartphone_rounded,
          size: size * 0.55,
          color: _navy.withValues(alpha: 0.6),
        ),
      );
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(size * 0.22),
      child: Image.asset(
        asset,
        width: size,
        height: size,
        fit: BoxFit.cover,
      ),
    );
  }
}

/// What the buyer chose in the payment sheet.
class PaymentSelection {
  const PaymentSelection({
    required this.method,
    this.phone = '',
    this.network = MomoNetwork.other,
  });

  final PaymentMethod method;
  final String phone;
  final MomoNetwork network;

  String get networkLabel => momoNetworkLabel(network);
}

/// Asks how the buyer wants to pay: mobile money or the Campy wallet.
///
/// Returns null if the sheet is dismissed. The caller then charges through the
/// matching path (mobile money gateway or the wallet with a PIN).
Future<PaymentSelection?> showPaymentMethodSheet(
  BuildContext context, {
  required SupabaseClient client,
  required int amountUgx,
  String? title,
  String? initialPhone,
  bool walletAllowed = true,
}) {
  return showModalBottomSheet<PaymentSelection>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Theme.of(context).colorScheme.surface,
    builder: (_) => _PaymentMethodSheet(
      client: client,
      amountUgx: amountUgx,
      title: title,
      initialPhone: initialPhone,
      walletAllowed: walletAllowed,
    ),
  );
}

class _PaymentMethodSheet extends StatefulWidget {
  const _PaymentMethodSheet({
    required this.client,
    required this.amountUgx,
    this.title,
    this.initialPhone,
    this.walletAllowed = true,
  });

  final SupabaseClient client;
  final int amountUgx;
  final String? title;
  final String? initialPhone;
  final bool walletAllowed;

  @override
  State<_PaymentMethodSheet> createState() => _PaymentMethodSheetState();
}

class _PaymentMethodSheetState extends State<_PaymentMethodSheet> {
  late final TextEditingController _phone = TextEditingController(
    text: widget.initialPhone ?? '',
  );
  PaymentMethod _method = PaymentMethod.mobileMoney;
  MomoNetwork? _overridden;

  @override
  void dispose() {
    _phone.dispose();
    super.dispose();
  }

  MomoNetwork get _detected => detectMomoNetwork(_phone.text);

  MomoNetwork get _network =>
      _overridden ?? (_detected == MomoNetwork.other ? MomoNetwork.mtn : _detected);

  String? get _error {
    if (_method != PaymentMethod.mobileMoney) return null;
    final digits = _phone.text.replaceAll(RegExp(r'\D'), '');
    if (digits.length < 9) return 'Enter the mobile money number to charge.';
    return null;
  }

  void _submit() {
    if (_error != null) {
      setState(() {});
      return;
    }
    Navigator.of(context).pop(
      PaymentSelection(
        method: _method,
        phone: _phone.text.trim(),
        network: _network,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: EdgeInsets.only(
        left: 20,
        right: 20,
        top: 18,
        bottom: MediaQuery.of(context).viewInsets.bottom + 22,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            widget.title ?? 'Choose how to pay',
            style: theme.textTheme.titleLarge?.copyWith(
              fontWeight: FontWeight.w900,
              color: _navy,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Total ${formatUgx(widget.amountUgx)}',
            style: TextStyle(color: _navy.withValues(alpha: 0.6)),
          ),
          const SizedBox(height: 16),
          _methodTile(
            method: PaymentMethod.mobileMoney,
            icon: Icons.smartphone_rounded,
            color: _orange,
            title: 'Mobile money',
            subtitle: 'Pay with MTN or Airtel',
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: const [
                MomoLogo(network: MomoNetwork.mtn, size: 34),
                SizedBox(width: 6),
                MomoLogo(network: MomoNetwork.airtel, size: 34),
              ],
            ),
          ),
          if (widget.walletAllowed) ...[
            const SizedBox(height: 10),
            _methodTile(
              method: PaymentMethod.wallet,
              icon: Icons.account_balance_wallet_rounded,
              color: _teal,
              title: 'Campy wallet',
              subtitle: 'Pay instantly from your balance',
              trailing: const Icon(
                Icons.arrow_forward_ios_rounded,
                size: 14,
                color: Colors.black26,
              ),
            ),
          ],
          if (_method == PaymentMethod.mobileMoney) ...[
            const SizedBox(height: 16),
            TextField(
              controller: _phone,
              keyboardType: TextInputType.phone,
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp(r'[0-9+ ]')),
              ],
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(
                labelText: 'Mobile money number',
                hintText: '07XX XXX XXX',
                prefixIcon: Icon(Icons.phone_outlined),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                for (final network in const [MomoNetwork.mtn, MomoNetwork.airtel])
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: _networkChip(network),
                  ),
              ],
            ),
          ],
          if (_method == PaymentMethod.wallet) ...[
            const SizedBox(height: 16),
            _WalletBalanceLine(client: widget.client),
          ],
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(
              _error!,
              style: TextStyle(
                color: theme.colorScheme.error,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
          const SizedBox(height: 20),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: _submit,
              style: FilledButton.styleFrom(
                backgroundColor: _orange,
                padding: const EdgeInsets.symmetric(vertical: 16),
              ),
              child: Text(
                _method == PaymentMethod.wallet
                    ? 'Continue with wallet'
                    : 'Confirm payment',
                style: const TextStyle(fontWeight: FontWeight.w900),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _methodTile({
    required PaymentMethod method,
    required IconData icon,
    required Color color,
    required String title,
    required String subtitle,
    required Widget trailing,
  }) {
    final selected = _method == method;
    return InkWell(
      onTap: () => setState(() => _method = method),
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: selected
              ? color.withValues(alpha: 0.08)
              : Theme.of(context).colorScheme.surface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: selected ? color : _navy.withValues(alpha: 0.12),
            width: selected ? 1.6 : 1,
          ),
        ),
        child: Row(
          children: [
            CircleAvatar(
              radius: 20,
              backgroundColor: color.withValues(alpha: 0.14),
              child: Icon(icon, color: color, size: 20),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      color: _navy,
                      fontWeight: FontWeight.w800,
                      fontSize: 14,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: TextStyle(
                      color: _navy.withValues(alpha: 0.55),
                      fontSize: 11.5,
                    ),
                  ),
                ],
              ),
            ),
            trailing,
          ],
        ),
      ),
    );
  }

  Widget _networkChip(MomoNetwork network) {
    final selected = _network == network;
    return InkWell(
      onTap: () => setState(() => _overridden = network),
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: selected
              ? _orange.withValues(alpha: 0.1)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected ? _orange : _navy.withValues(alpha: 0.15),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            MomoLogo(network: network, size: 26),
            const SizedBox(width: 8),
            Text(
              switch (network) {
                MomoNetwork.mtn => 'MTN',
                MomoNetwork.airtel => 'Airtel',
                MomoNetwork.other => 'Other',
              },
              style: const TextStyle(
                color: _navy,
                fontWeight: FontWeight.w800,
                fontSize: 12.5,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _WalletBalanceLine extends StatelessWidget {
  const _WalletBalanceLine({required this.client});

  final SupabaseClient client;

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<WalletAccount>(
      future: WalletService(client: client).account(),
      builder: (context, snapshot) {
        final label = snapshot.hasData
            ? 'Balance ${formatUgx(snapshot.data!.balanceUgx)}'
            : 'Loading your balance…';
        return Container(
          width: double.infinity,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: _teal.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(14),
          ),
          child: Row(
            children: [
              const Icon(Icons.account_balance_wallet_rounded, color: _teal, size: 20),
              const SizedBox(width: 10),
              Text(
                label,
                style: const TextStyle(
                  color: _navy,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Prompts for the wallet PIN and confirms it before returning it.
///
/// Pass [amountUgx] and [purpose] to show what is being authorised. Returns
/// null when the user backs out.
Future<String?> promptWalletPin(
  BuildContext context, {
  required SupabaseClient client,
  required String purpose,
  int? amountUgx,
}) {
  return showDialog<String>(
    context: context,
    builder: (_) => _PinDialog(
      client: client,
      purpose: purpose,
      amountUgx: amountUgx,
    ),
  );
}

class _PinDialog extends StatefulWidget {
  const _PinDialog({
    required this.client,
    required this.purpose,
    this.amountUgx,
  });

  final SupabaseClient client;
  final String purpose;
  final int? amountUgx;

  @override
  State<_PinDialog> createState() => _PinDialogState();
}

class _PinDialogState extends State<_PinDialog> {
  final _controller = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _confirm() async {
    final pin = _controller.text.trim();
    if (pin.length != 4) {
      setState(() => _error = 'Enter your 4-digit PIN.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final ok = await WalletService(client: widget.client).checkPin(pin);
      if (!mounted) return;
      if (ok) {
        Navigator.of(context).pop(pin);
      } else {
        setState(() {
          _busy = false;
          _error = 'That PIN is not correct.';
        });
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = 'Could not check the PIN. Try again.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Wallet PIN'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            widget.amountUgx == null
                ? widget.purpose
                : '${widget.purpose} · ${formatUgx(widget.amountUgx!)}',
            style: TextStyle(color: _navy.withValues(alpha: 0.7), fontSize: 13),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _controller,
            autofocus: true,
            obscureText: true,
            maxLength: 4,
            keyboardType: TextInputType.number,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 26,
              letterSpacing: 14,
              fontWeight: FontWeight.w900,
            ),
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            onSubmitted: (_) => _confirm(),
            decoration: const InputDecoration(
              counterText: '',
              hintText: '••••',
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(
              _error!,
              style: TextStyle(
                color: Theme.of(context).colorScheme.error,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _busy ? null : _confirm,
          style: FilledButton.styleFrom(backgroundColor: _orange),
          child: _busy
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                )
              : const Text('Confirm'),
        ),
      ],
    );
  }
}

/// Makes sure the member has a wallet PIN, creating one if needed.
///
/// Returns true when a PIN is set, false if they backed out.
Future<bool> ensureWalletPin(
  BuildContext context, {
  required SupabaseClient client,
}) async {
  final service = WalletService(client: client);
  WalletAccount account;
  try {
    account = await service.account();
  } catch (_) {
    if (context.mounted) _snack(context, 'Could not open your wallet.');
    return false;
  }
  if (account.hasPin) return true;
  if (!context.mounted) return false;
  final pin = await _promptNewPin(context);
  if (pin == null) return false;
  try {
    await service.setPin(pin);
    if (context.mounted) _snack(context, 'Wallet PIN set.');
    return true;
  } catch (_) {
    if (context.mounted) _snack(context, 'Could not save your PIN.');
    return false;
  }
}

Future<String?> _promptNewPin(BuildContext context) {
  return showDialog<String>(
    context: context,
    builder: (_) => const _CreatePinDialog(),
  );
}

class _CreatePinDialog extends StatefulWidget {
  const _CreatePinDialog();

  @override
  State<_CreatePinDialog> createState() => _CreatePinDialogState();
}

class _CreatePinDialogState extends State<_CreatePinDialog> {
  final _first = TextEditingController();
  final _second = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _first.dispose();
    _second.dispose();
    super.dispose();
  }

  void _save() {
    final a = _first.text.trim();
    final b = _second.text.trim();
    if (a.length != 4) {
      setState(() => _error = 'Choose a 4-digit PIN.');
      return;
    }
    if (a != b) {
      setState(() => _error = 'The two PINs do not match.');
      return;
    }
    Navigator.of(context).pop(a);
  }

  Widget _field(TextEditingController controller, String label) => TextField(
    controller: controller,
    obscureText: true,
    maxLength: 4,
    keyboardType: TextInputType.number,
    textAlign: TextAlign.center,
    style: const TextStyle(fontSize: 24, letterSpacing: 12, fontWeight: FontWeight.w900),
    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
    decoration: InputDecoration(counterText: '', labelText: label, hintText: '••••'),
  );

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Create a wallet PIN'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            'You will use this 4-digit PIN for wallet payments, transfers and withdrawals.',
            style: TextStyle(color: _navy.withValues(alpha: 0.7), fontSize: 13),
          ),
          const SizedBox(height: 12),
          _field(_first, 'New PIN'),
          _field(_second, 'Confirm PIN'),
          if (_error != null)
            Text(
              _error!,
              style: TextStyle(
                color: Theme.of(context).colorScheme.error,
                fontWeight: FontWeight.w600,
              ),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _save,
          style: FilledButton.styleFrom(backgroundColor: _orange),
          child: const Text('Save PIN'),
        ),
      ],
    );
  }
}

void _snack(BuildContext context, String text) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));
}
