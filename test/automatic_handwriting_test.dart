import 'dart:async';

import 'package:custom_note_app/engine/input_controller.dart';
import 'package:custom_note_app/models/notebook_models.dart';
import 'package:custom_note_app/services/handwriting_ocr_service.dart';
import 'package:custom_note_app/widgets/infinite_note_canvas.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

NotePage page() => NotePage(
    id: 'auto', pageIndex: 0, paperConfig: const PaperConfig(), strokes: []);

OcrPageResult result(List<Stroke> strokes, {bool attributed = true}) =>
    OcrPageResult(
        fullText: 'hello',
        usedDigitalInk: true,
        strokesBounds: strokes.first.bounds,
        blocks: [
          RecognizedHandwritingBlock(
              text: 'hello',
              worldRect: strokes.first.bounds,
              sourceStrokeIds:
                  attributed ? strokes.map((s) => s.id).toList() : const [])
        ]);

Widget canvas(GlobalKey<InfiniteNoteCanvasState> key, NotePage note,
        LiveOcrRecognizer recognize,
        {bool enabled = true}) =>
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
      autoConvertToFont: enabled,
      liveOcrRecognizer: recognize,
      onHistoryChanged: () {},
    )));

Future<void> stroke(WidgetTester tester, Offset start) async {
  final pen = await tester.startGesture(start);
  await pen.moveBy(const Offset(60, 15));
  await pen.moveBy(const Offset(40, 15));
  await pen.up();
}

void main() {
  testWidgets('recognized ink changes automatically and undo restores it',
      (tester) async {
    final key = GlobalKey<InfiniteNoteCanvasState>();
    final note = page();
    await tester
        .pumpWidget(canvas(key, note, (_, s, __, ___) async => result(s)));
    await stroke(tester, const Offset(150, 200));
    expect(note.strokes, hasLength(1));
    final original = note.strokes.single;
    await tester.pump(const Duration(milliseconds: 900));
    await tester.pump();
    expect(note.strokes, isEmpty);
    expect(note.textBlocks.single.text, 'hello');
    expect(find.text('Review'), findsNothing);
    key.currentState!.undo();
    await tester.pump();
    expect(note.strokes.single, same(original));
    expect(note.textBlocks, isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('unattributed recognition never deletes source ink',
      (tester) async {
    final key = GlobalKey<InfiniteNoteCanvasState>();
    final note = page();
    await tester.pumpWidget(canvas(
        key, note, (_, s, __, ___) async => result(s, attributed: false)));
    await stroke(tester, const Offset(150, 200));
    await tester.pump(const Duration(milliseconds: 900));
    await tester.pump();
    expect(note.strokes, hasLength(1));
    expect(note.textBlocks, isEmpty);
    expect(find.text('Review'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('ongoing writing is included before conversion', (tester) async {
    final key = GlobalKey<InfiniteNoteCanvasState>();
    final note = page();
    final pending = Completer<OcrPageResult?>();
    List<Stroke>? first;
    var calls = 0;
    await tester.pumpWidget(canvas(key, note, (_, s, __, ___) {
      calls++;
      if (calls == 1) {
        first = s;
        return pending.future;
      }
      return Future.value(result(s));
    }));
    await stroke(tester, const Offset(150, 200));
    await tester.pump(const Duration(milliseconds: 900));
    expect(first, hasLength(1));
    final pen = await tester.startGesture(const Offset(250, 200));
    await pen.moveBy(const Offset(25, 20));
    pending.complete(result(first!));
    await tester.pump();
    expect(note.strokes, hasLength(1));
    expect(note.textBlocks, isEmpty);
    await pen.moveBy(const Offset(20, 15));
    await pen.up();
    await tester.pump(const Duration(milliseconds: 900));
    await tester.pump();
    expect(calls, 2);
    expect(note.strokes, isEmpty);
    expect(note.textBlocks.single.text, 'hello');
    key.currentState!.undo();
    await tester.pump();
    expect(note.strokes, hasLength(2));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('disabling automatic mode discards an in-flight result',
      (tester) async {
    final key = GlobalKey<InfiniteNoteCanvasState>();
    final note = page();
    final pending = Completer<OcrPageResult?>();
    List<Stroke>? captured;
    Future<OcrPageResult?> recognize(
        OcrRequestToken _, List<Stroke> s, double __, String? ___) {
      captured = s;
      return pending.future;
    }

    await tester.pumpWidget(canvas(key, note, recognize));
    await stroke(tester, const Offset(150, 200));
    await tester.pump(const Duration(milliseconds: 900));
    await tester.pumpWidget(canvas(key, note, recognize, enabled: false));
    pending.complete(result(captured!));
    await tester.pump();
    expect(note.strokes, hasLength(1));
    expect(note.textBlocks, isEmpty);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets('failed recognition keeps ink and lets the user retry',
      (tester) async {
    final key = GlobalKey<InfiniteNoteCanvasState>();
    final note = page();
    var calls = 0;
    await tester.pumpWidget(canvas(key, note, (_, s, __, ___) async {
      calls++;
      if (calls == 1) return null;
      return result(s);
    }));
    await stroke(tester, const Offset(150, 200));
    await tester.pump(const Duration(milliseconds: 900));
    await tester.pump();
    expect(note.strokes, hasLength(1));
    expect(note.textBlocks, isEmpty);
    expect(find.text('Retry'), findsOneWidget);
    await tester.tap(find.text('Retry'));
    await tester.pump(const Duration(milliseconds: 900));
    await tester.pump();
    expect(calls, 2);
    expect(note.strokes, isEmpty);
    expect(note.textBlocks.single.text, 'hello');
    await tester.pumpWidget(const SizedBox());
  });
}
