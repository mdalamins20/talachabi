import 'package:flutter/material.dart';

import '../theme/talachabi_colors.dart';

/// Talachabi's signature brass-key padlock icon with animated shackle opening/closing.
/// Respects system "reduce motion" (`MediaQuery.disableAnimationsOf`) and uses
/// `RepaintBoundary` for smooth 120 FPS rendering.
class TalachabiLockIcon extends StatelessWidget {
  const TalachabiLockIcon({
    super.key,
    this.size = 72,
    this.isUnlocked = false,
  });

  final double size;
  final bool isUnlocked;

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final duration = reduceMotion
        ? Duration.zero
        : const Duration(milliseconds: 220);

    return RepaintBoundary(
      child: Semantics(
        label: 'Talachabi lock emblem',
        child: TweenAnimationBuilder<double>(
          tween: Tween<double>(end: isUnlocked ? 1.0 : 0.0),
          duration: duration,
          curve: Curves.easeOutCubic,
          builder: (context, openProgress, _) {
            return CustomPaint(
              size: Size.square(size),
              painter: _TalachabiLockPainter(
                openProgress: openProgress,
                colors: context.tc,
              ),
            );
          },
        ),
      ),
    );
  }
}

class _TalachabiLockPainter extends CustomPainter {
  const _TalachabiLockPainter({
    required this.openProgress,
    required this.colors,
  });

  final double openProgress;
  final TalachabiColors colors;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 128.0;

    // Rounded-square dark navy emblem backing
    final bgRect = RRect.fromRectAndRadius(
      Rect.fromLTWH(4 * s, 4 * s, 120 * s, 120 * s),
      Radius.circular(28 * s),
    );
    canvas.drawRRect(
      bgRect,
      Paint()..color = const Color(0xFF0E1116),
    );
    canvas.drawRRect(
      bgRect,
      Paint()
        ..color = colors.border
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3 * s,
    );

    // Animated brass-key gold shackle (lifts and pivots slightly when unlocked)
    final shacklePaint = Paint()
      ..color = TalachabiColors.dark.primary
      ..style = PaintingStyle.stroke
      ..strokeWidth = 9 * s
      ..strokeCap = StrokeCap.round;

    canvas.save();
    final lift = 10 * s * openProgress;
    canvas.translate(84 * s, (56 * s) - lift);
    canvas.rotate(0.28 * openProgress);
    canvas.translate(-84 * s, -(56 * s));

    final shacklePath = Path()
      ..moveTo(44 * s, 56 * s)
      ..lineTo(44 * s, 42 * s)
      ..arcToPoint(
        Offset(84 * s, 42 * s),
        radius: Radius.circular(20 * s),
        clockwise: true,
      )
      ..lineTo(84 * s, 56 * s);
    canvas.drawPath(shacklePath, shacklePaint);
    canvas.restore();

    // Brass-key gold rounded-square padlock body
    final bodyRect = RRect.fromRectAndRadius(
      Rect.fromLTWH(30 * s, 54 * s, 68 * s, 52 * s),
      Radius.circular(14 * s),
    );
    canvas.drawRRect(
      bodyRect,
      Paint()..color = TalachabiColors.dark.primary,
    );

    // Dark navy key-silhouette keyhole
    final keyholePaint = Paint()..color = const Color(0xFF0E1116);
    canvas.drawCircle(Offset(64 * s, 73 * s), 8 * s, keyholePaint);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(60.5 * s, 78 * s, 7 * s, 17 * s),
        Radius.circular(3 * s),
      ),
      keyholePaint,
    );
    // Key teeth cutout
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(66.5 * s, 85 * s, 5 * s, 3.5 * s),
        Radius.circular(1.2 * s),
      ),
      keyholePaint,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(66.5 * s, 90.5 * s, 4 * s, 3.5 * s),
        Radius.circular(1.2 * s),
      ),
      keyholePaint,
    );
  }

  @override
  bool shouldRepaint(_TalachabiLockPainter oldDelegate) =>
      oldDelegate.openProgress != openProgress || oldDelegate.colors != colors;
}
