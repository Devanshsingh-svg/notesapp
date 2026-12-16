import 'package:flutter/material.dart';

import '../canvas/paper_pattern_painter.dart';
import '../models/notebook_models.dart';
import '../theme/inkwell_theme.dart';

/// Reusable Inkwell Paper Template + Paper Tone picker with live miniature
/// CustomPaint previews of all 16 paper styles.
class InkwellPaperPicker extends StatelessWidget {
  final PaperStyle selectedStyle;
  final String selectedBgHex;
  final ValueChanged<PaperStyle> onStyleChanged;
  final ValueChanged<InkwellPaperTone> onToneChanged;
  final bool compact;

  const InkwellPaperPicker({
    super.key,
    required this.selectedStyle,
    required this.selectedBgHex,
    required this.onStyleChanged,
    required this.onToneChanged,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    final tokens = InkwellColors.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Paper Tone',
          style: TextStyle(
            fontWeight: FontWeight.w600,
            fontSize: 13,
            color: tokens.textPrimary,
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final tone in InkwellPaperTone.values)
              ChoiceChip(
                avatar: Container(
                  width: 16,
                  height: 16,
                  decoration: BoxDecoration(
                    color: colorFromHex(tone.backgroundHex),
                    shape: BoxShape.circle,
                    border: Border.all(color: tokens.border),
                  ),
                ),
                label: Text(tone.label),
                selected: selectedBgHex.toUpperCase() ==
                    tone.backgroundHex.toUpperCase(),
                onSelected: (_) => onToneChanged(tone),
              ),
          ],
        ),
        const SizedBox(height: 14),
        Text(
          'Template (${PaperStyle.values.length})',
          style: TextStyle(
            fontWeight: FontWeight.w600,
            fontSize: 13,
            color: tokens.textPrimary,
          ),
        ),
        const SizedBox(height: 8),
        GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: PaperStyle.values.length,
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: compact ? 3 : 4,
            childAspectRatio: 0.78,
            crossAxisSpacing: 10,
            mainAxisSpacing: 10,
          ),
          itemBuilder: (_, idx) {
            final style = PaperStyle.values[idx];
            final isSel = style == selectedStyle;
            final previewConfig = PaperConfig(
              style: style,
              spacing: 28.0,
              backgroundColorHex: selectedBgHex,
              lineColorHex: '#D1D5DB',
            );

            return Semantics(
              button: true,
              selected: isSel,
              label: '${style.label} paper template',
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: () => onStyleChanged(style),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 140),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: isSel ? tokens.accent : tokens.border,
                            width: isSel ? 2.2 : 1,
                          ),
                          boxShadow: isSel
                              ? [
                                  BoxShadow(
                                    color: tokens.accent.withValues(alpha: 0.18),
                                    blurRadius: 8,
                                  ),
                                ]
                              : null,
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: CustomPaint(
                          painter: PaperTemplateThumbnailPainter(
                            config: previewConfig,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      style.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: isSel ? FontWeight.w700 : FontWeight.w500,
                        color: isSel ? tokens.accent : tokens.textPrimary,
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ],
    );
  }
}
