import 'package:custom_note_app/engine/stroke_smoother.dart';
import 'package:custom_note_app/engine/stroke_tessellator.dart';
import 'package:custom_note_app/models/notebook_models.dart';
import 'package:custom_note_app/screens/flashcards_screen.dart';
import 'package:custom_note_app/theme/inkwell_theme.dart';
import 'package:custom_note_app/widgets/inkwell_cover_art.dart';
import 'package:custom_note_app/widgets/inkwell_paper_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Inkwell Theme & Presets', () {
    test('defines 8 inkwell ink presets, 4 paper tones, 12 covers, and 15 pens', () {
      expect(inkwellInkPresets.length, 8);
      expect(InkwellPaperTone.values.length, 4);
      expect(inkwellCoverPresets.length, 12);
      expect(PenPresetConfig.all.length, 15);
      expect(PaperStyle.values.length, 16);
    });

    test('autoContrastLineColor adapts light vs dark paper contrast', () {
      final lightLine = InkwellPaperTone.autoContrastLineColor('#FFFFFF');
      final darkLine = InkwellPaperTone.autoContrastLineColor('#181A20');
      expect(lightLine.computeLuminance(), greaterThan(0.5));
      expect(darkLine.computeLuminance(), lessThan(0.25));
    });
  });

  group('Inkwell Models & SM-2', () {
    test('Stroke, TextNoteBlock, CanvasImageItem, Notebook preserve Inkwell props', () {
      final now = DateTime(2026, 12, 16, 18, 0);
      final nb = Notebook(
        id: 'nb_ink',
        title: 'Organic Chemistry',
        creationDate: now,
        modificationDate: now,
        coverColorHex: '#3D5AFE',
        coverPattern: 'waves',
        pageSize: 'Letter',
        isLandscape: true,
        pages: [
          NotePage(
            id: 'p_cornell',
            pageIndex: 0,
            paperConfig: const PaperConfig(
              style: PaperStyle.cornell,
              backgroundColorHex: '#FBF7EF',
            ),
            strokes: [
              Stroke(
                id: 'st_1',
                points: const [
                  StrokePoint(x: 10, y: 10, pressure: 0.8, timestamp: 1),
                  StrokePoint(x: 60, y: 10, pressure: 0.8, timestamp: 2),
                  StrokePoint(x: 60, y: 50, pressure: 0.8, timestamp: 3),
                ],
                colorHex: '#3D5AFE',
                lineWidth: 3.0,
                toolType: 'fountain',
                timestamp: 1,
                opacity: 0.72,
                isFilled: true,
              ),
            ],
            textBlocks: [
              TextNoteBlock(
                id: 'tb_1',
                text: 'Benzene ring',
                x: 20,
                y: 30,
                textAlign: 'center',
                listType: 'bullet',
              ),
            ],
            images: [
              CanvasImageItem(
                id: 'im_1',
                filePath: '/tmp/mol.png',
                x: 10,
                y: 20,
                rotationRad: 1.57,
                opacity: 0.85,
                locked: true,
              ),
            ],
          ),
        ],
      );

      final roundTrip = Notebook.fromJson(nb.toJson());
      expect(roundTrip.coverPattern, 'waves');
      expect(roundTrip.pageSize, 'Letter');
      expect(roundTrip.isLandscape, isTrue);
      final p = roundTrip.pages.single;
      expect(p.paperConfig.style, PaperStyle.cornell);
      expect(p.strokes.single.opacity, closeTo(0.72, 0.001));
      expect(p.strokes.single.isFilled, isTrue);
      expect(p.textBlocks.single.textAlign, 'center');
      expect(p.textBlocks.single.listType, 'bullet');
      expect(p.images.single.rotationRad, closeTo(1.57, 0.001));
      expect(p.images.single.opacity, closeTo(0.85, 0.001));
      expect(p.images.single.locked, isTrue);
    });

    test('FlashcardItem SM-2 scheduling advances intervals on Good/Easy and resets on Again', () {
      final card = FlashcardItem(id: 'c1', front: 'Q', back: 'A');
      final t0 = DateTime(2026, 12, 16, 12, 0);

      card.applySm2Rating(2, now: t0); // Good
      expect(card.repetitions, 1);
      expect(card.intervalDays, 1);

      card.applySm2Rating(2, now: t0.add(const Duration(days: 1))); // Good
      expect(card.repetitions, 2);
      expect(card.intervalDays, 6);

      card.applySm2Rating(3, now: t0.add(const Duration(days: 7))); // Easy
      expect(card.repetitions, 3);
      expect(card.intervalDays, greaterThan(6));

      card.applySm2Rating(0, now: t0.add(const Duration(days: 8))); // Again
      expect(card.repetitions, 0);
      expect(card.intervalDays, 1);
      expect(card.box, 0);
    });
  });

  group('Stroke Smoother Stabilizer & Filled Shapes', () {
    test('StrokeSmoother stabilizer dampens interior wobble while preserving endpoints', () {
      final noisy = List<StrokePoint>.generate(
        11,
        (i) => StrokePoint(
          x: i * 10.0,
          y: (i == 0 || i == 10) ? 20.0 : (i.isOdd ? 28.0 : 12.0),
          pressure: 0.7,
          timestamp: i.toDouble(),
        ),
      );
      final rawSmoothed = StrokeSmoother.smooth(noisy, stabilizer: 0.0);
      final strongSmoothed = StrokeSmoother.smooth(noisy, stabilizer: 0.9);
      double span(List<StrokePoint> pts) {
        final ys = pts.map((p) => p.y);
        return ys.reduce((a, b) => a > b ? a : b) -
            ys.reduce((a, b) => a < b ? a : b);
      }

      expect(strongSmoothed.first.y, closeTo(20.0, 0.01));
      expect(strongSmoothed.last.y, closeTo(20.0, 0.01));
      expect(span(strongSmoothed), lessThan(span(rawSmoothed)));
    });

    test('StrokeTessellator.buildFilledPath builds path for filled polygon stroke', () {
      final s = Stroke(
        id: 'rect_1',
        points: const [
          StrokePoint(x: 0, y: 0, pressure: 1, timestamp: 0),
          StrokePoint(x: 100, y: 0, pressure: 1, timestamp: 1),
          StrokePoint(x: 100, y: 50, pressure: 1, timestamp: 2),
        ],
        colorHex: '#3D5AFE',
        lineWidth: 2,
        toolType: 'pen',
        timestamp: 0,
        isFilled: true,
      );
      final path = StrokeTessellator.buildFilledPath(s);
      expect(path, isNotNull);
      expect(path!.getBounds().width, 100);
      expect(path.getBounds().height, 50);
    });
  });

  group('Inkwell Widgets', () {
    testWidgets('InkwellPaperPicker renders all 16 templates cleanly', (tester) async {
      PaperStyle selected = PaperStyle.cornell;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: InkwellPaperPicker(
                selectedStyle: selected,
                selectedBgHex: InkwellPaperTone.cream.backgroundHex,
                onStyleChanged: (s) => selected = s,
                onToneChanged: (_) {},
              ),
            ),
          ),
        ),
      );
      expect(find.text('Cornell Notes'), findsOneWidget);
      expect(find.text('Storyboard'), findsOneWidget);
      expect(find.text('Music Staff'), findsOneWidget);
      await tester.ensureVisible(find.text('Storyboard'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Storyboard'));
      expect(selected, PaperStyle.storyboard);
    });

    testWidgets('InkwellCoverCard displays title and metadata', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 190,
              height: 290,
              child: InkwellCoverCard(
                title: 'Botany Notes',
                coverColor: const Color(0xFF2F6B4F),
                pattern: NotebookCoverPattern.grain,
                locked: false,
                isFavorite: true,
                isSelected: false,
                selectionMode: false,
                isTrashed: false,
                heroTag: 'hero_test',
                metaText: '4 pages · 1h ago',
                onTap: () {},
                onLongPress: () {},
                onToggleFavorite: () {},
              ),
            ),
          ),
        ),
      );
      expect(find.text('Botany Notes'), findsWidgets);
      expect(find.text('4 pages · 1h ago'), findsOneWidget);
    });

    testWidgets('FlashcardsScreen flips card and completes SM-2 review session', (tester) async {
      final now = DateTime(2026, 12, 16);
      final nb = Notebook(
        id: 'nb_fc',
        title: 'Physics Deck',
        creationDate: now,
        modificationDate: now,
        pages: [],
        flashcards: [
          FlashcardItem(id: 'f1', front: 'Force formula?', back: 'F = m × a'),
        ],
      );
      bool saved = false;
      await tester.pumpWidget(
        MaterialApp(
          home: FlashcardsScreen(
            notebook: nb,
            onSave: () async {
              saved = true;
            },
          ),
        ),
      );

      expect(find.text('Force formula?'), findsOneWidget);
      await tester.tap(find.text('Show Answer'));
      await tester.pumpAndSettle();
      expect(find.text('F = m × a'), findsOneWidget);
      expect(find.text('Again'), findsOneWidget);
      expect(find.text('Easy'), findsOneWidget);

      await tester.tap(find.text('Good'));
      await tester.pumpAndSettle();
      expect(saved, isTrue);
      expect(find.text('Session Complete!'), findsOneWidget);
    });
  });
}
