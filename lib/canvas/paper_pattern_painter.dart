import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../models/notebook_models.dart';
import '../theme/inkwell_theme.dart';

/// Shared page pattern renderer for all 16 Inkwell paper templates.
/// Automatically adapts line/dot contrast when rendered over White, Cream,
/// Soft Gray, or Dark paper backgrounds.
void drawPaperPattern(
  Canvas canvas,
  ui.Rect visibleWorld,
  PaperConfig config, {
  double zoom = 1.0,
}) {
  if (config.style == PaperStyle.blank) return;

  final baseLineColor = InkwellPaperTone.autoContrastLineColor(
    config.backgroundColorHex,
    fallback: config.lineColorHex,
  );
  final bgLum =
      colorFromHex(config.backgroundColorHex, fallback: Colors.white)
          .computeLuminance();
  final isDarkBg = bgLum < 0.35;

  final accentTint = isDarkBg
      ? const Color(0xFF7C93FF).withValues(alpha: 0.45)
      : const Color(0xFF3D5AFE).withValues(alpha: 0.32);
  final marginPink = isDarkBg
      ? const Color(0xFFF472B6).withValues(alpha: 0.35)
      : const Color(0xFFE11D48).withValues(alpha: 0.32);
  final subtleFill = isDarkBg
      ? Colors.white.withValues(alpha: 0.04)
      : Colors.black.withValues(alpha: 0.03);

  final strokeW = (0.85 / zoom).clamp(0.45, 2.5);
  final linePaint = Paint()
    ..color = baseLineColor
    ..strokeWidth = strokeW;
  final heavyPaint = Paint()
    ..color = baseLineColor.withValues(alpha: isDarkBg ? 0.95 : 1.0)
    ..strokeWidth = strokeW * 1.45;

  final spacing = config.spacing.clamp(12.0, 96.0);

  switch (config.style) {
    case PaperStyle.blank:
      return;

    case PaperStyle.narrowLined:
      _drawRuledLines(
        canvas,
        visibleWorld,
        spacing * 0.72,
        linePaint,
        marginPaint: Paint()
          ..color = marginPink
          ..strokeWidth = strokeW * 1.2,
        marginX: 68.0,
      );
      return;

    case PaperStyle.lined:
      _drawRuledLines(
        canvas,
        visibleWorld,
        spacing,
        linePaint,
        marginPaint: Paint()
          ..color = marginPink
          ..strokeWidth = strokeW * 1.2,
        marginX: 80.0,
      );
      return;

    case PaperStyle.wideLined:
      _drawRuledLines(
        canvas,
        visibleWorld,
        spacing * 1.35,
        linePaint,
        marginPaint: Paint()
          ..color = marginPink
          ..strokeWidth = strokeW * 1.2,
        marginX: 88.0,
      );
      return;

    case PaperStyle.grid:
      _drawGrid(canvas, visibleWorld, spacing, linePaint, majorEvery: 5);
      return;

    case PaperStyle.largeGrid:
      _drawGrid(canvas, visibleWorld, spacing * 1.65, linePaint, majorEvery: 4);
      return;

    case PaperStyle.dotted:
      final dotPaint = Paint()..color = baseLineColor;
      final r = (1.3 / zoom).clamp(0.7, 3.0);
      final sx = (visibleWorld.left / spacing).floor() * spacing;
      final sy = (visibleWorld.top / spacing).floor() * spacing;
      for (double x = sx; x <= visibleWorld.right; x += spacing) {
        for (double y = sy; y <= visibleWorld.bottom; y += spacing) {
          canvas.drawCircle(ui.Offset(x, y), r, dotPaint);
        }
      }
      return;

    case PaperStyle.isometricDots:
      final dotPaint = Paint()..color = baseLineColor;
      final r = (1.25 / zoom).clamp(0.7, 3.0);
      final rowH = spacing * 0.866; // sqrt(3) / 2
      final startRow = (visibleWorld.top / rowH).floor();
      final endRow = (visibleWorld.bottom / rowH).ceil();
      final sx = (visibleWorld.left / spacing).floor() * spacing - spacing;
      for (int row = startRow; row <= endRow; row++) {
        final y = row * rowH;
        final offsetX = (row % 2 != 0) ? spacing * 0.5 : 0.0;
        for (double x = sx; x <= visibleWorld.right + spacing; x += spacing) {
          canvas.drawCircle(ui.Offset(x + offsetX, y), r, dotPaint);
        }
      }
      return;

    case PaperStyle.cornell:
      _drawCornellTemplate(
        canvas,
        visibleWorld,
        spacing,
        linePaint,
        heavyPaint,
        Paint()
          ..color = marginPink
          ..strokeWidth = strokeW * 1.4,
        subtleFill,
        baseLineColor,
      );
      return;

    case PaperStyle.meetingNotes:
      _drawMeetingTemplate(
        canvas,
        visibleWorld,
        spacing,
        linePaint,
        heavyPaint,
        accentTint,
        subtleFill,
        baseLineColor,
      );
      return;

    case PaperStyle.todoChecklist:
      _drawChecklistTemplate(
        canvas,
        visibleWorld,
        spacing * 1.18,
        linePaint,
        heavyPaint,
        accentTint,
      );
      return;

    case PaperStyle.dailyPlanner:
      _drawDailyPlannerTemplate(
        canvas,
        visibleWorld,
        spacing,
        linePaint,
        heavyPaint,
        subtleFill,
        baseLineColor,
      );
      return;

    case PaperStyle.weeklyPlanner:
      _drawWeeklyPlannerTemplate(
        canvas,
        visibleWorld,
        spacing,
        linePaint,
        heavyPaint,
        subtleFill,
        baseLineColor,
      );
      return;

    case PaperStyle.monthlyCalendar:
      _drawMonthlyCalendarTemplate(
        canvas,
        visibleWorld,
        linePaint,
        heavyPaint,
        subtleFill,
        baseLineColor,
      );
      return;

    case PaperStyle.musicStaff:
      _drawMusicStaffTemplate(
        canvas,
        visibleWorld,
        spacing,
        linePaint,
        heavyPaint,
      );
      return;

    case PaperStyle.storyboard:
      _drawStoryboardTemplate(
        canvas,
        visibleWorld,
        linePaint,
        heavyPaint,
        subtleFill,
        baseLineColor,
      );
      return;
  }
}

void _drawRuledLines(
  Canvas canvas,
  ui.Rect visibleWorld,
  double step,
  Paint linePaint, {
  Paint? marginPaint,
  double marginX = 76.0,
}) {
  final startY = (visibleWorld.top / step).floor() * step;
  for (double y = startY; y <= visibleWorld.bottom; y += step) {
    canvas.drawLine(
      ui.Offset(visibleWorld.left, y),
      ui.Offset(visibleWorld.right, y),
      linePaint,
    );
  }
  if (marginPaint != null &&
      visibleWorld.left <= marginX &&
      visibleWorld.right >= marginX) {
    canvas.drawLine(
      ui.Offset(marginX, visibleWorld.top),
      ui.Offset(marginX, visibleWorld.bottom),
      marginPaint,
    );
  }
}

void _drawGrid(
  Canvas canvas,
  ui.Rect visibleWorld,
  double spacing,
  Paint minorPaint, {
  int majorEvery = 5,
}) {
  final majorPaint = Paint()
    ..color = minorPaint.color.withValues(alpha: 0.95)
    ..strokeWidth = minorPaint.strokeWidth * 1.4;
  final startCol = (visibleWorld.left / spacing).floor();
  final endCol = (visibleWorld.right / spacing).ceil();
  final startRow = (visibleWorld.top / spacing).floor();
  final endRow = (visibleWorld.bottom / spacing).ceil();

  for (int row = startRow; row <= endRow; row++) {
    final y = row * spacing;
    canvas.drawLine(
      ui.Offset(visibleWorld.left, y),
      ui.Offset(visibleWorld.right, y),
      (row % majorEvery == 0) ? majorPaint : minorPaint,
    );
  }
  for (int col = startCol; col <= endCol; col++) {
    final x = col * spacing;
    canvas.drawLine(
      ui.Offset(x, visibleWorld.top),
      ui.Offset(x, visibleWorld.bottom),
      (col % majorEvery == 0) ? majorPaint : minorPaint,
    );
  }
}

void _drawLabel(
  Canvas canvas,
  String text,
  ui.Offset offset,
  Color color, {
  double fontSize = 11.0,
  FontWeight weight = FontWeight.w600,
}) {
  final tp = TextPainter(
    text: TextSpan(
      text: text,
      style: TextStyle(
        fontSize: fontSize,
        fontWeight: weight,
        color: color,
        letterSpacing: 0.4,
      ),
    ),
    textDirection: TextDirection.ltr,
  )..layout();
  tp.paint(canvas, offset);
}

void _drawCornellTemplate(
  Canvas canvas,
  ui.Rect visibleWorld,
  double spacing,
  Paint linePaint,
  Paint heavyPaint,
  Paint marginPaint,
  Color subtleFill,
  Color lineColor,
) {
  const double headerY = 92.0;
  const double cueX = 190.0;
  const double summaryTop = 820.0;

  canvas.drawRect(
    const ui.Rect.fromLTWH(24, 24, 792, 68),
    Paint()..color = subtleFill,
  );
  _drawLabel(
    canvas,
    'TOPIC / DATE',
    const ui.Offset(36, 36),
    lineColor.withValues(alpha: 0.85),
  );
  _drawLabel(
    canvas,
    'CUES & QUESTIONS',
    const ui.Offset(36, headerY + 12),
    lineColor.withValues(alpha: 0.85),
    fontSize: 10,
  );
  _drawLabel(
    canvas,
    'NOTES',
    const ui.Offset(cueX + 16, headerY + 12),
    lineColor.withValues(alpha: 0.85),
    fontSize: 10,
  );

  canvas.drawLine(
    const ui.Offset(24, headerY),
    const ui.Offset(816, headerY),
    heavyPaint,
  );
  canvas.drawLine(
    const ui.Offset(cueX, headerY),
    const ui.Offset(cueX, summaryTop),
    marginPaint,
  );

  for (double y = headerY + spacing; y < summaryTop; y += spacing) {
    canvas.drawLine(ui.Offset(24, y), ui.Offset(816, y), linePaint);
  }

  canvas.drawLine(
    const ui.Offset(24, summaryTop),
    const ui.Offset(816, summaryTop),
    heavyPaint,
  );
  _drawLabel(
    canvas,
    'SUMMARY',
    const ui.Offset(36, summaryTop + 10),
    lineColor.withValues(alpha: 0.85),
    fontSize: 10,
  );
  for (double y = summaryTop + spacing; y <= math.max(1060.0, visibleWorld.bottom); y += spacing) {
    canvas.drawLine(ui.Offset(24, y), ui.Offset(816, y), linePaint);
  }
}

void _drawMeetingTemplate(
  Canvas canvas,
  ui.Rect visibleWorld,
  double spacing,
  Paint linePaint,
  Paint heavyPaint,
  Color accentTint,
  Color subtleFill,
  Color lineColor,
) {
  const double top = 28.0;
  const double headerBottom = 132.0;
  const double actionColX = 560.0;

  canvas.drawRRect(
    ui.RRect.fromRectAndRadius(
      const ui.Rect.fromLTWH(24, top, 792, 92),
      const ui.Radius.circular(10),
    ),
    Paint()..color = subtleFill,
  );
  _drawLabel(canvas, 'MEETING TITLE', const ui.Offset(38, top + 12), accentTint);
  _drawLabel(canvas, 'DATE & ATTENDEES', const ui.Offset(38, top + 52), lineColor);
  canvas.drawLine(
    const ui.Offset(24, headerBottom),
    const ui.Offset(816, headerBottom),
    heavyPaint,
  );

  _drawLabel(
    canvas,
    'AGENDA & DISCUSSION',
    const ui.Offset(32, headerBottom + 12),
    lineColor,
    fontSize: 10,
  );
  _drawLabel(
    canvas,
    'ACTION ITEMS',
    const ui.Offset(actionColX + 14, headerBottom + 12),
    accentTint,
    fontSize: 10,
  );
  canvas.drawLine(
    ui.Offset(actionColX, headerBottom),
    ui.Offset(actionColX, math.max(1060.0, visibleWorld.bottom)),
    heavyPaint,
  );

  final endY = math.max(1060.0, visibleWorld.bottom);
  for (double y = headerBottom + spacing; y <= endY; y += spacing) {
    canvas.drawLine(ui.Offset(24, y), ui.Offset(816, y), linePaint);
    if (y <= endY - spacing * 0.4) {
      canvas.drawRRect(
        ui.RRect.fromRectAndRadius(
          ui.Rect.fromLTWH(actionColX + 14, y - spacing * 0.56, 13, 13),
          const ui.Radius.circular(3),
        ),
        linePaint..style = PaintingStyle.stroke,
      );
    }
  }
}

void _drawChecklistTemplate(
  Canvas canvas,
  ui.Rect visibleWorld,
  double step,
  Paint linePaint,
  Paint heavyPaint,
  Color accentTint,
) {
  final boxPaint = Paint()
    ..color = accentTint
    ..style = PaintingStyle.stroke
    ..strokeWidth = heavyPaint.strokeWidth;
  final startY = (math.max(24.0, visibleWorld.top) / step).floor() * step;
  for (double y = startY; y <= visibleWorld.bottom; y += step) {
    canvas.drawLine(
      ui.Offset(48, y),
      ui.Offset(math.max(816.0, visibleWorld.right - 24), y),
      linePaint,
    );
    canvas.drawRRect(
      ui.RRect.fromRectAndRadius(
        ui.Rect.fromLTWH(56, y - step * 0.56, 14, 14),
        const ui.Radius.circular(3.5),
      ),
      boxPaint,
    );
  }
}

void _drawDailyPlannerTemplate(
  Canvas canvas,
  ui.Rect visibleWorld,
  double spacing,
  Paint linePaint,
  Paint heavyPaint,
  Color subtleFill,
  Color lineColor,
) {
  const double top = 28.0;
  const double splitX = 520.0;
  const double rowH = 54.0;

  canvas.drawRRect(
    ui.RRect.fromRectAndRadius(
      const ui.Rect.fromLTWH(24, top, 792, 54),
      const ui.Radius.circular(8),
    ),
    Paint()..color = subtleFill,
  );
  _drawLabel(canvas, 'DAILY PLANNER  •  DATE:', const ui.Offset(40, top + 18), lineColor);

  const double bodyTop = top + 70.0;
  canvas.drawLine(
    const ui.Offset(splitX, bodyTop),
    const ui.Offset(splitX, bodyTop + 15 * rowH),
    heavyPaint,
  );

  for (int h = 0; h < 15; h++) {
    final y = bodyTop + h * rowH;
    final hour = 7 + h;
    final label = '${hour.toString().padLeft(2, '0')}:00';
    _drawLabel(canvas, label, ui.Offset(30, y + 6), lineColor, fontSize: 10.5);
    canvas.drawLine(ui.Offset(24, y), ui.Offset(splitX - 12, y), linePaint);
  }

  _drawLabel(canvas, 'TOP PRIORITIES', const ui.Offset(splitX + 18, bodyTop + 4), lineColor, fontSize: 10);
  for (int i = 1; i <= 5; i++) {
    final y = bodyTop + i * 44.0;
    canvas.drawLine(ui.Offset(splitX + 18, y), ui.Offset(804, y), linePaint);
  }

  _drawLabel(canvas, 'NOTES & REFLECTION', const ui.Offset(splitX + 18, bodyTop + 260), lineColor, fontSize: 10);
  for (double y = bodyTop + 296; y <= math.max(bodyTop + 15 * rowH, visibleWorld.bottom); y += spacing) {
    canvas.drawLine(ui.Offset(splitX + 18, y), ui.Offset(804, y), linePaint);
  }
}

void _drawWeeklyPlannerTemplate(
  Canvas canvas,
  ui.Rect visibleWorld,
  double spacing,
  Paint linePaint,
  Paint heavyPaint,
  Color subtleFill,
  Color lineColor,
) {
  const days = ['MON', 'TUE', 'WED', 'THU', 'FRI', 'SAT', 'SUN'];
  const double left = 24.0;
  const double width = 792.0;
  const double colW = width / 7;
  const double top = 42.0;
  final double bottom = math.max(1060.0, visibleWorld.bottom);

  canvas.drawRRect(
    ui.RRect.fromRectAndRadius(
      const ui.Rect.fromLTWH(left, top, width, 34),
      const ui.Radius.circular(8),
    ),
    Paint()..color = subtleFill,
  );
  for (int i = 0; i < 7; i++) {
    final x = left + i * colW;
    _drawLabel(canvas, days[i], ui.Offset(x + 12, top + 10), lineColor, fontSize: 10.5);
    if (i > 0) {
      canvas.drawLine(ui.Offset(x, top), ui.Offset(x, bottom), heavyPaint);
    }
  }
  canvas.drawLine(const ui.Offset(left, top + 34), ui.Offset(left + width, top + 34), heavyPaint);
  for (double y = top + 34 + spacing; y <= bottom; y += spacing) {
    canvas.drawLine(ui.Offset(left, y), ui.Offset(left + width, y), linePaint);
  }
}

void _drawMonthlyCalendarTemplate(
  Canvas canvas,
  ui.Rect visibleWorld,
  Paint linePaint,
  Paint heavyPaint,
  Color subtleFill,
  Color lineColor,
) {
  const days = ['MON', 'TUE', 'WED', 'THU', 'FRI', 'SAT', 'SUN'];
  const double left = 24.0;
  const double top = 74.0;
  const double width = 792.0;
  const double height = 920.0;
  const double colW = width / 7;
  const double rowH = height / 5;

  _drawLabel(canvas, 'MONTH  /  YEAR', const ui.Offset(28, 32), lineColor, fontSize: 13);
  canvas.drawRect(
    const ui.Rect.fromLTWH(left, top, width, 28),
    Paint()..color = subtleFill,
  );
  for (int i = 0; i < 7; i++) {
    _drawLabel(canvas, days[i], ui.Offset(left + i * colW + 10, top + 8), lineColor, fontSize: 10);
  }
  const double gridTop = top + 28;
  canvas.drawRect(
    const ui.Rect.fromLTWH(left, gridTop, width, height),
    heavyPaint..style = PaintingStyle.stroke,
  );
  for (int c = 1; c < 7; c++) {
    final x = left + c * colW;
    canvas.drawLine(ui.Offset(x, top), ui.Offset(x, gridTop + height), linePaint);
  }
  for (int r = 1; r < 5; r++) {
    final y = gridTop + r * rowH;
    canvas.drawLine(ui.Offset(left, y), ui.Offset(left + width, y), linePaint);
  }
}

void _drawMusicStaffTemplate(
  Canvas canvas,
  ui.Rect visibleWorld,
  double spacing,
  Paint linePaint,
  Paint heavyPaint,
) {
  final staffGap = (spacing * 0.34).clamp(7.0, 14.0);
  final blockStep = staffGap * 4 + 54.0;
  final startBlock = (visibleWorld.top / blockStep).floor();
  final endBlock = (visibleWorld.bottom / blockStep).ceil();

  for (int b = startBlock; b <= endBlock; b++) {
    final y0 = b * blockStep + 28.0;
    for (int line = 0; line < 5; line++) {
      final y = y0 + line * staffGap;
      canvas.drawLine(
        ui.Offset(36, y),
        ui.Offset(math.max(804.0, visibleWorld.right - 24), y),
        linePaint,
      );
    }
    canvas.drawLine(ui.Offset(36, y0), ui.Offset(36, y0 + 4 * staffGap), heavyPaint);
  }
}

void _drawStoryboardTemplate(
  Canvas canvas,
  ui.Rect visibleWorld,
  Paint linePaint,
  Paint heavyPaint,
  Color subtleFill,
  Color lineColor,
) {
  const double left = 36.0;
  const double top = 48.0;
  const double colGap = 32.0;
  const double rowGap = 72.0;
  const double frameW = 364.0;
  const double frameH = 205.0; // 16:9 ratio

  final boxPaint = Paint()
    ..color = heavyPaint.color
    ..style = PaintingStyle.stroke
    ..strokeWidth = heavyPaint.strokeWidth;

  for (int row = 0; row < 3; row++) {
    for (int col = 0; col < 2; col++) {
      final idx = row * 2 + col + 1;
      final x = left + col * (frameW + colGap);
      final y = top + row * (frameH + rowGap);
      final rect = ui.Rect.fromLTWH(x, y, frameW, frameH);
      canvas.drawRRect(
        ui.RRect.fromRectAndRadius(rect, const ui.Radius.circular(8)),
        Paint()..color = subtleFill,
      );
      canvas.drawRRect(
        ui.RRect.fromRectAndRadius(rect, const ui.Radius.circular(8)),
        boxPaint,
      );
      _drawLabel(canvas, 'SCENE $idx', ui.Offset(x + 8, y - 16), lineColor, fontSize: 10);
      canvas.drawLine(
        ui.Offset(x, y + frameH + 22),
        ui.Offset(x + frameW, y + frameH + 22),
        linePaint,
      );
      canvas.drawLine(
        ui.Offset(x, y + frameH + 44),
        ui.Offset(x + frameW, y + frameH + 44),
        linePaint,
      );
    }
  }
}

/// Small live paper thumbnail painter used in Library/Workspace template pickers.
class PaperTemplateThumbnailPainter extends CustomPainter {
  final PaperConfig config;
  const PaperTemplateThumbnailPainter({required this.config});

  @override
  void paint(Canvas canvas, Size size) {
    final bgColor = colorFromHex(config.backgroundColorHex, fallback: Colors.white);
    final rect = ui.Offset.zero & size;
    canvas.drawRect(rect, Paint()..color = bgColor);
    canvas.save();
    // Scale normalized 840pt page width down into preview card cleanly.
    final scale = size.width / 840.0;
    canvas.scale(scale, scale);
    drawPaperPattern(
      canvas,
      ui.Rect.fromLTWH(0, 0, 840.0, size.height / scale),
      config,
      zoom: scale,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant PaperTemplateThumbnailPainter oldDelegate) =>
      oldDelegate.config != config;
}
