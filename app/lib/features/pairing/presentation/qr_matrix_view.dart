import 'package:flutter/material.dart';

import '../../../core/ui/app_motion.dart';
import '../../../core/ui/prism_tokens.dart';

/// Paints a Rust-generated boolean QR matrix on a crisp plain white (`#FFFFFF`)
/// pass framed with precision Sonic Indigo viewfinder brackets.
class QrMatrixView extends StatelessWidget {
  /// Creates a [QrMatrixView].
  const QrMatrixView({
    required this.size,
    required this.modules,
    this.dimension = 232,
    super.key,
  });

  /// Width and height of the square QR grid in modules.
  final int size;

  /// Row-major boolean list of dark (`true`) and light (`false`) QR modules.
  final List<bool> modules;

  /// Visual outer side length in logical pixels.
  final double dimension;

  @override
  Widget build(BuildContext context) {
    final prism = context.prism;
    return FadeSlideEntrance(
      offsetY: 8,
      child: Semantics(
        label: 'Pairing QR code',
        child: Container(
          width: dimension,
          height: dimension,
          decoration: BoxDecoration(
            color: const Color(0xFFFFFFFF),
            borderRadius: BorderRadius.circular(22),
            border: Border.all(color: prism.borderStrong, width: 1.5),
            boxShadow: prism.cardShadow,
          ),
          padding: const EdgeInsets.all(14),
          child: CustomPaint(
            painter: _QrPainter(
              gridSize: size,
              modules: modules,
              bracketColor: prism.brand,
            ),
          ),
        ),
      ),
    );
  }
}

class _QrPainter extends CustomPainter {
  const _QrPainter({
    required this.gridSize,
    required this.modules,
    required this.bracketColor,
  });

  final int gridSize;
  final List<bool> modules;
  final Color bracketColor;

  @override
  void paint(Canvas canvas, Size size) {
    _paintCornerBrackets(canvas, size);
    if (gridSize <= 0 || modules.length < gridSize * gridSize) return;
    const quiet = 2.4;
    final total = gridSize + quiet * 2;
    final cell = size.shortestSide / total;
    final paint = Paint()..color = const Color(0xFF0F172A);

    for (var y = 0; y < gridSize; y++) {
      for (var x = 0; x < gridSize; x++) {
        if (modules[y * gridSize + x]) {
          canvas.drawRRect(
            RRect.fromRectAndRadius(
              Rect.fromLTWH(
                (x + quiet) * cell,
                (y + quiet) * cell,
                cell + 0.35,
                cell + 0.35,
              ),
              Radius.circular(cell * 0.18),
            ),
            paint,
          );
        }
      }
    }
  }

  void _paintCornerBrackets(Canvas canvas, Size size) {
    const len = 16.0;
    final paint = Paint()
      ..color = bracketColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5
      ..strokeCap = StrokeCap.round;

    final w = size.width;
    final h = size.height;

    final path = Path()
      ..moveTo(0, len)
      ..lineTo(0, 0)
      ..lineTo(len, 0)
      ..moveTo(w - len, 0)
      ..lineTo(w, 0)
      ..lineTo(w, len)
      ..moveTo(0, h - len)
      ..lineTo(0, h)
      ..lineTo(len, h)
      ..moveTo(w - len, h)
      ..lineTo(w, h)
      ..lineTo(w, h - len);

    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant _QrPainter oldDelegate) {
    return oldDelegate.gridSize != gridSize ||
        oldDelegate.modules != modules ||
        oldDelegate.bracketColor != bracketColor;
  }
}
