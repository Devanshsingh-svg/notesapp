import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:custom_note_app/canvas/canvas_renderer.dart';
import 'package:custom_note_app/canvas/stroke_tile_cache.dart';
import 'package:custom_note_app/engine/stroke_tessellator.dart';
import 'package:custom_note_app/models/notebook_models.dart';
import 'package:custom_note_app/motion/inkwell_motion.dart';
import 'package:custom_note_app/perf/inkwell_perf_monitor.dart';
import 'package:custom_note_app/widgets/perf_overlay.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Inkwell Performance Budgets', () {
    test('Legacy full live mesh CPU baseline remains under synthetic budget',
        () {
      final pts = <StrokePoint>[];
      final sampleTimesMs = <double>[];
      final incrementalTimesMs = <double>[];
      final incremental = IncrementalLiveMesh(
        colorHex: '#3D5AFE',
        lineWidth: 3.0,
        toolType: 'gel',
      );
      final sw = Stopwatch();

      for (int i = 0; i < 600; i++) {
        pts.add(StrokePoint(
          x: 20.0 + (i % 120) * 6.0,
          y: 80.0 + math.sin(i * 0.14) * 35.0 + (i ~/ 120) * 55.0,
          pressure: 0.45 + 0.45 * math.sin(i * 0.1).abs(),
          timestamp: i / 120.0,
        ));
        sw
          ..reset()
          ..start();
        final verts = StrokeTessellator.tessellateLiveBuffer(
          pts,
          colorHex: '#3D5AFE',
          lineWidth: 3.0,
          toolType: 'gel',
          appendPredictedPoint: false,
        );
        sw.stop();
        expect(verts, isNotNull);
        sampleTimesMs.add(sw.elapsedMicroseconds / 1000.0);
        sw
          ..reset()
          ..start();
        incremental.update(pts);
        sw.stop();
        expect(incremental.tail, isNotNull);
        incrementalTimesMs.add(sw.elapsedMicroseconds / 1000.0);
      }

      sampleTimesMs.sort();
      final p50 = sampleTimesMs[(sampleTimesMs.length * 0.50).floor()];
      final p95 = sampleTimesMs[(sampleTimesMs.length * 0.95).floor()];
      final p99 = sampleTimesMs[(sampleTimesMs.length * 0.99).floor()];

      // ignore: avoid_print
      print(
          'BENCHMARK_600PT: p50=${p50.toStringAsFixed(3)}ms p95=${p95.toStringAsFixed(3)}ms p99=${p99.toStringAsFixed(3)}ms');

      incrementalTimesMs.sort();
      final i50 = incrementalTimesMs[(incrementalTimesMs.length * .50).floor()];
      final i95 = incrementalTimesMs[(incrementalTimesMs.length * .95).floor()];
      final i99 = incrementalTimesMs[(incrementalTimesMs.length * .99).floor()];
      // ignore: avoid_print
      print(
          'BENCHMARK_INCREMENTAL_600PT: p50=${i50.toStringAsFixed(3)}ms p95=${i95.toStringAsFixed(3)}ms p99=${i99.toStringAsFixed(3)}ms');
      expect(i95, lessThan(8.0));
      expect(p50, lessThan(4.0));
      expect(p95, lessThan(8.0));
    });

    test('StrokeTileCache enforces 64-tile LRU cap with zero unbounded growth',
        () async {
      final cache = StrokeTileCache(
        maxTiles: 64,
        rasterize: (key) async {
          final recorder = ui.PictureRecorder();
          final c = Canvas(recorder);
          c.drawRect(
              const Rect.fromLTWH(0, 0, 8, 8), Paint()..color = Colors.white);
          return recorder.endRecording().toImage(8, 8);
        },
      );

      for (int i = 0; i < 100; i++) {
        await cache.getTile(TileKey(
          pageId: 'page_mem_test',
          tileX: i % 10,
          tileY: i ~/ 10,
          zoomBucket: 4,
        ));
      }

      expect(cache.tileCount, lessThanOrEqualTo(64));
      cache.disposeAll();
      expect(cache.tileCount, 0);
      expect(cache.bytesUsed, 0);
    });

    test('negative coordinates map to the tile containing the point', () {
      expect(StrokeTileCache.tileCoord(-0.1), -1);
      expect(StrokeTileCache.tileCoord(-512.1), -2);
      expect(StrokeTileCache.tileCoord(0), 0);
    });

    test('invalidated raster cannot resurrect an erased or disposed tile',
        () async {
      final renders = <Completer<ui.Image>>[];
      final cache = StrokeTileCache(rasterize: (_) {
        final render = Completer<ui.Image>();
        renders.add(render);
        return render.future;
      });
      const key = TileKey(pageId: 'p', tileX: 0, tileY: 0, zoomBucket: 4);
      Future<ui.Image> makeImage() async {
        final recorder = ui.PictureRecorder();
        Canvas(recorder).drawRect(const Rect.fromLTWH(0, 0, 8, 8), Paint());
        final picture = recorder.endRecording();
        try {
          return await picture.toImage(8, 8);
        } finally {
          picture.dispose();
        }
      }

      final stale = cache.getTile(key);
      cache.markDirty('p', const Rect.fromLTWH(1, 1, 10, 10));
      final fresh = cache.getTile(key);
      renders[1].complete(await makeImage());
      final freshImage = await fresh;
      renders[0].complete(await makeImage());
      expect(await stale, isNull);
      expect(cache.resident(key), same(freshImage));
      cache.markDirty('p', const Rect.fromLTWH(1, 1, 10, 10));
      final afterDispose = cache.getTile(key);
      cache.disposePage('p');
      renders[2].complete(await makeImage());
      expect(await afterDispose, isNull);
      expect(cache.tileCount, 0);
      expect(cache.bytesUsed, 0);
    });

    test(
        'CanvasRenderFrameState isolates live ink updates from committed canvas',
        () {
      final frameState = CanvasRenderFrameState();
      final committedBefore = frameState.committedRevision.value;
      final liveBefore = frameState.liveRevision.value;

      frameState.notifyLiveOnly();
      expect(frameState.liveRevision.value, liveBefore + 1);
      expect(frameState.committedRevision.value, committedBefore);

      frameState.notifyFrame();
      expect(frameState.liveRevision.value, liveBefore + 2);
      expect(frameState.committedRevision.value, committedBefore + 1);
      frameState.dispose();
    });
  });

  group('Inkwell Motion & Perf Overlay', () {
    testWidgets('InkwellMotionPrefs respects reduced motion setting',
        (tester) async {
      late InkwellMotionPrefs prefs;
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: Builder(
            builder: (ctx) {
              prefs = InkwellMotionPrefs.of(ctx);
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      expect(prefs.reducedMotion, isTrue);
      expect(
          prefs.duration(InkwellDurations.slow), InkwellDurations.reducedFade);
    });

    testWidgets(
        'InkwellPerfOverlay toggles visibility and runs 240-pt bench cleanly',
        (tester) async {
      InkwellPerfMonitor.instance.overlayVisible.value = true;
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Stack(
              children: [
                InkwellPerfOverlay(),
              ],
            ),
          ),
        ),
      );

      expect(find.text('INKWELL PERF HUD'), findsOneWidget);
      await tester.tap(find.text('Run 240-pt Bench'));
      await tester.pump();
      expect(find.textContaining('240-pt live bench'), findsOneWidget);
      InkwellPerfMonitor.instance.overlayVisible.value = false;
    });
  });
}
