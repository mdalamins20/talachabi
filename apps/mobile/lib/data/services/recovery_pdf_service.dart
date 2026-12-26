import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

/// Generates an offline printable Recovery Key emergency sheet (PDF).
/// Contains zero network calls and uses built-in PDF Helvetica/Courier fonts.
class RecoveryPdfService {
  const RecoveryPdfService();

  Future<Uint8List> buildRecoverySheetPdf({
    required String formattedRecoveryKey,
    required DateTime createdAtUtc,
  }) async {
    final doc = pw.Document(
      title: 'Talachabi Emergency Recovery Key',
      author: 'Talachabi (Offline)',
    );

    final groups = formattedRecoveryKey.split('-');
    final dateStr =
        '${createdAtUtc.year.toString().padLeft(4, '0')}-${createdAtUtc.month.toString().padLeft(2, '0')}-${createdAtUtc.day.toString().padLeft(2, '0')} UTC';

    doc.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(40),
        build: (context) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Text(
              'TALACHABI',
              style: const pw.TextStyle(
                fontSize: 24,
                fontWeight: pw.FontWeight.bold,
                letterSpacing: 1.5,
              ),
            ),
            pw.SizedBox(height: 4),
            pw.Text(
              'Emergency Recovery Key - Your passwords. Only yours.',
              style: const pw.TextStyle(fontSize: 12, color: PdfColors.grey700),
            ),
            pw.SizedBox(height: 16),
            pw.Divider(),
            pw.SizedBox(height: 16),
            pw.Container(
              padding: const pw.EdgeInsets.all(14),
              decoration: pw.BoxDecoration(
                color: PdfColors.amber50,
                border: pw.Border.all(color: PdfColors.amber700, width: 1.2),
                borderRadius: pw.BorderRadius.circular(8),
              ),
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Text(
                    'IMPORTANT: KEEP THIS SHEET SECRET AND OFFLINE',
                    style: const pw.TextStyle(
                      fontSize: 11,
                      fontWeight: pw.FontWeight.bold,
                      color: PdfColors.amber900,
                    ),
                  ),
                  pw.SizedBox(height: 6),
                  pw.Text(
                    'Talachabi is zero-knowledge. Nobody can reset your master password. '
                    'Store this paper in a locked drawer or safe. Anyone with this key and '
                    'your vault file can decrypt your passwords.',
                    style: const pw.TextStyle(fontSize: 10),
                  ),
                ],
              ),
            ),
            pw.SizedBox(height: 24),
            pw.Text(
              'RECOVERY KEY (52 Base32 Characters / 256-bit)',
              style: const pw.TextStyle(
                fontSize: 11,
                fontWeight: pw.FontWeight.bold,
                color: PdfColors.grey800,
              ),
            ),
            pw.SizedBox(height: 12),
            pw.Container(
              width: double.infinity,
              padding: const pw.EdgeInsets.all(18),
              decoration: pw.BoxDecoration(
                color: PdfColors.grey100,
                border: pw.Border.all(color: PdfColors.grey400),
                borderRadius: pw.BorderRadius.circular(8),
              ),
              child: pw.Wrap(
                spacing: 12,
                runSpacing: 10,
                children: [
                  for (var i = 0; i < groups.length; i++)
                    pw.Container(
                      padding: const pw.EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: pw.BoxDecoration(
                        color: PdfColors.white,
                        border: pw.Border.all(color: PdfColors.grey300),
                        borderRadius: pw.BorderRadius.circular(4),
                      ),
                      child: pw.Text(
                        '${(i + 1).toString().padLeft(2, '0')}. ${groups[i]}',
                        style: pw.TextStyle(
                          font: pw.Font.courierBold(),
                          fontSize: 13,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            pw.SizedBox(height: 16),
            pw.Text(
              'DIRECT COPY / PASTE FORMAT',
              style: const pw.TextStyle(
                fontSize: 9.5,
                fontWeight: pw.FontWeight.bold,
                color: PdfColors.grey700,
              ),
            ),
            pw.SizedBox(height: 6),
            pw.Container(
              width: double.infinity,
              padding: const pw.EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 10,
              ),
              decoration: pw.BoxDecoration(
                color: PdfColors.white,
                border: pw.Border.all(color: PdfColors.grey400),
                borderRadius: pw.BorderRadius.circular(6),
              ),
              child: pw.Text(
                formattedRecoveryKey,
                style: pw.TextStyle(
                  font: pw.Font.courierBold(),
                  fontSize: 10.5,
                ),
              ),
            ),
            pw.SizedBox(height: 20),
            pw.Text(
              'Created: $dateStr',
              style: const pw.TextStyle(fontSize: 10, color: PdfColors.grey700),
            ),
            pw.SizedBox(height: 6),
            pw.Text(
              'Cryptography: Argon2id + XChaCha20-Poly1305 (libsodium) | Open Source AGPL-3.0',
              style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey600),
            ),
          ],
        ),
      ),
    );

    return doc.save();
  }

  Future<void> printRecoverySheet({
    required String formattedRecoveryKey,
    required DateTime createdAtUtc,
  }) async {
    final pdfBytes = await buildRecoverySheetPdf(
      formattedRecoveryKey: formattedRecoveryKey,
      createdAtUtc: createdAtUtc,
    );
    await Printing.layoutPdf(
      name: 'talachabi-recovery-key.pdf',
      onLayout: (_) async => pdfBytes,
    );
  }

  Future<void> shareOrSavePdf({
    required String formattedRecoveryKey,
    required DateTime createdAtUtc,
  }) async {
    final pdfBytes = await buildRecoverySheetPdf(
      formattedRecoveryKey: formattedRecoveryKey,
      createdAtUtc: createdAtUtc,
    );
    await Printing.sharePdf(
      bytes: pdfBytes,
      filename: 'talachabi-recovery-key.pdf',
    );
  }
}
