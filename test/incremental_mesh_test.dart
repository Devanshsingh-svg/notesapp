import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:custom_note_app/engine/stroke_tessellator.dart';
import 'package:custom_note_app/models/notebook_models.dart';
import 'package:custom_note_app/perf/inkwell_perf_monitor.dart';
import 'package:flutter_test/flutter_test.dart';

StrokePoint pt(int i, {bool curved = false}) => StrokePoint(
      x: 20 + i * 3.0,
      y: curved ? 40 + math.sin(i / 12) * 15 : 40,
      pressure: 0.7,
      timestamp: i / 120,
    );

void main() {
  test('long strokes seal immutable chunks and process only the bounded tail',
      () {
    final mesh =
        IncrementalLiveMesh(colorHex: '#222222', lineWidth: 3, toolType: 'gel');
    final points = <StrokePoint>[];
    for (var i = 0; i < 2500; i++) {
      points.add(pt(i, curved: true));
      mesh.update(points);
      expect(mesh.tail, isNotNull);
      expect(mesh.lastProcessedSamples, lessThanOrEqualTo(150));
    }
    expect(mesh.frozenChunks.length, greaterThan(30));
    final first = mesh.frozenChunks.first;
    points.add(pt(2500, curved: true));
    mesh.update(points);
    expect(mesh.frozenChunks.first, same(first));
    mesh.reset();
    mesh.update([pt(0)]);
    expect(mesh.frozenChunks, isEmpty);
    expect(mesh.tail, isNotNull);
  });

  test('long-stroke CPU comparison after 2400 samples', () {
    final mesh =
        IncrementalLiveMesh(colorHex: '#222222', lineWidth: 3, toolType: 'gel');
    final points = List.generate(2400, (i) => pt(i, curved: true));
    mesh.update(points);
    final legacy = <double>[], incremental = <double>[];
    final sw = Stopwatch();
    for (var i = 2400; i < 2600; i++) {
      points.add(pt(i, curved: true));
      sw
        ..reset()
        ..start();
      StrokeTessellator.tessellateLiveBuffer(points,
          colorHex: '#222222',
          lineWidth: 3,
          toolType: 'gel',
          appendPredictedPoint: false);
      sw.stop();
      legacy.add(sw.elapsedMicroseconds / 1000.0);
      sw
        ..reset()
        ..start();
      mesh.update(points);
      sw.stop();
      incremental.add(sw.elapsedMicroseconds / 1000.0);
      expect(mesh.lastProcessedSamples, lessThanOrEqualTo(150));
    }
    legacy.sort();
    incremental.sort();
    // ignore: avoid_print
    print(
        'LONG_STROKE_CPU_2400_2600: legacy_p95=${legacy[189].toStringAsFixed(3)}ms incremental_p95=${incremental[189].toStringAsFixed(3)}ms legacy_p99=${legacy[197].toStringAsFixed(3)}ms incremental_p99=${incremental[197].toStringAsFixed(3)}ms');
  });

  test('chunk seam stays continuous and does not double darken translucent ink',
      () async {
    final points = List.generate(160, pt);
    final mesh = IncrementalLiveMesh(
        colorHex: '#0000ff', lineWidth: 12, toolType: 'highlighter_flat');
    mesh.update(points);
    expect(mesh.frozenChunks, isNotEmpty);
    final single = StrokeTessellator.tessellateSingle(Stroke(
      id: 'h',
      points: points,
      colorHex: '#0000ff',
      lineWidth: 12,
      toolType: 'highlighter_flat',
      timestamp: 0,
    ))!;
    Future<List<int>> pixels(List<ui.Vertices> pieces) async {
      final recorder = ui.PictureRecorder();
      final canvas = ui.Canvas(recorder);
      for (final piece in pieces) {
        canvas.drawVertices(piece, ui.BlendMode.srcOver, ui.Paint());
      }
      final picture = recorder.endRecording();
      final image = await picture.toImage(520, 80);
      try {
        final bytes =
            (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
        return [
          for (var x = 208; x <= 216; x++)
            bytes.getUint8((40 * 520 + x) * 4 + 3)
        ];
      } finally {
        image.dispose();
        picture.dispose();
      }
    }

    final full = await pixels([single]);
    final chunked = await pixels([...mesh.frozenChunks, mesh.tail!]);
    expect(chunked, full);
    expect(chunked.every((alpha) => alpha > 0), isTrue);
  });

  test('frame capture never reports zero jank when no frame data exists', () {
    final capture = FrameCapture(refreshHz: 120);
    final empty = capture.summary();
    expect(empty['validFrameData'], isFalse);
    expect(empty['frameCount'], 0);
    expect(empty['stageOverBudgetPercent'], isNull);
    expect((empty['build'] as Map)['p95Ms'], isNull);
    capture.recordFrame(buildMs: 2, rasterMs: 9, totalMs: 14);
    capture.recordFrame(buildMs: 2, rasterMs: 3, totalMs: 9);
    capture.recordMesh(0.7);
    capture.acceptedInkSamples = 10;
    final report = capture.summary();
    expect(report['validFrameData'], isTrue);
    expect(report['stageOverBudgetPercent'], 50);
    expect((report['raster'] as Map)['p95Ms'], 9);
    expect((report['totalSpan'] as Map)['p95Ms'], 14);
    expect(report['acceptedInkSamples'], 10);
  });
}
