import 'package:custom_note_app/models/notebook_models.dart';
import 'package:custom_note_app/services/notebook_search_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('search quotes punctuation and operator words as literal prefixes', () {
    expect(
      NotebookSearchService.buildPrefixQuery('cell-biology OR (DNA)'),
      '"cell-biology"* "OR"* "(DNA)"*',
    );
  });

  test('search escapes embedded quotes and ignores extra whitespace', () {
    expect(
      NotebookSearchService.buildPrefixQuery('  say "hello"  '),
      '"say"* """hello"""*',
    );
    expect(NotebookSearchService.buildPrefixQuery(' \t\n '), isEmpty);
  });

  test('fallback LIKE escaping preserves literal quotes and escapes wildcards',
      () {
    expect(
      NotebookSearchService.escapeLikePattern('100%_a\\b "hi"'),
      r'100\%\_a\\b "hi"',
    );
  });

  test('indexed page text includes OCR, typed blocks, and sticky notes', () {
    final page = NotePage(
      id: 'p1',
      pageIndex: 0,
      paperConfig: const PaperConfig(),
      searchableText: 'OCR line',
      textBlocks: [
        TextNoteBlock(id: 't1', text: 'Typed note', x: 0, y: 0),
        TextNoteBlock(id: 't2', text: 'OCR line', x: 0, y: 20),
      ],
      stickyNotes: [
        StickyNoteItem(id: 's1', text: 'cell-biology OR (DNA)', x: 0, y: 0),
      ],
      strokes: [],
    );
    expect(
      NotebookSearchService.buildIndexedPageText(page),
      'OCR line\nTyped note\ncell-biology OR (DNA)',
    );
  });
}
