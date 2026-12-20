import 'package:flutter/material.dart';

/// Responsive window width tiers based on available layout constraints.
enum WindowSizeClass {
  /// Phones in portrait (`width < 600`).
  compact,

  /// Tablets in portrait and large foldables (`600 <= width < 840`).
  medium,

  /// Desktops, laptops, and tablets in landscape (`width >= 840`).
  expanded,
}

/// Constrained spacing scale (`4/8/12/16/24/32/48`) and responsive width tokens.
abstract final class AppSpacing {
  /// Extra-small 4dp tight coupling unit.
  static const double xs = 4;

  /// Small 8dp element gap unit.
  static const double sm = 8;

  /// Medium 12dp compact card gap unit.
  static const double md = 12;

  /// Standard 16dp component padding unit.
  static const double lg = 16;

  /// Large 24dp section separation unit.
  static const double xl = 24;

  /// Extra-large 32dp workspace separation unit.
  static const double xxl = 32;

  /// Major 48dp hero separation unit.
  static const double xxxl = 48;

  /// Maximum width for 2-column Bento enterprise workspaces on large screens.
  static const double maxContentWidth = 1080;

  /// Compact-to-medium responsive width threshold.
  static const double mediumBreakpoint = 600;

  /// Medium-to-expanded responsive width threshold.
  static const double expandedBreakpoint = 840;

  /// Resolves the [WindowSizeClass] for a given constraint [width].
  static WindowSizeClass sizeClassForWidth(double width) {
    if (width >= expandedBreakpoint) return WindowSizeClass.expanded;
    if (width >= mediumBreakpoint) return WindowSizeClass.medium;
    return WindowSizeClass.compact;
  }

  /// Returns adaptive page gutters for the given constraint [width].
  static EdgeInsets pagePaddingForWidth(double width) {
    return switch (sizeClassForWidth(width)) {
      WindowSizeClass.compact => const EdgeInsets.fromLTRB(16, 12, 16, 32),
      WindowSizeClass.medium => const EdgeInsets.fromLTRB(24, 16, 24, 36),
      WindowSizeClass.expanded => const EdgeInsets.fromLTRB(32, 20, 32, 40),
    };
  }
}

/// Centered responsive body wrapper that prevents edge-to-edge stretching on
/// ultrawide desktop windows.
class ResponsivePageBody extends StatelessWidget {
  /// Creates a [ResponsivePageBody].
  const ResponsivePageBody({
    required this.child,
    this.maxWidth = AppSpacing.maxContentWidth,
    super.key,
  });

  /// Content widget constrained to [maxWidth].
  final Widget child;

  /// Maximum width allowed for [child].
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: child,
      ),
    );
  }
}

/// Formats a raw OS or model string into a clean human-friendly label.
String formatDeviceModel(String model) {
  final trimmed = model.trim();
  if (trimmed.isEmpty) return 'Device';
  return switch (trimmed.toLowerCase()) {
    'macos' => 'macOS',
    'ios' => 'iOS',
    'android' => 'Android',
    'windows' => 'Windows',
    'linux' => 'Linux',
    _ => trimmed[0].toUpperCase() + trimmed.substring(1),
  };
}

/// Formats a hex Ed25519 public key or device ID into a concise audit-grade
/// fingerprint (e.g., `ed25519:4f9a…c21e`).
String formatKeyFingerprint(String hex, {String prefix = 'ed25519'}) {
  final clean = hex.trim().toLowerCase();
  if (clean.length <= 10) return '$prefix:$clean';
  final head = clean.substring(0, 4);
  final tail = clean.substring(clean.length - 4);
  return '$prefix:$head…$tail';
}
