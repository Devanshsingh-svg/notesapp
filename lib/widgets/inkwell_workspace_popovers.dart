import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../canvas/paper_pattern_painter.dart';
import '../engine/stroke_tessellator.dart';
import '../models/notebook_models.dart';
import '../services/cnote_package_service.dart';
import '../services/native_media_service.dart';
import '../theme/inkwell_theme.dart';
import 'infinite_note_canvas.dart';

/// Live stroke preview wave drawn using the user's current pen preset, width,
/// opacity, and color.
class InkwellStrokeSampleStrip extends StatelessWidget {
  final Color color;
  final double lineWidth;
  final double opacity;
  final PenPresetConfig preset;

  const InkwellStrokeSampleStrip({
    super.key,
    required this.color,
    required this.lineWidth,
    required this.opacity,
    required this.preset,
  });

  @override
  Widget build(BuildContext context) {
    final tokens = InkwellColors.of(context);
    final previewBg = color.computeLuminance() < 0.22
        ? const Color(0xFFFBF7EF)
        : (color.computeLuminance() > 0.78
              ? const Color(0xFF1E2026)
              : tokens.bgApp);
    return Container(
      height: 46,
      decoration: BoxDecoration(
        color: previewBg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: tokens.border),
      ),
      child: CustomPaint(
        size: const Size(double.infinity, 46),
        painter: _SampleWavePainter(
          color: color,
          lineWidth: lineWidth,
          opacity: opacity,
          preset: preset,
        ),
      ),
    );
  }
}

class _SampleWavePainter extends CustomPainter {
  final Color color;
  final double lineWidth;
  final double opacity;
  final PenPresetConfig preset;

  const _SampleWavePainter({
    required this.color,
    required this.lineWidth,
    required this.opacity,
    required this.preset,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final pts = <StrokePoint>[];
    for (int i = 0; i <= 32; i++) {
      final t = i / 32.0;
      final x = 16 + t * (size.width - 32);
      final y =
          size.height * 0.5 +
          math.sin(t * math.pi * 2.4) * (size.height * 0.24);
      final press = 0.5 + 0.5 * math.sin(t * math.pi);
      pts.add(StrokePoint(x: x, y: y, pressure: press, timestamp: t));
    }
    final demo = Stroke(
      id: 'preview_${preset.id}',
      points: pts,
      colorHex: hexFromColor(color),
      lineWidth: lineWidth.clamp(0.8, 18.0),
      toolType: preset.id,
      timestamp: 0,
      opacity: opacity,
    );
    final vertices = StrokeTessellator.tessellateSingle(demo);
    if (vertices != null) {
      canvas.drawVertices(
        vertices,
        BlendMode.srcOver,
        Paint()..isAntiAlias = true,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _SampleWavePainter old) =>
      old.color != color ||
      old.lineWidth != lineWidth ||
      old.opacity != opacity ||
      old.preset.id != preset.id;
}

/// Interactive HSV + Hex custom color picker dialog for Inkwell pen palette.
Future<String?> showInkwellColorPickerDialog(
  BuildContext context,
  String initialHex,
) async {
  var hsv = HSVColor.fromColor(colorFromHex(initialHex));
  final hexCtrl = TextEditingController(text: initialHex.toUpperCase());

  return showDialog<String>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setDlg) {
        final previewColor = hsv.toColor();
        return AlertDialog(
          title: const Text('Custom Ink Color'),
          content: SizedBox(
            width: 300,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                GestureDetector(
                  onPanUpdate: (d) {
                    final dx = (d.localPosition.dx / 260).clamp(0.0, 1.0);
                    final dy = (1.0 - (d.localPosition.dy / 160)).clamp(
                      0.0,
                      1.0,
                    );
                    setDlg(() {
                      hsv = hsv.withSaturation(dx).withValue(dy);
                      hexCtrl.text = hexFromColor(hsv.toColor());
                    });
                  },
                  onTapDown: (d) {
                    final dx = (d.localPosition.dx / 260).clamp(0.0, 1.0);
                    final dy = (1.0 - (d.localPosition.dy / 160)).clamp(
                      0.0,
                      1.0,
                    );
                    setDlg(() {
                      hsv = hsv.withSaturation(dx).withValue(dy);
                      hexCtrl.text = hexFromColor(hsv.toColor());
                    });
                  },
                  child: Container(
                    width: 260,
                    height: 160,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(12),
                      gradient: LinearGradient(
                        colors: [
                          Colors.white,
                          HSVColor.fromAHSV(1, hsv.hue, 1, 1).toColor(),
                        ],
                      ),
                    ),
                    child: Container(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(12),
                        gradient: const LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [Colors.transparent, Colors.black],
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: previewColor,
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.black26),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Slider(
                        value: hsv.hue,
                        min: 0,
                        max: 360,
                        onChanged: (h) => setDlg(() {
                          hsv = hsv.withHue(h);
                          hexCtrl.text = hexFromColor(hsv.toColor());
                        }),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: hexCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Hex (#RRGGBB)',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                  onChanged: (v) {
                    final parsed = colorFromHex(v, fallback: previewColor);
                    setDlg(() => hsv = HSVColor.fromColor(parsed));
                  },
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, hexFromColor(hsv.toColor())),
              child: const Text('Use Color'),
            ),
          ],
        );
      },
    ),
  );
}

/// Complete Inkwell Pen Popover (Live sample + 15-pen 3x5 grid + sliders +
/// 8 presets + recent + favorite toggle + Live Font options).
class InkwellPenPopover extends StatelessWidget {
  final String activePenId;
  final String activeColorHex;
  final double lineWidth;
  final double opacity;
  final double stabilizer;
  final List<String> recentColors;
  final List<String> favoritePenIds;
  final bool autoConvertToFont;
  final bool beautifyHandwriting;
  final bool digitalInkReady;
  final String activeFontFamily;
  final ValueChanged<PenPresetConfig> onSelectPreset;
  final ValueChanged<String> onSelectColor;
  final VoidCallback onOpenCustomColor;
  final ValueChanged<double> onWidthChanged;
  final ValueChanged<double> onOpacityChanged;
  final ValueChanged<double> onStabilizerChanged;
  final VoidCallback onToggleFavoritePen;
  final ValueChanged<bool> onAutoConvertChanged;
  final ValueChanged<bool> onBeautifyChanged;
  final VoidCallback onBeautifyPage;
  final ValueChanged<String> onFontFamilyChanged;
  final VoidCallback onClose;

  const InkwellPenPopover({
    super.key,
    required this.activePenId,
    required this.activeColorHex,
    required this.lineWidth,
    required this.opacity,
    required this.stabilizer,
    required this.recentColors,
    required this.favoritePenIds,
    required this.autoConvertToFont,
    required this.beautifyHandwriting,
    required this.digitalInkReady,
    required this.activeFontFamily,
    required this.onSelectPreset,
    required this.onSelectColor,
    required this.onOpenCustomColor,
    required this.onWidthChanged,
    required this.onOpacityChanged,
    required this.onStabilizerChanged,
    required this.onToggleFavoritePen,
    required this.onAutoConvertChanged,
    required this.onBeautifyChanged,
    required this.onBeautifyPage,
    required this.onFontFamilyChanged,
    required this.onClose,
  });

  static const _fonts = [
    ('Caveat', 'Caveat'),
    ('PatrickHand', 'Patrick'),
    ('Inter', 'Inter'),
    ('PlayfairDisplay', 'Serif'),
    ('JetBrainsMono', 'Mono'),
    ('DancingScript', 'Script'),
  ];

  @override
  Widget build(BuildContext context) {
    final tokens = InkwellColors.of(context);
    final preset = PenPresetConfig.byId(activePenId);
    final isFav = favoritePenIds.contains(activePenId);

    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 440, maxHeight: 540),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(14),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text(
                  preset.name,
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 15,
                    color: tokens.textPrimary,
                  ),
                ),
                const SizedBox(width: 6),
                IconButton(
                  tooltip: isFav
                      ? 'Remove from favorites'
                      : 'Save as favorite pen',
                  visualDensity: VisualDensity.compact,
                  onPressed: onToggleFavoritePen,
                  icon: Icon(
                    isFav ? Icons.star_rounded : Icons.star_border_rounded,
                    color: isFav ? const Color(0xFFF5B83D) : tokens.textMuted,
                    size: 20,
                  ),
                ),
                const Spacer(),
                IconButton(
                  tooltip: 'Close',
                  visualDensity: VisualDensity.compact,
                  onPressed: onClose,
                  icon: Icon(
                    Icons.close_rounded,
                    size: 18,
                    color: tokens.textMuted,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            InkwellStrokeSampleStrip(
              color: colorFromHex(activeColorHex),
              lineWidth: lineWidth,
              opacity: opacity,
              preset: preset,
            ),
            const SizedBox(height: 10),
            // 3x5 Grid of 15 Pen Types
            GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: PenPresetConfig.all.length,
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 3,
                childAspectRatio: 2.95,
                crossAxisSpacing: 6,
                mainAxisSpacing: 6,
              ),
              itemBuilder: (_, idx) {
                final item = PenPresetConfig.all[idx];
                final sel = item.id == activePenId;
                return InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: () => onSelectPreset(item),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: sel ? tokens.accentSoft : tokens.bgApp,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: sel ? tokens.accent : tokens.border,
                        width: sel ? 1.8 : 1,
                      ),
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          item.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: sel ? FontWeight.w700 : FontWeight.w500,
                            color: sel ? tokens.accent : tokens.textPrimary,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
            const SizedBox(height: 12),
            _sliderRow(
              context: context,
              tokens: tokens,
              label: 'Thickness',
              valueText: '${lineWidth.toStringAsFixed(1)} px',
              value: lineWidth.clamp(0.5, 24.0),
              min: 0.5,
              max: 24.0,
              onChanged: onWidthChanged,
            ),
            _sliderRow(
              context: context,
              tokens: tokens,
              label: 'Opacity',
              valueText: '${(opacity * 100).round()}%',
              value: opacity.clamp(0.15, 1.0),
              min: 0.15,
              max: 1.0,
              onChanged: onOpacityChanged,
            ),
            _sliderRow(
              context: context,
              tokens: tokens,
              label: 'Smoothing',
              valueText: '${(stabilizer * 100).round()}%',
              value: stabilizer.clamp(0.0, 1.0),
              min: 0.0,
              max: 1.0,
              onChanged: onStabilizerChanged,
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                for (final p in inkwellInkPresets)
                  _colorDot(
                    color: p.color,
                    selected:
                        activeColorHex.toUpperCase() == p.hex.toUpperCase(),
                    ringColor: tokens.accent,
                    onTap: () => onSelectColor(p.hex),
                  ),
                for (final hex in recentColors)
                  if (!inkwellInkPresets.any(
                    (p) => p.hex.toUpperCase() == hex.toUpperCase(),
                  ))
                    _colorDot(
                      color: colorFromHex(hex),
                      selected:
                          activeColorHex.toUpperCase() == hex.toUpperCase(),
                      ringColor: tokens.accent,
                      onTap: () => onSelectColor(hex),
                    ),
                InkWell(
                  borderRadius: BorderRadius.circular(999),
                  onTap: onOpenCustomColor,
                  child: Container(
                    width: 26,
                    height: 26,
                    decoration: BoxDecoration(
                      color: tokens.bgSunken,
                      shape: BoxShape.circle,
                      border: Border.all(color: tokens.border),
                    ),
                    child: const Icon(Icons.add_rounded, size: 16),
                  ),
                ),
              ],
            ),
            const Divider(height: 20),
            SwitchListTile.adaptive(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: Text(
                'Handwriting Review (${digitalInkReady ? "Ready" : "Loading"})',
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
              value: autoConvertToFont,
              onChanged: onAutoConvertChanged,
            ),
            if (autoConvertToFont)
              SizedBox(
                height: 36,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  children: [
                    for (final f in _fonts)
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: ChoiceChip(
                          visualDensity: VisualDensity.compact,
                          label: Text(f.$2, style: TextStyle(fontFamily: f.$1)),
                          selected: activeFontFamily == f.$1,
                          onSelected: (_) => onFontFamilyChanged(f.$1),
                        ),
                      ),
                  ],
                ),
              ),
            Row(
              children: [
                Expanded(
                  child: SwitchListTile.adaptive(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: const Text(
                      'Auto-smooth Ink',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    value: beautifyHandwriting,
                    onChanged: onBeautifyChanged,
                  ),
                ),
                OutlinedButton(
                  onPressed: onBeautifyPage,
                  child: const Text(
                    'Beautify Page',
                    style: TextStyle(fontSize: 11.5),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _sliderRow({
    required BuildContext context,
    required InkwellColors tokens,
    required String label,
    required String valueText,
    required double value,
    required double min,
    required double max,
    required ValueChanged<double> onChanged,
  }) {
    return Row(
      children: [
        SizedBox(
          width: 72,
          child: Text(
            label,
            style: TextStyle(fontSize: 12, color: tokens.textMuted),
          ),
        ),
        Expanded(
          child: SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 3,
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
            ),
            child: Slider(
              value: value,
              min: min,
              max: max,
              onChanged: onChanged,
            ),
          ),
        ),
        SizedBox(
          width: 54,
          child: Text(
            valueText,
            textAlign: TextAlign.end,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: tokens.textPrimary,
            ),
          ),
        ),
      ],
    );
  }
}

Widget _colorDot({
  required Color color,
  required bool selected,
  required Color ringColor,
  required VoidCallback onTap,
}) {
  return GestureDetector(
    onTap: onTap,
    child: Container(
      width: 26,
      height: 26,
      decoration: BoxDecoration(
        color: color,
        shape: BoxShape.circle,
        border: Border.all(
          color: selected ? ringColor : Colors.black26,
          width: selected ? 2.5 : 1,
        ),
      ),
    ),
  );
}

class InkwellHighlighterPopover extends StatelessWidget {
  final bool flatTip;
  final bool straightLineHold;
  final double lineWidth;
  final String activeColorHex;
  final ValueChanged<bool> onTipChanged;
  final ValueChanged<bool> onStraightLineChanged;
  final ValueChanged<double> onWidthChanged;
  final ValueChanged<String> onColorSelected;
  final VoidCallback onClose;

  const InkwellHighlighterPopover({
    super.key,
    required this.flatTip,
    required this.straightLineHold,
    required this.lineWidth,
    required this.activeColorHex,
    required this.onTipChanged,
    required this.onStraightLineChanged,
    required this.onWidthChanged,
    required this.onColorSelected,
    required this.onClose,
  });

  @override
  Widget build(BuildContext context) {
    final tokens = InkwellColors.of(context);
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 340),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text(
                  'Highlighter',
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 15,
                    color: tokens.textPrimary,
                  ),
                ),
                const Spacer(),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  onPressed: onClose,
                  icon: Icon(
                    Icons.close_rounded,
                    size: 18,
                    color: tokens.textMuted,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            SegmentedButton<bool>(
              segments: const [
                ButtonSegment(value: false, label: Text('Round Tip')),
                ButtonSegment(value: true, label: Text('Flat Chisel')),
              ],
              selected: {flatTip},
              onSelectionChanged: (s) => onTipChanged(s.first),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Text(
                  'Width: ${(lineWidth * 3.2).round()} px',
                  style: TextStyle(fontSize: 12, color: tokens.textMuted),
                ),
                Expanded(
                  child: Slider(
                    value: lineWidth.clamp(2.5, 11.0),
                    min: 2.5,
                    max: 11.0,
                    onChanged: onWidthChanged,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 10,
              children: [
                for (final hex in inkwellHighlighterPastels)
                  _colorDot(
                    color: colorFromHex(hex),
                    selected: activeColorHex.toUpperCase() == hex.toUpperCase(),
                    ringColor: tokens.accent,
                    onTap: () => onColorSelected(hex),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            SwitchListTile.adaptive(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text(
                'Straight line while holding',
                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500),
              ),
              value: straightLineHold,
              onChanged: onStraightLineChanged,
            ),
          ],
        ),
      ),
    );
  }
}

class InkwellEraserPopover extends StatelessWidget {
  final CanvasToolMode toolMode;
  final bool eraseHighlighterOnly;
  final bool eraserPencilOnly;
  final double eraserSize;
  final ValueChanged<CanvasToolMode> onModeChanged;
  final ValueChanged<bool> onHighlightOnlyChanged;
  final ValueChanged<bool> onPencilOnlyChanged;
  final ValueChanged<double> onSizeChanged;
  final VoidCallback onClearPage;
  final VoidCallback onClose;

  const InkwellEraserPopover({
    super.key,
    required this.toolMode,
    required this.eraseHighlighterOnly,
    required this.eraserPencilOnly,
    required this.eraserSize,
    required this.onModeChanged,
    required this.onHighlightOnlyChanged,
    required this.onPencilOnlyChanged,
    required this.onSizeChanged,
    required this.onClearPage,
    required this.onClose,
  });

  @override
  Widget build(BuildContext context) {
    final tokens = InkwellColors.of(context);
    final selectedIdx = eraseHighlighterOnly
        ? 2
        : (toolMode == CanvasToolMode.precisionEraser ? 1 : 0);

    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 340),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text(
                  'Eraser',
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 15,
                    color: tokens.textPrimary,
                  ),
                ),
                const Spacer(),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  onPressed: onClose,
                  icon: Icon(
                    Icons.close_rounded,
                    size: 18,
                    color: tokens.textMuted,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            SegmentedButton<int>(
              segments: const [
                ButtonSegment(value: 0, label: Text('Stroke')),
                ButtonSegment(value: 1, label: Text('Pixel')),
                ButtonSegment(value: 2, label: Text('Highlight')),
              ],
              selected: {selectedIdx},
              onSelectionChanged: (s) {
                final v = s.first;
                if (v == 0) {
                  onHighlightOnlyChanged(false);
                  onModeChanged(CanvasToolMode.strokeEraser);
                } else if (v == 1) {
                  onHighlightOnlyChanged(false);
                  onModeChanged(CanvasToolMode.precisionEraser);
                } else {
                  onHighlightOnlyChanged(true);
                  onModeChanged(CanvasToolMode.strokeEraser);
                }
              },
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Text(
                  'Size: ${eraserSize.round()} px',
                  style: TextStyle(fontSize: 12, color: tokens.textMuted),
                ),
                Expanded(
                  child: Slider(
                    value: eraserSize.clamp(8.0, 48.0),
                    min: 8.0,
                    max: 48.0,
                    onChanged: onSizeChanged,
                  ),
                ),
              ],
            ),
            SwitchListTile.adaptive(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text(
                'Erase only with pencil',
                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500),
              ),
              value: eraserPencilOnly,
              onChanged: onPencilOnlyChanged,
            ),
            const SizedBox(height: 6),
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                foregroundColor: tokens.danger,
                side: BorderSide(color: tokens.danger.withValues(alpha: 0.45)),
                minimumSize: const Size.fromHeight(38),
              ),
              onPressed: () async {
                final confirm = await showDialog<bool>(
                  context: context,
                  builder: (ctx) => AlertDialog(
                    title: const Text('Clear current page?'),
                    content: const Text(
                      'All strokes, text boxes, and stickers on this page will be removed (can be undone with Undo).',
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(ctx, false),
                        child: const Text('Cancel'),
                      ),
                      FilledButton(
                        style: FilledButton.styleFrom(
                          backgroundColor: tokens.danger,
                        ),
                        onPressed: () => Navigator.pop(ctx, true),
                        child: const Text('Clear Page'),
                      ),
                    ],
                  ),
                );
                if (confirm == true) {
                  onClearPage();
                  onClose();
                }
              },
              icon: const Icon(Icons.delete_sweep_outlined, size: 17),
              label: const Text('Clear Page'),
            ),
          ],
        ),
      ),
    );
  }
}

class InkwellShapePopover extends StatelessWidget {
  final CanvasShapeType shapeType;
  final bool filled;
  final bool snapFreehand;
  final ValueChanged<CanvasShapeType> onShapeSelected;
  final ValueChanged<bool> onFilledChanged;
  final ValueChanged<bool> onSnapFreehandChanged;
  final VoidCallback onClose;

  const InkwellShapePopover({
    super.key,
    required this.shapeType,
    required this.filled,
    required this.snapFreehand,
    required this.onShapeSelected,
    required this.onFilledChanged,
    required this.onSnapFreehandChanged,
    required this.onClose,
  });

  @override
  Widget build(BuildContext context) {
    final tokens = InkwellColors.of(context);
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 360),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text(
                  'Shapes',
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 15,
                    color: tokens.textPrimary,
                  ),
                ),
                const Spacer(),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  onPressed: onClose,
                  icon: Icon(
                    Icons.close_rounded,
                    size: 18,
                    color: tokens.textMuted,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final st in CanvasShapeType.values)
                  ChoiceChip(
                    visualDensity: VisualDensity.compact,
                    label: Text(st.label),
                    selected: shapeType == st,
                    onSelected: (_) => onShapeSelected(st),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            SwitchListTile.adaptive(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text(
                'Fill closed shapes',
                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500),
              ),
              value: filled,
              onChanged: onFilledChanged,
            ),
            SwitchListTile.adaptive(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text(
                'Snap freehand to shape on hold',
                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500),
              ),
              value: snapFreehand,
              onChanged: onSnapFreehandChanged,
            ),
          ],
        ),
      ),
    );
  }
}

/// Export sheet: Flattened PDF (Android PdfDocument), High-Res PNG,
/// Inkwell JSON, and .cnote ZIP package, with template background toggle.
Future<void> showInkwellExportSheet({
  required BuildContext context,
  required Notebook notebook,
  required int activePageIndex,
}) async {
  String format = 'pdf'; // 'pdf', 'png', 'json', 'cnote'
  bool allPages = true;
  bool includeBackground = true;
  bool exporting = false;

  await showModalBottomSheet(
    context: context,
    showDragHandle: true,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setSheet) {
        final tokens = InkwellColors.of(ctx);
        return Padding(
          padding: const EdgeInsets.fromLTRB(22, 6, 22, 28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Export "${notebook.title}"',
                style: TextStyle(
                  fontFamily: 'PlayfairDisplay',
                  fontSize: 19,
                  fontWeight: FontWeight.w600,
                  color: tokens.textPrimary,
                ),
              ),
              const SizedBox(height: 14),
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(value: 'pdf', label: Text('PDF')),
                  ButtonSegment(value: 'png', label: Text('PNG')),
                  ButtonSegment(value: 'json', label: Text('.inkwell')),
                  ButtonSegment(value: 'cnote', label: Text('.cnote')),
                ],
                selected: {format},
                onSelectionChanged: (s) => setSheet(() => format = s.first),
              ),
              if (format == 'pdf' || format == 'png') ...[
                const SizedBox(height: 12),
                SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    allPages
                        ? 'All Pages (${notebook.pages.length})'
                        : 'Current Page (${activePageIndex + 1})',
                  ),
                  value: allPages,
                  onChanged: (v) => setSheet(() => allPages = v),
                ),
                SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Include Paper Template Background'),
                  value: includeBackground,
                  onChanged: (v) => setSheet(() => includeBackground = v),
                ),
              ],
              const SizedBox(height: 14),
              FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: tokens.accent,
                  minimumSize: const Size.fromHeight(46),
                ),
                onPressed: exporting
                    ? null
                    : () async {
                        setSheet(() => exporting = true);
                        try {
                          await _performExport(
                            notebook: notebook,
                            activePageIndex: activePageIndex,
                            format: format,
                            allPages: allPages,
                            includeBackground: includeBackground,
                          );
                          if (ctx.mounted) Navigator.pop(ctx);
                        } catch (e) {
                          if (ctx.mounted) {
                            ScaffoldMessenger.of(ctx).showSnackBar(
                              SnackBar(content: Text('Export failed: $e')),
                            );
                          }
                        } finally {
                          if (ctx.mounted) setSheet(() => exporting = false);
                        }
                      },
                icon: exporting
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.ios_share_rounded, size: 18),
                label: Text(exporting ? 'Exporting…' : 'Export & Share'),
              ),
            ],
          ),
        );
      },
    ),
  );
}

Future<void> _performExport({
  required Notebook notebook,
  required int activePageIndex,
  required String format,
  required bool allPages,
  required bool includeBackground,
}) async {
  if (format == 'cnote') {
    await CnotePackageService.instance.exportAndShare(notebook);
    return;
  }

  final tempDir = await getTemporaryDirectory();
  final safeName = notebook.title.replaceAll(RegExp(r'[^a-zA-Z0-9_\-]'), '_');

  if (format == 'json') {
    final jsonFile = File(p.join(tempDir.path, '$safeName.inkwell.json'));
    await jsonFile.writeAsString(
      const JsonEncoder.withIndent('  ').convert(notebook.toJson()),
    );
    await Share.shareXFiles([XFile(jsonFile.path)], text: notebook.title);
    return;
  }

  final pagesToRender = allPages
      ? notebook.pages
      : [notebook.pages[activePageIndex]];
  final pngPaths = <String>[];

  for (int i = 0; i < pagesToRender.length; i++) {
    final pngBytes = await _renderExportPagePng(
      pagesToRender[i],
      pageSize: notebook.pageSize,
      isLandscape: notebook.isLandscape,
      includeBackground: includeBackground,
    );
    if (pngBytes == null) continue;
    final pngFile = File(p.join(tempDir.path, '${safeName}_page_${i + 1}.png'));
    await pngFile.writeAsBytes(pngBytes, flush: true);
    pngPaths.add(pngFile.path);
  }

  if (pngPaths.isEmpty) {
    throw StateError('No rendered page output available');
  }

  if (format == 'png' || !Platform.isAndroid) {
    await Share.shareXFiles(
      pngPaths.map((path) => XFile(path)).toList(),
      text: notebook.title,
    );
    return;
  }

  final pdfOut = p.join(tempDir.path, '$safeName.pdf');
  final pdfPath = await NativeMediaService.instance.imagesToPdf(
    pngPaths,
    pdfOut,
  );
  await Share.shareXFiles([XFile(pdfPath)], text: '${notebook.title}.pdf');
}

Size _exportDimensionsForPage(String pageSize, bool isLandscape) {
  final base = switch (pageSize.toLowerCase()) {
    'letter' => const Size(1275, 1650),
    'legal' => const Size(1275, 2100),
    'a5' => const Size(874, 1240),
    _ => const Size(1240, 1754), // A4 @ ~150 dpi
  };
  return isLandscape ? Size(base.height, base.width) : base;
}

Future<List<int>?> _renderExportPagePng(
  NotePage page, {
  String pageSize = 'A4',
  bool isLandscape = false,
  required bool includeBackground,
}) async {
  final exportSize = _exportDimensionsForPage(pageSize, isLandscape);
  final double width = exportSize.width;
  final double height = exportSize.height;
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);

  final bg = includeBackground
      ? colorFromHex(
          page.paperConfig.backgroundColorHex,
          fallback: Colors.white,
        )
      : Colors.white;
  canvas.drawRect(Rect.fromLTWH(0, 0, width, height), Paint()..color = bg);

  canvas.save();
  final double worldScale = width / (isLandscape ? 1120.0 : 840.0);
  final double worldWidth = width / worldScale;
  final double worldHeight = height / worldScale;
  canvas.scale(worldScale, worldScale);

  if (includeBackground &&
      page.backgroundImagePath != null &&
      page.backgroundImagePath!.isNotEmpty) {
    try {
      final bgFile = File(page.backgroundImagePath!);
      if (await bgFile.exists()) {
        final bgBytes = await bgFile.readAsBytes();
        final completer = Completer<ui.Image>();
        ui.decodeImageFromList(bgBytes, completer.complete);
        final bgImg = await completer.future;
        try {
          canvas.drawImageRect(
            bgImg,
            Rect.fromLTWH(
              0,
              0,
              bgImg.width.toDouble(),
              bgImg.height.toDouble(),
            ),
            Rect.fromLTWH(0, 0, worldWidth, worldHeight),
            Paint()..filterQuality = FilterQuality.medium,
          );
        } finally {
          bgImg.dispose();
        }
      }
    } catch (e) {
      debugPrint('Export background image load failed: $e');
    }
  } else if (includeBackground) {
    drawPaperPattern(
      canvas,
      Rect.fromLTWH(0, 0, worldWidth, worldHeight),
      page.paperConfig,
      zoom: 1.0,
    );
  }

  for (final item in page.images) {
    try {
      final imgFile = File(item.filePath);
      if (!await imgFile.exists()) continue;
      final imgBytes = await imgFile.readAsBytes();
      final completer = Completer<ui.Image>();
      ui.decodeImageFromList(imgBytes, completer.complete);
      final decoded = await completer.future;
      try {
        final dst = Rect.fromLTWH(item.x, item.y, item.width, item.height);
        canvas.save();
        if (item.rotationRad != 0.0) {
          final c = dst.center;
          canvas.translate(c.dx, c.dy);
          canvas.rotate(item.rotationRad);
          canvas.translate(-c.dx, -c.dy);
        }
        final paint = Paint()
          ..filterQuality = FilterQuality.medium
          ..color = Color.fromRGBO(255, 255, 255, item.opacity.clamp(0.0, 1.0));
        canvas.drawImageRect(
          decoded,
          Rect.fromLTWH(
            0,
            0,
            decoded.width.toDouble(),
            decoded.height.toDouble(),
          ),
          dst,
          paint,
        );
        canvas.restore();
      } finally {
        decoded.dispose();
      }
    } catch (e) {
      debugPrint('Export canvas image load failed: $e');
    }
  }

  for (final stroke in page.strokes) {
    if (stroke.isFilled) {
      final path = StrokeTessellator.buildFilledPath(stroke);
      if (path != null) {
        final col = StrokeTessellator.parseStrokeColor(stroke);
        canvas.drawPath(path, Paint()..color = col.withValues(alpha: 0.28));
        canvas.drawPath(
          path,
          Paint()
            ..color = col
            ..style = PaintingStyle.stroke
            ..strokeWidth = stroke.lineWidth,
        );
      }
      continue;
    }
    final vertices = StrokeTessellator.tessellateSingle(stroke);
    if (vertices != null) {
      canvas.drawVertices(
        vertices,
        BlendMode.srcOver,
        Paint()..isAntiAlias = true,
      );
    }
  }

  for (final block in page.textBlocks) {
    final tp = TextPainter(
      text: TextSpan(
        text: block.text,
        style: TextStyle(
          fontFamily: block.fontFamily,
          fontSize: block.fontSize,
          color: colorFromHex(block.colorHex),
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: 460);
    tp.paint(canvas, Offset(block.x, block.y));
  }

  for (final note in page.stickyNotes) {
    final rect = Rect.fromLTWH(note.x, note.y, note.width, note.height);
    final rrect = RRect.fromRectAndRadius(rect, const Radius.circular(10));
    final noteColor = colorFromHex(
      note.colorHex,
      fallback: const Color(0xFFFEF08A),
    );
    canvas.drawRRect(rrect, Paint()..color = noteColor);
    canvas.drawRRect(
      rrect,
      Paint()
        ..color = const Color(0x33000000)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2,
    );
    final tp = TextPainter(
      text: TextSpan(
        text: note.text,
        style: const TextStyle(
          fontSize: 13,
          color: Color(0xFF1F2937),
          height: 1.3,
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 8,
      ellipsis: '…',
    )..layout(maxWidth: (note.width - 18).clamp(40.0, 600.0));
    tp.paint(canvas, Offset(note.x + 9, note.y + 9));
  }

  for (final st in page.stickers) {
    final tp = TextPainter(
      text: TextSpan(
        text: st.content,
        style: TextStyle(fontSize: st.size),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, Offset(st.x, st.y));
  }

  canvas.restore();
  final img = await recorder.endRecording().toImage(
    width.round(),
    height.round(),
  );
  final bd = await img.toByteData(format: ui.ImageByteFormat.png);
  img.dispose();
  return bd?.buffer.asUint8List();
}
