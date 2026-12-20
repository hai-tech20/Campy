import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../services/events_service.dart';
import '../../services/user_facing_errors.dart';
import '../../services/vendor_service.dart';
import '../../services/wallet_service.dart';
import '../../widgets/cached_image.dart';
import '../../widgets/payment_ui.dart';

const _orange = Color(0xFFF36B21);
const _navy = Color(0xFF172746);
const _teal = Color(0xFF2E8E86);

class EventAdvertisingPage extends StatefulWidget {
  const EventAdvertisingPage({
    super.key,
    required this.client,
    required this.event,
  });

  final SupabaseClient client;
  final CampyEvent event;

  @override
  State<EventAdvertisingPage> createState() => _EventAdvertisingPageState();
}

class _EventAdvertisingPageState extends State<EventAdvertisingPage> {
  bool _includeSpotlight = true;
  bool _includePopup = false;
  int? _selectedTier;
  bool _busy = false;
  String? _pendingReference;

  int? get _totalUgx {
    if ((!_includeSpotlight || _selectedTier != null) &&
        (_includeSpotlight || _includePopup)) {
      return calculateProductAdvertisingTotalUgx(
        spotlightTierUgx: _includeSpotlight ? _selectedTier : null,
        includeSpotlight: _includeSpotlight,
        includePopup: _includePopup,
      );
    }
    return null;
  }

  Future<void> _submit() async {
    final totalUgx = _totalUgx;
    if (totalUgx == null || _busy || _pendingReference != null) return;

    final payment = await showPaymentMethodSheet(
      context,
      client: widget.client,
      amountUgx: totalUgx,
      title: 'Promote ${widget.event.title}',
    );
    if (payment == null || !mounted) return;

    String? pin;
    if (payment.method == PaymentMethod.wallet) {
      final ready = await ensureWalletPin(context, client: widget.client);
      if (!ready || !mounted) return;
      pin = await promptWalletPin(
        context,
        client: widget.client,
        purpose: 'Promote ${widget.event.title}',
        amountUgx: totalUgx,
      );
      if (pin == null || !mounted) return;
    }

    final externalReference =
        'CAMPY-EVENT-AD-${widget.event.id}-${DateTime.now().microsecondsSinceEpoch}';
    setState(() => _busy = true);
    try {
      if (payment.method == PaymentMethod.wallet) {
        await EventsService(client: widget.client).advertiseEvent(
          eventId: widget.event.id,
          tierUgx: _includeSpotlight ? _selectedTier : null,
          includeSpotlight: _includeSpotlight,
          includePopup: _includePopup,
          pin: pin!,
        );
      } else {
        final response = await widget.client.functions.invoke(
          'ssentezo-gateway',
          body: {
            'action': 'advertise_event',
            'eventId': widget.event.id,
            'tierUgx': _includeSpotlight ? _selectedTier : null,
            'includeSpotlight': _includeSpotlight,
            'includePopup': _includePopup,
            'externalReference': externalReference,
            'msisdn': payment.phone,
            'name': '',
          },
        );
        final data = response.data;
        final result = data is Map ? data['result'] : null;
        final resultData = result is Map ? result['data'] : null;
        final status = resultData is Map
            ? resultData['transactionStatus']?.toString()
            : null;
        if (status != 'SUCCEEDED') {
          if (!mounted) return;
          if (status == 'PENDING') {
            setState(() => _pendingReference = externalReference);
            _showMessage(
              'Payment is processing. Do not retry yet. Reference: $externalReference',
            );
          } else {
            _showMessage(
              'Mobile money payment was not completed. Please try again.',
            );
          }
          return;
        }
      }

      if (!mounted) return;
      _showMessage('Event advertising is live for 72 hours.');
      Navigator.of(context).pop(true);
    } catch (error) {
      if (!mounted) return;
      final message = userFacingError(
        error,
        fallback: 'Could not promote this event. Please try again.',
      );
      final paymentUncertain =
          payment.method == PaymentMethod.mobileMoney &&
          (isNetworkError(error) ||
              (error is FunctionException && error.status >= 500));
      if (paymentUncertain) {
        setState(() => _pendingReference = externalReference);
      }
      final referenceWarning = paymentUncertain
          ? ' If payment may have gone through, do not retry yet. Reference: $externalReference'
          : '';
      _showMessage('$message$referenceWarning');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final poster = eventPosterUrl(widget.client, widget.event.posterPath);
    final total = _totalUgx;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Advertise event'),
        backgroundColor: _navy,
        foregroundColor: Colors.white,
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            clipBehavior: Clip.antiAlias,
            child: Row(
              children: [
                SizedBox(
                  width: 104,
                  height: 110,
                  child: poster == null
                      ? const ColoredBox(
                          color: _navy,
                          child: Icon(
                            Icons.celebration_rounded,
                            color: Colors.white,
                            size: 36,
                          ),
                        )
                      : CampyImage(
                          poster,
                          fit: BoxFit.cover,
                          errorWidget: const ColoredBox(
                            color: _navy,
                            child: Icon(
                              Icons.celebration_rounded,
                              color: Colors.white,
                              size: 36,
                            ),
                          ),
                        ),
                ),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.event.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleMedium?.copyWith(
                            color: _navy,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          formatEventDate(widget.event.startsAt),
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: _navy.withValues(alpha: 0.65),
                          ),
                        ),
                        const SizedBox(height: 6),
                        const Text(
                          'Promotions run for up to 72 hours.',
                          style: TextStyle(
                            color: _teal,
                            fontWeight: FontWeight.w700,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            value: _includeSpotlight,
            title: const Text(
              'Home top ad',
              style: TextStyle(fontWeight: FontWeight.w800),
            ),
            subtitle: const Text('A featured event tile on the home page'),
            onChanged: _busy
                ? null
                : (value) => setState(() {
                    _includeSpotlight = value ?? false;
                    if (!_includeSpotlight) _selectedTier = null;
                  }),
          ),
          if (_includeSpotlight) ...[
            for (final price in productSpotlightAdTiersUgx)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: OutlinedButton(
                  onPressed: _busy
                      ? null
                      : () => setState(() => _selectedTier = price),
                  style: OutlinedButton.styleFrom(
                    backgroundColor: _selectedTier == price
                        ? _orange.withValues(alpha: 0.10)
                        : null,
                    side: BorderSide(
                      color: _selectedTier == price
                          ? _orange
                          : Colors.grey.shade300,
                    ),
                    padding: const EdgeInsets.symmetric(
                      vertical: 12,
                      horizontal: 14,
                    ),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          switch (price) {
                            2000 => 'Top priority',
                            1500 => 'High priority',
                            _ => 'Standard priority',
                          },
                          textAlign: TextAlign.left,
                          style: const TextStyle(fontWeight: FontWeight.w800),
                        ),
                      ),
                      Text(
                        formatUgx(price),
                        style: const TextStyle(
                          color: _orange,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            value: _includePopup,
            title: const Text(
              'Popup ad',
              style: TextStyle(fontWeight: FontWeight.w800),
            ),
            subtitle: Text(
              'Shown on app open · ${formatUgx(popupProductAdPriceUgx)}',
            ),
            onChanged: _busy
                ? null
                : (value) => setState(() => _includePopup = value ?? false),
          ),
          if (_includeSpotlight && _includePopup)
            const Padding(
              padding: EdgeInsets.only(bottom: 8),
              child: Text(
                'Bundle discount: 5%',
                style: TextStyle(color: _teal, fontWeight: FontWeight.w800),
              ),
            ),
          if (total == null)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 8),
              child: Text('Choose a placement and priority to see the total.'),
            )
          else
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(
                'Total: ${formatUgx(total)}',
                style: theme.textTheme.titleLarge?.copyWith(
                  color: _navy,
                  fontWeight: FontWeight.w900,
                ),
              ),
            ),
          if (_pendingReference != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                'Payment is still processing. Do not submit another request. '
                'Reference: $_pendingReference',
                style: TextStyle(
                  color: theme.colorScheme.error,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          const SizedBox(height: 10),
          FilledButton(
            onPressed: _busy || _pendingReference != null || total == null
                ? null
                : _submit,
            style: FilledButton.styleFrom(
              backgroundColor: _orange,
              padding: const EdgeInsets.symmetric(vertical: 15),
            ),
            child: _busy
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Text('Continue to payment'),
          ),
        ],
      ),
    );
  }
}
