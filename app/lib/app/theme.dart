import 'package:material_ui/material_ui.dart';

import '../core/ui/app_colors.dart';
import '../core/ui/app_layout.dart';
import '../core/ui/app_typography.dart';

/// Builds the light and dark themes from [AppColors].
abstract final class AppTheme {
  static ThemeData light() => _build(AppColors.light);
  static ThemeData dark() => _build(AppColors.dark);

  static ThemeData _build(AppColors c) {
    final brightness = c.isDark ? Brightness.dark : Brightness.light;
    // Through ThemeData first, so component styles also get the platform font.
    final text = ThemeData(
      brightness: brightness,
      textTheme: AppTypography.textTheme(ink: c.ink, soft: c.inkSoft),
    ).textTheme;
    const buttonPadding = EdgeInsets.symmetric(horizontal: 20, vertical: 12);
    const buttonSize = Size(48, 48);

    return ThemeData(
      brightness: brightness,
      colorScheme: ColorScheme(
        brightness: brightness,
        primary: c.self,
        onPrimary: c.onSelf,
        primaryContainer: c.selfSoft,
        onPrimaryContainer: c.ink,
        secondary: c.peer,
        onSecondary: c.onSelf,
        secondaryContainer: c.raised,
        onSecondaryContainer: c.ink,
        tertiary: c.trust,
        onTertiary: c.onSelf,
        tertiaryContainer: c.trustSoft,
        onTertiaryContainer: c.ink,
        error: c.danger,
        onError: c.onSelf,
        errorContainer: c.dangerSoft,
        onErrorContainer: c.ink,
        surface: c.canvas,
        onSurface: c.ink,
        onSurfaceVariant: c.inkSoft,
        surfaceContainerLowest: c.surface,
        surfaceContainerLow: c.surface,
        surfaceContainer: c.inset,
        surfaceContainerHigh: c.raised,
        surfaceContainerHighest: c.raised,
        outline: c.lineStrong,
        outlineVariant: c.line,
      ),
      scaffoldBackgroundColor: c.canvas,
      extensions: [c],
      textTheme: text,
      materialTapTargetSize: MaterialTapTargetSize.padded,
      visualDensity: VisualDensity.standard,
      focusColor: c.self.withValues(alpha: 0.22),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: buttonSize,
          padding: buttonPadding,
          shape: const StadiumBorder(),
          textStyle: text.labelLarge,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: buttonSize,
          padding: buttonPadding,
          foregroundColor: c.ink,
          side: BorderSide(color: c.lineStrong),
          shape: const StadiumBorder(),
          textStyle: text.labelLarge,
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          minimumSize: buttonSize,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          foregroundColor: c.self,
          shape: const StadiumBorder(),
          textStyle: text.labelLarge,
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(minimumSize: buttonSize, iconSize: 20),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: c.inset,
        border: _inputBorder(Colors.transparent),
        enabledBorder: _inputBorder(Colors.transparent),
        focusedBorder: _inputBorder(c.self, 2),
        errorBorder: _inputBorder(c.danger),
        focusedErrorBorder: _inputBorder(c.danger, 2),
        labelStyle: text.bodyMedium?.copyWith(color: c.inkMuted),
        hintStyle: text.bodyMedium?.copyWith(color: c.inkMuted),
        helperStyle: text.bodySmall?.copyWith(color: c.inkMuted),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 18,
          vertical: 16,
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: c.surface,
        surfaceTintColor: Colors.transparent,
        titleTextStyle: text.titleLarge,
        contentTextStyle: text.bodyMedium,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.sheet),
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: c.surface,
        surfaceTintColor: Colors.transparent,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(AppRadius.sheet),
          ),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: c.isDark ? c.raised : c.ink,
        contentTextStyle: text.bodyMedium?.copyWith(
          color: AppColors.dark.ink,
          fontWeight: FontWeight.w500,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.row),
        ),
      ),
      switchTheme: SwitchThemeData(
        trackOutlineColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? c.self : c.lineStrong,
        ),
      ),
      dividerTheme: DividerThemeData(color: c.line, thickness: 1, space: 1),
      progressIndicatorTheme: ProgressIndicatorThemeData(color: c.self),
    );
  }

  static OutlineInputBorder _inputBorder(Color color, [double width = 1]) =>
      OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppRadius.row),
        borderSide: color == Colors.transparent
            ? BorderSide.none
            : BorderSide(color: color, width: width),
      );
}
