import 'dart:ui' as ui;
import 'package:flutter_test/flutter_test.dart';

import '../lib/canvas/stroke_spatial_index.dart';
import '../lib/models/notebook_models.dart';

Stroke _makeStroke(String id, double x, double y, {double lineWidth = 4.0}) {
  return Stroke(
    id: id,
    points: [
      StrokePoint(x: x, y: y, pressure: 1.0, timestamp: 0.0),
      StrokePoint(x: x + 10, y: y + 10, pressure: 1.0, timestamp: 1.0),
    ],
    colorHex: '#000000',
    lineWidth: lineWidth,
    toolType: 'pen',
    timestamp: 0.0,
  );
}

void main() {
  group('StrokeSpatialIndex', () {
    late StrokeSpatialIndex index;

    setUp(() {
      index = StrokeSpatialIndex();
    });

    test('insert then queryRect returns overlapping strokes', () {
      final s1 = _makeStroke('s1', 100, 100);
      final s2 = _makeStroke('s2', 300, 300);
      final s3 = _makeStroke('s3', 100, 150);

      index.insert(s1);
      index.insert(s2);
      index.insert(s3);

      // Query a region covering s1 and s3 but not s2
      final hits = index.queryRect(ui.Rect.fromLTWH(50, 50, 200, 200));
      expect(hits, contains('s1'));
      expect(hits, contains('s3'));
      expect(hits, isNot(contains('s2')));
    });

    test('queryRect returns empty when no strokes overlap', () {
      index.insert(_makeStroke('s1', 100, 100));
      final hits = index.queryRect(ui.Rect.fromLTWH(500, 500, 100, 100));
      expect(hits, isEmpty);
    });

    test('hitTestCircle finds stroke with point within radius', () {
      final s = _makeStroke('s1', 100, 100);
      index.insert(s);

      // Center exactly on a point
      final hits = index.hitTestCircle(ui.Offset(100, 100), 5.0);
      expect(hits, contains('s1'));
    });

    test('hitTestCircle misses when no point within radius', () {
      final s = _makeStroke('s1', 100, 100);
      index.insert(s);

      final hits = index.hitTestCircle(ui.Offset(500, 500), 10.0);
      expect(hits, isEmpty);
    });

    test('remove takes stroke out of index', () {
      final s = _makeStroke('s1', 100, 100);
      index.insert(s);
      index.remove('s1');

      final hits = index.queryRect(ui.Rect.fromLTWH(50, 50, 200, 200));
      expect(hits, isEmpty);
      expect(index.strokeCount, 0);
    });

    test('reinsert updates indexed stroke', () {
      final s1 = _makeStroke('s1', 100, 100);
      index.insert(s1);

      // Move the stroke far away and reinsert
      final s1moved = Stroke(
        id: 's1',
        points: [
          StrokePoint(x: 900, y: 900, pressure: 1.0, timestamp: 0.0),
          StrokePoint(x: 910, y: 910, pressure: 1.0, timestamp: 1.0),
        ],
        colorHex: '#000000',
        lineWidth: 4.0,
        toolType: 'pen',
        timestamp: 0.0,
      );
      index.reinsert(s1moved);

      // Old location should be empty
      expect(index.queryRect(ui.Rect.fromLTWH(50, 50, 200, 200)), isEmpty);
      // New location should have it
      expect(
        index.queryRect(ui.Rect.fromLTWH(850, 850, 200, 200)),
        contains('s1'),
      );
    });

    test('clear removes all strokes', () {
      index.insert(_makeStroke('s1', 100, 100));
      index.insert(_makeStroke('s2', 200, 200));
      index.clear();
      expect(index.strokeCount, 0);
      expect(index.occupiedCellCount, 0);
      expect(index.queryRect(ui.Rect.fromLTWH(0, 0, 1000, 1000)), isEmpty);
    });

    test('strokeCount reflects inserted strokes', () {
      expect(index.strokeCount, 0);
      index.insert(_makeStroke('s1', 100, 100));
      expect(index.strokeCount, 1);
      index.insert(_makeStroke('s2', 200, 200));
      expect(index.strokeCount, 2);
      index.remove('s1');
      expect(index.strokeCount, 1);
    });

    test('expanded AABB catches near-miss strokes', () {
      // A stroke whose actual bounds don't overlap the query rect but whose
      // expanded bounds (lineWidth * 2 padding) do.
      final s = _makeStroke('s1', 100, 100, lineWidth: 20.0);
      index.insert(s);

      // Query rect just outside the stroke's actual bounds but within the
      // expanded padding should still find it.
      final hits = index.queryRect(ui.Rect.fromLTWH(145, 145, 10, 10));
      // The stroke spans roughly [96, 96] to [114, 114] with lineWidth=4 pad
      // With lineWidth=20, pad=40, so expanded is [56, 56] to [154, 154]
      expect(hits, contains('s1'));
    });
  });
}
