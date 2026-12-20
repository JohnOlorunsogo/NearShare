import 'package:flutter/material.dart';

/// Modular typography hierarchy and technical monospace styles for Near Share.
abstract final class AppTypography {
  static const List<String> _monoFallbacks = [
    'SF Mono',
    'JetBrains Mono',
    'Menlo',
    'Cascadia Mono',
    'Consolas',
    'Roboto Mono',
    'monospace',
  ];

  /// Uppercase tracked overline style (`11px`, `+0.9px` letter spacing) used
  /// to de-emphasize section and KPI labels relative to primary data values.
  static TextStyle overline(Color color) {
    return TextStyle(
      fontSize: 11,
      fontWeight: FontWeight.w700,
      letterSpacing: 0.9,
      height: 1.2,
      color: color,
    );
  }

  /// Technical monospace style with tabular figures for IP:Port endpoints,
  /// Ed25519 key fingerprints, MB/s speeds, byte counters, and 6-digit codes.
  static TextStyle mono({
    required Color color,
    double fontSize = 12.5,
    FontWeight fontWeight = FontWeight.w600,
    double letterSpacing = 0.2,
  }) {
    return TextStyle(
      fontFamilyFallback: _monoFallbacks,
      fontSize: fontSize,
      fontWeight: fontWeight,
      letterSpacing: letterSpacing,
      height: 1.35,
      color: color,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
  }
}
