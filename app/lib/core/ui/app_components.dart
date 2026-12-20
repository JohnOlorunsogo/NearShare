import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:flutter_svg/flutter_svg.dart';

import 'app_motion.dart';
import 'app_typography.dart';
import 'prism_tokens.dart';

/// Layered enterprise card surface featuring Refactoring UI dual-part ambient
/// shadows in light mode and a `1px` top inner specular rim in dark mode.
class PrismCard extends StatelessWidget {
  /// Creates a [PrismCard].
  const PrismCard({
    required this.child,
    this.padding = const EdgeInsets.all(18),
    this.backgroundColor,
    this.borderColor,
    this.radius = 18,
    this.onTap,
    super.key,
  });

  /// Inner card content.
  final Widget child;

  /// Content inset padding.
  final EdgeInsetsGeometry padding;

  /// Optional fill override (defaults to [PrismTokens.surface1]).
  final Color? backgroundColor;

  /// Optional border override (defaults to [PrismTokens.borderSubtle]).
  final Color? borderColor;

  /// Corner radius in logical pixels.
  final double radius;

  /// Optional tap callback making the entire card interactive.
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final prism = context.prism;
    final fill = backgroundColor ?? prism.surface1;
    final rim = borderColor ?? prism.borderSubtle;

    final decorated = Container(
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: rim),
        boxShadow: prism.cardShadow,
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        children: [
          if (prism.isDark)
            Positioned(
              top: 0,
              left: 12,
              right: 12,
              child: IgnorePointer(
                child: Container(height: 1, color: prism.specularRim),
              ),
            ),
          if (onTap != null)
            Material(
              type: MaterialType.transparency,
              child: InkWell(
                onTap: onTap,
                borderRadius: BorderRadius.circular(radius),
                child: Padding(padding: padding, child: child),
              ),
            )
          else
            Material(
              type: MaterialType.transparency,
              child: Padding(padding: padding, child: child),
            ),
        ],
      ),
    );

    if (onTap == null) return decorated;
    return PressableScale(child: decorated);
  }
}

/// Compact semantic badge displaying an icon and label with animated state
/// crossfades.
class AnimatedStatusPill extends StatelessWidget {
  /// Creates an [AnimatedStatusPill].
  const AnimatedStatusPill({
    required this.label,
    required this.icon,
    required this.backgroundColor,
    required this.foregroundColor,
    this.monospace = false,
    super.key,
  });

  /// Visible status text.
  final String label;

  /// Supporting status icon so meaning is never conveyed by color alone.
  final IconData icon;

  /// Pill container fill color.
  final Color backgroundColor;

  /// Icon and text foreground color.
  final Color foregroundColor;

  /// Whether to render [label] in [AppTypography.mono].
  final bool monospace;

  @override
  Widget build(BuildContext context) {
    final duration = AppMotion.duration(context, AppMotion.fast);
    final style = monospace
        ? AppTypography.mono(
            color: foregroundColor,
            fontSize: 11.5,
            fontWeight: FontWeight.w700,
          )
        : Theme.of(context).textTheme.labelSmall?.copyWith(
            color: foregroundColor,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.2,
          );

    return AnimatedContainer(
      duration: duration,
      curve: AppMotion.enterCurve,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: foregroundColor.withValues(alpha: 0.22)),
      ),
      child: AnimatedSwitcher(
        duration: duration,
        switchInCurve: AppMotion.enterCurve,
        switchOutCurve: AppMotion.exitCurve,
        child: Row(
          key: ValueKey<String>(label),
          mainAxisSize: MainAxisSize.min,
          children: [
            ExcludeSemantics(
              child: Icon(icon, size: 13, color: foregroundColor),
            ),
            const SizedBox(width: 5),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: style,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Option descriptor for [SlidingSegmentedControl].
@immutable
class SlidingSegment<T> {
  /// Creates a [SlidingSegment].
  const SlidingSegment({
    required this.value,
    required this.label,
    required this.icon,
  });

  /// Segment enum or key value.
  final T value;

  /// Human-readable segment label.
  final String label;

  /// Leading Lucide vector icon.
  final IconData icon;
}

/// Enterprise pill segmented switcher with a smooth sliding elevated thumb.
class SlidingSegmentedControl<T> extends StatelessWidget {
  /// Creates a [SlidingSegmentedControl].
  const SlidingSegmentedControl({
    required this.segments,
    required this.selected,
    required this.onChanged,
    super.key,
  });

  /// Ordered list of selectable segments (2 to 4 items).
  final List<SlidingSegment<T>> segments;

  /// Currently active value.
  final T selected;

  /// Callback fired when the user taps a segment.
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    final prism = context.prism;
    final selectedIndex = math.max(
      0,
      segments.indexWhere((s) => s.value == selected),
    );
    final duration = AppMotion.duration(context, AppMotion.medium);

    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: prism.surface2,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: prism.borderSubtle),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final count = segments.length;
          final segWidth = constraints.maxWidth / count;

          return Stack(
            children: [
              AnimatedPositioned(
                duration: duration,
                curve: AppMotion.enterCurve,
                left: selectedIndex * segWidth,
                top: 0,
                bottom: 0,
                width: segWidth,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: prism.surface1,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: prism.borderStrong),
                    boxShadow: prism.cardShadow,
                  ),
                ),
              ),
              Row(
                children: segments
                    .map((seg) {
                      final isSelected = seg.value == selected;
                      final fg = isSelected ? prism.inkPrimary : prism.inkMuted;
                      final iconColor = isSelected
                          ? prism.brand
                          : prism.inkMuted;
                      return Expanded(
                        child: Semantics(
                          button: true,
                          selected: isSelected,
                          label: seg.label,
                          child: InkWell(
                            onTap: () => onChanged(seg.value),
                            borderRadius: BorderRadius.circular(10),
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(minHeight: 44),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 10,
                                ),
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    ExcludeSemantics(
                                      child: Icon(
                                        seg.icon,
                                        size: 16,
                                        color: iconColor,
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    Flexible(
                                      child: Text(
                                        seg.label,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 13,
                                          fontWeight: isSelected
                                              ? FontWeight.w700
                                              : FontWeight.w600,
                                          color: fg,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      );
                    })
                    .toList(growable: false),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Renders a 6-digit SAS or SPAKE2 PIN code as tactile individual monospaced
/// keycaps (`[4] [8] [2] • [9] [1] [0]`) while preserving the full formatted
/// code text in the widget tree for screen readers and clipboard clarity.
class CryptoDigitKeycaps extends StatelessWidget {
  /// Creates a [CryptoDigitKeycaps] row.
  const CryptoDigitKeycaps({
    required this.code,
    this.semanticPrefix = 'Security code',
    super.key,
  });

  /// Formatted 6-digit code string (e.g., `'482 910'`).
  final String code;

  /// Accessible label prefix announced before [code].
  final String semanticPrefix;

  @override
  Widget build(BuildContext context) {
    final prism = context.prism;
    final digits = code
        .replaceAll(' ', '')
        .split('')
        .where((c) => c.isNotEmpty)
        .toList(growable: false);
    final reducedMotion = MediaQuery.disableAnimationsOf(context);

    return Semantics(
      label: '$semanticPrefix $code',
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ExcludeSemantics(
            child: Wrap(
              spacing: 6,
              runSpacing: 6,
              alignment: WrapAlignment.center,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: List<Widget>.generate(digits.length, (i) {
                final tile = Container(
                  width: 40,
                  height: 48,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: prism.surface1,
                    borderRadius: BorderRadius.circular(11),
                    border: Border.all(color: prism.borderStrong, width: 1.4),
                    boxShadow: prism.cardShadow,
                  ),
                  child: Text(
                    digits[i],
                    style: AppTypography.mono(
                      color: prism.brand,
                      fontSize: 21,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                );
                final animatedTile = reducedMotion
                    ? tile
                    : tile
                          .animate()
                          .fadeIn(
                            delay: Duration(milliseconds: i * 35),
                            duration: 220.ms,
                          )
                          .scaleXY(
                            begin: 0.88,
                            end: 1.0,
                            delay: Duration(milliseconds: i * 35),
                            duration: 240.ms,
                            curve: Curves.easeOutBack,
                          );

                if (i == 2 && digits.length == 6) {
                  return Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      animatedTile,
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        child: Container(
                          width: 5,
                          height: 5,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: prism.inkMuted,
                          ),
                        ),
                      ),
                    ],
                  );
                }
                return animatedTile;
              }),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            code,
            style: AppTypography.mono(
              color: prism.inkMuted,
              fontSize: 11.5,
              letterSpacing: 2.2,
            ),
          ),
        ],
      ),
    );
  }
}

/// Custom-painted smooth throughput area sparkline for active transfer cards.
class ThroughputSparkline extends StatelessWidget {
  /// Creates a [ThroughputSparkline].
  const ThroughputSparkline({
    required this.samples,
    this.color,
    this.height = 34,
    super.key,
  });

  /// Normalized or raw speed samples (`>= 2` values recommended).
  final List<double> samples;

  /// Stroke and area tint color (defaults to [PrismTokens.signalActive]).
  final Color? color;

  /// Visual height of the sparkline track.
  final double height;

  @override
  Widget build(BuildContext context) {
    final prism = context.prism;
    final lineColor = color ?? prism.signalActive;

    return ExcludeSemantics(
      child: SizedBox(
        height: height,
        width: double.infinity,
        child: CustomPaint(
          painter: _SparklinePainter(samples: samples, color: lineColor),
        ),
      ),
    );
  }
}

class _SparklinePainter extends CustomPainter {
  const _SparklinePainter({required this.samples, required this.color});

  final List<double> samples;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (samples.length < 2) return;
    final maxVal = samples.reduce(math.max);
    final safeMax = maxVal <= 0 ? 1.0 : maxVal * 1.15;
    final stepX = size.width / (samples.length - 1);

    final linePath = Path();
    final fillPath = Path()..moveTo(0, size.height);

    for (var i = 0; i < samples.length; i++) {
      final x = i * stepX;
      final normalized = (samples[i] / safeMax).clamp(0.08, 0.95);
      final y = size.height * (1.0 - normalized);
      if (i == 0) {
        linePath.moveTo(x, y);
      } else {
        final prevX = (i - 1) * stepX;
        final prevNorm = (samples[i - 1] / safeMax).clamp(0.08, 0.95);
        final prevY = size.height * (1.0 - prevNorm);
        final midX = (prevX + x) / 2;
        linePath.cubicTo(midX, prevY, midX, y, x, y);
      }
      fillPath.lineTo(x, y);
    }

    fillPath
      ..lineTo(size.width, size.height)
      ..close();

    final areaPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [color.withValues(alpha: 0.24), color.withValues(alpha: 0.0)],
      ).createShader(Offset.zero & size);

    final strokePaint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0
      ..strokeCap = StrokeCap.round;

    canvas
      ..drawPath(fillPath, areaPaint)
      ..drawPath(linePath, strokePaint);
  }

  @override
  bool shouldRepaint(covariant _SparklinePainter oldDelegate) {
    return oldDelegate.samples != samples || oldDelegate.color != color;
  }
}

/// Enterprise empty-state card showcasing one of Near Share's generated
/// `#FFFFFF`-backed custom SVG spot illustrations, concise guidance, and CTA.
class IllustratedEmptyState extends StatelessWidget {
  /// Creates an [IllustratedEmptyState].
  const IllustratedEmptyState({
    required this.illustrationAsset,
    required this.title,
    required this.description,
    this.action,
    this.lottieOverlayAsset,
    super.key,
  });

  /// Bundled `#FFFFFF`-background SVG spot illustration path.
  final String illustrationAsset;

  /// Primary concise headline.
  final String title;

  /// Helpful plain-language explanation.
  final String description;

  /// Optional primary or secondary CTA button.
  final Widget? action;

  /// Optional bundled Lottie `.json` badge shown alongside the illustration.
  final String? lottieOverlayAsset;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final prism = context.prism;

    return FadeSlideEntrance(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: PrismCard(
            padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 28),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Stack(
                  alignment: Alignment.bottomRight,
                  children: [
                    Container(
                      width: 210,
                      height: 128,
                      decoration: BoxDecoration(
                        color: const Color(0xFFFFFFFF),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: prism.borderSubtle),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: ExcludeSemantics(
                        child: SvgPicture.asset(
                          illustrationAsset,
                          fit: BoxFit.contain,
                        ),
                      ),
                    ),
                    if (lottieOverlayAsset != null)
                      Transform.translate(
                        offset: const Offset(10, 10),
                        child: Container(
                          width: 44,
                          height: 44,
                          decoration: BoxDecoration(
                            color: prism.surface1,
                            shape: BoxShape.circle,
                            border: Border.all(color: prism.borderStrong),
                            boxShadow: prism.cardShadow,
                          ),
                          child: Center(
                            child: PrismLottie(
                              assetPath: lottieOverlayAsset!,
                              width: 34,
                              height: 34,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 20),
                Text(
                  title,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w800,
                    color: prism.inkPrimary,
                    letterSpacing: -0.2,
                  ),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 8),
                Text(
                  description,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: prism.inkSecondary,
                    height: 1.5,
                  ),
                  textAlign: TextAlign.center,
                ),
                if (action != null) ...[const SizedBox(height: 20), action!],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Uppercase overline section header following Refactoring UI's de-emphasized
/// label hierarchy, with an optional trailing pill or control.
class SectionHeader extends StatelessWidget {
  /// Creates a [SectionHeader].
  const SectionHeader({required this.title, this.trailing, super.key});

  /// Section title text (rendered uppercase with tracked spacing).
  final String title;

  /// Optional widget aligned to the trailing edge.
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final prism = context.prism;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title.toUpperCase(),
              style: AppTypography.overline(prism.inkMuted),
            ),
          ),
          ?trailing,
        ],
      ),
    );
  }
}
