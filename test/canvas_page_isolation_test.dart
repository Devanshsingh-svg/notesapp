import 'dart:ui' show PointerDeviceKind;
import 'package:custom_note_app/canvas/canvas_renderer.dart';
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

  testWidgets('palm release cannot finish or move the active stylus stroke',
      (tester) async {
    final key = GlobalKey<InfiniteNoteCanvasState>();
    final note = page('palm');
    await tester
        .pumpWidget(canvas(key, note, DrawingInputMode.universalStylus));
    final pen = await tester.startGesture(const Offset(200, 200),
        pointer: 1, kind: PointerDeviceKind.stylus);
    await pen.moveBy(const Offset(40, 0));
    final palm = await tester.startGesture(const Offset(400, 350), pointer: 2);
    await palm.moveBy(const Offset(40, 50));
    await palm.up();
    await tester.pump();
    expect(note.strokes, isEmpty);
    expect(key.currentState!.zoom, 1.0);
    await pen.moveBy(const Offset(60, 0));
    await pen.up();
    await tester.pump();
    expect(note.strokes, hasLength(1));
    expect(note.strokes.single.points.last.x, closeTo(300, 1));
    expect(
        note.strokes.single.points.every((p) => (p.y - 200).abs() < 1), isTrue);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('secondary pointer cancel does not erase the live stylus stroke',
      (tester) async {
    final key = GlobalKey<InfiniteNoteCanvasState>();
    final note = page('palm_cancel');
    await tester
        .pumpWidget(canvas(key, note, DrawingInputMode.universalStylus));
    final pen = await tester.startGesture(const Offset(100, 150),
        pointer: 1, kind: PointerDeviceKind.stylus);
    final palm = await tester.startGesture(const Offset(300, 300), pointer: 2);
    await palm.cancel();
    await pen.moveBy(const Offset(100, 0));
    await pen.up();
    await tester.pump();
    expect(note.strokes.single.points.last.x, closeTo(200, 1));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('pinch does not leave finger ink or interfere with next stroke',
      (tester) async {
    final key = GlobalKey<InfiniteNoteCanvasState>();
    final note = page('pinch');
    await tester
        .pumpWidget(canvas(key, note, DrawingInputMode.universalStylus));
    final first = await tester.startGesture(const Offset(250, 250), pointer: 1);
    final second =
        await tester.startGesture(const Offset(400, 250), pointer: 2);
    await first.moveBy(const Offset(-30, 0));
    await second.moveBy(const Offset(40, 0));
    await first.moveBy(const Offset(-45, 0));
    await second.moveBy(const Offset(55, 0));
    await tester.pump();
    expect(key.currentState!.zoom, greaterThan(1));
    await first.up();
    await second.up();
    await tester.pump(const Duration(milliseconds: 150));
    expect(note.strokes, isEmpty);
    await tester.dragFrom(const Offset(200, 200), const Offset(100, 50));
    await tester.pump();
    expect(note.strokes, hasLength(1));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('coalescing live mesh frames retains all accepted input points',
      (tester) async {
    final key = GlobalKey<InfiniteNoteCanvasState>();
    final note = page('sample_preservation');
    await tester
        .pumpWidget(canvas(key, note, DrawingInputMode.universalStylus));
    final pen = await tester.startGesture(const Offset(100, 200),
        kind: PointerDeviceKind.stylus);
    for (var i = 0; i < 20; i++) {
      await pen.moveBy(const Offset(5, 0));
    }
    await pen.up();
    await tester.pump();
    expect(note.strokes.single.points, hasLength(21));
    expect(note.strokes.single.points.last.x, closeTo(200, 1));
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
  testWidgets('rapid pen lifts coalesce offscreen tile raster requests',
      (tester) async {
    final key = GlobalKey<InfiniteNoteCanvasState>();
    final note = page('tile-burst');
    await tester
        .pumpWidget(canvas(key, note, DrawingInputMode.universalStylus));
    final render = tester.widget<CustomPaint>(find.byWidgetPredicate(
        (w) => w is CustomPaint && w.painter is CanvasRenderer));
    final cache = (render.painter! as CanvasRenderer).tileCache;
    expect(cache.rasterizeRequestCount, 0);
    for (var i = 0; i < 6; i++) {
      final gesture = await tester.startGesture(Offset(150, 160 + i * 10),
          kind: PointerDeviceKind.stylus);
      await gesture.moveBy(const Offset(40, 12));
      await gesture.moveBy(const Offset(40, 8));
      await gesture.up();
      await tester.pump(const Duration(milliseconds: 40));
      expect(note.strokes, hasLength(i + 1));
      expect(cache.rasterizeRequestCount, 0,
          reason: 'offscreen jobs should wait until the writing burst settles');
    }
    await tester.pump(const Duration(milliseconds: 180));
    expect(cache.rasterizeRequestCount, 1,
        reason: 'all six commits fall in the same tile');
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });
}
