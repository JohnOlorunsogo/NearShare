import 'package:material_ui/material_ui.dart';
import 'package:lottie/lottie.dart';

import 'app_colors.dart';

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
class MotionClip extends StatefulWidget {
  /// Creates a [MotionClip] player.
  const MotionClip({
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
  State<MotionClip> createState() => _MotionClipState();
}

class _MotionClipState extends State<MotionClip>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1500),
  );
  bool _loaded = false;

  @override
  void didUpdateWidget(covariant MotionClip oldWidget) {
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

/// A transfer's progress. The filled part takes the sender's colour and runs
/// toward the receiver, whose colour waits at the far end.
class TransferBar extends StatelessWidget {
  const TransferBar({
    required this.value,
    required this.isSend,
    required this.semanticLabel,
    this.color,
    this.height = 8,
    super.key,
  });

  /// Progress in `[0, 1]`, or `null` when it is not known yet.
  final double? value;
  final bool isSend;
  final String semanticLabel;

  /// Solid override for finished or failed transfers.
  final Color? color;
  final double height;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final from = color ?? c.forDirection(isSend: isSend);
    final to = color ?? c.forDirection(isSend: !isSend);
    final radius = BorderRadius.circular(height);

    return Semantics(
      label: semanticLabel,
      value: value == null ? null : '${(value! * 100).round()}%',
      child: SizedBox(
        height: height,
        width: double.infinity,
        child: Stack(
          children: [
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: c.raised,
                  borderRadius: radius,
                ),
              ),
            ),
            if (value != null)
              TweenAnimationBuilder<double>(
                tween: Tween(end: value!.clamp(0.0, 1.0)),
                duration: AppMotion.duration(context, AppMotion.medium),
                curve: AppMotion.enterCurve,
                builder: (context, t, _) => FractionallySizedBox(
                  alignment: AlignmentDirectional.centerStart,
                  widthFactor: t,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: radius,
                      gradient: LinearGradient(
                        colors: [from, Color.lerp(from, to, t * t)!],
                      ),
                    ),
                    child: const SizedBox.expand(),
                  ),
                ),
              ),
            PositionedDirectional(
              end: 0,
              top: 0,
              child: DecoratedBox(
                decoration: BoxDecoration(shape: BoxShape.circle, color: to),
                child: SizedBox.square(dimension: height),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
