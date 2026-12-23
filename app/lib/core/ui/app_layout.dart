import 'package:material_ui/material_ui.dart';

/// Responsive window width tiers based on available layout constraints.
enum WindowSizeClass {
  /// Phones in portrait (`width < 600`).
  compact,

  /// Tablets in portrait and large foldables (`600 <= width < 840`).
  medium,

  /// Desktops, laptops, and tablets in landscape (`width >= 840`).
  expanded,
}

/// Corner radii, from outermost to innermost.
abstract final class AppRadius {
  static const double sheet = 32;
  static const double panel = 24;
  static const double row = 16;
}

/// Breakpoints and page gutters.
abstract final class AppSpacing {
  static const double mediumBreakpoint = 600;
  static const double expandedBreakpoint = 840;

  static WindowSizeClass sizeClassForWidth(double width) {
    if (width >= expandedBreakpoint) return WindowSizeClass.expanded;
    if (width >= mediumBreakpoint) return WindowSizeClass.medium;
    return WindowSizeClass.compact;
  }

  static double gutterForWidth(double width) =>
      sizeClassForWidth(width) == WindowSizeClass.compact ? 16 : 32;
}

/// A scrolling page: a large title, optional actions, then [children] in a
/// centred column no wider than [maxWidth].
class AppPage extends StatelessWidget {
  const AppPage({
    required this.title,
    required this.children,
    this.actions = const [],
    this.leading,
    this.maxWidth = 760,
    super.key,
  });

  final String title;
  final List<Widget> actions;
  final Widget? leading;
  final List<Widget> children;
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: LayoutBuilder(
        builder: (context, constraints) {
          final gutter = AppSpacing.gutterForWidth(constraints.maxWidth);
          final safe = MediaQuery.paddingOf(context);
          return SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(
              gutter + safe.left,
              safe.top + (gutter > 16 ? 28 : 12),
              gutter + safe.right,
              safe.bottom + 28,
            ),
            child: Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: maxWidth),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    PageHeader(
                      title: title,
                      leading: leading,
                      actions: actions,
                    ),
                    const SizedBox(height: 20),
                    ...children,
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Large page title with optional leading and trailing controls.
class PageHeader extends StatelessWidget {
  const PageHeader({
    required this.title,
    this.subtitle,
    this.leading,
    this.actions = const [],
    super.key,
  });

  final String title;
  final String? subtitle;
  final Widget? leading;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    // The title is already large, so it needs less extra scaling to be read.
    final heading = MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.4,
      child: Semantics(
        header: true,
        child: Text(title, style: text.headlineMedium),
      ),
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Actions move below the title when they no longer fit beside it.
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 12,
          runSpacing: 8,
          children: [
            ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (leading != null) ...[leading!, const SizedBox(width: 8)],
                  Flexible(child: heading),
                ],
              ),
            ),
            if (actions.isNotEmpty)
              Row(mainAxisSize: MainAxisSize.min, children: actions),
          ],
        ),
        if (subtitle != null)
          Text(
            subtitle!,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: text.bodyMedium,
          ),
      ],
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
/// fingerprint (e.g., `4f9a…c21e`).
String formatKeyFingerprint(String hex) {
  final clean = hex.trim().toLowerCase();
  if (clean.length <= 12) return clean;
  return '${clean.substring(0, 6)}…${clean.substring(clean.length - 6)}';
}

/// Formats an epoch timestamp relative to now, e.g. `Today, 14:32`.
String formatWhen(BuildContext context, int epochSec, {DateTime? now}) {
  final at = DateTime.fromMillisecondsSinceEpoch(epochSec * 1000);
  final today = now ?? DateTime.now();
  final l10n = MaterialLocalizations.of(context);
  final time = l10n.formatTimeOfDay(
    TimeOfDay.fromDateTime(at),
    alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
  );
  // Compare calendar days in UTC so daylight saving changes do not matter.
  final days = DateTime.utc(
    today.year,
    today.month,
    today.day,
  ).difference(DateTime.utc(at.year, at.month, at.day)).inDays;
  return switch (days) {
    0 => 'Today, $time',
    1 => 'Yesterday, $time',
    _ => '${l10n.formatShortDate(at)}, $time',
  };
}

/// Formats a remaining duration, e.g. `about 2 min left`.
String formatTimeLeft(Duration left) {
  if (left.inSeconds < 60) return '${left.inSeconds} s left';
  if (left.inMinutes < 60) {
    return 'about ${(left.inSeconds / 60).round()} min left';
  }
  return 'about ${(left.inMinutes / 60).toStringAsFixed(1)} h left';
}
