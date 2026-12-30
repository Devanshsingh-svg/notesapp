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
}
