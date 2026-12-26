import 'package:flutter/material.dart';
import 'package:qr/qr.dart';

import '../theme/talachabi_colors.dart';

/// Pure-Dart zero-bloat QR Code renderer using `package:qr` with crisp rounded modules
/// and high-contrast quiet zone for instant mobile camera recognition.
class TalachabiQrView extends StatelessWidget {
  const TalachabiQrView({
    super.key,
    required this.data,
    this.size = 220,
  });

  final String data;
  final double size;

  @override
  Widget build(BuildContext context) {
    final c = context.tc;
    final qrCode = QrCode.fromData(
      data: data,
      errorCorrectLevel: QrErrorCorrectLevel.M,
    );
    final qrImage = QrImage(qrCode);

    return RepaintBoundary(
      child: Container(
        width: size,
        height: size,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: c.primary.withValues(alpha: 0.65),
            width: 2,
          ),
          boxShadow: [
            BoxShadow(
              color: c.primary.withValues(alpha: 0.14),
              blurRadius: 20,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: CustomPaint(
          painter: _QrMatrixPainter(qrImage: qrImage),
          size: Size.square(size - 28),
        ),
      ),
    );
  }
}

class _QrMatrixPainter extends CustomPainter {
  _QrMatrixPainter({required this.qrImage});

  final QrImage qrImage;

  @override
  void paint(Canvas canvas, Size size) {
    final count = qrImage.moduleCount;
    if (count <= 0) return;
    final cell = size.width / count;
    final paint = Paint()
      ..color = const Color(0xFF0E1116)
      ..style = PaintingStyle.fill;

    for (var row = 0; row < count; row++) {
      for (var col = 0; col < count; col++) {
        if (qrImage.isDark(row, col)) {
          final rect = Rect.fromLTWH(
            col * cell,
            row * cell,
            cell + 0.35,
            cell + 0.35,
          );
          canvas.drawRRect(
            RRect.fromRectAndRadius(rect, Radius.circular(cell * 0.18)),
            paint,
          );
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant _QrMatrixPainter oldDelegate) =>
      oldDelegate.qrImage != qrImage;
}
