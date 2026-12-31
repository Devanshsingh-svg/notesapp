import 'dart:ui' as ui;

import 'package:custom_note_app/canvas/canvas_renderer.dart';
import 'package:custom_note_app/canvas/stroke_tile_cache.dart';
import 'package:custom_note_app/models/notebook_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('missing and dirty raster tiles draw current authoritative vectors',
      () async {
    final frame = CanvasRenderFrameState();
    final cache = StrokeTileCache(rasterize: (_) async {
      final recorder = ui.PictureRecorder();
      Canvas(recorder).drawRect(const Rect.fromLTWH(0, 0, 8, 8), Paint());
      final picture = recorder.endRecording();
      try {
        return await picture.toImage(8, 8);
      } finally {
        picture.dispose();
      }
    });
    const key = TileKey(pageId: 'page', tileX: 0, tileY: 0, zoomBucket: 4);
    var vectorPaints = 0;
    final painter = CanvasRenderer(
      paperConfig: const PaperConfig(),
      frameState: frame,
      devicePixelRatio: 1,
      tileCache: cache,
      pageId: 'page',
      cacheRevision: 0,
      drawVectorTile: (canvas, rect) {
        vectorPaints++;
        canvas.drawRect(
            const Rect.fromLTWH(20, 20, 30, 5), Paint()..color = Colors.black);
      },
    );
    void draw() {
      final recorder = ui.PictureRecorder();
      painter.paint(Canvas(recorder), const Size(200, 200));
      recorder.endRecording().dispose();
    }

    draw();
    expect(vectorPaints, 1,
        reason: 'freshly committed ink must appear before its raster');
    await cache.getTile(key);
    draw();
    expect(vectorPaints, 1, reason: 'clean raster avoids double painting');
    cache.markDirty('page', const Rect.fromLTWH(20, 20, 30, 5));
    draw();
    expect(vectorPaints, 2,
        reason: 'dirty tiles must render current ink, not turn blank');
    cache.disposeAll();
    frame.dispose();
  });
}
