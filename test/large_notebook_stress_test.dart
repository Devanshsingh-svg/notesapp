import 'dart:convert';
import 'dart:ui';

import 'package:custom_note_app/canvas/stroke_spatial_index.dart';
import 'package:custom_note_app/models/notebook_models.dart';
import 'package:custom_note_app/services/handwriting_ocr_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Notebook buildSyntheticNotebook(int pageCount, {int strokesPerPage = 12}) {
    final now = DateTime(2026, 12, 30);
    return Notebook(
      id: 'stress_$pageCount',
      title: 'Stress Test $pageCount pages',
      creationDate: now,
      modificationDate: now,
      pages: List.generate(pageCount, (pi) {
        return NotePage(
          id: 'p_$pi',
          pageIndex: pi,
          paperConfig: const PaperConfig(),
          searchableText: 'page $pi cell-biology (DNA)',
          stickyNotes: [
            StickyNoteItem(id: 'sn_$pi', text: 'Note $pi', x: 20, y: 20),
          ],
          strokes: List.generate(strokesPerPage, (si) {
            final x = (si % 4) * 140.0 + 40;
            final y = (si ~/ 4) * 80.0 + 100;
            return Stroke(
              id: 's_${pi}_$si',
              points: List.generate(
                10,
                (k) => StrokePoint(
                  x: x + k * 8.0,
                  y: y + (k.isEven ? 0 : 4.0),
                  pressure: 0.6,
                  timestamp: pi * 100.0 + si + k * 0.01,
                ),
              ),
              colorHex: '#1F2937',
              lineWidth: 2.5,
              toolType: 'gel',
              timestamp: pi * 100.0 + si,
            );
          }),
        );
      }),
    );
  }

  for (final count in [100, 500]) {
    test('handles $count-page notebook model, spatial index, and OCR cache', () {
      final buildSw = Stopwatch()..start();
      final nb = buildSyntheticNotebook(count);
      buildSw.stop();

      final jsonSw = Stopwatch()..start();
      final encoded = jsonEncode(nb.toJson());
      final decoded =
          Notebook.fromJson(jsonDecode(encoded) as Map<String, dynamic>);
      jsonSw.stop();

      expect(decoded.pages.length, count);

      final idxSw = Stopwatch()..start();
      final index = StrokeSpatialIndex();
      for (final s in decoded.pages.last.strokes) {
        index.insert(s);
      }
      final hits = index.queryRect(const Rect.fromLTWH(0, 0, 500, 500));
      idxSw.stop();
      expect(hits, isNotEmpty);

      final ocr = HandwritingOcrService.instance..clearRegionCache();
      final cacheSw = Stopwatch()..start();
      for (var i = 0; i < count; i++) {
        final sig = HandwritingOcrService.computeClusterSignature(
          decoded.pages[i].strokes,
        );
        ocr.cacheRegionResult(sig, 'page $i');
      }
      cacheSw.stop();
      expect(
        ocr.regionCacheLength,
        lessThanOrEqualTo(HandwritingOcrService.maxRegionCacheEntries),
      );

      // Print measured host timings (not physical device latency).
      // ignore: avoid_print
      print(
        'STRESS_${count}P: build=${buildSw.elapsedMilliseconds}ms '
        'jsonBytes=${encoded.length} jsonRT=${jsonSw.elapsedMilliseconds}ms '
        'spatialIdx=${idxSw.elapsedMicroseconds / 1000.0}ms '
        'ocrCache=${cacheSw.elapsedMilliseconds}ms '
        'ocrCacheEntries=${ocr.regionCacheLength}',
      );
    });
  }
}
