import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../services/events_service.dart';

const PdfColor _navy = PdfColor.fromInt(0xFF172746);
const PdfColor _orange = PdfColor.fromInt(0xFFF36B21);
const PdfColor _teal = PdfColor.fromInt(0xFF2E8E86);

String _pdfDate(DateTime d) {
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

/// Builds the ticket as a print-ready PDF (the poster blended into the header,
/// the buyer's details and the person's unique QR code).
Future<Uint8List> buildTicketPdfBytes(
  CampyTicket ticket, {
  String? posterUrl,
}) async {
  pw.MemoryImage? poster;
  if (posterUrl != null && posterUrl.isNotEmpty) {
    try {
      final response = await http.get(Uri.parse(posterUrl));
      if (response.statusCode == 200) {
        poster = pw.MemoryImage(response.bodyBytes);
      }
    } catch (_) {
      // No poster art available offline — the gradient header covers it.
    }
  }

  final doc = pw.Document();
  doc.addPage(
    pw.Page(
      pageFormat: const PdfPageFormat(360, 620, marginAll: 24),
      build: (context) {
        return pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.stretch,
          children: [
            pw.ClipRRect(
              horizontalRadius: 16,
              verticalRadius: 16,
              child: pw.Container(
                height: 180,
                decoration: const pw.BoxDecoration(
                  gradient: pw.LinearGradient(
                    begin: pw.Alignment.topLeft,
                    end: pw.Alignment.bottomRight,
                    colors: [_navy, _teal],
                  ),
                ),
                child: poster != null
                    ? pw.Image(poster, fit: pw.BoxFit.cover)
                    : pw.Center(
                        child: pw.Text(
                          ticket.eventTitle,
                          textAlign: pw.TextAlign.center,
                          style: pw.TextStyle(
                            color: PdfColors.white,
                            fontSize: 22,
                            fontWeight: pw.FontWeight.bold,
                          ),
                        ),
                      ),
              ),
            ),
            pw.SizedBox(height: 16),
            pw.Text(
              'CAMPY E-TICKET',
              style: pw.TextStyle(
                color: _orange,
                fontSize: 10,
                fontWeight: pw.FontWeight.bold,
                letterSpacing: 2,
              ),
            ),
            pw.SizedBox(height: 4),
            pw.Text(
              ticket.eventTitle,
              style: pw.TextStyle(
                color: _navy,
                fontSize: 20,
                fontWeight: pw.FontWeight.bold,
              ),
            ),
            pw.SizedBox(height: 2),
            pw.Text(
              _pdfDate(ticket.eventStartsAt),
              style: pw.TextStyle(color: _navy, fontSize: 11),
            ),
            if (ticket.eventLocation != null &&
                ticket.eventLocation!.isNotEmpty) ...[
              pw.SizedBox(height: 2),
              pw.Text(
                ticket.eventLocation!,
                style: pw.TextStyle(color: _navy, fontSize: 11),
              ),
            ],
            pw.SizedBox(height: 14),
            pw.Container(
              padding: const pw.EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 6,
              ),
              decoration: pw.BoxDecoration(
                color: ticket.ticketType == 'early_bird' ? _teal : _navy,
                borderRadius: pw.BorderRadius.circular(20),
              ),
              child: pw.Text(
                '${ticketTypeLabel(ticket.ticketType)} · ${ticket.seats} '
                '${ticket.seats == 1 ? 'person' : 'people'}',
                style: pw.TextStyle(
                  color: PdfColors.white,
                  fontSize: 10,
                  fontWeight: pw.FontWeight.bold,
                ),
              ),
            ),
            pw.SizedBox(height: 16),
            _row('Attendee', ticket.buyerName),
            _row('Mobile money', ticket.buyerPhone),
            _row('Paid', formatUgx(ticket.totalUgx)),
            pw.Spacer(),
            pw.Center(
              child: pw.Column(
                children: [
                  if (ticket.isRedeemed || ticket.isExpired)
                    pw.Container(
                      width: 150,
                      height: 150,
                      alignment: pw.Alignment.center,
                      decoration: pw.BoxDecoration(
                        color: PdfColors.grey200,
                        borderRadius: pw.BorderRadius.circular(12),
                      ),
                      child: pw.Text(
                        ticket.isExpired ? 'TICKET EXPIRED' : 'ALREADY SCANNED',
                        style: pw.TextStyle(
                          color: _navy,
                          fontSize: 12,
                          fontWeight: pw.FontWeight.bold,
                        ),
                      ),
                    )
                  else ...[
                    pw.BarcodeWidget(
                      barcode: pw.Barcode.qrCode(),
                      data: ticket.qrCode,
                      width: 150,
                      height: 150,
                      color: _navy,
                    ),
                    pw.SizedBox(height: 6),
                    pw.Text(
                      ticket.qrCode,
                      style: pw.TextStyle(
                        color: _navy,
                        fontSize: 8,
                        letterSpacing: 0.5,
                      ),
                    ),
                    pw.SizedBox(height: 6),
                    pw.Text(
                      'Show this QR code at the gate for verification.',
                      style: pw.TextStyle(color: _navy, fontSize: 9),
                    ),
                  ],
                ],
              ),
            ),
          ],
        );
      },
    ),
  );
  return doc.save();
}

pw.Widget _row(String label, String value) => pw.Padding(
  padding: const pw.EdgeInsets.only(bottom: 8),
  child: pw.Column(
    crossAxisAlignment: pw.CrossAxisAlignment.start,
    children: [
      pw.Text(
        label.toUpperCase(),
        style: pw.TextStyle(
          color: _navy,
          fontSize: 8,
          fontWeight: pw.FontWeight.bold,
          letterSpacing: 0.8,
        ),
      ),
      pw.Text(
        value,
        style: pw.TextStyle(
          color: _navy,
          fontSize: 12,
          fontWeight: pw.FontWeight.bold,
        ),
      ),
    ],
  ),
);

/// Saves / shares the ticket as a PDF so the buyer can keep or print it.
Future<void> downloadTicketPdf(CampyTicket ticket, {String? posterUrl}) async {
  final bytes = await buildTicketPdfBytes(ticket, posterUrl: posterUrl);
  await Printing.sharePdf(
    bytes: bytes,
    filename: 'campy-ticket-${ticket.qrCode}.pdf',
  );
}
