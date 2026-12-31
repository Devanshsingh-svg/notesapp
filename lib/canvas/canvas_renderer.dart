import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';

import '../models/notebook_models.dart';
import '../theme/inkwell_theme.dart';
import 'paper_pattern_painter.dart';
import 'stroke_tile_cache.dart';

/// High-frequency mutable render state driven by [ChangeNotifier] so pointer
/// moves, hover cursors, laser trails, and pinch/pan frames paint via
/// `RenderCustomPaint.markNeedsPaint()` with zero widget rebuilds.
class CanvasRenderFrameState extends ChangeNotifier {
  ui.Offset cameraOffset = ui.Offset.zero;
  double zoom = 1.0;
  int zoomBucket = 4;

  ui.Vertices? activeVertices;
  List<ui.Vertices> activeMeshChunks = const [];
  bool activeIsTilted = false;
  ui.Path? activeFilledPath;
  Color? activeFilledColor;

  ui.Offset? eraserCursorWorld;
  double eraserRadius = 18.0;

  Path? lassoPath;
  ui.Rect? selectionBounds;

  ui.Offset rulerCenter = ui.Offset.zero;
  double rulerAngleRad = 0.0;

  ui.Offset? laserPoint;
  List<ui.Offset> laserTrail = const [];

  ui.Offset? hoverPoint;
  double hoverBrushRadius = 2.5;

  int overlayRevision = 0;

  /// Separate repaint channels so live strokes/hover never repaint paper/tiles/text.
  final ValueNotifier<int> committedRevision = ValueNotifier(0);
  final ValueNotifier<int> liveRevision = ValueNotifier(0);

  void notifyLiveOnly() {
    liveRevision.value++;
  }

  void notifyFrame() {
    committedRevision.value++;
    liveRevision.value++;
    notifyListeners();
  }

  @override
  void dispose() {
    committedRevision.dispose();
    liveRevision.dispose();
    super.dispose();
  }
}

/// Multi-layer canvas renderer.
///
/// Paint order (bottom to top):
/// 1. **Paper** — background tint, optional PDF page image, plus template pattern.
/// 2. **Cached tiles** — committed strokes rasterized into [StrokeTileCache]
///    `ui.Image`s using `BlendMode.srcOver` (falls back to nearby zoom buckets
///    so zoom gestures never flash blank white).
/// 2.5 **Text & Stickers** — typed/OCR [TextNoteBlock]s and [StickerItem]s.
/// 3. **Incremental active stroke** — live stroke or shape preview being drawn.
/// 4. **Overlays** — lasso loop, selection bounds, ruler/protractor, eraser/hover cursor.
class CanvasRenderer extends CustomPainter {
  final PaperConfig paperConfig;
  final CanvasRenderFrameState frameState;
  final double devicePixelRatio;

  /// Optional decoded PDF page background image.
  final ui.Image? backgroundImage;

  /// Committed-tile backing store.
  final StrokeTileCache tileCache;
  final String pageId;
  final int cacheRevision;

  /// Draw authoritative vectors whenever no clean image is available. The
  /// callback is clipped to the tile, so neither previous nor new ink flashes.
  final void Function(Canvas canvas, ui.Rect worldRect)? drawVectorTile;

  /// Text blocks, stickers, sticky notes & images rendered in world space.
  final List<TextNoteBlock> textBlocks;
  final List<StickerItem> stickers;
  final List<StickyNoteItem> stickyNotes;
  final List<CanvasImageItem> images;
  final Map<String, ui.Image> decodedImages;

  final ui.FragmentShader? grainShader;
  final bool showRuler;
  final bool includeLiveOverlay;

  static final Map<String, TextPainter> _textLayoutCache = {};

  CanvasRenderer({
    required this.paperConfig,
    required this.frameState,
    required this.devicePixelRatio,
    this.backgroundImage,
    required this.tileCache,
    required this.pageId,
    required this.cacheRevision,
    this.drawVectorTile,
    this.textBlocks = const [],
    this.stickers = const [],
    this.stickyNotes = const [],
    this.images = const [],
    this.decodedImages = const {},
    this.grainShader,
    this.showRuler = false,
    this.includeLiveOverlay = true,
    Listenable? customRepaint,
  }) : super(repaint: customRepaint ?? frameState);

  @override
  void paint(Canvas canvas, Size size) {
    final cameraOffset = frameState.cameraOffset;
    final zoom = frameState.zoom;
    final shader = grainShader;
    final vertices = frameState.activeVertices;
    final activeIsTilted = frameState.activeIsTilted;
    final activeFilledPath = frameState.activeFilledPath;
    final activeFilledColor = frameState.activeFilledColor;
    final lasso = frameState.lassoPath;
    final selBounds = frameState.selectionBounds;
    final eraser = frameState.eraserCursorWorld;
    final eraserRadius = frameState.eraserRadius;
    final laser = frameState.laserPoint;
    final laserTrail = frameState.laserTrail;
    final hover = frameState.hoverPoint;
    final hoverBrushRadius = frameState.hoverBrushRadius;

    // ---- Layer 1: Paper background ----
    final bgPaint = Paint()..color = _parseBg(paperConfig.backgroundColorHex);
    canvas.drawRect(ui.Offset.zero & size, bgPaint);

    canvas.save();
    canvas.translate(cameraOffset.dx, cameraOffset.dy);
    canvas.scale(zoom);

    final visibleWorld = ui.Rect.fromLTWH(
      -cameraOffset.dx / zoom,
      -cameraOffset.dy / zoom,
      size.width / zoom,
      size.height / zoom,
    );

    // Optional imported PDF page image rendered cleanly at top-left world origin.
    final pdfImg = backgroundImage;
    if (pdfImg != null) {
      const targetWidth = 420.0;
      final aspect = pdfImg.height / math.max(pdfImg.width, 1);
      final dest = ui.Rect.fromLTWH(12, 64, targetWidth, targetWidth * aspect);
      canvas.drawRect(
        dest.inflate(2),
        Paint()
          ..color = const Color(0x22000000)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4),
      );
      canvas.drawImageRect(
        pdfImg,
        ui.Rect.fromLTWH(
            0, 0, pdfImg.width.toDouble(), pdfImg.height.toDouble()),
        dest,
        Paint()..filterQuality = FilterQuality.medium,
      );
    } else {
      drawPaperPattern(canvas, visibleWorld, paperConfig, zoom: zoom);
    }

    // ---- Layer 1.8: Inserted canvas images & sticky notes ----
    _drawCanvasImages(canvas);
    _drawStickyNotes(canvas);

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

    _drawCachedTiles(canvas, solidPaint, visibleWorld, frameState.zoomBucket);

    // ---- Layer 2.5: Typed/OCR text blocks & stickers ----
    _drawTextBlocks(canvas);
    _drawStickers(canvas);

    // ---- Layer 3 & 4: Optional Live Stroke + Overlays (omitted when using CanvasLiveOverlayRenderer) ----
    if (includeLiveOverlay) {
      if (activeFilledPath != null && activeFilledColor != null) {
        canvas.drawPath(
          activeFilledPath,
          Paint()
            ..color = activeFilledColor.withValues(alpha: 0.24)
            ..style = PaintingStyle.fill,
        );
        canvas.drawPath(
          activeFilledPath,
          Paint()
            ..color = activeFilledColor
            ..style = PaintingStyle.stroke
            ..strokeWidth = hoverBrushRadius * 2.0,
        );
      }
      if (vertices != null || frameState.activeMeshChunks.isNotEmpty) {
        final activePaint =
            activeIsTilted && grainPaint != null ? grainPaint : solidPaint;
        final blend = activeIsTilted && grainPaint != null
            ? BlendMode.modulate
            : BlendMode.srcOver;
        for (final chunk in frameState.activeMeshChunks) {
          canvas.drawVertices(chunk, blend, activePaint);
        }
        if (vertices != null) canvas.drawVertices(vertices, blend, activePaint);
      }

      CanvasLiveOverlayRenderer.drawOverlays(
        canvas: canvas,
        zoom: zoom,
        lasso: lasso,
        selBounds: selBounds,
        eraser: eraser,
        eraserRadius: eraserRadius,
        laser: laser,
        laserTrail: laserTrail,
        hover: hover,
        hoverBrushRadius: hoverBrushRadius,
      );
    }

    canvas.restore();

    // ---- Layer 5: Interactive Ruler / Protractor (screen space) ----
    if (includeLiveOverlay && showRuler) {
      drawRulerOverlay(
          canvas, size, frameState.rulerCenter, frameState.rulerAngleRad);
    }
  }

  static void drawRulerOverlay(
    Canvas canvas,
    Size size,
    ui.Offset rulerCenter,
    double rulerAngleRad,
  ) {
    final center = rulerCenter == ui.Offset.zero
        ? ui.Offset(size.width * 0.5, size.height * 0.55)
        : rulerCenter;
    const rulerLen = 420.0;
    const rulerH = 54.0;

    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(rulerAngleRad);

    final rect = ui.RRect.fromRectAndRadius(
      ui.Rect.fromCenter(
          center: ui.Offset.zero, width: rulerLen, height: rulerH),
      const ui.Radius.circular(10),
    );
    canvas.drawRRect(
      rect,
      Paint()..color = const Color(0xCCFFFFFF),
    );
    canvas.drawRRect(
      rect,
      Paint()
        ..color = const Color(0xFF3D5AFE)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );

    final tickPaint = Paint()
      ..color = const Color(0xFF334155)
      ..strokeWidth = 1.1;
    for (double x = -rulerLen / 2 + 12; x <= rulerLen / 2 - 12; x += 10) {
      final isMajor = ((x + rulerLen / 2 - 12).round() % 50) == 0;
      canvas.drawLine(
        ui.Offset(x, -rulerH / 2),
        ui.Offset(x, -rulerH / 2 + (isMajor ? 15 : 8)),
        tickPaint,
      );
    }

    final deg = ((rulerAngleRad * 180 / math.pi) % 360).round();
    final tp = TextPainter(
      text: TextSpan(
        text: '$deg°  •  Drag to move, edge handle to rotate',
        style: const TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: Color(0xFF1E293B),
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, ui.Offset(-tp.width / 2, 4));
    canvas.restore();
  }

  void _drawCachedTiles(
    Canvas canvas,
    Paint solidPaint,
    ui.Rect visibleWorld,
    int zoomBucket,
  ) {
    final tx0 = StrokeTileCache.tileCoord(visibleWorld.left);
    final ty0 = StrokeTileCache.tileCoord(visibleWorld.top);
    final tx1 = StrokeTileCache.tileCoord(visibleWorld.right);
    final ty1 = StrokeTileCache.tileCoord(visibleWorld.bottom);

    solidPaint.blendMode = BlendMode.srcOver;

    for (var ty = ty0; ty <= ty1; ty++) {
      for (var tx = tx0; tx <= tx1; tx++) {
        ui.Image? image = tileCache.resident(TileKey(
          pageId: pageId,
          tileX: tx,
          tileY: ty,
          zoomBucket: zoomBucket,
        ));
        if (image == null) {
          // Serve nearest lower/higher zoom-bucket tile while new bucket rasterizes.
          for (int delta = 1; delta <= 6; delta++) {
            final lower = zoomBucket - delta;
            if (lower >= 0) {
              image = tileCache.resident(TileKey(
                  pageId: pageId, tileX: tx, tileY: ty, zoomBucket: lower));
              if (image != null) break;
            }
            final upper = zoomBucket + delta;
            if (upper <= 6) {
              image = tileCache.resident(TileKey(
                  pageId: pageId, tileX: tx, tileY: ty, zoomBucket: upper));
              if (image != null) break;
            }
          }
        }
        final tileWorld = ui.Rect.fromLTWH(
          tx * kTileSize.toDouble(),
          ty * kTileSize.toDouble(),
          kTileSize.toDouble(),
          kTileSize.toDouble(),
        );

        if (image == null) {
          final fallback = drawVectorTile;
          if (fallback != null) {
            canvas.save();
            canvas.clipRect(tileWorld, doAntiAlias: false);
            fallback(canvas, tileWorld);
            canvas.restore();
          }
          continue;
        }
        canvas.drawImageRect(
          image,
          ui.Rect.fromLTWH(
            0,
            0,
            image.width.toDouble(),
            image.height.toDouble(),
          ),
          tileWorld,
          solidPaint,
        );
      }
    }
  }

  void _drawTextBlocks(Canvas canvas) {
    for (final block in textBlocks) {
      if (block.text.isEmpty) continue;
      final cacheKey =
          'tb|${block.id}|${block.text}|${block.fontFamily}|${block.fontSize}|${block.colorHex}|${block.textAlign}|${block.listType}';
      var painter = _textLayoutCache[cacheKey];
      if (painter == null) {
        final align = switch (block.textAlign) {
          'center' => TextAlign.center,
          'right' => TextAlign.right,
          _ => TextAlign.left,
        };
        final formattedText = switch (block.listType) {
          'bullet' => block.text
              .split('\n')
              .map((l) =>
                  l.trim().isEmpty || l.trimLeft().startsWith('•') ? l : '• $l')
              .join('\n'),
          'checkbox' => block.text
              .split('\n')
              .map((l) => l.trim().isEmpty ||
                      l.trimLeft().startsWith('☐') ||
                      l.trimLeft().startsWith('☑')
                  ? l
                  : '☐ $l')
              .join('\n'),
          _ => block.text,
        };
        painter = TextPainter(
          text: TextSpan(
            text: formattedText,
            style: TextStyle(
              fontFamily: block.fontFamily,
              fontSize: block.fontSize,
              color: _parseBg(block.colorHex),
              height: 1.32,
            ),
          ),
          textAlign: align,
          textDirection: TextDirection.ltr,
        )..layout(maxWidth: 460);
        if (_textLayoutCache.length > 160) {
          _textLayoutCache.clear();
        }
        _textLayoutCache[cacheKey] = painter;
      }
      painter.paint(canvas, ui.Offset(block.x, block.y));
    }
  }

  void _drawStickers(Canvas canvas) {
    for (final sticker in stickers) {
      if (sticker.content.isEmpty) continue;
      final key = 'stk|${sticker.content}|${sticker.size}';
      var painter = _textLayoutCache[key];
      if (painter == null) {
        painter = TextPainter(
          text: TextSpan(
            text: sticker.content,
            style: TextStyle(fontSize: sticker.size),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        if (_textLayoutCache.length > 160) {
          _textLayoutCache.clear();
        }
        _textLayoutCache[key] = painter;
      }
      painter.paint(canvas, ui.Offset(sticker.x, sticker.y));
    }
  }

  void _drawCanvasImages(Canvas canvas) {
    for (final item in images) {
      final dest = ui.Rect.fromLTWH(item.x, item.y, item.width, item.height);
      final center = dest.center;
      canvas.save();
      if (item.rotationRad.abs() > 0.001) {
        canvas.translate(center.dx, center.dy);
        canvas.rotate(item.rotationRad);
        canvas.translate(-center.dx, -center.dy);
      }
      final rrect = RRect.fromRectAndRadius(dest, const Radius.circular(8));
      canvas.drawRRect(
        rrect.shift(const ui.Offset(0, 3)),
        Paint()
          ..color = Color(0x22000000).withValues(alpha: 0.14 * item.opacity)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5),
      );
      final img = decodedImages[item.id];
      if (img != null) {
        canvas.save();
        canvas.clipRRect(rrect);
        canvas.drawImageRect(
          img,
          ui.Rect.fromLTWH(0, 0, img.width.toDouble(), img.height.toDouble()),
          dest,
          Paint()
            ..filterQuality = FilterQuality.medium
            ..color =
                Color.fromRGBO(255, 255, 255, item.opacity.clamp(0.1, 1.0)),
        );
        canvas.restore();
      } else {
        canvas.drawRRect(rrect, Paint()..color = const Color(0xFFE2E8F0));
      }
      if (item.locked) {
        canvas.drawCircle(
          ui.Offset(dest.right - 14, dest.top + 14),
          10,
          Paint()..color = InkwellColors.light.accent.withValues(alpha: 0.85),
        );
      }
      canvas.restore();
    }
  }

  void _drawStickyNotes(Canvas canvas) {
    for (final note in stickyNotes) {
      final rect = ui.Rect.fromLTWH(note.x, note.y, note.width, note.height);
      final rrect = RRect.fromRectAndRadius(rect, const Radius.circular(10));
      canvas.drawRRect(
        rrect.shift(const ui.Offset(0, 4)),
        Paint()
          ..color = const Color(0x260F172A)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6),
      );
      final baseColor = _parseBg(note.colorHex);
      canvas.drawRRect(rrect, Paint()..color = baseColor);
      canvas.drawRRect(
        rrect,
        Paint()
          ..color = Colors.black.withValues(alpha: 0.08)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.0,
      );
      // Subtle folded-corner accent
      final fold = Path()
        ..moveTo(rect.right - 18, rect.bottom)
        ..lineTo(rect.right, rect.bottom - 18)
        ..lineTo(rect.right, rect.bottom)
        ..close();
      canvas.drawPath(
        fold,
        Paint()..color = Colors.black.withValues(alpha: 0.10),
      );
      if (note.text.isNotEmpty) {
        final painter = TextPainter(
          text: TextSpan(
            text: note.text,
            style: const TextStyle(
              fontFamily: 'PatrickHand',
              fontSize: 16,
              color: Color(0xFF1E293B),
              height: 1.25,
            ),
          ),
          textDirection: TextDirection.ltr,
          maxLines: 6,
          ellipsis: '…',
        )..layout(maxWidth: math.max(note.width - 22, 40));
        painter.paint(canvas, ui.Offset(note.x + 11, note.y + 10));
      }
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
        oldDelegate.frameState != frameState ||
        oldDelegate.devicePixelRatio != devicePixelRatio ||
        oldDelegate.backgroundImage != backgroundImage ||
        oldDelegate.pageId != pageId ||
        oldDelegate.cacheRevision != cacheRevision ||
        oldDelegate.showRuler != showRuler ||
        oldDelegate.includeLiveOverlay != includeLiveOverlay;
  }
}

/// Top live overlay painter rendered inside its own [RepaintBoundary] so active
/// strokes, hover cursor rings, laser trails, and lasso draws never repaint the
/// underlying paper, cached stroke tiles, or cached text layout layer.
class CanvasLiveOverlayRenderer extends CustomPainter {
  final CanvasRenderFrameState frameState;
  final double devicePixelRatio;
  final ui.FragmentShader? grainShader;
  final bool showRuler;

  CanvasLiveOverlayRenderer({
    required this.frameState,
    required this.devicePixelRatio,
    this.grainShader,
    this.showRuler = false,
  }) : super(repaint: frameState.liveRevision);

  @override
  void paint(Canvas canvas, Size size) {
    final cameraOffset = frameState.cameraOffset;
    final zoom = frameState.zoom;
    final vertices = frameState.activeVertices;
    final activeIsTilted = frameState.activeIsTilted;
    final activeFilledPath = frameState.activeFilledPath;
    final activeFilledColor = frameState.activeFilledColor;
    final lasso = frameState.lassoPath;
    final selBounds = frameState.selectionBounds;
    final eraser = frameState.eraserCursorWorld;
    final eraserRadius = frameState.eraserRadius;
    final laser = frameState.laserPoint;
    final laserTrail = frameState.laserTrail;
    final hover = frameState.hoverPoint;
    final hoverBrushRadius = frameState.hoverBrushRadius;

    canvas.save();
    canvas.translate(cameraOffset.dx, cameraOffset.dy);
    canvas.scale(zoom);

    if (activeFilledPath != null && activeFilledColor != null) {
      canvas.drawPath(
        activeFilledPath,
        Paint()
          ..color = activeFilledColor.withValues(alpha: 0.24)
          ..style = PaintingStyle.fill,
      );
      canvas.drawPath(
        activeFilledPath,
        Paint()
          ..color = activeFilledColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = hoverBrushRadius * 2.0,
      );
    }

    if (vertices != null || frameState.activeMeshChunks.isNotEmpty) {
      final solidPaint = Paint()..isAntiAlias = true;
      Paint activePaint = solidPaint;
      BlendMode blend = BlendMode.srcOver;
      final shader = grainShader;
      if (activeIsTilted && shader != null) {
        shader
          ..setFloat(0, cameraOffset.dx)
          ..setFloat(1, cameraOffset.dy)
          ..setFloat(2, zoom)
          ..setFloat(3, devicePixelRatio)
          ..setFloat(4, 0.85);
        activePaint = Paint()
          ..isAntiAlias = true
          ..shader = shader;
        blend = BlendMode.modulate;
      }
      for (final chunk in frameState.activeMeshChunks) {
        canvas.drawVertices(chunk, blend, activePaint);
      }
      if (vertices != null) canvas.drawVertices(vertices, blend, activePaint);
    }

    drawOverlays(
      canvas: canvas,
      zoom: zoom,
      lasso: lasso,
      selBounds: selBounds,
      eraser: eraser,
      eraserRadius: eraserRadius,
      laser: laser,
      laserTrail: laserTrail,
      hover: hover,
      hoverBrushRadius: hoverBrushRadius,
    );

    canvas.restore();

    if (showRuler) {
      CanvasRenderer.drawRulerOverlay(
          canvas, size, frameState.rulerCenter, frameState.rulerAngleRad);
    }
  }

  static void drawOverlays({
    required Canvas canvas,
    required double zoom,
    required Path? lasso,
    required ui.Rect? selBounds,
    required ui.Offset? eraser,
    required double eraserRadius,
    required ui.Offset? laser,
    required List<ui.Offset> laserTrail,
    required ui.Offset? hover,
    required double hoverBrushRadius,
  }) {
    if (lasso != null) {
      canvas.drawPath(
        lasso,
        Paint()
          ..color = const Color(0xFF3D5AFE).withValues(alpha: 0.14)
          ..style = PaintingStyle.fill,
      );
      canvas.drawPath(
        lasso,
        Paint()
          ..color = const Color(0xFF3D5AFE)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.8 / zoom,
      );
    }

    if (selBounds != null) {
      canvas.drawRect(
        selBounds,
        Paint()
          ..color = const Color(0xFF3D5AFE).withValues(alpha: 0.08)
          ..style = PaintingStyle.fill,
      );
      canvas.drawRect(
        selBounds,
        Paint()
          ..color = const Color(0xFF3D5AFE)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.0 / zoom,
      );
      final handleR = 4.5 / zoom;
      final handlePaint = Paint()..color = const Color(0xFF3D5AFE);
      for (final corner in [
        selBounds.topLeft,
        selBounds.topRight,
        selBounds.bottomLeft,
        selBounds.bottomRight,
      ]) {
        canvas.drawCircle(corner, handleR, handlePaint);
      }
    }

    if (eraser != null) {
      final fill = Paint()..color = Colors.grey.withValues(alpha: 0.22);
      final ring = Paint()
        ..color = const Color(0xFF3D5AFE)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5 / zoom;
      canvas.drawCircle(eraser, eraserRadius / zoom, fill);
      canvas.drawCircle(eraser, eraserRadius / zoom, ring);
    }

    if (laserTrail.length >= 2) {
      for (int i = 1; i < laserTrail.length; i++) {
        final t = i / laserTrail.length;
        canvas.drawLine(
          laserTrail[i - 1],
          laserTrail[i],
          Paint()
            ..color = const Color(0xFFEF4444).withValues(alpha: t * 0.85)
            ..strokeWidth = (2.5 + t * 4.5) / zoom
            ..strokeCap = StrokeCap.round,
        );
      }
    }

    if (laser != null) {
      canvas.drawCircle(
        laser,
        9.0 / zoom,
        Paint()
          ..color = const Color(0xFFEF4444).withValues(alpha: 0.35)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5),
      );
      canvas.drawCircle(
        laser,
        4.2 / zoom,
        Paint()..color = const Color(0xFFDC2626),
      );
    }

    if (hover != null) {
      final r = math.max(hoverBrushRadius, 2.0);
      canvas.drawCircle(
        hover,
        r,
        Paint()
          ..color = const Color(0xFF3D5AFE).withValues(alpha: 0.14)
          ..style = PaintingStyle.fill,
      );
      canvas.drawCircle(
        hover,
        r,
        Paint()
          ..color = const Color(0xFF3D5AFE).withValues(alpha: 0.72)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2 / zoom,
      );
    }
  }

  @override
  bool shouldRepaint(covariant CanvasLiveOverlayRenderer oldDelegate) {
    return oldDelegate.frameState != frameState ||
        oldDelegate.devicePixelRatio != devicePixelRatio ||
        oldDelegate.grainShader != grainShader ||
        oldDelegate.showRuler != showRuler;
  }
}
