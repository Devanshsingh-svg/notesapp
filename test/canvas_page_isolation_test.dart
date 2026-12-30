import 'package:custom_note_app/engine/input_controller.dart';
import 'package:custom_note_app/models/notebook_models.dart';
import 'package:custom_note_app/widgets/infinite_note_canvas.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  NotePage page(String id) => NotePage(
        id: id,
        pageIndex: 0,
        paperConfig: const PaperConfig(),
        strokes: [],
      );

  Widget canvas(GlobalKey<InfiniteNoteCanvasState> key, NotePage page,
          DrawingInputMode mode) =>
      MaterialApp(
        home: Scaffold(
          body: InfiniteNoteCanvas(
            key: key,
            page: page,
            toolMode: CanvasToolMode.pen,
            selectedColorHex: '#222222',
            lineWidth: 3,
            inputMode: mode,
            simulatedTiltDegrees: 90,
            onHistoryChanged: () {},
          ),
        ),
      );

  testWidgets('precision eraser can erase surviving split fragments and undo',
      (tester) async {
    final key = GlobalKey<InfiniteNoteCanvasState>();
    final note = page('precision-erase');
    note.strokes.add(Stroke(
      id: 'original',
      points: List.generate(
          9,
          (i) => StrokePoint(
                x: 120.0 + i * 20,
                y: 200,
                pressure: 0.6,
                timestamp: i.toDouble(),
              )),
      colorHex: '#222222',
      lineWidth: 3,
      toolType: 'gel',
      timestamp: 0,
    ));
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: InfiniteNoteCanvas(
      key: key,
      page: note,
      toolMode: CanvasToolMode.precisionEraser,
      selectedColorHex: '#222222',
      lineWidth: 3,
      eraserSize: 12,
      inputMode: DrawingInputMode.universalStylus,
      simulatedTiltDegrees: 90,
      onHistoryChanged: () {},
    ))));
    await tester.tapAt(const Offset(200, 200));
    await tester.pump();
    expect(note.strokes.map((stroke) => stroke.points.length), [4, 4]);
    await tester.tapAt(const Offset(120, 200));
    await tester.pump();
    expect(note.strokes.map((stroke) => stroke.points.length), [3, 4]);
    key.currentState!.undo();
    await tester.pump();
    expect(note.strokes.map((stroke) => stroke.points.length), [4, 4]);
    key.currentState!.undo();
    await tester.pump();
    expect(note.strokes.single.id, 'original');
    expect(note.strokes.single.points.length, 9);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('stylus-only input rejects finger ink on the first frame',
      (tester) async {
    final key = GlobalKey<InfiniteNoteCanvasState>();
    final note = page('stylus-only');
    await tester
        .pumpWidget(canvas(key, note, DrawingInputMode.activeStylusOnly));
    await tester.dragFrom(const Offset(200, 200), const Offset(100, 60));
    await tester.pump();
    expect(note.strokes, isEmpty);
    expect(key.currentState!.canUndo, isFalse);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('page changes clear undo and redo without altering either page',
      (tester) async {
    final key = GlobalKey<InfiniteNoteCanvasState>();
    final first = page('first');
    final second = page('second');
    await tester
        .pumpWidget(canvas(key, first, DrawingInputMode.universalStylus));
    await tester.dragFrom(const Offset(200, 200), const Offset(100, 60));
    await tester.pump();
    expect(first.strokes, isNotEmpty);
    expect(key.currentState!.canUndo, isTrue);
    key.currentState!.undo();
    await tester.pump();
    expect(key.currentState!.canRedo, isTrue);
    await tester
        .pumpWidget(canvas(key, second, DrawingInputMode.universalStylus));
    expect(key.currentState!.canUndo, isFalse);
    expect(key.currentState!.canRedo, isFalse);
    key.currentState!.redo();
    expect(second.strokes, isEmpty);
    expect(first.strokes, isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
      'fast single-finger drawing in universal stylus mode does not pan camera',
      (tester) async {
    final key = GlobalKey<InfiniteNoteCanvasState>();
    final note = page('draw_no_inertia');
    await tester
        .pumpWidget(canvas(key, note, DrawingInputMode.universalStylus));
    await tester.flingFrom(
        const Offset(200, 200), const Offset(250, 120), 1200);
    await tester.pump(const Duration(milliseconds: 250));
    await tester.dragFrom(const Offset(200, 200), const Offset(80, 0));
    await tester.pump();
    expect(note.strokes.length, 2);
    final secondFirstPt = note.strokes.last.points.first;
    expect(secondFirstPt.x, closeTo(200, 2));
    expect(secondFirstPt.y, closeTo(200, 2));
    await tester.pumpWidget(const SizedBox());
  });
}
