import 'package:flutter/material.dart';

import '../../../core/ui/app_motion.dart';

/// Paints a Rust-generated boolean QR matrix on a crisp plain white (`#FFFFFF`)
/// card with a standard quiet zone and smooth scale-fade reveal.
class QrMatrixView extends StatelessWidget {
  /// Creates a [QrMatrixView].
  const QrMatrixView({
    required this.size,
    required this.modules,
    this.dimension = 224,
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
    final scheme = Theme.of(context).colorScheme;
    return FadeSlideEntrance(
      offsetY: 8,
      child: Semantics(
        label: 'Pairing QR code',
        child: Container(
          width: dimension,
          height: dimension,
          decoration: BoxDecoration(
            color: const Color(0xFFFFFFFF),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: scheme.outlineVariant, width: 1.5),
          ),
          padding: const EdgeInsets.all(14),
          child: CustomPaint(
            painter: _QrPainter(gridSize: size, modules: modules),
          ),
        ),
      ),
    );
  }
}

class _QrPainter extends CustomPainter {
  const _QrPainter({required this.gridSize, required this.modules});

  final int gridSize;
  final List<bool> modules;

  @override
  void paint(Canvas canvas, Size size) {
    if (gridSize <= 0 || modules.length < gridSize * gridSize) return;
    const quiet = 2;
    final total = gridSize + quiet * 2;
    final cell = size.shortestSide / total;
    final paint = Paint()..color = const Color(0xFF000000);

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
              Radius.circular(cell * 0.16),
            ),
            paint,
          );
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant _QrPainter oldDelegate) {
    return oldDelegate.gridSize != gridSize || oldDelegate.modules != modules;
  }
}
