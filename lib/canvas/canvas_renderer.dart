import 'dart:ui' as ui;
import 'package:flutter/material.dart';

import '../models/notebook_models.dart';
import 'stroke_tile_cache.dart';

/// Multi-layer canvas renderer.
///
/// Paint order (bottom to top):
/// 1. **Paper** — background tint plus grid/lined/dotted pattern.
/// 2. **Cached tiles** — committed strokes rasterized into [StrokeTileCache]
///    `ui.Image`s; only intersecting dirty tiles are re-rasterized off the
///    paint loop.
/// 3. **Incremental active stroke** — the live stroke being drawn, rendered
///    from pre-tessellated [Vertices] so no committed tile is touched mid
///    stroke.
/// 4. **Overlays** — eraser cursor, lasso, laser pointer, hover reticle.
class CanvasRenderer extends CustomPainter {
  final PaperConfig paperConfig;
  final ui.Offset cameraOffset;
  final double zoom;
  final double devicePixelRatio;

  /// Committed-tile backing store.
  final StrokeTileCache tileCache;
  final String pageId;
  /// Quantized zoom used as the cache key bucket (e.g. `(zoom * 4).round()`).
  final int zoomBucket;
  /// Monotonic counter from [StrokeTileCache.rasterizeCount] so async tile
  /// completions trigger a repaint.
  final int cacheRevision;

  /// Converted OCR text blocks rendered in world space with their chosen font.
  final List<TextNoteBlock> textBlocks;
  final int textRevision;

  /// Incremental stroke being drawn (null when idle).
  final ui.Vertices? activeVertices;
  final bool activeIsTilted;

  final ui.FragmentShader? grainShader;

  /// Eraser cursor (world space).
  final ui.Offset? eraserCursorWorld;
  final double eraserRadius;

  /// Optional overlays (world space).
  final Path? lassoPath;
  final ui.Offset? laserPoint;
  final ui.Offset? hoverPoint;

  CanvasRenderer({
    required this.paperConfig,
    required this.cameraOffset,
    required this.zoom,
    required this.devicePixelRatio,
    required this.tileCache,
    required this.pageId,
    required this.zoomBucket,
    required this.cacheRevision,
    this.textBlocks = const [],
    this.textRevision = 0,
    this.activeVertices,
    this.activeIsTilted = false,
    this.grainShader,
    this.eraserCursorWorld,
    this.eraserRadius = 18.0,
    this.lassoPath,
    this.laserPoint,
    this.hoverPoint,
  });

  @override
  void paint(Canvas canvas, Size size) {
    // ---- Layer 1: Paper background ----
    final bgPaint = Paint()..color = _parseBg(paperConfig.backgroundColorHex);
    canvas.drawRect(ui.Offset.zero & size, bgPaint);

    final shader = grainShader;
    final vertices = activeVertices;
    final lasso = lassoPath;
    final eraser = eraserCursorWorld;
    final laser = laserPoint;
    final hover = hoverPoint;

    canvas.save();
    canvas.translate(cameraOffset.dx, cameraOffset.dy);
    canvas.scale(zoom);

    final visibleWorld = ui.Rect.fromLTWH(
      -cameraOffset.dx / zoom,
      -cameraOffset.dy / zoom,
      size.width / zoom,
      size.height / zoom,
    );

    _drawPaperPattern(canvas, visibleWorld);

    // ---- Layer 2: Cached committed tiles ----
    final solidPaint = Paint()..isAntiAlias = true;
    Paint? grainPaint;
    if (shader != null) {
      shader
        ..setFloat(0, cameraOffset.dx)
        ..setFloat(1, cameraOffset.dy)
        ..setFloat(2, zoom)
        ..setFloat(3, devicePixelRatio)
        ..setFloat(4, 0.85);
      grainPaint = Paint()
        ..isAntiAlias = true
        ..shader = shader;
    }

    _drawCachedTiles(canvas, solidPaint, visibleWorld);

    // ---- Layer 2.5: Converted OCR text blocks (in chosen font) ----
    _drawTextBlocks(canvas);

    // ---- Layer 3: Incremental active stroke ----
    if (vertices != null) {
      final activePaint =
          activeIsTilted && grainPaint != null ? grainPaint : solidPaint;
      final blend =
          activeIsTilted && grainPaint != null
              ? BlendMode.modulate
              : BlendMode.srcOver;
      canvas.drawVertices(vertices, blend, activePaint);
    }

    // ---- Layer 4: Overlays ----
    if (lasso != null) {
      canvas.drawPath(lasso, Paint()
        ..color = const Color(0xFF2563EB).withValues(alpha: 0.15)
        ..style = PaintingStyle.fill);
      canvas.drawPath(lasso, Paint()
        ..color = const Color(0xFF2563EB)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5 / zoom);
    }

    if (eraser != null) {
      final fill = Paint()..color = Colors.grey.withValues(alpha: 0.22);
      final ring = Paint()
        ..color = const Color(0xFF3B82F6)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5 / zoom;
      canvas.drawCircle(eraser, eraserRadius / zoom, fill);
      canvas.drawCircle(eraser, eraserRadius / zoom, ring);
    }

    if (laser != null) {
      canvas.drawCircle(
        laser,
        4.0 / zoom,
        Paint()..color = const Color(0xFFDC2626),
      );
    }

    if (hover != null) {
      canvas.drawCircle(
        hover,
        3.0 / zoom,
        Paint()
          ..color = const Color(0xFF2563EB).withValues(alpha: 0.6)
          ..style = PaintingStyle.fill,
      );
    }

    canvas.restore();
  }

  void _drawCachedTiles(
    Canvas canvas,
    Paint solidPaint,
    ui.Rect visibleWorld,
  ) {
    final tx0 = StrokeTileCache.tileCoord(visibleWorld.left);
    final ty0 = StrokeTileCache.tileCoord(visibleWorld.top);
    final tx1 = StrokeTileCache.tileCoord(visibleWorld.right);
    final ty1 = StrokeTileCache.tileCoord(visibleWorld.bottom);

    solidPaint.blendMode = BlendMode.srcOver;

    for (var ty = ty0; ty <= ty1; ty++) {
      for (var tx = tx0; tx <= tx1; tx++) {
        final key = TileKey(
          pageId: pageId,
          tileX: tx,
          tileY: ty,
          zoomBucket: zoomBucket,
        );
        final image = tileCache.resident(key);
        if (image == null) continue;

        final tileWorld = ui.Rect.fromLTWH(
          tx * kTileSize.toDouble(),
          ty * kTileSize.toDouble(),
          kTileSize.toDouble(),
          kTileSize.toDouble(),
        );

        canvas.drawImageRect(
          image,
          ui.Rect.fromLTWH(
            0, 0, image.width.toDouble(), image.height.toDouble(),
          ),
          tileWorld,
          solidPaint,
        );
      }
    }
  }

  void _drawPaperPattern(Canvas canvas, ui.Rect visibleWorld) {
    if (paperConfig.style == PaperStyle.blank) return;

    final linePaint = Paint()
      ..color = const Color(0xFFE2E8F0)
      ..strokeWidth = 0.85 / zoom;

    final spacing = paperConfig.spacing;
    final startX = (visibleWorld.left / spacing).floor() * spacing;
    final startY = (visibleWorld.top / spacing).floor() * spacing;

    if (paperConfig.style == PaperStyle.dotted) {
      final dotPaint = Paint()..color = const Color(0xFFCBD5E1);
      final r = 1.25 / zoom;
      for (double x = startX; x <= visibleWorld.right; x += spacing) {
        for (double y = startY; y <= visibleWorld.bottom; y += spacing) {
          canvas.drawCircle(ui.Offset(x, y), r, dotPaint);
        }
      }
      return;
    }

    for (double y = startY; y <= visibleWorld.bottom; y += spacing) {
      canvas.drawLine(
        ui.Offset(visibleWorld.left, y),
        ui.Offset(visibleWorld.right, y),
        linePaint,
      );
    }

    if (paperConfig.style == PaperStyle.grid) {
      for (double x = startX; x <= visibleWorld.right; x += spacing) {
        canvas.drawLine(
          ui.Offset(x, visibleWorld.top),
          ui.Offset(x, visibleWorld.bottom),
          linePaint,
        );
      }
    }
  }

  void _drawTextBlocks(Canvas canvas) {
    for (final block in textBlocks) {
      if (block.text.isEmpty) continue;
      final painter = TextPainter(
        text: TextSpan(
          text: block.text,
          style: TextStyle(
            fontFamily: block.fontFamily,
            fontSize: block.fontSize,
            color: _parseBg(block.colorHex),
            height: 1.25,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      painter.paint(canvas, ui.Offset(block.x, block.y));
    }
  }

  Color _parseBg(String hex) {
    final clean = hex.replaceAll('#', '').trim();
    final rgb = int.tryParse(clean, radix: 16) ?? 0xFFFDFB;
    return Color(0xFF000000 | rgb);
  }

  @override
  bool shouldRepaint(covariant CanvasRenderer oldDelegate) {
    return oldDelegate.paperConfig != paperConfig ||
        oldDelegate.cameraOffset != cameraOffset ||
        oldDelegate.zoom != zoom ||
        oldDelegate.devicePixelRatio != devicePixelRatio ||
        oldDelegate.pageId != pageId ||
        oldDelegate.zoomBucket != zoomBucket ||
        oldDelegate.cacheRevision != cacheRevision ||
        oldDelegate.textRevision != textRevision ||
        oldDelegate.activeVertices != activeVertices ||
        oldDelegate.activeIsTilted != activeIsTilted ||
        oldDelegate.eraserCursorWorld != eraserCursorWorld ||
        oldDelegate.eraserRadius != eraserRadius ||
        oldDelegate.lassoPath != lassoPath ||
        oldDelegate.laserPoint != laserPoint ||
        oldDelegate.hoverPoint != hoverPoint;
  }
}
