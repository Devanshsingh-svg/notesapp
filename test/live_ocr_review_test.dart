import 'dart:async';

import 'package:custom_note_app/engine/input_controller.dart';
import 'package:custom_note_app/models/notebook_models.dart';
import 'package:custom_note_app/services/handwriting_ocr_service.dart';
import 'package:custom_note_app/services/live_ocr_review.dart';
import 'package:custom_note_app/widgets/infinite_note_canvas.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

NotePage page(String id) => NotePage(
      id: id,
      pageIndex: 0,
      paperConfig: const PaperConfig(),
      strokes: [],
    );

OcrPageResult resultFor(List<Stroke> strokes) => OcrPageResult(
      fullText: 'hello',
      strokesBounds: strokes.first.bounds,
      usedDigitalInk: true,
      blocks: [
        RecognizedHandwritingBlock(
          text: 'hello',
          worldRect: strokes.first.bounds,
          sourceStrokeIds: strokes.map((stroke) => stroke.id).toList(),
        ),
      ],
    );

Widget canvas(GlobalKey<InfiniteNoteCanvasState> key, NotePage note,
        LiveOcrRecognizer recognize) =>
    MaterialApp(
      home: Scaffold(
          body: InfiniteNoteCanvas(
        key: key,
        page: note,
        toolMode: CanvasToolMode.pen,
        selectedColorHex: '#222222',
        lineWidth: 3,
        inputMode: DrawingInputMode.universalStylus,
        simulatedTiltDegrees: 90,
        autoConvertToFont: true,
        liveOcrRecognizer: recognize,
        onHistoryChanged: () {},
      )),
    );

Future<void> draw(WidgetTester tester) async {
  await tester.dragFrom(const Offset(200, 200), const Offset(100, 60));
  await tester.pump(const Duration(milliseconds: 600));
  await tester.pump();
}

void main() {
  test('cold live OCR skips native recognition and raster fallback', () async {
    final service = HandwritingOcrService.instance;
    service.digitalInkReady.value = false;
    final result = await service.recognizeIncrementalProvisional(
      token: const OcrRequestToken(pageId: 'cold', revision: 1),
      strokesSnapshot: const [],
    );
    expect(result, isNull);
  });

  testWidgets('live result leaves ink intact until edited text is applied',
      (tester) async {
    final key = GlobalKey<InfiniteNoteCanvasState>();
    final note = page('review');
    await tester.pumpWidget(
        canvas(key, note, (_, strokes, __, ___) async => resultFor(strokes)));
    await draw(tester);
    expect(note.strokes, hasLength(1));
    expect(note.textBlocks, isEmpty);
    expect(find.text('hello'), findsOneWidget);
    await tester.tap(find.text('Review'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), 'corrected');
    await tester.tap(find.text('Apply text'));
    await tester.pumpAndSettle();
    expect(note.strokes, hasLength(1));
    expect(note.textBlocks.single.text, 'corrected');
    key.currentState!.undo();
    await tester.pump();
    expect(note.textBlocks, isEmpty);
    expect(note.strokes, hasLength(1));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
      'explicit replacement removes only the reviewed source and is undoable',
      (tester) async {
    final key = GlobalKey<InfiniteNoteCanvasState>();
    final note = page('replacement');
    final other = Stroke(
      id: 'unrelated',
      points: [const StrokePoint(x: 500, y: 400, pressure: 0.6, timestamp: 0)],
      colorHex: '#222222',
      lineWidth: 3,
      toolType: 'gel',
      timestamp: 0,
    );
    note.strokes.add(other);
    await tester.pumpWidget(
        canvas(key, note, (_, strokes, __, ___) async => resultFor(strokes)));
    await draw(tester);
    expect(note.strokes, hasLength(2));
    await tester.tap(find.text('Review'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Replace recognized ink'));
    await tester.pump();
    await tester.tap(find.text('Apply text'));
    await tester.pumpAndSettle();
    expect(note.strokes.single, same(other));
    expect(note.textBlocks.single.text, 'hello');
    key.currentState!.undo();
    await tester.pump();
    expect(note.strokes, hasLength(2));
    expect(note.textBlocks, isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
      'recognition completing after a page switch cannot display or edit',
      (tester) async {
    final key = GlobalKey<InfiniteNoteCanvasState>();
    final first = page('first');
    final second = page('second');
    final pending = Completer<OcrPageResult?>();
    List<Stroke>? snapshot;
    Future<OcrPageResult?> recognize(
        OcrRequestToken _, List<Stroke> strokes, double __, String? ___) {
      snapshot = strokes;
      return pending.future;
    }

    await tester.pumpWidget(canvas(key, first, recognize));
    await draw(tester);
    expect(snapshot, isNotNull);
    await tester.pumpWidget(canvas(key, second, recognize));
    pending.complete(resultFor(snapshot!));
    await tester.pump();
    expect(find.text('Review'), findsNothing);
    expect(first.strokes, hasLength(1));
    expect(first.textBlocks, isEmpty);
    expect(second.strokes, isEmpty);
    expect(second.textBlocks, isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  test('replacement is disabled for missing or stale ink, or raster results',
      () {
    final note = page('stale');
    final stroke = Stroke(
      id: 's',
      points: [const StrokePoint(x: 20, y: 20, pressure: 0.6, timestamp: 0)],
      colorHex: '#222222',
      lineWidth: 3,
      toolType: 'gel',
      timestamp: 0,
    );
    note.strokes.add(stroke);
    final draft = LiveOcrDraft(
        pageId: note.id, snapshot: [stroke], result: resultFor([stroke]));
    expect(draft.replacementIds(note), {'s'});
    final raster = LiveOcrDraft(
        pageId: note.id,
        snapshot: [stroke],
        result: const OcrPageResult(
            fullText: 'hello',
            strokesBounds: Rect.zero,
            blocks: [
              RecognizedHandwritingBlock(text: 'hello', worldRect: Rect.zero)
            ]));
    expect(raster.replacementIds(note), isEmpty);
    note.strokes.clear();
    expect(draft.replacementIds(note), isEmpty);
  });
}
