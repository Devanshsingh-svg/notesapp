import 'package:custom_note_app/models/notebook_models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('NotebookModels serialization', () {
    test('Notebook preserves isFavorite, stickyNotes, and canvas images', () {
      final now = DateTime(2026, 12, 16, 4, 30);
      final nb = Notebook(
        id: 'nb_1',
        title: 'Tablet Study',
        creationDate: now,
        modificationDate: now,
        isFavorite: true,
        pages: [
          NotePage(
            id: 'p_1',
            pageIndex: 0,
            paperConfig: PaperConfig(style: PaperStyle.grid),
            strokes: [],
            stickyNotes: [
              StickyNoteItem(
                id: 'sn_1',
                text: 'Exam Friday',
                x: 40,
                y: 60,
                colorHex: '#FEF08A',
              ),
            ],
            images: [
              CanvasImageItem(
                id: 'img_1',
                filePath: '/tmp/diagram.png',
                x: 100,
                y: 120,
                width: 240,
                height: 180,
              ),
            ],
          ),
        ],
      );

      final roundTrip = Notebook.fromJson(nb.toJson());
      expect(roundTrip.isFavorite, isTrue);
      expect(roundTrip.pages.single.stickyNotes.single.text, 'Exam Friday');
      expect(
        roundTrip.pages.single.images.single.filePath,
        '/tmp/diagram.png',
      );
    });
  });
}
