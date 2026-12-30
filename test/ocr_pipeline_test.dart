import 'dart:ui';
import 'dart:async';

import 'package:custom_note_app/models/notebook_models.dart';
import 'package:custom_note_app/services/handwriting_ocr_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Stroke makeStroke(String id, double x, double y) => Stroke(
        id: id,
        points: [
          StrokePoint(x: x, y: y, pressure: 0.6, timestamp: 1.0),
          StrokePoint(x: x + 40, y: y + 5, pressure: 0.6, timestamp: 1.1),
        ],
        colorHex: '#111111',
        lineWidth: 3.0,
        toolType: 'gel',
        timestamp: 1.0,
      );

  test('conversion only replaces fully attributed and unchanged strokes', () {
    final a = makeStroke('a', 10, 20);
    final b = makeStroke('b', 20, 20);
    final nearby = makeStroke('diagram', 30, 20);
    final result = OcrPageResult(
      fullText: 'hello',
      strokesBounds: const Rect.fromLTWH(0, 0, 100, 100),
      blocks: const [
        RecognizedHandwritingBlock(
          text: 'hello',
          worldRect: Rect.fromLTWH(0, 0, 100, 100),
          sourceStrokeIds: ['a', 'b'],
        ),
        RecognizedHandwritingBlock(
          text: 'raster',
          worldRect: Rect.fromLTWH(0, 0, 100, 100),
        ),
      ],
    );
    final safe = result.matchingBlocks([a, b], [a, b, nearby]);
    expect(safe.single.sourceStrokeIds, ['a', 'b']);
    expect(result.matchingBlocks([a, b], [a, nearby]), isEmpty);
    expect(
        result.matchingBlocks([a, b], [a, makeStroke('b', 30, 20)]), isEmpty);
  });

  group('OcrSingleFlightScheduler', () {
    test('coalesces concurrent bursts so only first and latest run', () async {
      final scheduler = OcrSingleFlightScheduler<String>();
      final executed = <String>[];
      final gate = Completer<void>();

      final f1 = scheduler.schedule(() async {
        executed.add('r1');
        await gate.future;
        return 'res1';
      });
      final f2 = scheduler.schedule(() async {
        executed.add('r2');
        return 'res2';
      });
      final f3 = scheduler.schedule(() async {
        executed.add('r3');
        return 'res3';
      });

      gate.complete();
      final results = await Future.wait([f1, f2, f3]);

      expect(executed, ['r1', 'r3']);
      expect(results[0], 'res1');
      expect(results[1], isNull); // superseded
      expect(results[2], 'res3');
      expect(scheduler.lastQueueWaitMs, greaterThanOrEqualTo(0));
    });
  });

  group('Bounded region LRU cache', () {
    setUp(() => HandwritingOcrService.instance.clearRegionCache());

    test('hits identical cluster signature and misses when points change', () {
      final ocr = HandwritingOcrService.instance;
      final s1 = makeStroke('a', 10, 20);
      final sig1 = HandwritingOcrService.computeClusterSignature([s1]);
      ocr.cacheRegionResult(sig1, 'Hello');

      expect(ocr.lookupRegionCache(sig1), 'Hello');
      final s2 = makeStroke('a', 120, 20);
      final sig2 = HandwritingOcrService.computeClusterSignature([s2]);
      expect(ocr.lookupRegionCache(sig2), isNull);
    });

    test('trajectory change with same id, count, and bounds misses cache', () {
      final ocr = HandwritingOcrService.instance;
      final sA = Stroke(
        id: 'same_id',
        points: [
          StrokePoint(x: 0, y: 0, pressure: 0.5, timestamp: 1.0),
          StrokePoint(x: 20, y: 5, pressure: 0.5, timestamp: 1.1),
          StrokePoint(x: 40, y: 40, pressure: 0.5, timestamp: 1.2),
        ],
        colorHex: '#111111',
        lineWidth: 2.0,
        toolType: 'gel',
        timestamp: 1.0,
      );
      final sB = Stroke(
        id: 'same_id',
        points: [
          StrokePoint(x: 0, y: 0, pressure: 0.5, timestamp: 1.0),
          StrokePoint(x: 10, y: 35, pressure: 0.5, timestamp: 1.1),
          StrokePoint(x: 40, y: 40, pressure: 0.5, timestamp: 1.2),
        ],
        colorHex: '#111111',
        lineWidth: 2.0,
        toolType: 'gel',
        timestamp: 1.0,
      );
      final sigA = HandwritingOcrService.computeClusterSignature([sA]);
      final sigB = HandwritingOcrService.computeClusterSignature([sB]);
      expect(sigA, isNot(sigB));
      ocr.cacheRegionResult(sigA, 'A');
      expect(ocr.lookupRegionCache(sigB), isNull);
    });

    test('evicts least-recently-used entries beyond maxRegionCacheEntries', () {
      final ocr = HandwritingOcrService.instance;
      final cap = HandwritingOcrService.maxRegionCacheEntries;
      for (var i = 0; i < cap + 10; i++) {
        ocr.cacheRegionResult('sig_$i', 'val_$i');
      }
      expect(ocr.regionCacheLength, cap);
      expect(ocr.lookupRegionCache('sig_0'), isNull);
      expect(ocr.lookupRegionCache('sig_${cap + 9}'), 'val_${cap + 9}');
    });
  });

  group('CER / WER metrics', () {
    test('computes exact character and word error rates', () {
      expect(
        HandwritingOcrService.computeCharacterErrorRate('Hello', 'Hello'),
        0.0,
      );
      expect(
        HandwritingOcrService.computeCharacterErrorRate('cat', 'bat'),
        closeTo(1 / 3, 1e-6),
      );
      expect(
        HandwritingOcrService.computeWordErrorRate(
          'H2O is water',
          'H2O was water',
        ),
        closeTo(1 / 3, 1e-6),
      );
      expect(HandwritingOcrService.computeWordErrorRate('', ''), 0.0);
    });
  });

  group('OcrRequestToken & audioRecordingId', () {
    test('token equality distinguishes page and revision', () {
      const a = OcrRequestToken(pageId: 'p1', revision: 1);
      const b = OcrRequestToken(pageId: 'p1', revision: 1);
      const c = OcrRequestToken(pageId: 'p1', revision: 2);
      const d = OcrRequestToken(pageId: 'p2', revision: 1);
      expect(a, b);
      expect(a, isNot(c));
      expect(a, isNot(d));
    });

    test('Stroke preserves audioRecordingId through json and transforms', () {
      final stroke = Stroke(
        id: 'st_audio',
        points: [StrokePoint(x: 10, y: 20, pressure: 0.6, timestamp: 1.0)],
        colorHex: '#000000',
        lineWidth: 2.0,
        toolType: 'gel',
        timestamp: 1.0,
        audioOffsetMs: 4200,
        audioRecordingId: 'aud_99',
      );
      final restored = Stroke.fromJson(stroke.toJson());
      expect(restored.audioRecordingId, 'aud_99');
      expect(restored.audioOffsetMs, 4200);
      expect(stroke.cloneWithNewId('st2').audioRecordingId, 'aud_99');
      expect(stroke.translated(const Offset(5, 5)).audioRecordingId, 'aud_99');
    });
  });
}
