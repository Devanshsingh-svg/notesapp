import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../motion/inkwell_motion.dart';
import '../theme/inkwell_theme.dart';

/// Original 3:4 Inkwell notebook cover with subtle spine page-curl shadow,
/// deterministic texture patterns (solid, gradient, dots, waves, grain),
/// PlayfairDisplay serif title band, and GPU-composited hover/press transitions.
class InkwellCoverCard extends StatefulWidget {
  final String title;
  final Color coverColor;
  final NotebookCoverPattern pattern;
  final bool locked;
  final bool isFavorite;
  final bool isSelected;
  final bool selectionMode;
  final bool isTrashed;
  final String heroTag;
  final String metaText;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final VoidCallback? onPrefetchIntent;
  final VoidCallback onToggleFavorite;
  final void Function(String action)? onMenuAction;

  const InkwellCoverCard({
    super.key,
    required this.title,
    required this.coverColor,
    required this.pattern,
    required this.locked,
    required this.isFavorite,
    required this.isSelected,
    required this.selectionMode,
    required this.isTrashed,
    required this.heroTag,
    required this.metaText,
    required this.onTap,
    required this.onLongPress,
    this.onPrefetchIntent,
    required this.onToggleFavorite,
    this.onMenuAction,
  });

  @override
  State<InkwellCoverCard> createState() => _InkwellCoverCardState();
}

class _InkwellCoverCardState extends State<InkwellCoverCard> {
  bool _hovered = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final tokens = InkwellColors.of(context);
    final prefs = InkwellMotionPrefs.of(context);
    final active = _hovered || _focused;

    return RepaintBoundary(
      child: MouseRegion(
        onEnter: (_) {
          setState(() => _hovered = true);
          widget.onPrefetchIntent?.call();
        },
        onExit: (_) => setState(() => _hovered = false),
        child: Listener(
          behavior: HitTestBehavior.translucent,
          onPointerDown: (_) => widget.onPrefetchIntent?.call(),
          child: Focus(
            onFocusChange: (f) => setState(() => _focused = f),
            child: InkwellPressable(
              onTap: widget.onTap,
              onLongPress: widget.onLongPress,
              child: TweenAnimationBuilder<double>(
                tween: Tween<double>(begin: 0.0, end: active ? 1.0 : 0.0),
                duration: prefs.duration(InkwellDurations.micro),
                curve: prefs.curve(InkwellCurves.standard),
                builder: (_, liftT, cardColumn) {
                  return Transform.translate(
                    offset: Offset(
                        0, prefs.reducedMotion ? 0.0 : -4.0 * liftT),
                    child: cardColumn,
                  );
                },
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: Hero(
                        tag: widget.heroTag,
                        child: Material(
                          color: Colors.transparent,
                          child: InkwellCoverThumbnail(
                            title: widget.title,
                            coverColor: widget.coverColor,
                            pattern: widget.pattern,
                            locked: widget.locked,
                            isSelected: widget.isSelected,
                            elevated: false,
                        overlay: Stack(
                          children: [
                            Positioned(
                              top: 8,
                              left: 20,
                              child: Semantics(
                                button: true,
                                label: widget.isFavorite
                                    ? 'Remove favorite'
                                    : 'Add favorite',
                                child: InkWell(
                                  borderRadius: BorderRadius.circular(999),
                                  onTap: widget.onToggleFavorite,
                                  child: Container(
                                    width: 32,
                                    height: 32,
                                    decoration: BoxDecoration(
                                      color: Colors.black.withValues(
                                        alpha: widget.isFavorite ? 0.28 : 0.16,
                                      ),
                                      shape: BoxShape.circle,
                                    ),
                                    child: Icon(
                                      widget.isFavorite
                                          ? Icons.star_rounded
                                          : Icons.star_border_rounded,
                                      size: 18,
                                      color: widget.isFavorite
                                          ? const Color(0xFFF5B83D)
                                          : Colors.white,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            if (widget.selectionMode)
                              Positioned(
                                top: 8,
                                right: 8,
                                child: Container(
                                  width: 28,
                                  height: 28,
                                  decoration: BoxDecoration(
                                    color: tokens.bgSurface,
                                    shape: BoxShape.circle,
                                    boxShadow: const [
                                      BoxShadow(
                                        color: Color(0x22000000),
                                        blurRadius: 6,
                                      ),
                                    ],
                                  ),
                                  child: Icon(
                                    widget.isSelected
                                        ? Icons.check_circle_rounded
                                        : Icons.radio_button_unchecked_rounded,
                                    size: 20,
                                    color: widget.isSelected
                                        ? tokens.accent
                                        : tokens.textMuted,
                                  ),
                                ),
                              )
                            else if (widget.onMenuAction != null)
                              Positioned(
                                top: 6,
                                right: 6,
                                child: AnimatedOpacity(
                                  duration: const Duration(milliseconds: 140),
                                  opacity: active ? 1.0 : 0.78,
                                  child: Container(
                                    decoration: BoxDecoration(
                                      color: Colors.black.withValues(alpha: 0.22),
                                      shape: BoxShape.circle,
                                    ),
                                    child: PopupMenuButton<String>(
                                      padding: EdgeInsets.zero,
                                      iconSize: 18,
                                      tooltip: 'Notebook options',
                                      iconColor: Colors.white,
                                      onSelected: widget.onMenuAction,
                                      itemBuilder: (_) => widget.isTrashed
                                          ? const [
                                              PopupMenuItem(
                                                value: 'restore',
                                                child: Text('Restore'),
                                              ),
                                              PopupMenuItem(
                                                value: 'delete',
                                                child: Text(
                                                  'Delete Forever',
                                                  style: TextStyle(
                                                      color: Color(0xFFD64545)),
                                                ),
                                              ),
                                            ]
                                          : const [
                                              PopupMenuItem(
                                                value: 'open',
                                                child: Text('Open'),
                                              ),
                                              PopupMenuItem(
                                                value: 'rename',
                                                child: Text('Rename'),
                                              ),
                                              PopupMenuItem(
                                                value: 'duplicate',
                                                child: Text('Duplicate'),
                                              ),
                                              PopupMenuItem(
                                                value: 'move',
                                                child: Text('Move to…'),
                                              ),
                                              PopupMenuItem(
                                                value: 'favorite',
                                                child: Text('Toggle Favorite'),
                                              ),
                                              PopupMenuItem(
                                                value: 'export',
                                                child: Text('Export (.cnote)'),
                                              ),
                                              PopupMenuItem(
                                                value: 'trash',
                                                child: Text(
                                                  'Delete',
                                                  style: TextStyle(
                                                      color: Color(0xFFD64545)),
                                                ),
                                              ),
                                            ],
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 10, 4, 0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontFamily: 'PlayfairDisplay',
                          fontWeight: FontWeight.w600,
                          fontSize: 15.5,
                          height: 1.25,
                          color: tokens.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        widget.metaText,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: tokens.textMuted,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
    ),
    );
  }
}

class InkwellCoverThumbnail extends StatelessWidget {
  final String title;
  final Color coverColor;
  final NotebookCoverPattern pattern;
  final bool locked;
  final bool isSelected;
  final bool elevated;
  final Widget? overlay;

  const InkwellCoverThumbnail({
    super.key,
    required this.title,
    required this.coverColor,
    this.pattern = NotebookCoverPattern.gradient,
    this.locked = false,
    this.isSelected = false,
    this.elevated = false,
    this.overlay,
  });

  @override
  Widget build(BuildContext context) {
    final tokens = InkwellColors.of(context);
    final coverDark = Color.lerp(coverColor, Colors.black, 0.24)!;
    final coverLight = Color.lerp(coverColor, Colors.white, 0.14)!;

    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        gradient: pattern == NotebookCoverPattern.solid
            ? null
            : LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [coverLight, coverColor, coverDark],
              ),
        color: pattern == NotebookCoverPattern.solid ? coverColor : null,
        border: Border.all(
          color: isSelected
              ? tokens.accent
              : Colors.black.withValues(alpha: 0.08),
          width: isSelected ? 2.5 : 1,
        ),
        boxShadow: [
          BoxShadow(
            color: coverColor.withValues(alpha: elevated ? 0.28 : 0.14),
            blurRadius: elevated ? 22 : 12,
            offset: Offset(0, elevated ? 10 : 5),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(13),
        child: Stack(
          fit: StackFit.expand,
          children: [
            CustomPaint(
              painter: _CoverPatternPainter(
                baseColor: coverColor,
                pattern: pattern,
              ),
            ),
            // Left spine page-curl crease shadow
            Positioned(
              left: 0,
              top: 0,
              bottom: 0,
              width: 16,
              child: Container(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [
                      Colors.black.withValues(alpha: 0.24),
                      Colors.white.withValues(alpha: 0.14),
                      Colors.transparent,
                    ],
                    stops: const [0.0, 0.45, 1.0],
                  ),
                ),
              ),
            ),
            // Subtle warm cream bookplate card inside cover
            Center(
              child: Container(
                margin: const EdgeInsets.fromLTRB(24, 24, 16, 20),
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                decoration: BoxDecoration(
                  color: const Color(0xFFFBF7EF).withValues(alpha: 0.92),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: Colors.black.withValues(alpha: 0.06),
                  ),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (locked)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: Icon(Icons.lock_rounded,
                            size: 16, color: coverDark),
                      ),
                    Text(
                      title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontFamily: 'PlayfairDisplay',
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF1F2328),
                        height: 1.25,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (overlay != null) overlay!,
          ],
        ),
      ),
    );
  }
}

class _CoverPatternPainter extends CustomPainter {
  final Color baseColor;
  final NotebookCoverPattern pattern;

  const _CoverPatternPainter({
    required this.baseColor,
    required this.pattern,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (pattern == NotebookCoverPattern.solid ||
        pattern == NotebookCoverPattern.gradient) {
      return;
    }

    final light = Colors.white.withValues(alpha: 0.16);
    if (pattern == NotebookCoverPattern.dots) {
      final paint = Paint()..color = light;
      const step = 18.0;
      for (double y = 12; y < size.height; y += step) {
        for (double x = 22; x < size.width; x += step) {
          canvas.drawCircle(Offset(x, y), 1.6, paint);
        }
      }
    } else if (pattern == NotebookCoverPattern.waves) {
      final paint = Paint()
        ..color = light
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4;
      for (double y = 24; y < size.height; y += 22) {
        final path = Path()..moveTo(0, y);
        for (double x = 0; x <= size.width; x += 8) {
          path.lineTo(x, y + math.sin(x * 0.06 + y) * 5.0);
        }
        canvas.drawPath(path, paint);
      }
    } else if (pattern == NotebookCoverPattern.grain) {
      final dark = Colors.black.withValues(alpha: 0.08);
      final paint = Paint()..strokeWidth = 1.0;
      for (int i = 0; i < 160; i++) {
        final x = ((i * 73) % math.max(size.width.round(), 1)).toDouble();
        final y = ((i * 137) % math.max(size.height.round(), 1)).toDouble();
        paint.color = i.isEven ? light : dark;
        canvas.drawCircle(Offset(x, y), 0.9, paint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _CoverPatternPainter oldDelegate) =>
      oldDelegate.baseColor != baseColor || oldDelegate.pattern != pattern;
}

/// Friendly minimalist pen-and-sheet illustration for Library empty state.
class EmptyDeskIllustration extends StatelessWidget {
  final Color accentColor;
  final Color borderColor;
  final Color surfaceColor;

  const EmptyDeskIllustration({
    super.key,
    required this.accentColor,
    required this.borderColor,
    required this.surfaceColor,
  });

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: const Size(140, 110),
      painter: _EmptyDeskPainter(
        accentColor: accentColor,
        borderColor: borderColor,
        surfaceColor: surfaceColor,
      ),
    );
  }
}

class _EmptyDeskPainter extends CustomPainter {
  final Color accentColor;
  final Color borderColor;
  final Color surfaceColor;

  const _EmptyDeskPainter({
    required this.accentColor,
    required this.borderColor,
    required this.surfaceColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    // Sheet behind
    final backSheet = RRect.fromRectAndRadius(
      const Rect.fromLTWH(28, 12, 74, 86),
      const Radius.circular(10),
    );
    canvas.save();
    canvas.translate(size.width * 0.5, size.height * 0.5);
    canvas.rotate(-0.08);
    canvas.translate(-size.width * 0.5, -size.height * 0.5);
    canvas.drawRRect(backSheet, Paint()..color = surfaceColor);
    canvas.drawRRect(
      backSheet,
      Paint()
        ..color = borderColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6,
    );
    canvas.restore();

    // Front sheet
    final frontSheet = RRect.fromRectAndRadius(
      const Rect.fromLTWH(34, 16, 74, 86),
      const Radius.circular(10),
    );
    canvas.drawRRect(frontSheet, Paint()..color = surfaceColor);
    canvas.drawRRect(
      frontSheet,
      Paint()
        ..color = borderColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.8,
    );

    final rulePaint = Paint()
      ..color = borderColor
      ..strokeWidth = 1.6
      ..strokeCap = StrokeCap.round;
    for (int i = 0; i < 4; i++) {
      final y = 38.0 + i * 14.0;
      canvas.drawLine(Offset(46, y), Offset(94, y), rulePaint);
    }

    // Stylus pen lying diagonally
    final penPaint = Paint()
      ..color = accentColor
      ..strokeWidth = 6.5
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(const Offset(84, 78), const Offset(116, 26), penPaint);
    canvas.drawCircle(
      const Offset(81, 83),
      2.2,
      Paint()..color = accentColor,
    );
  }

  @override
  bool shouldRepaint(covariant _EmptyDeskPainter oldDelegate) =>
      oldDelegate.accentColor != accentColor ||
      oldDelegate.borderColor != borderColor;
}
