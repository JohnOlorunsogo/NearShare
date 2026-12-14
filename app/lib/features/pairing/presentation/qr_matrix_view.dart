import 'package:flutter/material.dart';

/// Paints a Rust-generated boolean QR matrix on a plain white (`#FFFFFF`)
/// background with a standard 4-module quiet zone.
class QrMatrixView extends StatelessWidget {
  const QrMatrixView({
    required this.size,
    required this.modules,
    this.dimension = 220,
    super.key,
  });

  final int size;
  final List<bool> modules;
  final double dimension;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Pairing QR code',
      child: Container(
        width: dimension,
        height: dimension,
        decoration: BoxDecoration(
          color: const Color(0xFFFFFFFF),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: Theme.of(context).colorScheme.outlineVariant,
          ),
        ),
        padding: const EdgeInsets.all(12),
        child: CustomPaint(
          painter: _QrPainter(gridSize: size, modules: modules),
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
          canvas.drawRect(
            Rect.fromLTWH(
              (x + quiet) * cell,
              (y + quiet) * cell,
              cell + 0.35,
              cell + 0.35,
            ),
            paint,
          );
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant _QrPainter oldDelegate) =>
      oldDelegate.gridSize != gridSize || oldDelegate.modules != modules;
}
