import 'package:flutter/material.dart';

/// Semantic color tokens for the "Inkwell" quiet-study aesthetic.
/// Warm paper surfaces, soft ink, and confident indigo accents.
@immutable
class InkwellColors {
  final Color bgApp;
  final Color bgSurface;
  final Color bgSunken;
  final Color border;
  final Color textPrimary;
  final Color textMuted;
  final Color accent;
  final Color accentSoft;
  final Color danger;
  final Color success;
  final bool isDark;

  const InkwellColors({
    required this.bgApp,
    required this.bgSurface,
    required this.bgSunken,
    required this.border,
    required this.textPrimary,
    required this.textMuted,
    required this.accent,
    required this.accentSoft,
    required this.danger,
    required this.success,
    required this.isDark,
  });

  static const light = InkwellColors(
    bgApp: Color(0xFFF2F2F7),
    bgSurface: Color(0xFFFFFFFF),
    bgSunken: Color(0xFFE5E5EA),
    border: Color(0xFFD1D1D6),
    textPrimary: Color(0xFF1F2328),
    textMuted: Color(0xFF6B7280),
    accent: Color(0xFF3D5AFE),
    accentSoft: Color(0xFFE7EBFF),
    danger: Color(0xFFD64545),
    success: Color(0xFF2E9E6B),
    isDark: false,
  );

  static const dark = InkwellColors(
    bgApp: Color(0xFF15161A),
    bgSurface: Color(0xFF1E2026),
    bgSunken: Color(0xFF101114),
    border: Color(0xFF2B2E36),
    textPrimary: Color(0xFFECEDEF),
    textMuted: Color(0xFF9AA0AB),
    accent: Color(0xFF7C93FF),
    accentSoft: Color(0xFF252B4D),
    danger: Color(0xFFFF7B7B),
    success: Color(0xFF5FD3A0),
    isDark: true,
  );

  InkwellColors withAccent(Color customAccent) {
    final effective = (isDark && customAccent.computeLuminance() < 0.25)
        ? Color.lerp(customAccent, Colors.white, 0.38)!
        : customAccent;
    if (effective == accent) return this;
    return InkwellColors(
      bgApp: bgApp,
      bgSurface: bgSurface,
      bgSunken: bgSunken,
      border: border,
      textPrimary: textPrimary,
      textMuted: textMuted,
      accent: effective,
      accentSoft: isDark
          ? Color.alphaBlend(effective.withValues(alpha: 0.22), bgSurface)
          : Color.alphaBlend(effective.withValues(alpha: 0.14), bgSurface),
      danger: danger,
      success: success,
      isDark: isDark,
    );
  }

  static InkwellColors of(BuildContext context, {Color? accentOverride}) {
    final base = Theme.of(context).brightness == Brightness.dark ? dark : light;
    final primary = accentOverride ?? Theme.of(context).colorScheme.primary;
    return base.withAccent(primary);
  }
}

/// 8 signature ink presets from the Inkwell palette.
class InkwellInkPreset {
  final String name;
  final String hex;
  final Color color;

  const InkwellInkPreset({
    required this.name,
    required this.hex,
    required this.color,
  });
}

const List<InkwellInkPreset> inkwellInkPresets = [
  InkwellInkPreset(name: 'Charcoal', hex: '#222222', color: Color(0xFF222222)),
  InkwellInkPreset(name: 'Indigo', hex: '#3D5AFE', color: Color(0xFF3D5AFE)),
  InkwellInkPreset(name: 'Teal', hex: '#14A38B', color: Color(0xFF14A38B)),
  InkwellInkPreset(name: 'Coral', hex: '#F2674A', color: Color(0xFFF2674A)),
  InkwellInkPreset(name: 'Amber', hex: '#F5B83D', color: Color(0xFFF5B83D)),
  InkwellInkPreset(name: 'Violet', hex: '#8B5CF6', color: Color(0xFF8B5CF6)),
  InkwellInkPreset(name: 'Rose', hex: '#E85D9B', color: Color(0xFFE85D9B)),
  InkwellInkPreset(name: 'Forest', hex: '#2F6B4F', color: Color(0xFF2F6B4F)),
];

const List<String> inkwellHighlighterPastels = [
  '#FDE047', // Warm Lemon
  '#86EFAC', // Mint Pastel
  '#93C5FD', // Sky Pastel
  '#F9A8D4', // Blossom Pink
  '#C4B5FD', // Lavender
  '#FDBA74', // Peach
];

/// Paper base tones with contrast-aware ink line pairing.
enum InkwellPaperTone {
  white('White', '#FFFFFF', '#D1D5DB', false),
  cream('Cream', '#FBF7EF', '#D7CFC2', false),
  softGray('Soft Gray', '#F1F3F5', '#CBD5E1', false),
  dark('Dark', '#181A20', '#333844', true);

  final String label;
  final String backgroundHex;
  final String defaultLineHex;
  final bool isDark;

  const InkwellPaperTone(
    this.label,
    this.backgroundHex,
    this.defaultLineHex,
    this.isDark,
  );

  static Color autoContrastLineColor(String backgroundHex, {String? fallback}) {
    final bg = colorFromHex(backgroundHex, fallback: Colors.white);
    final lum = bg.computeLuminance();
    if (lum < 0.35) {
      return const Color(0xFF333844);
    }
    if (fallback != null && fallback.isNotEmpty) {
      final candidate = colorFromHex(
        fallback,
        fallback: const Color(0xFFD7CFC2),
      );
      if ((candidate.computeLuminance() - bg.computeLuminance()).abs() >=
          0.08) {
        return candidate;
      }
    }
    return lum > 0.96 ? const Color(0xFFD5DCE4) : const Color(0xFFD6CEC0);
  }
}

/// Cover art pattern variants for Library notebook covers.
enum NotebookCoverPattern {
  solid('Solid'),
  gradient('Soft Gradient'),
  dots('Subtle Dots'),
  waves('Flowing Waves'),
  grain('Warm Grain');

  final String label;
  const NotebookCoverPattern(this.label);
}

class InkwellCoverOption {
  final String label;
  final String hex;
  final NotebookCoverPattern pattern;

  const InkwellCoverOption({
    required this.label,
    required this.hex,
    required this.pattern,
  });
}

/// 12 original calm covers combining warm study solids, gradients, and textures.
const List<InkwellCoverOption> inkwellCoverPresets = [
  InkwellCoverOption(
    label: 'Cobalt Study',
    hex: '#3D5AFE',
    pattern: NotebookCoverPattern.gradient,
  ),
  InkwellCoverOption(
    label: 'Sage Linen',
    hex: '#2F6B4F',
    pattern: NotebookCoverPattern.grain,
  ),
  InkwellCoverOption(
    label: 'Terracotta Clay',
    hex: '#D96B4C',
    pattern: NotebookCoverPattern.waves,
  ),
  InkwellCoverOption(
    label: 'Ochre Amber',
    hex: '#D99B26',
    pattern: NotebookCoverPattern.dots,
  ),
  InkwellCoverOption(
    label: 'Deep Ink',
    hex: '#252A34',
    pattern: NotebookCoverPattern.solid,
  ),
  InkwellCoverOption(
    label: 'Seafoam Teal',
    hex: '#14A38B',
    pattern: NotebookCoverPattern.waves,
  ),
  InkwellCoverOption(
    label: 'Plum Dusk',
    hex: '#6D4AFF',
    pattern: NotebookCoverPattern.gradient,
  ),
  InkwellCoverOption(
    label: 'Rosewood',
    hex: '#C94A7C',
    pattern: NotebookCoverPattern.dots,
  ),
  InkwellCoverOption(
    label: 'Warm Parchment',
    hex: '#C6B9A4',
    pattern: NotebookCoverPattern.grain,
  ),
  InkwellCoverOption(
    label: 'Slate Harbor',
    hex: '#475569',
    pattern: NotebookCoverPattern.solid,
  ),
  InkwellCoverOption(
    label: 'Botanical Olive',
    hex: '#557A46',
    pattern: NotebookCoverPattern.waves,
  ),
  InkwellCoverOption(
    label: 'Midnight Iris',
    hex: '#312E81',
    pattern: NotebookCoverPattern.grain,
  ),
];

/// Texture flavor rendered by the stroke tessellator and live painter.
enum PenTextureKind {
  smooth,
  graphite,
  chalkGrain,
  crayonWax,
  watercolorWash,
  inkWash,
  dryBrush,
  fountainNib,
  sketchLine,
}

/// Configuration profile for the 15 Inkwell pen instruments.
@immutable
class PenPresetConfig {
  final String id;
  final String name;
  final double baseWidth;
  final double pressureCurve;
  final double tiltResponse;
  final double taper;
  final double opacity;
  final PenTextureKind texture;
  final double smoothing;
  final bool usesGraphiteEngine;

  const PenPresetConfig({
    required this.id,
    required this.name,
    required this.baseWidth,
    required this.pressureCurve,
    required this.tiltResponse,
    required this.taper,
    required this.opacity,
    required this.texture,
    required this.smoothing,
    this.usesGraphiteEngine = false,
  });

  static const List<PenPresetConfig> all = [
    PenPresetConfig(
      id: 'ballpoint',
      name: 'Ballpoint',
      baseWidth: 2.4,
      pressureCurve: 0.45,
      tiltResponse: 0.15,
      taper: 0.25,
      opacity: 0.96,
      texture: PenTextureKind.smooth,
      smoothing: 0.35,
    ),
    PenPresetConfig(
      id: 'gel',
      name: 'Gel',
      baseWidth: 3.0,
      pressureCurve: 0.55,
      tiltResponse: 0.1,
      taper: 0.35,
      opacity: 1.0,
      texture: PenTextureKind.smooth,
      smoothing: 0.5,
    ),
    PenPresetConfig(
      id: 'fountain',
      name: 'Fountain',
      baseWidth: 3.4,
      pressureCurve: 0.95,
      tiltResponse: 0.45,
      taper: 0.72,
      opacity: 0.95,
      texture: PenTextureKind.fountainNib,
      smoothing: 0.65,
    ),
    PenPresetConfig(
      id: 'fineliner',
      name: 'Fine Liner',
      baseWidth: 1.6,
      pressureCurve: 0.18,
      tiltResponse: 0.05,
      taper: 0.15,
      opacity: 1.0,
      texture: PenTextureKind.smooth,
      smoothing: 0.45,
    ),
    PenPresetConfig(
      id: 'brush',
      name: 'Brush',
      baseWidth: 7.5,
      pressureCurve: 1.0,
      tiltResponse: 0.75,
      taper: 0.9,
      opacity: 0.94,
      texture: PenTextureKind.dryBrush,
      smoothing: 0.7,
    ),
    PenPresetConfig(
      id: 'calligraphy',
      name: 'Calligraphy',
      baseWidth: 4.8,
      pressureCurve: 0.9,
      tiltResponse: 0.85,
      taper: 0.82,
      opacity: 1.0,
      texture: PenTextureKind.fountainNib,
      smoothing: 0.78,
    ),
    PenPresetConfig(
      id: 'pencil',
      name: 'Pencil',
      baseWidth: 2.8,
      pressureCurve: 0.75,
      tiltResponse: 0.9,
      taper: 0.5,
      opacity: 0.82,
      texture: PenTextureKind.graphite,
      smoothing: 0.28,
      usesGraphiteEngine: true,
    ),
    PenPresetConfig(
      id: 'marker',
      name: 'Marker',
      baseWidth: 10.0,
      pressureCurve: 0.25,
      tiltResponse: 0.35,
      taper: 0.2,
      opacity: 0.88,
      texture: PenTextureKind.smooth,
      smoothing: 0.55,
    ),
    PenPresetConfig(
      id: 'chalk',
      name: 'Chalk',
      baseWidth: 9.0,
      pressureCurve: 0.65,
      tiltResponse: 0.8,
      taper: 0.4,
      opacity: 0.78,
      texture: PenTextureKind.chalkGrain,
      smoothing: 0.3,
      usesGraphiteEngine: true,
    ),
    PenPresetConfig(
      id: 'crayon',
      name: 'Crayon',
      baseWidth: 8.5,
      pressureCurve: 0.7,
      tiltResponse: 0.6,
      taper: 0.35,
      opacity: 0.84,
      texture: PenTextureKind.crayonWax,
      smoothing: 0.3,
      usesGraphiteEngine: true,
    ),
    PenPresetConfig(
      id: 'technical',
      name: 'Technical',
      baseWidth: 1.2,
      pressureCurve: 0.08,
      tiltResponse: 0.0,
      taper: 0.05,
      opacity: 1.0,
      texture: PenTextureKind.smooth,
      smoothing: 0.85,
    ),
    PenPresetConfig(
      id: 'dip_pen',
      name: 'Dip Pen',
      baseWidth: 2.6,
      pressureCurve: 1.0,
      tiltResponse: 0.55,
      taper: 0.88,
      opacity: 0.98,
      texture: PenTextureKind.fountainNib,
      smoothing: 0.58,
    ),
    PenPresetConfig(
      id: 'watercolor',
      name: 'Watercolor',
      baseWidth: 14.0,
      pressureCurve: 0.85,
      tiltResponse: 0.9,
      taper: 0.6,
      opacity: 0.45,
      texture: PenTextureKind.watercolorWash,
      smoothing: 0.72,
    ),
    PenPresetConfig(
      id: 'ink_wash',
      name: 'Ink Wash',
      baseWidth: 11.5,
      pressureCurve: 0.88,
      tiltResponse: 0.85,
      taper: 0.75,
      opacity: 0.58,
      texture: PenTextureKind.inkWash,
      smoothing: 0.68,
    ),
    PenPresetConfig(
      id: 'sketch',
      name: 'Sketch',
      baseWidth: 2.2,
      pressureCurve: 0.82,
      tiltResponse: 0.7,
      taper: 0.65,
      opacity: 0.76,
      texture: PenTextureKind.sketchLine,
      smoothing: 0.22,
      usesGraphiteEngine: true,
    ),
  ];

  static PenPresetConfig byId(String id) {
    return all.firstWhere(
      (p) => p.id == id,
      orElse: () => all[1], // Gel default
    );
  }
}

Color colorFromHex(String hex, {Color fallback = const Color(0xFF3D5AFE)}) {
  final clean = hex.replaceAll('#', '').trim();
  if (clean.length == 6) {
    final parsed = int.tryParse('FF$clean', radix: 16);
    if (parsed != null) return Color(parsed);
  }
  if (clean.length == 8) {
    final parsed = int.tryParse(clean, radix: 16);
    if (parsed != null) return Color(parsed);
  }
  return fallback;
}

String hexFromColor(Color color) {
  final argb = color.toARGB32() & 0x00FFFFFF;
  return '#${argb.toRadixString(16).padLeft(6, '0').toUpperCase()}';
}
