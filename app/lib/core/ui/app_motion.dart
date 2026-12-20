import 'package:flutter/material.dart';
import 'package:lottie/lottie.dart';

import 'prism_tokens.dart';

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

  /// Tactile spring-like curve for sliding thumbs and keycap reveals.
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
    this.offsetY = 10,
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

/// Provides subtle tactile scale feedback (`0.985x`) while a card or control
/// is pressed, keeping layout bounds completely stable.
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

/// Plays a bundled Lottie `.json` vector animation cleanly on mount, state
/// updates ([trigger]), or user tap while respecting system reduced-motion
/// preferences and settling onto a balanced resting frame.
class PrismLottie extends StatefulWidget {
  /// Creates a [PrismLottie] player.
  const PrismLottie({
    required this.assetPath,
    this.width = 72,
    this.height = 72,
    this.trigger = 0,
    this.restProgress = 0.52,
    super.key,
  });

  /// Bundled `.json` path under `assets/animations/`.
  final String assetPath;

  /// Visual width in logical pixels.
  final double width;

  /// Visual height in logical pixels.
  final double height;

  /// Incrementing value that triggers a fresh animation sweep.
  final Object trigger;

  /// Resting keyframe in `[0.0, 1.0]` once the sweep completes or under
  /// reduced motion.
  final double restProgress;

  @override
  State<PrismLottie> createState() => _PrismLottieState();
}

class _PrismLottieState extends State<PrismLottie>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1500),
  );
  bool _loaded = false;

  @override
  void didUpdateWidget(covariant PrismLottie oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_loaded && oldWidget.trigger != widget.trigger) {
      _playSweep();
    }
  }

  void _playSweep() {
    if (!mounted) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      _controller.value = widget.restProgress;
      return;
    }
    _controller
      ..reset()
      ..forward().then((_) {
        if (mounted) {
          _controller.animateTo(
            widget.restProgress,
            duration: const Duration(milliseconds: 280),
            curve: Curves.easeOutCubic,
          );
        }
      });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: GestureDetector(
        onTap: _loaded ? _playSweep : null,
        behavior: HitTestBehavior.translucent,
        child: ExcludeSemantics(
          child: SizedBox(
            width: widget.width,
            height: widget.height,
            child: Lottie.asset(
              widget.assetPath,
              controller: _controller,
              width: widget.width,
              height: widget.height,
              fit: BoxFit.contain,
              onLoaded: (composition) {
                _loaded = true;
                _controller.duration = composition.duration;
                _playSweep();
              },
            ),
          ),
        ),
      ),
    );
  }
}

/// Smoothly interpolates determinate or indeterminate transfer progress bars
/// with the signature Sonic Indigo -> Cyan -> Emerald prism gradient.
class AnimatedProgressBar extends StatelessWidget {
  /// Creates an [AnimatedProgressBar].
  const AnimatedProgressBar({
    required this.value,
    required this.semanticLabel,
    this.color,
    this.usePrismGradient = true,
    this.height = 8,
    super.key,
  });

  /// Progress fraction in `[0.0, 1.0]`, or `null` when indeterminate.
  final double? value;

  /// Screen reader description of the current progress.
  final String semanticLabel;

  /// Optional solid bar color override when [usePrismGradient] is false.
  final Color? color;

  /// Whether to paint the active fill with [PrismTokens.prismGradient].
  final bool usePrismGradient;

  /// Height of the rounded progress track.
  final double height;

  @override
  Widget build(BuildContext context) {
    final prism = context.prism;
    final activeColor = color ?? prism.brand;

    if (value == null) {
      return Semantics(
        label: semanticLabel,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(height),
          child: LinearProgressIndicator(
            minHeight: height,
            color: activeColor,
            backgroundColor: prism.surface3,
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
          return Container(
            height: height,
            width: double.infinity,
            decoration: BoxDecoration(
              color: prism.surface3,
              borderRadius: BorderRadius.circular(height),
            ),
            clipBehavior: Clip.antiAlias,
            child: Align(
              alignment: Alignment.centerLeft,
              child: FractionallySizedBox(
                widthFactor: animatedValue,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: usePrismGradient ? prism.prismGradient : null,
                    color: usePrismGradient ? null : activeColor,
                    borderRadius: BorderRadius.circular(height),
                  ),
                  child: SizedBox(height: height, width: double.infinity),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
