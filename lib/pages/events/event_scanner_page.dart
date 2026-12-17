import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../services/events_service.dart';

const _orange = Color(0xFFF36B21);
const _navy = Color(0xFF172746);
const _teal = Color(0xFF2E8E86);
const _red = Color(0xFFD32F2F);

/// The host's gate scanner: points the camera at a buyer's QR code, verifies it
/// and marks it redeemed. A second scan shows a big "EXPIRED".
///
/// Pass [eventId] to scope the gate to a single event, so a ticket for a
/// different event is rejected as invalid even though the same host owns both.
class EventScannerPage extends StatefulWidget {
  const EventScannerPage({
    super.key,
    required this.client,
    this.eventId,
    this.eventTitle,
  });

  final SupabaseClient client;
  final String? eventId;
  final String? eventTitle;

  @override
  State<EventScannerPage> createState() => _EventScannerPageState();
}

class _EventScannerPageState extends State<EventScannerPage> {
  final _controller = MobileScannerController(
    detectionSpeed: DetectionSpeed.noDuplicates,
    formats: const [BarcodeFormat.qrCode],
    torchEnabled: false,
  );

  bool _busy = false;
  ScanOutcome? _outcome;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _onDetect(BarcodeCapture capture) async {
    if (_busy || _outcome != null) return;
    final raw = capture.barcodes.isEmpty
        ? null
        : capture.barcodes.first.rawValue;
    if (raw == null || raw.trim().isEmpty) return;
    setState(() => _busy = true);
    try {
      await _controller.stop();
      final outcome = await EventsService(
        client: widget.client,
      ).scanTicket(raw.trim(), eventId: widget.eventId);
      if (!mounted) return;
      HapticFeedback.mediumImpact();
      setState(() => _outcome = outcome);
    } catch (_) {
      if (!mounted) return;
      setState(
        () => _outcome = const ScanOutcome(
          status: 'invalid',
          message: 'Could not verify this ticket. Check the connection.',
        ),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _scanNext() async {
    setState(() => _outcome = null);
    await _controller.start();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        foregroundColor: Colors.white,
        title: Text(
          widget.eventTitle == null || widget.eventTitle!.isEmpty
              ? 'Scan ticket'
              : 'Scan · ${widget.eventTitle}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          IconButton(
            tooltip: 'Torch',
            onPressed: () => _controller.toggleTorch(),
            icon: const Icon(Icons.flashlight_on_rounded),
          ),
          const SizedBox(width: 6),
        ],
      ),
      extendBodyBehindAppBar: true,
      body: Stack(
        fit: StackFit.expand,
        children: [
          MobileScanner(
            controller: _controller,
            onDetect: _onDetect,
            errorBuilder: (context, error) => Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.videocam_off_outlined,
                      color: Colors.white70,
                      size: 44,
                    ),
                    const SizedBox(height: 12),
                    Text(
                      textForScannerError(error),
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.white70),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (_outcome == null) _scanOverlay(),
          if (_outcome != null) _resultPanel(_outcome!),
        ],
      ),
    );
  }

  Widget _scanOverlay() {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final height = constraints.maxHeight;
        final side = width * 0.72;
        final rect = Rect.fromCenter(
          center: Offset(width / 2, height / 2),
          width: side,
          height: side,
        );
        return IgnorePointer(
          child: Stack(
            children: [
              Positioned.fill(
                child: CustomPaint(painter: _DimPainter(rect, 24)),
              ),
              Positioned(
                left: rect.left,
                top: rect.top - 44,
                width: side,
                child: const Text(
                  'Point at the buyer\'s QR code',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w800,
                    fontSize: 15,
                  ),
                ),
              ),
              if (_busy)
                const Positioned(
                  left: 0,
                  right: 0,
                  bottom: 60,
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SizedBox(
                          width: 26,
                          height: 26,
                          child: CircularProgressIndicator(
                            strokeWidth: 2.4,
                            color: Colors.white,
                          ),
                        ),
                        SizedBox(height: 12),
                        Text(
                          'Verifying…',
                          style: TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  Widget _resultPanel(ScanOutcome outcome) {
    final valid = outcome.isValid;
    final redeemed = outcome.isAlreadyRedeemed;
    final color = valid ? _teal : _red;
    return Container(
      color: Colors.black.withValues(alpha: 0.55),
      alignment: Alignment.bottomCenter,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(22, 22, 22, 30),
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surface,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Icon(
                valid
                    ? Icons.check_circle_rounded
                    : redeemed
                    ? Icons.block_rounded
                    : Icons.error_rounded,
                color: color,
                size: 48,
              ),
            ),
            const SizedBox(height: 12),
            if (redeemed)
              const Center(
                child: Text(
                  'EXPIRED',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: _red,
                    fontWeight: FontWeight.w900,
                    fontSize: 40,
                    letterSpacing: 3,
                    height: 1,
                  ),
                ),
              )
            else
              Center(
                child: Text(
                  valid ? 'Valid ticket' : 'Invalid ticket',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: color,
                    fontWeight: FontWeight.w900,
                    fontSize: 24,
                  ),
                ),
              ),
            const SizedBox(height: 10),
            Center(
              child: Text(
                outcome.message,
                textAlign: TextAlign.center,
                style: TextStyle(color: _navy.withValues(alpha: 0.7)),
              ),
            ),
            if (outcome.buyerName != null) ...[
              const SizedBox(height: 16),
              _resultRow('Attendee', outcome.buyerName!),
              if (outcome.ticketType != null)
                _resultRow(
                  'Ticket',
                  '${ticketTypeLabel(outcome.ticketType!)} · ${outcome.seats} '
                      '${outcome.seats == 1 ? 'person' : 'people'}',
                ),
              if (outcome.eventTitle != null)
                _resultRow('Event', outcome.eventTitle!),
            ],
            const SizedBox(height: 22),
            FilledButton.icon(
              onPressed: _scanNext,
              style: FilledButton.styleFrom(
                backgroundColor: valid ? _orange : _navy,
                minimumSize: const Size.fromHeight(52),
              ),
              icon: const Icon(Icons.qr_code_scanner_rounded, size: 18),
              label: const Text('Scan next ticket'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _resultRow(String label, String value) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 80,
          child: Text(
            label.toUpperCase(),
            style: TextStyle(
              color: _navy.withValues(alpha: 0.45),
              fontSize: 10,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.6,
            ),
          ),
        ),
        Expanded(
          child: Text(
            value,
            style: const TextStyle(
              color: _navy,
              fontWeight: FontWeight.w800,
              fontSize: 13.5,
            ),
          ),
        ),
      ],
    ),
  );
}

/// Dims everything outside [window] so the scan area reads as a viewfinder.
class _DimPainter extends CustomPainter {
  _DimPainter(this.window, this.radius);

  final Rect window;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    final overlay = Path()..addRect(Offset.zero & size);
    final hole = Path()
      ..addRRect(
        RRect.fromRectAndRadius(window, Radius.circular(radius)),
      );
    canvas.drawPath(
      Path.combine(PathOperation.difference, overlay, hole),
      Paint()..color = Colors.black.withValues(alpha: 0.55),
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(window, Radius.circular(radius)),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..color = Colors.white,
    );
  }

  @override
  bool shouldRepaint(_DimPainter oldDelegate) =>
      oldDelegate.window != window || oldDelegate.radius != radius;
}

/// Friendly text for the common camera errors.
String textForScannerError(MobileScannerException error) => switch (error.errorCode) {
  MobileScannerErrorCode.permissionDenied =>
    'Campy needs camera access to scan tickets. Turn it on in your phone settings.',
  MobileScannerErrorCode.unsupported => 'This device cannot scan QR codes.',
  _ => 'The camera could not start. Please try again.',
};
