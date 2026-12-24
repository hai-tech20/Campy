import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../services/event_offline_cache.dart';
import '../../services/events_service.dart';
import '../../services/user_facing_errors.dart';
import '../../services/wallet_service.dart';
import '../../widgets/cached_image.dart';
import '../../widgets/payment_ui.dart';
import '../../widgets/event_ticket_card.dart';
import 'event_ticket_page.dart';

const _orange = Color(0xFFF36B21);
const _navy = Color(0xFF172746);
const _teal = Color(0xFF2E8E86);

/// The public event page: the poster, the details and the ticket purchase flow.
/// The buyer pays with mobile money or their Campy wallet.
class EventDetailPage extends StatefulWidget {
  const EventDetailPage({
    super.key,
    required this.client,
    required this.event,
    this.onSignInRequired,
  });

  final SupabaseClient client;
  final CampyEvent event;
  final Future<void> Function()? onSignInRequired;

  @override
  State<EventDetailPage> createState() => _EventDetailPageState();
}

class _EventDetailPageState extends State<EventDetailPage> {
  final _nameController = TextEditingController();
  final _phoneController = TextEditingController();

  late CampyEvent _event = widget.event;
  String _ticketType = 'individual';
  EventTicketQuote? _quote;
  bool _loadingQuote = true;
  bool _paying = false;
  int? _myRating;
  bool _loadingMyRating = false;
  bool _savingRating = false;
  String? _ratingError;

  String? get _posterUrl => eventPosterUrl(widget.client, _event.posterPath);

  /// The ticket flavours this event actually offers.
  List<String> get _availableTypes {
    final types = <String>['individual'];
    if (_event.earlyBirdActive && _event.earlyBirdPriceUgx != null) {
      types.add('early_bird');
    }
    if (_event.couplesPriceUgx != null) types.add('couple');
    return types;
  }

  @override
  void initState() {
    super.initState();
    if (_event.earlyBirdActive && _event.earlyBirdPriceUgx != null) {
      _ticketType = 'early_bird';
    }
    final user = widget.client.auth.currentUser;
    if (user?.userMetadata?['full_name'] is String) {
      _nameController.text = user!.userMetadata!['full_name'] as String;
    }
    _loadQuote();
    _loadMyRating();
  }

  @override
  void dispose() {
    _nameController.dispose();
    _phoneController.dispose();
    super.dispose();
  }

  Future<void> _loadQuote() async {
    setState(() => _loadingQuote = true);
    try {
      final quote = await EventsService(
        client: widget.client,
      ).quote(_event.id, _ticketType);
      if (!mounted) return;
      setState(() {
        _quote = quote;
        _loadingQuote = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loadingQuote = false);
    }
  }

  void _selectType(String value) {
    if (_ticketType == value) return;
    setState(() => _ticketType = value);
    _loadQuote();
  }

  Future<void> _loadMyRating() async {
    if (widget.client.auth.currentUser == null) return;
    setState(() => _loadingMyRating = true);
    try {
      final rating = await EventsService(
        client: widget.client,
      ).myEventRating(_event.id);
      if (!mounted) return;
      setState(() {
        _myRating = rating;
        _loadingMyRating = false;
        _ratingError = null;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loadingMyRating = false;
        _ratingError = userFacingError(
          error,
          fallback: 'Could not load your event rating. Please try again.',
        );
      });
    }
  }

  Future<void> _rateEvent(int stars) async {
    if (widget.client.auth.currentUser == null) {
      if (widget.onSignInRequired != null) {
        await widget.onSignInRequired!.call();
      } else {
        _message('Sign in to rate this event.', error: true);
      }
      return;
    }
    if (_savingRating) return;
    setState(() {
      _savingRating = true;
      _ratingError = null;
    });
    try {
      final summary = await EventsService(
        client: widget.client,
      ).rateEvent(eventId: _event.id, stars: stars);
      if (!mounted) return;
      setState(() {
        _event = _event.copyWith(
          ratingAvg: summary.average,
          ratingCount: summary.count,
        );
        _myRating = stars;
        _savingRating = false;
      });
      _message('Your event rating was saved.');
    } catch (error) {
      if (!mounted) return;
      final message = userFacingError(
        error,
        fallback: 'Could not save your rating. Please try again.',
      );
      setState(() {
        _savingRating = false;
        _ratingError = message;
      });
    }
  }

  Future<void> _pay() async {
    if (_paying) return;
    if (widget.client.auth.currentUser == null) {
      if (widget.onSignInRequired != null) {
        await widget.onSignInRequired!.call();
      } else {
        _message('Sign in to buy tickets.', error: true);
      }
      return;
    }
    if (_event.hostId == widget.client.auth.currentUser!.id) {
      return _message('This is your event.', error: true);
    }
    final name = _nameController.text.trim();
    final phone = _phoneController.text.trim();
    if (name.length < 2) {
      return _message('Enter the name on the ticket.', error: true);
    }
    if (phone.replaceAll(RegExp(r'\D'), '').length < 9) {
      return _message('Enter a phone number for the ticket.', error: true);
    }
    if (_quote == null || _quote!.salesClosed) {
      return _message('Ticket sales have closed for this event.', error: true);
    }
    if (_quote!.soldOut) {
      return _message('This ticket type is sold out.', error: true);
    }
    FocusScope.of(context).unfocus();
    final amount = _quote!.unitPriceUgx;
    final selection = await showPaymentMethodSheet(
      context,
      client: widget.client,
      amountUgx: amount,
      title: _event.title,
      initialPhone: phone,
    );
    if (selection == null || !mounted) return;
    setState(() => _paying = true);
    try {
      final CampyTicket ticket;
      if (selection.method == PaymentMethod.wallet) {
        final ready = await ensureWalletPin(context, client: widget.client);
        if (!ready || !mounted) return;
        final pin = await promptWalletPin(
          context,
          client: widget.client,
          purpose: 'Ticket · ${_event.title}',
          amountUgx: amount,
        );
        if (pin == null || !mounted) return;
        ticket = await PaymentsService(client: widget.client)
            .payTicketWithWallet(
              event: _event,
              ticketType: _ticketType,
              buyerName: name,
              buyerPhone: phone,
              pin: pin,
            );
      } else {
        ticket = await EventsService(client: widget.client).purchaseTicket(
          event: _event,
          ticketType: _ticketType,
          buyerName: name,
          buyerPhone: selection.phone.isEmpty ? phone : selection.phone,
        );
      }
      if (!mounted) return;
      await _showSuccess(ticket);
    } on PaymentPendingException catch (error) {
      if (mounted) _message(error.message, error: true);
    } on PaymentDeclinedException catch (error) {
      if (mounted) _message(error.message, error: true);
    } on PostgrestException catch (error) {
      if (mounted) _message(error.message, error: true);
    } catch (_) {
      if (mounted) _message('The payment did not go through.', error: true);
    } finally {
      if (mounted) setState(() => _paying = false);
    }
  }

  Future<void> _showSuccess(CampyTicket ticket) async {
    final userId = widget.client.auth.currentUser?.id;
    if (userId != null) {
      await EventOfflineCache.upsertBuyerTicket(userId, ticket.toCacheJson());
    }
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        icon: const Icon(Icons.check_circle_rounded, color: _teal, size: 44),
        title: const Text('Payment successful'),
        content: Text(
          'Your ticket for ${ticket.eventTitle} is ready. Find it any time under '
          'Upcoming events in Chats.',
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(context).pop(),
            style: FilledButton.styleFrom(backgroundColor: _orange),
            child: const Text('View ticket'),
          ),
        ],
      ),
    );
    if (!mounted) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => EventTicketPage(
          client: widget.client,
          ticket: ticket,
          posterUrl: _posterUrl,
        ),
      ),
    );
    if (mounted) Navigator.of(context).pop(true);
  }

  void _message(String text, {bool error = false}) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(text),
          backgroundColor: error ? Theme.of(context).colorScheme.error : null,
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final live = _event.isLive && !_event.soldOut;
    return Scaffold(
      body: CustomScrollView(
        slivers: [
          _posterAppBar(context),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(18, 18, 18, 120),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      _typePill(_event.eventType),
                      if (_event.hostName != null) ...[
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'By ${_event.hostName}',
                            textAlign: TextAlign.right,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: _navy.withValues(alpha: 0.6),
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 10),
                  Text(
                    _event.title,
                    style: theme.textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.w900,
                      color: _navy,
                      height: 1.15,
                    ),
                  ),
                  const SizedBox(height: 12),
                  _ratingCard(theme),
                  const SizedBox(height: 14),
                  _infoRow(
                    Icons.event_rounded,
                    formatEventDate(_event.startsAt),
                  ),
                  if (_event.location != null && _event.location!.isNotEmpty)
                    _infoRow(Icons.place_outlined, _event.location!),
                  if (_event.pickupLocation != null &&
                      _event.pickupLocation!.isNotEmpty)
                    _infoRow(
                      Icons.directions_bus_outlined,
                      _event.pickupLocation!,
                    ),
                  if (_event.description.isNotEmpty) ...[
                    const SizedBox(height: 14),
                    Text(
                      _event.description,
                      style: theme.textTheme.bodyMedium?.copyWith(height: 1.5),
                    ),
                  ],
                  const SizedBox(height: 22),
                  _sectionTitle(theme, 'Choose a ticket'),
                  const SizedBox(height: 10),
                  _typeSelector(context),
                  const SizedBox(height: 18),
                  _sectionTitle(theme, 'Your details'),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _nameController,
                    textCapitalization: TextCapitalization.words,
                    decoration: const InputDecoration(
                      labelText: 'Full name',
                      prefixIcon: Icon(Icons.person_outline_rounded),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _phoneController,
                    keyboardType: TextInputType.phone,
                    inputFormatters: [
                      FilteringTextInputFormatter.allow(RegExp(r'[0-9+\s]')),
                    ],
                    decoration: const InputDecoration(
                      labelText: 'Phone on the ticket',
                      hintText: 'e.g. 0700 000 000',
                      prefixIcon: Icon(Icons.phone_iphone_rounded),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    'Next you choose mobile money or your Campy wallet.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: _navy.withValues(alpha: 0.6),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
      bottomNavigationBar: _payBar(context, live),
    );
  }

  Widget _ratingCard(ThemeData theme) {
    final signedIn = widget.client.auth.currentUser != null;
    final averageLabel = _event.ratingCount == 0
        ? 'No ratings yet'
        : '${_event.ratingAvg.toStringAsFixed(1)} · ${_event.ratingCount} '
              '${_event.ratingCount == 1 ? 'rating' : 'ratings'}';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: const Color(0xFFFFC857).withValues(alpha: 0.13),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: const Color(0xFFFFC857).withValues(alpha: 0.4),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.star_rounded, color: Color(0xFFE7A900)),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  averageLabel,
                  style: theme.textTheme.titleSmall?.copyWith(
                    color: _navy,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
            ],
          ),
          if (signedIn) ...[
            const SizedBox(height: 4),
            Text(
              _myRating == null ? 'Rate this event' : 'Your rating',
              style: theme.textTheme.bodySmall?.copyWith(
                color: _navy.withValues(alpha: 0.7),
                fontWeight: FontWeight.w700,
              ),
            ),
            Row(
              children: [
                for (var stars = 1; stars <= 5; stars++)
                  IconButton(
                    tooltip: 'Rate $stars ${stars == 1 ? 'star' : 'stars'}',
                    onPressed: _savingRating ? null : () => _rateEvent(stars),
                    visualDensity: VisualDensity.compact,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(
                      minWidth: 40,
                      minHeight: 40,
                    ),
                    icon: Icon(
                      _myRating != null && stars <= _myRating!
                          ? Icons.star_rounded
                          : Icons.star_outline_rounded,
                      color: const Color(0xFFE7A900),
                      size: 28,
                    ),
                  ),
                if (_savingRating || _loadingMyRating)
                  const Padding(
                    padding: EdgeInsets.only(left: 8),
                    child: SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  ),
              ],
            ),
          ] else
            TextButton(
              onPressed: widget.onSignInRequired == null
                  ? null
                  : () => widget.onSignInRequired!.call(),
              child: const Text('Sign in to rate'),
            ),
          if (_ratingError != null)
            Text(
              _ratingError!,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _shareEvent() async {
    final url = 'https://campy.skybuildtechnologies.com/event/${_event.id}';
    final details = [
      _event.title,
      formatEventDate(_event.startsAt),
      if (_event.location != null && _event.location!.isNotEmpty)
        _event.location!,
      'Tickets from ${formatUgx(_event.ticketPriceUgx)}',
    ].join(' · ');
    try {
      await SharePlus.instance.share(
        ShareParams(
          subject: _event.title,
          text: '$details\nGet your ticket on Campy: $url',
        ),
      );
    } catch (_) {
      if (mounted) _message('Could not open the share sheet.', error: true);
    }
  }

  Widget _posterAppBar(BuildContext context) {
    final url = _posterUrl;
    return SliverAppBar(
      expandedHeight: 260,
      pinned: true,
      backgroundColor: _navy,
      foregroundColor: Colors.white,
      actions: [
        IconButton(
          tooltip: 'Share event & tickets',
          onPressed: _shareEvent,
          icon: const Icon(Icons.share_outlined),
        ),
        const SizedBox(width: 4),
      ],
      flexibleSpace: FlexibleSpaceBar(
        background: Stack(
          fit: StackFit.expand,
          children: [
            if (url != null)
              CampyImage(url, fit: BoxFit.cover, errorWidget: _posterFallback())
            else
              _posterFallback(),
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.black.withValues(alpha: 0.35),
                    Colors.transparent,
                    Colors.black.withValues(alpha: 0.45),
                  ],
                  stops: const [0.0, 0.45, 1.0],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _posterFallback() => DecoratedBox(
    decoration: const BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [_navy, _teal],
      ),
    ),
    child: Center(
      child: Icon(
        Icons.celebration_rounded,
        size: 72,
        color: Colors.white.withValues(alpha: 0.85),
      ),
    ),
  );

  Widget _typePill(String value) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
    decoration: BoxDecoration(
      color: _orange.withValues(alpha: 0.12),
      borderRadius: BorderRadius.circular(30),
    ),
    child: Text(
      eventTypeLabel(value),
      style: const TextStyle(
        color: _orange,
        fontWeight: FontWeight.w800,
        fontSize: 12,
      ),
    ),
  );

  Widget _infoRow(IconData icon, String text) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 18, color: _navy.withValues(alpha: 0.7)),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            text,
            style: _eventBodyText(context, fontWeight: FontWeight.w700),
          ),
        ),
      ],
    ),
  );

  Widget _sectionTitle(ThemeData theme, String text) => Text(
    text,
    style: theme.textTheme.titleMedium?.copyWith(
      fontWeight: FontWeight.w900,
      color: _navy,
    ),
  );

  Widget _typeSelector(BuildContext context) {
    final types = _availableTypes;
    return Column(
      children: [
        for (final type in types)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: _typeTile(context, type),
          ),
      ],
    );
  }

  Widget _typeTile(BuildContext context, String type) {
    final theme = Theme.of(context);
    final selected = _ticketType == type;
    final price = switch (type) {
      'early_bird' => _event.earlyBirdPriceUgx,
      'couple' => _event.couplesPriceUgx,
      _ => _event.ticketPriceUgx,
    };
    return InkWell(
      onTap: () => _selectType(type),
      borderRadius: BorderRadius.circular(14),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
        decoration: BoxDecoration(
          color: selected
              ? _orange.withValues(alpha: 0.08)
              : theme.colorScheme.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: selected ? _orange : _navy.withValues(alpha: 0.12),
            width: selected ? 1.6 : 1,
          ),
        ),
        child: Row(
          children: [
            TicketTypeBadge(ticketType: type),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                type == 'couple' ? 'Admits 2 people' : 'Admits 1 person',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: _navy.withValues(alpha: 0.6),
                ),
              ),
            ),
            Text(
              price == null ? '—' : formatUgx(price),
              style: const TextStyle(
                color: _navy,
                fontWeight: FontWeight.w900,
                fontSize: 15,
              ),
            ),
            if (selected) ...[
              const SizedBox(width: 8),
              const Icon(Icons.check_circle_rounded, color: _orange, size: 18),
            ],
          ],
        ),
      ),
    );
  }

  Widget _payBar(BuildContext context, bool live) {
    final theme = Theme.of(context);
    final quote = _quote;
    final closed = quote?.salesClosed ?? !live;
    final soldOut = quote?.soldOut ?? _event.soldOut;
    final price = quote?.unitPriceUgx ?? _event.ticketPriceUgx;

    final signedIn = widget.client.auth.currentUser != null;
    String label = signedIn ? 'Pay ${formatUgx(price)}' : 'Sign in to buy';
    if (closed) label = 'Sales closed';
    if (soldOut && !closed) label = 'Sold out';

    return SafeArea(
      child: Container(
        padding: const EdgeInsets.fromLTRB(18, 12, 18, 12),
        decoration: BoxDecoration(
          color: theme.colorScheme.surface,
          border: Border(top: BorderSide(color: _navy.withValues(alpha: 0.08))),
        ),
        child: Row(
          children: [
            Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  ticketTypeLabel(_ticketType).toUpperCase(),
                  style: TextStyle(
                    color: _navy.withValues(alpha: 0.5),
                    fontWeight: FontWeight.w800,
                    fontSize: 10.5,
                    letterSpacing: 0.8,
                  ),
                ),
                Text(
                  _loadingQuote ? '…' : formatUgx(price),
                  style: const TextStyle(
                    color: _navy,
                    fontWeight: FontWeight.w900,
                    fontSize: 18,
                  ),
                ),
              ],
            ),
            const Spacer(),
            FilledButton.icon(
              onPressed: (closed || soldOut || _paying) ? null : _pay,
              style: FilledButton.styleFrom(
                backgroundColor: _orange,
                minimumSize: const Size(180, 50),
              ),
              icon: _paying
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Icon(Icons.lock_outline_rounded, size: 18),
              label: Text(label),
            ),
          ],
        ),
      ),
    );
  }
}

TextStyle? _eventBodyText(BuildContext context, {FontWeight? fontWeight}) =>
    Theme.of(
      context,
    ).textTheme.bodyMedium?.copyWith(color: _navy, fontWeight: fontWeight);
