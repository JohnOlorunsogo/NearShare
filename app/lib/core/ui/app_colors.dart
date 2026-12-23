import 'package:material_ui/material_ui.dart';

/// Colour tokens for Near Share.
///
/// Colour carries meaning: [self] (cool) is always this device and anything it
/// sends, [peer] (warm) is always another device and anything it sends us.
@immutable
class AppColors extends ThemeExtension<AppColors> {
  const AppColors({
    required this.isDark,
    required this.canvas,
    required this.surface,
    required this.inset,
    required this.raised,
    required this.line,
    required this.lineStrong,
    required this.ink,
    required this.inkSoft,
    required this.inkMuted,
    required this.self,
    required this.selfSoft,
    required this.onSelf,
    required this.peer,
    required this.peerSoft,
    required this.trust,
    required this.trustSoft,
    required this.warn,
    required this.warnSoft,
    required this.danger,
    required this.dangerSoft,
  });

  final bool isDark;

  /// Page background.
  final Color canvas;

  /// Panels resting on the canvas.
  final Color surface;

  /// Wells and rows inside a panel.
  final Color inset;

  /// Controls and tracks that sit above [inset].
  final Color raised;

  final Color line;
  final Color lineStrong;

  final Color ink;
  final Color inkSoft;
  final Color inkMuted;

  /// This device, outgoing files, and primary actions.
  final Color self;
  final Color selfSoft;
  final Color onSelf;

  /// Other devices and incoming files.
  final Color peer;
  final Color peerSoft;

  final Color trust;
  final Color trustSoft;
  final Color warn;
  final Color warnSoft;
  final Color danger;
  final Color dangerSoft;

  /// Where two wavefronts cross.
  Color get meet => isDark ? const Color(0xFFFFFFFF) : const Color(0xFF55507A);

  Color forDirection({required bool isSend}) => isSend ? self : peer;
  Color softForDirection({required bool isSend}) =>
      isSend ? selfSoft : peerSoft;

  static const AppColors dark = AppColors(
    isDark: true,
    canvas: Color(0xFF07131F),
    surface: Color(0xFF0E2030),
    inset: Color(0xFF152B3D),
    raised: Color(0xFF1F3B51),
    line: Color(0xFF1B3448),
    lineStrong: Color(0xFF3A5E78),
    ink: Color(0xFFEDF5FA),
    inkSoft: Color(0xFFBACDDA),
    inkMuted: Color(0xFF93ACBC),
    self: Color(0xFF4FB3FF),
    selfSoft: Color(0xFF10324C),
    onSelf: Color(0xFF04131F),
    peer: Color(0xFFFF9A62),
    peerSoft: Color(0xFF3A2519),
    trust: Color(0xFF6FE3A5),
    trustSoft: Color(0xFF123527),
    warn: Color(0xFFFFD36B),
    warnSoft: Color(0xFF372D12),
    danger: Color(0xFFFF8095),
    dangerSoft: Color(0xFF3D1A24),
  );

  static const AppColors light = AppColors(
    isDark: false,
    canvas: Color(0xFFE6EEF3),
    surface: Color(0xFFFBFDFE),
    inset: Color(0xFFEDF3F7),
    raised: Color(0xFFD9E5EC),
    line: Color(0xFFD2DEE6),
    lineStrong: Color(0xFF7F98A8),
    ink: Color(0xFF0A1C2A),
    inkSoft: Color(0xFF2D4454),
    inkMuted: Color(0xFF465D6C),
    self: Color(0xFF0A62BA),
    selfSoft: Color(0xFFD7E9FA),
    onSelf: Color(0xFFFFFFFF),
    peer: Color(0xFFA9430D),
    peerSoft: Color(0xFFFBE5D9),
    trust: Color(0xFF08693F),
    trustSoft: Color(0xFFD5F2E2),
    warn: Color(0xFF7A4F00),
    warnSoft: Color(0xFFFBEFCF),
    danger: Color(0xFFAE1738),
    dangerSoft: Color(0xFFFBDFE5),
  );

  @override
  AppColors copyWith() => this;

  @override
  AppColors lerp(covariant ThemeExtension<AppColors>? other, double t) {
    if (other is! AppColors) return this;
    Color mix(Color a, Color b) => Color.lerp(a, b, t)!;
    return AppColors(
      isDark: t < 0.5 ? isDark : other.isDark,
      canvas: mix(canvas, other.canvas),
      surface: mix(surface, other.surface),
      inset: mix(inset, other.inset),
      raised: mix(raised, other.raised),
      line: mix(line, other.line),
      lineStrong: mix(lineStrong, other.lineStrong),
      ink: mix(ink, other.ink),
      inkSoft: mix(inkSoft, other.inkSoft),
      inkMuted: mix(inkMuted, other.inkMuted),
      self: mix(self, other.self),
      selfSoft: mix(selfSoft, other.selfSoft),
      onSelf: mix(onSelf, other.onSelf),
      peer: mix(peer, other.peer),
      peerSoft: mix(peerSoft, other.peerSoft),
      trust: mix(trust, other.trust),
      trustSoft: mix(trustSoft, other.trustSoft),
      warn: mix(warn, other.warn),
      warnSoft: mix(warnSoft, other.warnSoft),
      danger: mix(danger, other.danger),
      dangerSoft: mix(dangerSoft, other.dangerSoft),
    );
  }
}

extension AppColorsContext on BuildContext {
  /// The active [AppColors].
  AppColors get colors =>
      Theme.of(this).extension<AppColors>() ?? AppColors.light;
}
