import 'package:flutter/material.dart';

import '../core/ui/prism_tokens.dart';

/// Enterprise "Prism Mesh" light and obsidian-dark themes for Near Share.
///
/// Maps explicit contrast-checked [PrismTokens] across Material 3 components
/// rather than relying on auto-generated seed palettes.
abstract final class AppTheme {
  /// Builds the Slate & Sonic Indigo light [ThemeData].
  static ThemeData light() => _build(PrismTokens.light);

  /// Builds the Deep Obsidian & Luminous Indigo dark [ThemeData].
  static ThemeData dark() => _build(PrismTokens.dark);

  static ThemeData _build(PrismTokens prism) {
    final brightness = prism.isDark ? Brightness.dark : Brightness.light;
    final scheme = ColorScheme(
      brightness: brightness,
      primary: prism.brand,
      onPrimary: prism.onBrand,
      primaryContainer: prism.brandSoft,
      onPrimaryContainer: prism.isDark ? prism.inkPrimary : prism.brand,
      secondary: prism.signalActive,
      onSecondary: const Color(0xFFFFFFFF),
      secondaryContainer: prism.signalActiveSoft,
      onSecondaryContainer: prism.isDark
          ? prism.inkPrimary
          : prism.signalActive,
      tertiary: prism.signalTrust,
      onTertiary: const Color(0xFFFFFFFF),
      tertiaryContainer: prism.signalTrustSoft,
      onTertiaryContainer: prism.isDark ? prism.inkPrimary : prism.signalTrust,
      error: prism.signalDanger,
      onError: const Color(0xFFFFFFFF),
      errorContainer: prism.signalDangerSoft,
      onErrorContainer: prism.isDark ? prism.inkPrimary : prism.signalDanger,
      surface: prism.canvas,
      onSurface: prism.inkPrimary,
      onSurfaceVariant: prism.inkSecondary,
      surfaceContainerLowest: prism.surface1,
      surfaceContainerLow: prism.surface1,
      surfaceContainer: prism.surface2,
      surfaceContainerHigh: prism.surface3,
      surfaceContainerHighest: prism.surface3,
      outline: prism.borderStrong,
      outlineVariant: prism.borderSubtle,
    );

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
      scaffoldBackgroundColor: prism.canvas,
      extensions: <ThemeExtension<dynamic>>[prism],
      materialTapTargetSize: MaterialTapTargetSize.padded,
      visualDensity: VisualDensity.standard,
      appBarTheme: AppBarTheme(
        backgroundColor: prism.canvas,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        iconTheme: IconThemeData(color: prism.inkPrimary, size: 20),
        titleTextStyle: TextStyle(
          color: prism.inkPrimary,
          fontSize: 22,
          fontWeight: FontWeight.w800,
          letterSpacing: -0.5,
        ),
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        color: prism.surface1,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(color: prism.borderSubtle),
        ),
        margin: EdgeInsets.zero,
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: prism.surface1,
        surfaceTintColor: Colors.transparent,
        indicatorColor: prism.brandSoft,
        height: 68,
        iconTheme: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return IconThemeData(
            size: 20,
            color: selected ? prism.brand : prism.inkMuted,
          );
        }),
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return TextStyle(
            fontSize: 12,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            color: selected ? prism.inkPrimary : prism.inkMuted,
          );
        }),
      ),
      navigationRailTheme: NavigationRailThemeData(
        backgroundColor: prism.surface1,
        indicatorColor: prism.brandSoft,
        selectedIconTheme: IconThemeData(color: prism.brand, size: 20),
        unselectedIconTheme: IconThemeData(color: prism.inkMuted, size: 20),
        selectedLabelTextStyle: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w700,
          color: prism.inkPrimary,
        ),
        unselectedLabelTextStyle: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w500,
          color: prism.inkMuted,
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(48, 48),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(13),
          ),
          textStyle: const TextStyle(
            fontWeight: FontWeight.w700,
            fontSize: 13.5,
            letterSpacing: -0.1,
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(48, 48),
          foregroundColor: prism.inkPrimary,
          backgroundColor: prism.surface1,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          side: BorderSide(color: prism.borderStrong),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(13),
          ),
          textStyle: const TextStyle(
            fontWeight: FontWeight.w600,
            fontSize: 13.5,
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          minimumSize: const Size(48, 48),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(minimumSize: const Size(48, 48)),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: prism.surface1,
        selectedColor: prism.brandSoft,
        side: BorderSide(color: prism.borderSubtle),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        labelStyle: TextStyle(
          fontSize: 12.5,
          fontWeight: FontWeight.w600,
          color: prism.inkPrimary,
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(13),
          borderSide: BorderSide(color: prism.borderSubtle),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(13),
          borderSide: BorderSide(color: prism.borderSubtle),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(13),
          borderSide: BorderSide(color: prism.brand, width: 1.8),
        ),
        filled: true,
        fillColor: prism.isDark ? prism.surface2 : prism.surface1,
        labelStyle: TextStyle(color: prism.inkSecondary, fontSize: 14),
        hintStyle: TextStyle(color: prism.inkMuted, fontSize: 13.5),
        helperStyle: TextStyle(color: prism.inkMuted, fontSize: 12),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 14,
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: prism.surface1,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(24),
          side: BorderSide(color: prism.borderStrong),
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: prism.surface1,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
          side: BorderSide(color: prism.borderSubtle),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: prism.isDark
            ? prism.surface3
            : const Color(0xFF0F172A),
        contentTextStyle: const TextStyle(
          color: Color(0xFFF8FAFC),
          fontSize: 13.5,
          fontWeight: FontWeight.w500,
        ),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
      dividerTheme: DividerThemeData(
        color: prism.borderSubtle,
        thickness: 1,
        space: 1,
      ),
    );
  }
}
