import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Centralized motion tokens and reduced-motion helpers for Near Share.
abstract final class AppMotion {
  /// Fast 150ms token for button presses, toggles, and selection pills.
  static const Duration fast = Duration(milliseconds: 150);

  /// Standard 260ms token for container state changes and tab transitions.
  static const Duration medium = Duration(milliseconds: 260);

  /// Emphasized 380ms token for card entrances and hero reveals.
  static const Duration emphasized = Duration(milliseconds: 380);

  /// Faster 170ms exit duration so dismissals feel crisp and responsive.
  static const Duration exit = Duration(milliseconds: 170);

  /// Deceleration curve for elements entering or settling into view.
  static const Curve enterCurve = Curves.easeOutCubic;

  /// Gentle spring-like curve for focal badges and empty-state icons.
  static const Curve springCurve = Curves.easeOutBack;

  /// Acceleration curve for elements leaving the screen.
  static const Curve exitCurve = Curves.easeInCubic;

  /// Returns [Duration.zero] when the platform requests reduced motion.
  static Duration duration(BuildContext context, Duration base) {
    if (MediaQuery.disableAnimationsOf(context)) {
      return Duration.zero;
    }
    return base;
  }

  /// Computes a capped stagger delay (`35ms` per item, up to 6 items).
  static Duration staggerDelay(BuildContext context, int index) {
    if (MediaQuery.disableAnimationsOf(context)) {
      return Duration.zero;
    }
    final clamped = index.clamp(0, 6);
    return Duration(milliseconds: clamped * 35);
  }
}

/// Animates its [child] into view with a subtle upward slide and opacity fade
/// without causing layout shifts.
class FadeSlideEntrance extends StatefulWidget {
  /// Creates a [FadeSlideEntrance].
  const FadeSlideEntrance({
    required this.child,
    this.delay = Duration.zero,
    this.offsetY = 12,
    super.key,
  });

  /// Widget to reveal.
  final Widget child;

  /// Optional stagger delay before starting the entrance animation.
  final Duration delay;

  /// Initial vertical pixel translation before settling to zero.
  final double offsetY;

  @override
  State<FadeSlideEntrance> createState() => _FadeSlideEntranceState();
}

class _FadeSlideEntranceState extends State<FadeSlideEntrance>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: AppMotion.emphasized,
  );
  late final Animation<double> _curved = CurvedAnimation(
    parent: _controller,
    curve: AppMotion.enterCurve,
  );
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (MediaQuery.disableAnimationsOf(context)) {
      _controller.value = 1;
      return;
    }
    final wait = widget.delay;
    if (wait == Duration.zero) {
      _controller.forward();
    } else {
      Future<void>.delayed(wait, () {
        if (mounted) _controller.forward();
      });
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _curved,
      child: widget.child,
      builder: (context, child) {
        final t = _curved.value;
        return Opacity(
          opacity: t.clamp(0.0, 1.0),
          child: Transform.translate(
            offset: Offset(0, (1 - t) * widget.offsetY),
            child: child,
          ),
        );
      },
    );
  }
}

/// Provides subtle tactile scale feedback (`0.98x`) while a card or control is
/// pressed, keeping layout bounds stable.
class PressableScale extends StatefulWidget {
  /// Creates a [PressableScale].
  const PressableScale({required this.child, this.enabled = true, super.key});

  /// Interactive child widget.
  final Widget child;

  /// Whether scale feedback is active.
  final bool enabled;

  @override
  State<PressableScale> createState() => _PressableScaleState();
}

class _PressableScaleState extends State<PressableScale> {
  bool _pressed = false;

  void _setPressed(bool value) {
    if (!widget.enabled || _pressed == value) return;
    setState(() => _pressed = value);
  }

  @override
  Widget build(BuildContext context) {
    final duration = AppMotion.duration(context, AppMotion.fast);
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (_) => _setPressed(true),
      onPointerUp: (_) => _setPressed(false),
      onPointerCancel: (_) => _setPressed(false),
      child: AnimatedScale(
        scale: _pressed ? 0.985 : 1.0,
        duration: duration,
        curve: AppMotion.enterCurve,
        child: widget.child,
      ),
    );
  }
}

/// Animated concentric radar avatar that sweeps finite discovery ripples on
/// mount, state updates, or user tap, settling cleanly for battery efficiency
/// and reduced-motion accessibility.
class RadarPulseAvatar extends StatefulWidget {
  /// Creates a [RadarPulseAvatar].
  const RadarPulseAvatar({
    required this.icon,
    this.radius = 28,
    this.pulseTrigger = 0,
    this.activeColor,
    super.key,
  });

  /// Central vector icon inside the radar badge.
  final IconData icon;

  /// Radius of the inner circular badge.
  final double radius;

  /// Incrementing value that triggers a fresh radar wave sweep.
  final int pulseTrigger;

  /// Optional accent color override for the radar waves and badge.
  final Color? activeColor;

  @override
  State<RadarPulseAvatar> createState() => _RadarPulseAvatarState();
}

class _RadarPulseAvatarState extends State<RadarPulseAvatar>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1600),
  );
  bool _didInitialSweep = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_didInitialSweep) return;
    _didInitialSweep = true;
    _triggerSweep();
  }

  @override
  void didUpdateWidget(covariant RadarPulseAvatar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.pulseTrigger != widget.pulseTrigger) {
      _triggerSweep();
    }
  }

  void _triggerSweep() {
    if (MediaQuery.disableAnimationsOf(context)) {
      _controller.value = 0;
      return;
    }
    _controller.forward(from: 0);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final accent = widget.activeColor ?? scheme.primary;
    final outerExtent = widget.radius * 2 + 24;

    return RepaintBoundary(
      child: GestureDetector(
        onTap: _triggerSweep,
        behavior: HitTestBehavior.opaque,
        child: SizedBox(
          width: outerExtent,
          height: outerExtent,
          child: AnimatedBuilder(
            animation: _controller,
            builder: (context, child) {
              return CustomPaint(
                painter: _RadarRingPainter(
                  progress: _controller.value,
                  color: accent,
                  innerRadius: widget.radius,
                ),
                child: child,
              );
            },
            child: Center(
              child: Container(
                width: widget.radius * 2,
                height: widget.radius * 2,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: accent.withValues(alpha: 0.14),
                  border: Border.all(
                    color: accent.withValues(alpha: 0.28),
                    width: 1.5,
                  ),
                ),
                child: ExcludeSemantics(
                  child: Icon(
                    widget.icon,
                    color: accent,
                    size: widget.radius * 0.92,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _RadarRingPainter extends CustomPainter {
  const _RadarRingPainter({
    required this.progress,
    required this.color,
    required this.innerRadius,
  });

  final double progress;
  final Color color;
  final double innerRadius;

  @override
  void paint(Canvas canvas, Size size) {
    if (progress <= 0 || progress >= 1) return;
    final center = size.center(Offset.zero);
    final maxRadius = math.min(size.width, size.height) / 2;

    for (var wave = 0; wave < 2; wave++) {
      final shifted = (progress - wave * 0.24).clamp(0.0, 1.0);
      if (shifted <= 0) continue;
      final eased = Curves.easeOutQuart.transform(shifted);
      final radius = innerRadius + (maxRadius - innerRadius) * eased;
      final alpha = (1.0 - eased) * 0.35;
      final paint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0 - eased
        ..color = color.withValues(alpha: alpha);
      canvas.drawCircle(center, radius, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _RadarRingPainter oldDelegate) {
    return oldDelegate.progress != progress || oldDelegate.color != color;
  }
}

/// Smoothly interpolates determinate or indeterminate transfer progress bars.
class AnimatedProgressBar extends StatelessWidget {
  /// Creates an [AnimatedProgressBar].
  const AnimatedProgressBar({
    required this.value,
    required this.semanticLabel,
    this.color,
    this.height = 8,
    super.key,
  });

  /// Progress fraction in `[0.0, 1.0]`, or `null` when indeterminate.
  final double? value;

  /// Screen reader description of the current progress.
  final String semanticLabel;

  /// Optional active bar color.
  final Color? color;

  /// Height of the rounded progress track.
  final double height;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final activeColor = color ?? scheme.primary;
    final trackColor = scheme.surfaceContainerHighest;

    if (value == null) {
      return Semantics(
        label: semanticLabel,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(height),
          child: LinearProgressIndicator(
            minHeight: height,
            color: activeColor,
            backgroundColor: trackColor,
          ),
        ),
      );
    }

    final duration = AppMotion.duration(context, AppMotion.medium);
    return Semantics(
      label: semanticLabel,
      child: TweenAnimationBuilder<double>(
        tween: Tween<double>(end: value!.clamp(0.0, 1.0)),
        duration: duration,
        curve: AppMotion.enterCurve,
        builder: (context, animatedValue, _) {
          return ClipRRect(
            borderRadius: BorderRadius.circular(height),
            child: LinearProgressIndicator(
              value: animatedValue,
              minHeight: height,
              color: activeColor,
              backgroundColor: trackColor,
            ),
          );
        },
      ),
    );
  }
}
