import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../services/events_service.dart';

const _orange = Color(0xFFF36B21);
const _navy = Color(0xFF172746);
const _teal = Color(0xFF2E8E86);

/// The form a host fills in to advertise an event and start selling tickets.
class EventFormPage extends StatefulWidget {
  const EventFormPage({super.key, required this.client, this.universityId});

  final SupabaseClient client;
  final String? universityId;

  @override
  State<EventFormPage> createState() => _EventFormPageState();
}

class _EventFormPageState extends State<EventFormPage> {
  final _titleController = TextEditingController();
  final _descriptionController = TextEditingController();
  final _locationController = TextEditingController();
  final _pickupController = TextEditingController();
  final _priceController = TextEditingController();
  final _earlyBirdPriceController = TextEditingController();
  final _couplesPriceController = TextEditingController();
  final _maxTicketsController = TextEditingController(text: '100');

  String _eventType = 'party';
  DateTime? _startsAt;
  DateTime? _earlyBirdUntil;
  bool _hasEarlyBird = false;
  bool _hasCouples = false;
  bool _unlimitedTickets = true;
  Uint8List? _posterBytes;
  bool _busy = false;

  bool get _isTrip => _eventType == 'road_trip';

  @override
  void dispose() {
    _titleController.dispose();
    _descriptionController.dispose();
    _locationController.dispose();
    _pickupController.dispose();
    _priceController.dispose();
    _earlyBirdPriceController.dispose();
    _couplesPriceController.dispose();
    _maxTicketsController.dispose();
    super.dispose();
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

  Future<void> _pickPoster() async {
    try {
      final picked = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        maxWidth: 1400,
        imageQuality: 88,
      );
      if (picked == null) return;
      final bytes = await picked.readAsBytes();
      if (!mounted) return;
      setState(() => _posterBytes = bytes);
    } catch (_) {
      if (mounted) _message('Could not load that image.', error: true);
    }
  }

  Future<void> _pickDateTime() async {
    final now = DateTime.now();
    final date = await showDatePicker(
      context: context,
      initialDate: _startsAt ?? now.add(const Duration(days: 7)),
      firstDate: now,
      lastDate: now.add(const Duration(days: 365 * 2)),
    );
    if (date == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(_startsAt ?? now),
    );
    if (!mounted) return;
    setState(() {
      _startsAt = DateTime(
        date.year,
        date.month,
        date.day,
        time?.hour ?? 18,
        time?.minute ?? 0,
      );
    });
  }

  Future<void> _pickEarlyBirdUntil() async {
    final now = DateTime.now();
    final date = await showDatePicker(
      context: context,
      initialDate: _earlyBirdUntil ?? now.add(const Duration(days: 3)),
      firstDate: now,
      lastDate: _startsAt ?? now.add(const Duration(days: 365 * 2)),
    );
    if (date == null || !mounted) return;
    setState(() {
      // The early bird price lapses at the end of the chosen day.
      _earlyBirdUntil = DateTime(date.year, date.month, date.day, 23, 59);
    });
  }

  Future<void> _submit() async {
    if (_busy) return;
    final title = _titleController.text.trim();
    final price = int.tryParse(_priceController.text.replaceAll(',', '').trim());
    final earlyBirdPrice = int.tryParse(
      _earlyBirdPriceController.text.replaceAll(',', '').trim(),
    );
    final couplesPrice = int.tryParse(
      _couplesPriceController.text.replaceAll(',', '').trim(),
    );
    final maxTickets = int.tryParse(_maxTicketsController.text.trim());

    if (title.length < 2) return _message('Add an event name.', error: true);
    if (_startsAt == null) return _message('Pick the event date.', error: true);
    if (price == null || price < 0) {
      return _message('Enter the price per person.', error: true);
    }
    if (_hasEarlyBird) {
      if (earlyBirdPrice == null || earlyBirdPrice < 0) {
        return _message('Enter the early bird price.', error: true);
      }
      if (_earlyBirdUntil == null) {
        return _message('Set when the early bird price ends.', error: true);
      }
    }
    if (_hasCouples && (couplesPrice == null || couplesPrice < 0)) {
      return _message('Enter the couples price.', error: true);
    }
    if (!_unlimitedTickets && (maxTickets == null || maxTickets < 1)) {
      return _message('Enter how many tickets you are selling.', error: true);
    }

    setState(() => _busy = true);
    try {
      final service = EventsService(client: widget.client);
      final eventId = await service.createEvent(
        title: title,
        description: _descriptionController.text.trim(),
        eventType: _eventType,
        location: _locationController.text.trim(),
        pickupLocation: _isTrip ? _pickupController.text.trim() : null,
        startsAt: _startsAt!,
        ticketPriceUgx: price,
        earlyBirdPriceUgx: _hasEarlyBird ? earlyBirdPrice : null,
        earlyBirdUntil: _hasEarlyBird ? _earlyBirdUntil : null,
        couplesPriceUgx: _hasCouples ? couplesPrice : null,
        maxTickets: _unlimitedTickets ? null : maxTickets,
        universityId: widget.universityId,
      );
      final userId = widget.client.auth.currentUser?.id;
      if (_posterBytes != null && userId != null) {
        await service.uploadPoster(
          userId: userId,
          eventId: eventId,
          bytes: _posterBytes!,
        );
      }
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } on PostgrestException catch (error) {
      if (mounted) _message(error.message, error: true);
    } catch (_) {
      if (mounted) _message('Could not post the event. Please try again.', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Post an event')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(18, 16, 18, 32),
        children: [
          _posterPicker(theme),
          const SizedBox(height: 20),
          TextField(
            controller: _titleController,
            maxLength: 140,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(
              labelText: 'Event name',
              hintText: 'e.g. Campus Neon Party',
              prefixIcon: Icon(Icons.celebration_outlined),
            ),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _descriptionController,
            maxLines: 3,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(
              labelText: 'Description (optional)',
              hintText: 'What should people expect?',
            ),
          ),
          const SizedBox(height: 16),
          DropdownButtonFormField<String>(
            initialValue: _eventType,
            decoration: const InputDecoration(
              labelText: 'Event type',
              prefixIcon: Icon(Icons.category_outlined),
            ),
            items: [
              for (final type in kEventTypes)
                DropdownMenuItem(value: type['value'], child: Text(type['label']!)),
            ],
            onChanged: (value) => setState(() => _eventType = value ?? 'other'),
          ),
          const SizedBox(height: 16),
          _dateTile(theme),
          const SizedBox(height: 16),
          TextField(
            controller: _locationController,
            textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(
              labelText: _isTrip ? 'Destination' : 'Venue / location',
              hintText: _isTrip ? 'e.g. Jinja' : 'e.g. Freedom Square',
              prefixIcon: const Icon(Icons.place_outlined),
            ),
          ),
          if (_isTrip) ...[
            const SizedBox(height: 16),
            TextField(
              controller: _pickupController,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(
                labelText: 'Pickup location',
                hintText: 'e.g. Main gate, 7:00 AM',
                prefixIcon: Icon(Icons.directions_bus_outlined),
              ),
            ),
          ],
          const SizedBox(height: 24),
          _sectionTitle(theme, 'Tickets'),
          const SizedBox(height: 12),
          TextField(
            controller: _priceController,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(
              labelText: 'Price per person',
              prefixText: 'UGX ',
              prefixIcon: Icon(Icons.confirmation_number_outlined),
            ),
          ),
          const SizedBox(height: 8),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: _hasEarlyBird,
            activeThumbColor: _orange,
            title: const Text('Offer an early bird price'),
            subtitle: const Text('A lower price that ends on a date you set'),
            onChanged: (value) => setState(() => _hasEarlyBird = value),
          ),
          if (_hasEarlyBird) ...[
            TextField(
              controller: _earlyBirdPriceController,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'Early bird price',
                prefixText: 'UGX ',
              ),
            ),
            const SizedBox(height: 12),
            _earlyBirdTile(theme),
          ],
          const SizedBox(height: 4),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: _hasCouples,
            activeThumbColor: _orange,
            title: const Text('Offer a couples price'),
            subtitle: const Text('A special price for two people'),
            onChanged: (value) => setState(() => _hasCouples = value),
          ),
          if (_hasCouples)
            TextField(
              controller: _couplesPriceController,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'Couples price (for 2)',
                prefixText: 'UGX ',
              ),
            ),
          const SizedBox(height: 12),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: _unlimitedTickets,
            activeThumbColor: _orange,
            title: const Text('Unlimited tickets'),
            subtitle: Text(
              _unlimitedTickets
                  ? 'Sell as many tickets as you can'
                  : 'Cap the number of tickets',
            ),
            onChanged: (value) => setState(() => _unlimitedTickets = value),
          ),
          if (!_unlimitedTickets)
            TextField(
              controller: _maxTicketsController,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'Maximum tickets available',
                prefixIcon: Icon(Icons.inventory_2_outlined),
              ),
            ),
          const SizedBox(height: 12),
          _expiryNote(theme),
          const SizedBox(height: 22),
          FilledButton(
            onPressed: _busy ? null : _submit,
            style: FilledButton.styleFrom(
              backgroundColor: _orange,
              minimumSize: const Size.fromHeight(52),
            ),
            child: _busy
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                  )
                : const Text('Publish event'),
          ),
        ],
      ),
    );
  }

  Widget _posterPicker(ThemeData theme) {
    return GestureDetector(
      onTap: _pickPoster,
      child: Container(
        height: 180,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: _navy.withValues(alpha: 0.1)),
        ),
        child: _posterBytes == null
            ? Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Icon(Icons.add_photo_alternate_outlined, size: 40, color: _orange),
                  const SizedBox(height: 8),
                  Text(
                    'Add an event poster',
                    style: TextStyle(
                      color: _navy,
                      fontWeight: FontWeight.w800,
                      fontSize: 14,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'Shown on the home page and on every ticket',
                    style: TextStyle(
                      color: _navy.withValues(alpha: 0.6),
                      fontSize: 12,
                    ),
                  ),
                ],
              )
            : Stack(
                fit: StackFit.expand,
                children: [
                  Image.memory(_posterBytes!, fit: BoxFit.cover),
                  Positioned(
                    right: 10,
                    top: 10,
                    child: Material(
                      color: Colors.black54,
                      shape: const CircleBorder(),
                      child: IconButton(
                        tooltip: 'Change poster',
                        onPressed: _pickPoster,
                        icon: const Icon(Icons.edit, color: Colors.white, size: 18),
                      ),
                    ),
                  ),
                ],
              ),
      ),
    );
  }

  Widget _sectionTitle(ThemeData theme, String text) => Text(
    text,
    style: theme.textTheme.titleMedium?.copyWith(
      fontWeight: FontWeight.w900,
      color: _navy,
    ),
  );

  Widget _dateTile(ThemeData theme) {
    final value = _startsAt;
    return InkWell(
      onTap: _pickDateTime,
      borderRadius: BorderRadius.circular(12),
      child: InputDecorator(
        decoration: const InputDecoration(
          labelText: 'Event date and time',
          prefixIcon: Icon(Icons.event_outlined),
        ),
        child: Text(
          value == null ? 'Choose a date' : _formatDateTime(value),
          style: TextStyle(
            color: value == null
                ? theme.hintColor
                : theme.textTheme.bodyLarge?.color,
            fontWeight: value == null ? FontWeight.w400 : FontWeight.w700,
          ),
        ),
      ),
    );
  }

  Widget _earlyBirdTile(ThemeData theme) {
    final value = _earlyBirdUntil;
    return InkWell(
      onTap: _pickEarlyBirdUntil,
      borderRadius: BorderRadius.circular(12),
      child: InputDecorator(
        decoration: const InputDecoration(
          labelText: 'Early bird ends on',
          prefixIcon: Icon(Icons.timer_outlined),
          helperText: 'After this date the normal price applies',
        ),
        child: Text(
          value == null ? 'Choose a date' : _formatDate(value),
          style: TextStyle(
            color: value == null
                ? theme.hintColor
                : theme.textTheme.bodyLarge?.color,
            fontWeight: value == null ? FontWeight.w400 : FontWeight.w700,
          ),
        ),
      ),
    );
  }

  Widget _expiryNote(ThemeData theme) => Container(
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: _teal.withValues(alpha: 0.08),
      borderRadius: BorderRadius.circular(10),
      border: Border.all(color: _teal.withValues(alpha: 0.3)),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Icon(Icons.info_outline_rounded, size: 18, color: _teal),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            'Ticket sales close automatically at midnight after the event day. '
            'Once it is sold out or past that date, tickets can no longer be bought.',
            style: theme.textTheme.bodySmall,
          ),
        ),
      ],
    ),
  );
}

String _formatDate(DateTime d) {
  const months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];
  return '${months[d.month - 1]} ${d.day}, ${d.year}';
}

String _formatDateTime(DateTime d) {
  final hour = d.hour == 0 ? 12 : (d.hour > 12 ? d.hour - 12 : d.hour);
  final minute = d.minute.toString().padLeft(2, '0');
  final period = d.hour >= 12 ? 'PM' : 'AM';
  return '${_formatDate(d)} · $hour:$minute $period';
}
