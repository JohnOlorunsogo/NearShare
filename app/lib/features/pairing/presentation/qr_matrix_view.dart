import 'package:material_ui/material_ui.dart';

import '../../../core/ui/app_layout.dart';

/// Paints a QR matrix. Always dark on white, whatever the theme, because many
/// scanners cannot read inverted codes.
class QrMatrixView extends StatelessWidget {
  const QrMatrixView({
    required this.size,
    required this.modules,
    this.dimension = 248,
    this.semanticLabel = 'Pairing QR code',
    super.key,
  });

  /// Modules per side.
  final int size;

  /// Row-major modules, `true` for dark.
  final List<bool> modules;

  final double dimension;
  final String semanticLabel;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      image: true,
      label: semanticLabel,
      child: SizedBox.square(
        dimension: dimension,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(AppRadius.panel),
          child: ColoredBox(
            color: Colors.white,
            child: CustomPaint(painter: _QrPainter(size, modules)),
          ),
        ),
      ),
    );
  }
}

class _QrPainter extends CustomPainter {
  const _QrPainter(this.gridSize, this.modules);

  final int gridSize;
  final List<bool> modules;

  /// The QR standard asks for four clear modules on every side.
  static const _quiet = 4;

  @override
  void paint(Canvas canvas, Size size) {
    if (gridSize <= 0 || modules.length < gridSize * gridSize) return;
    final cell = size.shortestSide / (gridSize + _quiet * 2);
    final path = Path();
    for (var y = 0; y < gridSize; y++) {
      for (var x = 0; x < gridSize; x++) {
        if (!modules[y * gridSize + x]) continue;
        // Slight overlap hides hairline seams between modules.
        path.addRect(
          Rect.fromLTWH(
            (x + _quiet) * cell,
            (y + _quiet) * cell,
            cell + 0.3,
            cell + 0.3,
          ),
        );
      }
    }
    canvas.drawPath(path, Paint()..color = const Color(0xFF07131F));
  }

  @override
  bool shouldRepaint(covariant _QrPainter old) =>
      old.gridSize != gridSize || old.modules != modules;
}
