import 'package:custom_note_app/models/notebook_models.dart';
import 'package:custom_note_app/screens/workspace_screen.dart';
import 'package:custom_note_app/services/handwriting_ocr_service.dart';
import 'package:custom_note_app/widgets/infinite_note_canvas.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const media = MethodChannel('com.example.custom_note_app/native_tools');
  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(media, (_) async => null);
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(media, null);
  });
  for (final size in [
    const Size(1024, 768),
    const Size(768, 1024),
    const Size(390, 844)
  ]) {
    testWidgets('workspace controls fit ${size.width} x ${size.height}',
        (tester) async {
      await tester.binding.setSurfaceSize(size);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final now = DateTime(2026);
      await tester.pumpWidget(MaterialApp(
        home: NotebookWorkspaceScreen(
          notebook: Notebook(
            id: 'layout',
            title: 'Study Notebook',
            creationDate: now,
            modificationDate: now,
            pages: [
              NotePage(
                  id: 'page',
                  pageIndex: 0,
                  paperConfig: const PaperConfig(),
                  strokes: [])
            ],
          ),
          settings: AppSettings(),
        ),
      ));
      await tester.pump();

      final paperTop = tester.getTopLeft(find.byType(InfiniteNoteCanvas)).dy;
      final penTop = tester.getTopLeft(find.byTooltip('Pen (Gel) [P]')).dy;
      expect(penTop, lessThan(paperTop));
      expect(find.byTooltip('Undo (Ctrl+Z)'), findsOneWidget);
      expect(find.byTooltip('Use stylus only'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    });
    testWidgets(
        'handwriting review stays above zoom and bottom dock at ' +
            size.toString(), (tester) async {
      await tester.binding.setSurfaceSize(size);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final now = DateTime(2026);
      final page = NotePage(
        id: 'review-layout-page',
        pageIndex: 0,
        paperConfig: const PaperConfig(),
        strokes: [],
      );
      await tester.pumpWidget(MaterialApp(
          home: NotebookWorkspaceScreen(
        notebook: Notebook(
            id: 'review-layout',
            title: 'Review layout',
            creationDate: now,
            modificationDate: now,
            pages: [page]),
        settings: AppSettings(),
        liveOcrRecognizer: (_, strokes, __, ___) async => OcrPageResult(
          fullText: 'hello',
          strokesBounds: strokes.first.bounds,
          usedDigitalInk: true,
          blocks: [
            RecognizedHandwritingBlock(
                text: 'hello',
                worldRect: strokes.first.bounds,
                sourceStrokeIds: strokes.map((s) => s.id).toList())
          ],
        ),
      )));
      await tester.pumpAndSettle();
      final reviewToggle = find.byTooltip('Handwriting Review (Caveat)');
      await tester.ensureVisible(reviewToggle);
      await tester.tap(reviewToggle);
      await tester.pumpAndSettle();
      // Enabling handwriting review must not open a settings popover.
      final start = Offset(size.width * .35, size.height * .64);
      await tester.dragFrom(start, const Offset(55, 24));
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump();
      expect(page.strokes, hasLength(1));
      final dismiss = find.byTooltip('Dismiss recognition');
      final review = find.text('Review');
      final zoom = find.byKey(const ValueKey('workspace-zoom-control'));
      expect(dismiss, findsOneWidget);
      expect(review, findsOneWidget);
      expect(
          tester.getRect(dismiss).bottom, lessThan(tester.getRect(zoom).top));
      expect(tester.getRect(review).bottom, lessThan(tester.getRect(zoom).top));

      final dock = find.byTooltip('Dock Position & Collapse');
      await tester.ensureVisible(dock);
      await tester.tap(dock);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Dock Bottom'));
      await tester.pumpAndSettle();
      final bottomDock = find.byKey(const ValueKey('workspace-bottom-dock'));
      expect(bottomDock, findsOneWidget);
      expect(tester.getRect(dismiss).bottom,
          lessThan(tester.getRect(bottomDock).top));
      expect(tester.getRect(review).bottom, lessThan(tester.getRect(zoom).top));
      // Verify actual hit-testing, not just bounding rectangles.
      await tester.tap(dismiss);
      await tester.pump();
      expect(dismiss, findsNothing);
      expect(page.strokes, hasLength(1));
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    });
  }
}
