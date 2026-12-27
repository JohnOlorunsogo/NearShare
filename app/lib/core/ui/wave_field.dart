import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import 'app_colors.dart';

/// Wavefronts spreading from this device ([self]) and from other devices
/// ([peers]). Positions are fractions of the widget's size.
class WaveField extends StatefulWidget {
  const WaveField({
    required this.self,
    required this.phase,
    this.peers = const [],
    this.spacing = 22,
    super.key,
  });

  final Offset self;
  final List<Offset> peers;

  /// Logical pixels between fronts.
  final double spacing;

  /// How far the waves have moved, in turns.
  final double phase;

  /// The shader has room for this many peers.
  static const int maxPeers = 6;

  @override
  State<WaveField> createState() => _WaveFieldState();
}

class _WaveFieldState extends State<WaveField> {
  static Future<ui.FragmentProgram>? _loading;
  static ui.FragmentProgram? _program;

  ui.FragmentShader? _shader;

  @override
  void initState() {
    super.initState();
    _loadShader();
  }

  Future<void> _loadShader() async {
    try {
      _program ??= await (_loading ??= ui.FragmentProgram.fromAsset(
        'shaders/wave_field.frag',
      ));
      if (mounted) setState(() => _shader = _program!.fragmentShader());
    } catch (e) {
      // The painter falls back to plain rings.
      debugPrint('Wave shader unavailable: $e');
    }
  }

  @override
  void dispose() {
    _shader?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: CustomPaint(
        size: Size.infinite,
        painter: _WavePainter(
          shader: _shader,
          self: widget.self,
          peers: widget.peers.take(WaveField.maxPeers).toList(growable: false),
          spacing: widget.spacing,
          phase: widget.phase,
          colors: context.colors,
        ),
      ),
    );
  }
}

class _WavePainter extends CustomPainter {
  _WavePainter({
    required this.shader,
    required this.self,
    required this.peers,
    required this.spacing,
    required this.phase,
    required this.colors,
  });

  final ui.FragmentShader? shader;
  final Offset self;
  final List<Offset> peers;
  final double spacing;
  final double phase;
  final AppColors colors;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final sources = [
      self.scale(size.width, size.height),
      for (final p in peers) p.scale(size.width, size.height),
    ];
    final s = shader;
    if (s == null) {
      _paintRings(canvas, size, sources);
      return;
    }

    var i = 0;
    void put(double v) => s.setFloat(i++, v);
    void putColor(Color c) {
      put(c.r);
      put(c.g);
      put(c.b);
    }

    put(size.width);
    put(size.height);
    put(phase * 2 * math.pi);
    put(spacing);
    put(sources.length.toDouble());
    putColor(colors.self);
    putColor(colors.peer);
    putColor(colors.meet);
    for (var n = 0; n <= WaveField.maxPeers; n++) {
      final at = n < sources.length ? sources[n] : Offset.zero;
      put(at.dx);
      put(at.dy);
      put(n < sources.length ? 1 : 0);
      put(0);
    }
    canvas.drawRect(Offset.zero & size, Paint()..shader = s);
  }

  void _paintRings(Canvas canvas, Size size, List<Offset> sources) {
    canvas
      ..save()
      ..clipRect(Offset.zero & size);
    for (var n = 0; n < sources.length; n++) {
      final range = size.longestSide * (n == 0 ? 0.62 : 0.36);
      final color = n == 0 ? colors.self : colors.peer;
      for (var r = (phase % 1) * spacing; r < range; r += spacing) {
        final fade = math.pow(1 - r / range, 1.5).toDouble();
        canvas.drawCircle(
          sources[n],
          r,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.4
            ..color = color.withValues(alpha: 0.7 * fade),
        );
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _WavePainter old) =>
      old.shader != shader ||
      old.self != self ||
      old.spacing != spacing ||
      old.phase != phase ||
      old.colors != colors ||
      old.peers.length != peers.length ||
      !Iterable<int>.generate(peers.length)
          .every((n) => old.peers[n] == peers[n]);
}
