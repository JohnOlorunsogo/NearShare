import 'package:flutter/material.dart';

/// Multi-tier semantic color, surface, elevation, and signal tokens for the
/// Near Share "Prism Mesh" enterprise design system.
@immutable
class PrismTokens extends ThemeExtension<PrismTokens> {
  /// Creates an immutable [PrismTokens] palette.
  const PrismTokens({
    required this.isDark,
    required this.canvas,
    required this.surface1,
    required this.surface2,
    required this.surface3,
    required this.borderSubtle,
    required this.borderStrong,
    required this.specularRim,
    required this.inkPrimary,
    required this.inkSecondary,
    required this.inkMuted,
    required this.brand,
    required this.brandHover,
    required this.brandSoft,
    required this.onBrand,
    required this.signalActive,
    required this.signalActiveSoft,
    required this.signalTrust,
    required this.signalTrustSoft,
    required this.signalWarn,
    required this.signalWarnSoft,
    required this.signalDanger,
    required this.signalDangerSoft,
    required this.prismGradient,
    required this.cardShadow,
    required this.floatingShadow,
  });

  /// Whether this token set represents dark mode.
  final bool isDark;

  /// App-wide base canvas background (`#F8FAFC` light / `#0B0F17` dark).
  final Color canvas;

  /// Primary elevated card surface (`#FFFFFF` light / `#121926` dark).
  final Color surface1;

  /// Recessed well or secondary container (`#F1F5F9` light / `#182234` dark).
  final Color surface2;

  /// Interactive chip or keycap surface (`#E2E8F0` light / `#212E45` dark).
  final Color surface3;

  /// Hairline structural border (`1px`).
  final Color borderSubtle;

  /// Emphasized control or active card border.
  final Color borderStrong;

  /// Top inner specular rim highlight for dark surfaces.
  final Color specularRim;

  /// High-contrast primary text ink (`>= 15:1`).
  final Color inkPrimary;

  /// Supporting body and metadata ink (`>= 7:1`).
  final Color inkSecondary;

  /// De-emphasized caption and overline ink (`>= 4.6:1`).
  final Color inkMuted;

  /// Primary Sonic Indigo brand action color.
  final Color brand;

  /// Pressed/hovered Sonic Indigo tone.
  final Color brandHover;

  /// Tinted brand container fill.
  final Color brandSoft;

  /// High-contrast foreground on solid [brand] buttons.
  final Color onBrand;

  /// QUIC Cyan active stream & discovery signal color.
  final Color signalActive;

  /// Soft container fill for [signalActive].
  final Color signalActiveSoft;

  /// Verified Emerald cryptographic trust & BLAKE3 signal color.
  final Color signalTrust;

  /// Soft container fill for [signalTrust].
  final Color signalTrustSoft;

  /// Thermal Amber pacing & SAS attention signal color.
  final Color signalWarn;

  /// Soft container fill for [signalWarn].
  final Color signalWarnSoft;

  /// Alert Rose error & untrusted rejection signal color.
  final Color signalDanger;

  /// Soft container fill for [signalDanger].
  final Color signalDangerSoft;

  /// Signature Sonic Indigo -> QUIC Cyan -> Verified Emerald gradient.
  final LinearGradient prismGradient;

  /// Two-part Refactoring UI shadow stack for resting cards.
  final List<BoxShadow> cardShadow;

  /// Elevated shadow stack for floating docks and sheets.
  final List<BoxShadow> floatingShadow;

  /// Crisp Slate & Sonic Indigo light mode token set.
  static const PrismTokens light = PrismTokens(
    isDark: false,
    canvas: Color(0xFFF6F8FC),
    surface1: Color(0xFFFFFFFF),
    surface2: Color(0xFFEEF2F8),
    surface3: Color(0xFFE2E8F2),
    borderSubtle: Color(0xFFDCE3EE),
    borderStrong: Color(0xFFCBD5E1),
    specularRim: Color(0x00FFFFFF),
    inkPrimary: Color(0xFF0F172A),
    inkSecondary: Color(0xFF334155),
    inkMuted: Color(0xFF475569),
    brand: Color(0xFF4F46E5),
    brandHover: Color(0xFF4338CA),
    brandSoft: Color(0xFFEEF2FF),
    onBrand: Color(0xFFFFFFFF),
    signalActive: Color(0xFF0E7490),
    signalActiveSoft: Color(0xFFECFEFF),
    signalTrust: Color(0xFF047857),
    signalTrustSoft: Color(0xFFECFDF5),
    signalWarn: Color(0xFFB45309),
    signalWarnSoft: Color(0xFFFFFBEB),
    signalDanger: Color(0xFFBE123C),
    signalDangerSoft: Color(0xFFFFF1F2),
    prismGradient: LinearGradient(
      colors: [Color(0xFF4F46E5), Color(0xFF0891B2), Color(0xFF10B981)],
      begin: Alignment.centerLeft,
      end: Alignment.centerRight,
    ),
    cardShadow: [
      BoxShadow(color: Color(0x0A0F172A), blurRadius: 3, offset: Offset(0, 1)),
      BoxShadow(color: Color(0x080F172A), blurRadius: 12, offset: Offset(0, 4)),
    ],
    floatingShadow: [
      BoxShadow(
        color: Color(0x140F172A),
        blurRadius: 24,
        offset: Offset(0, 10),
      ),
      BoxShadow(color: Color(0x0A0F172A), blurRadius: 6, offset: Offset(0, 2)),
    ],
  );

  /// Deep Obsidian Slate & Luminous Indigo dark mode token set.
  static const PrismTokens dark = PrismTokens(
    isDark: true,
    canvas: Color(0xFF0B0F17),
    surface1: Color(0xFF121926),
    surface2: Color(0xFF182234),
    surface3: Color(0xFF212E45),
    borderSubtle: Color(0xFF243247),
    borderStrong: Color(0xFF334763),
    specularRim: Color(0x12FFFFFF),
    inkPrimary: Color(0xFFF8FAFC),
    inkSecondary: Color(0xFFCBD5E1),
    inkMuted: Color(0xFF94A3B8),
    brand: Color(0xFF6366F1),
    brandHover: Color(0xFF818CF8),
    brandSoft: Color(0xFF1E1B4B),
    onBrand: Color(0xFFFFFFFF),
    signalActive: Color(0xFF22D3EE),
    signalActiveSoft: Color(0xFF123240),
    signalTrust: Color(0xFF34D399),
    signalTrustSoft: Color(0xFF092E24),
    signalWarn: Color(0xFFFBBF24),
    signalWarnSoft: Color(0xFF362207),
    signalDanger: Color(0xFFFB7185),
    signalDangerSoft: Color(0xFF3B0D1D),
    prismGradient: LinearGradient(
      colors: [Color(0xFF6366F1), Color(0xFF06B6D4), Color(0xFF10B981)],
      begin: Alignment.centerLeft,
      end: Alignment.centerRight,
    ),
    cardShadow: [
      BoxShadow(color: Color(0x33000000), blurRadius: 10, offset: Offset(0, 4)),
    ],
    floatingShadow: [
      BoxShadow(
        color: Color(0x55000000),
        blurRadius: 28,
        offset: Offset(0, 12),
      ),
    ],
  );

  @override
  PrismTokens copyWith({
    bool? isDark,
    Color? canvas,
    Color? surface1,
    Color? surface2,
    Color? surface3,
    Color? borderSubtle,
    Color? borderStrong,
    Color? specularRim,
    Color? inkPrimary,
    Color? inkSecondary,
    Color? inkMuted,
    Color? brand,
    Color? brandHover,
    Color? brandSoft,
    Color? onBrand,
    Color? signalActive,
    Color? signalActiveSoft,
    Color? signalTrust,
    Color? signalTrustSoft,
    Color? signalWarn,
    Color? signalWarnSoft,
    Color? signalDanger,
    Color? signalDangerSoft,
    LinearGradient? prismGradient,
    List<BoxShadow>? cardShadow,
    List<BoxShadow>? floatingShadow,
  }) {
    return PrismTokens(
      isDark: isDark ?? this.isDark,
      canvas: canvas ?? this.canvas,
      surface1: surface1 ?? this.surface1,
      surface2: surface2 ?? this.surface2,
      surface3: surface3 ?? this.surface3,
      borderSubtle: borderSubtle ?? this.borderSubtle,
      borderStrong: borderStrong ?? this.borderStrong,
      specularRim: specularRim ?? this.specularRim,
      inkPrimary: inkPrimary ?? this.inkPrimary,
      inkSecondary: inkSecondary ?? this.inkSecondary,
      inkMuted: inkMuted ?? this.inkMuted,
      brand: brand ?? this.brand,
      brandHover: brandHover ?? this.brandHover,
      brandSoft: brandSoft ?? this.brandSoft,
      onBrand: onBrand ?? this.onBrand,
      signalActive: signalActive ?? this.signalActive,
      signalActiveSoft: signalActiveSoft ?? this.signalActiveSoft,
      signalTrust: signalTrust ?? this.signalTrust,
      signalTrustSoft: signalTrustSoft ?? this.signalTrustSoft,
      signalWarn: signalWarn ?? this.signalWarn,
      signalWarnSoft: signalWarnSoft ?? this.signalWarnSoft,
      signalDanger: signalDanger ?? this.signalDanger,
      signalDangerSoft: signalDangerSoft ?? this.signalDangerSoft,
      prismGradient: prismGradient ?? this.prismGradient,
      cardShadow: cardShadow ?? this.cardShadow,
      floatingShadow: floatingShadow ?? this.floatingShadow,
    );
  }

  @override
  PrismTokens lerp(covariant ThemeExtension<PrismTokens>? other, double t) {
    if (other is! PrismTokens) return this;
    return PrismTokens(
      isDark: t < 0.5 ? isDark : other.isDark,
      canvas: Color.lerp(canvas, other.canvas, t)!,
      surface1: Color.lerp(surface1, other.surface1, t)!,
      surface2: Color.lerp(surface2, other.surface2, t)!,
      surface3: Color.lerp(surface3, other.surface3, t)!,
      borderSubtle: Color.lerp(borderSubtle, other.borderSubtle, t)!,
      borderStrong: Color.lerp(borderStrong, other.borderStrong, t)!,
      specularRim: Color.lerp(specularRim, other.specularRim, t)!,
      inkPrimary: Color.lerp(inkPrimary, other.inkPrimary, t)!,
      inkSecondary: Color.lerp(inkSecondary, other.inkSecondary, t)!,
      inkMuted: Color.lerp(inkMuted, other.inkMuted, t)!,
      brand: Color.lerp(brand, other.brand, t)!,
      brandHover: Color.lerp(brandHover, other.brandHover, t)!,
      brandSoft: Color.lerp(brandSoft, other.brandSoft, t)!,
      onBrand: Color.lerp(onBrand, other.onBrand, t)!,
      signalActive: Color.lerp(signalActive, other.signalActive, t)!,
      signalActiveSoft: Color.lerp(
        signalActiveSoft,
        other.signalActiveSoft,
        t,
      )!,
      signalTrust: Color.lerp(signalTrust, other.signalTrust, t)!,
      signalTrustSoft: Color.lerp(signalTrustSoft, other.signalTrustSoft, t)!,
      signalWarn: Color.lerp(signalWarn, other.signalWarn, t)!,
      signalWarnSoft: Color.lerp(signalWarnSoft, other.signalWarnSoft, t)!,
      signalDanger: Color.lerp(signalDanger, other.signalDanger, t)!,
      signalDangerSoft: Color.lerp(
        signalDangerSoft,
        other.signalDangerSoft,
        t,
      )!,
      prismGradient: LinearGradient.lerp(
        prismGradient,
        other.prismGradient,
        t,
      )!,
      cardShadow: t < 0.5 ? cardShadow : other.cardShadow,
      floatingShadow: t < 0.5 ? floatingShadow : other.floatingShadow,
    );
  }
}

/// Convenient shorthand to read [PrismTokens] from any [BuildContext].
extension PrismTokensBuildContext on BuildContext {
  /// Returns the active [PrismTokens] extension from [Theme.of].
  PrismTokens get prism =>
      Theme.of(this).extension<PrismTokens>() ?? PrismTokens.light;
}
