import 'package:material_ui/material_ui.dart';

/// Type styles. The platform's own sans is used throughout; hierarchy comes
/// from size and weight. Monospace is reserved for things people compare or
/// copy: codes, addresses and keys.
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

  static const _tabular = [FontFeature.tabularFigures()];

  static TextTheme textTheme({required Color ink, required Color soft}) {
    TextStyle style(
      double size,
      FontWeight weight,
      double height, {
      double spacing = 0,
      Color? color,
    }) => TextStyle(
      fontSize: size,
      fontWeight: weight,
      height: height,
      letterSpacing: spacing,
      color: color ?? ink,
    );

    return TextTheme(
      displaySmall: style(
        52,
        FontWeight.w300,
        1,
        spacing: -2,
      ).copyWith(fontFeatures: _tabular),
      headlineMedium: style(32, FontWeight.w700, 1.12, spacing: -1),
      titleLarge: style(21, FontWeight.w700, 1.25, spacing: -0.4),
      titleMedium: style(16, FontWeight.w600, 1.3, spacing: -0.2),
      titleSmall: style(14, FontWeight.w600, 1.3, spacing: -0.1),
      bodyLarge: style(16, FontWeight.w400, 1.45),
      bodyMedium: style(14, FontWeight.w400, 1.45, color: soft),
      bodySmall: style(12.5, FontWeight.w400, 1.4, color: soft),
      labelLarge: style(14, FontWeight.w600, 1.2),
      labelMedium: style(12, FontWeight.w600, 1.2),
      labelSmall: style(11, FontWeight.w600, 1.2),
    );
  }

  static TextStyle mono({
    required Color color,
    double fontSize = 13,
    FontWeight fontWeight = FontWeight.w500,
    double letterSpacing = 0,
  }) {
    return TextStyle(
      fontFamily: 'SF Mono',
      fontFamilyFallback: _monoFallbacks,
      fontSize: fontSize,
      fontWeight: fontWeight,
      letterSpacing: letterSpacing,
      height: 1.4,
      color: color,
      fontFeatures: _tabular,
    );
  }
}
