import 'package:custom_note_app/models/notebook_models.dart';
import 'package:custom_note_app/screens/workspace_screen.dart';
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
  }
}
