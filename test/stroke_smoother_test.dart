import 'package:custom_note_app/engine/stroke_smoother.dart';
import 'package:custom_note_app/models/notebook_models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('StrokeSmoother.beautifyPoints', () {
    test('returns short strokes unchanged', () {
      const pts = [
        StrokePoint(x: 0, y: 0, pressure: 1.0, timestamp: 0.0),
        StrokePoint(x: 10, y: 10, pressure: 1.0, timestamp: 0.1),
      ];
      expect(StrokeSmoother.beautifyPoints(pts).length, 2);
    });

    test('reduces high-frequency jitter and preserves endpoints with taper', () {
      final noisy = <StrokePoint>[
        for (int i = 0; i < 16; i++)
          StrokePoint(
            x: i * 8.0,
            y: (i.isEven ? 10.0 : 16.0),
            pressure: 1.0,
            timestamp: i * 0.02,
          ),
      ];

      final result = StrokeSmoother.beautifyPoints(noisy);
      expect(result.length, greaterThan(noisy.length));
      expect(result.first.x, closeTo(noisy.first.x, 0.01));
      expect(result.first.y, closeTo(noisy.first.y, 0.01));
      expect(result.last.x, closeTo(noisy.last.x, 0.01));
      expect(result.last.y, closeTo(noisy.last.y, 0.01));

      // Calligraphic entry/exit taper should be lighter than the stroke middle.
      final midPressure = result[result.length ~/ 2].pressure;
      expect(result.first.pressure, lessThan(midPressure));
      expect(result.last.pressure, lessThan(midPressure));
    });

    test('beautifyStroke preserves stroke metadata', () {
      final stroke = Stroke(
        id: 's_1',
        colorHex: '#2563EB',
        lineWidth: 3.5,
        toolType: 'pen',
        timestamp: 123456,
        points: [
          for (int i = 0; i < 10; i++)
            StrokePoint(
              x: i * 10.0,
              y: i * 4.0 + (i.isOdd ? 4.0 : 0.0),
              pressure: 1.0,
              timestamp: i * 0.01,
            ),
        ],
      );

      final refined = StrokeSmoother.beautifyStroke(stroke);
      expect(refined.id, stroke.id);
      expect(refined.colorHex, stroke.colorHex);
      expect(refined.lineWidth, stroke.lineWidth);
      expect(refined.toolType, stroke.toolType);
      expect(refined.timestamp, stroke.timestamp);
    });
  });
}
