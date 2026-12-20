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

/// Shared layout spacing, radius, and responsive breakpoint tokens.
abstract final class AppSpacing {
  /// Extra-small 4dp spacing unit.
  static const double xs = 4;

  /// Small 8dp spacing unit.
  static const double sm = 8;

  /// Medium 12dp spacing unit.
  static const double md = 12;

  /// Standard 16dp spacing unit.
  static const double lg = 16;

  /// Large 24dp section spacing unit.
  static const double xl = 24;

  /// Extra-large 32dp hero spacing unit.
  static const double xxl = 32;

  /// Maximum readable content width on desktop and tablet screens.
  static const double maxContentWidth = 920;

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

  /// Returns adaptive horizontal page padding for the given [width].
  static EdgeInsets pagePaddingForWidth(double width) {
    return switch (sizeClassForWidth(width)) {
      WindowSizeClass.compact => const EdgeInsets.fromLTRB(16, 12, 16, 28),
      WindowSizeClass.medium => const EdgeInsets.fromLTRB(24, 16, 24, 32),
      WindowSizeClass.expanded => const EdgeInsets.fromLTRB(32, 20, 32, 36),
    };
  }
}

/// Centered responsive body wrapper that prevents edge-to-edge stretching on
/// wide tablet and desktop windows.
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

/// Maps peer operating system or model identifiers to clean vector icons.
IconData deviceIconForModel(String model) {
  final normalized = model.toLowerCase();
  if (normalized.contains('iphone') || normalized.contains('ios')) {
    return Icons.phone_iphone_rounded;
  }
  if (normalized.contains('ipad')) {
    return Icons.tablet_mac_rounded;
  }
  if (normalized.contains('android') || normalized.contains('pixel')) {
    return Icons.smartphone_rounded;
  }
  if (normalized.contains('mac')) {
    return Icons.laptop_mac_rounded;
  }
  if (normalized.contains('win')) {
    return Icons.desktop_windows_rounded;
  }
  if (normalized.contains('linux')) {
    return Icons.computer_rounded;
  }
  return Icons.devices_rounded;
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
