import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import 'app_colors.dart';

/// A round radar display with this device in the middle.
///
/// The beam turns a few times when the scope appears and again whenever
/// [replay] changes, then rests. Each of the [blips] flares as the beam passes
/// over it and then dims.
class RadarScope extends StatefulWidget {
  const RadarScope({this.blips = const [], this.replay = 0, super.key});

  /// Where other devices are, from the centre, as fractions of the radius.
  final List<Offset> blips;

  /// Change this to sweep again.
  final Object replay;

  @override
  State<RadarScope> createState() => _RadarScopeState();
}

class _RadarScopeState extends State<RadarScope>
    with SingleTickerProviderStateMixin {
  static const _turns = 3;

  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 8400),
  );

  /// Turns made so far. A whole number is the resting position.
  late Animation<double> _sweep = _sweepFrom(0);
  bool _started = false;

  Animation<double> _sweepFrom(double turns) =>
      Tween<double>(begin: turns, end: turns.ceilToDouble() + _turns).animate(
        CurvedAnimation(
          parent: _controller,
          // Steady at first, then slows to a stop.
          curve: const Cubic(0.33, 0.4, 0.6, 1),
        ),
      );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      _started = true;
      _play();
    }
  }

  @override
  void didUpdateWidget(covariant RadarScope oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.replay != widget.replay) _play();
  }

  void _play() {
    if (MediaQuery.disableAnimationsOf(context)) {
      _controller.value = 1;
      return;
    }
    // Carries on from where the beam is, so it never jumps.
    _sweep = _sweepFrom(_sweep.value % 1);
    _controller.forward(from: 0);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: CustomPaint(
        size: Size.infinite,
        painter: _ScopePainter(
          sweep: _sweep,
          blips: widget.blips,
          colors: context.colors,
        ),
      ),
    );
  }
}

class _ScopePainter extends CustomPainter {
  _ScopePainter({
    required this.sweep,
    required this.blips,
    required this.colors,
  }) : super(repaint: sweep);

  final Animation<double> sweep;
  final List<Offset> blips;
  final AppColors colors;

  static const _tau = 2 * math.pi;

  /// The beam rests pointing up and to the right.
  static const _rest = -0.36 * math.pi;

  /// How much of a turn the afterglow covers.
  static const _trail = 0.34;

  @override
  void paint(Canvas canvas, Size size) {
    final radius = size.shortestSide / 2;
    if (radius <= radarBezel) return;
    canvas
      ..save()
      ..translate(size.width / 2, size.height / 2);
    final face = radius - radarBezel;
    final beam = _rest + sweep.value * _tau;
    paintRadarDial(canvas, radius, colors);
    _paintBeam(canvas, face, beam);
    for (final blip in blips) {
      _paintBlip(canvas, blip * radius, face, beam);
    }
    canvas.restore();
  }

  void _paintBeam(Canvas canvas, double face, double beam) {
    final bounds = Rect.fromCircle(center: Offset.zero, radius: face);
    final glow = colors.self.withValues(alpha: colors.isDark ? 0.60 : 0.55);
    // The gradient ends at the beam, so the trail lies behind it.
    canvas.drawArc(
      bounds,
      beam - _trail * _tau,
      _trail * _tau,
      true,
      Paint()
        ..shader = SweepGradient(
          // Fades quickly near the beam and slowly further back.
          stops: [for (var n = 0; n <= 6; n++) 1 - _trail * (1 - n / 6)],
          colors: [
            for (var n = 0; n <= 6; n++)
              glow.withValues(alpha: glow.a * math.pow(n / 6, 2.2)),
          ],
          transform: GradientRotation(beam),
        ).createShader(bounds),
    );
    canvas.drawLine(
      Offset.zero,
      Offset.fromDirection(beam, face - 1),
      Paint()
        ..strokeWidth = 2.5
        ..strokeCap = StrokeCap.round
        ..color = colors.self,
    );
  }

  void _paintBlip(Canvas canvas, Offset at, double face, double beam) {
    final since = ((beam - at.direction) / _tau) % 1;
    canvas
      ..save()
      ..clipPath(
        Path()..addOval(Rect.fromCircle(center: Offset.zero, radius: face)),
      );
    paintRadarGlow(canvas, at, colors, flare: math.exp(-since * 4.5));
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _ScopePainter old) =>
      old.sweep != sweep ||
      old.colors != colors ||
      !listEquals(old.blips, blips);
}

/// Width of the dial's edge, which carries the ticks.
const double radarBezel = 14;

/// The dial round the origin: range as shaded bands, and bearing ticks round
/// the edge.
void paintRadarDial(Canvas canvas, double radius, AppColors colors) {
  final face = radius - radarBezel;
  final dark = colors.isDark;
  final outer = Color.lerp(colors.surface, colors.self, dark ? 0.05 : 0.10)!;
  final inner = Color.lerp(colors.surface, colors.self, dark ? 0.26 : 0.30)!;
  canvas.drawCircle(Offset.zero, radius, Paint()..color = colors.raised);
  const bands = 4;
  for (var n = 0; n < bands; n++) {
    canvas.drawCircle(
      Offset.zero,
      face * (bands - n) / bands,
      Paint()..color = Color.lerp(outer, inner, n / (bands - 1))!,
    );
  }

  final tick = Paint()
    ..strokeCap = StrokeCap.round
    ..color = colors.inkMuted;
  for (var deg = 0; deg < 360; deg += 6) {
    final major = deg % 30 == 0;
    final way = Offset.fromDirection(deg * math.pi / 180);
    canvas.drawLine(
      way * (radius - 4),
      way * (radius - (major ? 10 : 7)),
      tick..strokeWidth = major ? 2 : 1,
    );
  }
}

/// The light round another device. [flare] is how strongly it lights up, from
/// 0 to 1.
void paintRadarGlow(
  Canvas canvas,
  Offset at,
  AppColors colors, {
  required double flare,
}) {
  final reach = 46 + 26 * flare;
  canvas.drawCircle(
    at,
    reach,
    Paint()
      ..shader = RadialGradient(
        stops: const [0.35, 1],
        colors: [
          colors.peer.withValues(alpha: 0.22 + 0.63 * flare),
          colors.peer.withValues(alpha: 0),
        ],
      ).createShader(Rect.fromCircle(center: at, radius: reach)),
  );
}
