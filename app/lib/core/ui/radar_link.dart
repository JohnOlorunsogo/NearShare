import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'app_colors.dart';
import 'radar_scope.dart';

/// A radar locked on to one other device, with files travelling between the
/// two. This device is at [self] and the other at [peer], in logical pixels.
///
/// The dial is always just big enough to hold [peer], so it closes in as the
/// two get nearer. Everything moves with [progress] and rests when that does.
class RadarLink extends StatelessWidget {
  const RadarLink({
    required this.self,
    required this.peer,
    required this.isSend,
    required this.progress,
    required this.clearance,
    super.key,
  });

  final Offset self;
  final Offset peer;
  final bool isSend;

  /// From 0 to 1. No files are shown at 0.
  final double progress;

  /// Radius round each device that files stay out of.
  final double clearance;

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: ClipRect(
        child: CustomPaint(
          size: Size.infinite,
          painter: _LinkPainter(
            self: self,
            peer: peer,
            isSend: isSend,
            progress: progress,
            clearance: clearance,
            colors: context.colors,
          ),
        ),
      ),
    );
  }
}

class _LinkPainter extends CustomPainter {
  const _LinkPainter({
    required this.self,
    required this.peer,
    required this.isSend,
    required this.progress,
    required this.clearance,
    required this.colors,
  });

  final Offset self;
  final Offset peer;
  final bool isSend;
  final double progress;
  final double clearance;
  final AppColors colors;

  /// Half the width of the beam, in radians.
  static const _spread = 0.34;

  /// Logical pixels between files.
  static const _pitch = 30.0;

  @override
  void paint(Canvas canvas, Size size) {
    final to = peer - self;
    final distance = to.distance;
    final radius = distance + clearance + 30;
    canvas
      ..save()
      ..translate(self.dx, self.dy)
      ..rotate(to.direction);
    paintRadarDial(canvas, radius, colors);
    _paintBeam(canvas, radius - radarBezel);
    paintRadarGlow(canvas, Offset(distance, 0), colors, flare: 0.35);
    _paintFiles(canvas, distance);
    canvas.restore();
  }

  void _paintBeam(Canvas canvas, double face) {
    final bounds = Rect.fromCircle(center: Offset.zero, radius: face);
    final glow = colors.self.withValues(alpha: colors.isDark ? 0.55 : 0.45);
    const edge = _spread / math.pi;
    canvas
      ..drawArc(
        bounds,
        -_spread,
        2 * _spread,
        true,
        Paint()
          ..shader = SweepGradient(
            stops: const [0, edge / 2, edge],
            colors: [
              glow.withValues(alpha: 0),
              glow,
              glow.withValues(alpha: 0),
            ],
            transform: const GradientRotation(-_spread),
          ).createShader(bounds),
      )
      ..drawLine(
        Offset.zero,
        Offset(face - 1, 0),
        Paint()
          ..strokeWidth = 2.5
          ..strokeCap = StrokeCap.round
          ..color = colors.self,
      );
  }

  void _paintFiles(Canvas canvas, double distance) {
    final from = clearance + 4;
    final room = distance - 2 * from;
    if (progress <= 0 || progress >= 1 || room <= 0) return;
    final paint = Paint()
      ..color = colors.isDark
          ? colors.ink
          : colors.forDirection(isSend: isSend);
    for (var at = progress * 14 % 1 * _pitch; at < room; at += _pitch) {
      // Small where they leave a device and where they reach one.
      final grow = math.min(1, math.min(at, room - at) / 14);
      final side = 13.0 * grow;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(
            center: Offset(from + (isSend ? at : room - at), 0),
            width: side,
            height: side,
          ),
          Radius.circular(side * 0.28),
        ),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _LinkPainter old) =>
      old.self != self ||
      old.peer != peer ||
      old.isSend != isSend ||
      old.progress != progress ||
      old.clearance != clearance ||
      old.colors != colors;
}
