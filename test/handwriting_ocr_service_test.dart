import 'package:custom_note_app/services/handwriting_ocr_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('HandwritingOcrService.selectBestCandidate', () {
    test('returns null when all candidates are empty', () {
      expect(
        HandwritingOcrService.selectBestCandidate([
          (text: '   ', score: 10.0),
        ]),
        isNull,
      );
    });

    test('prefers clean alphabetic word over close-scoring symbol noise', () {
      final chosen = HandwritingOcrService.selectBestCandidate([
        (text: '---', score: 42.0),
        (text: 'hello', score: 45.0),
      ]);
      expect(chosen?.text, 'hello');
    });

    test('keeps best score when alternative is far worse', () {
      final chosen = HandwritingOcrService.selectBestCandidate([
        (text: '100', score: 20.0),
        (text: 'loo', score: 65.0),
      ]);
      expect(chosen?.text, '100');
    });

    test('uses numeric preContext to disambiguate close candidates', () {
      final chosen = HandwritingOcrService.selectBestCandidate(
        [
          (text: 'l0', score: 30.0),
          (text: '10', score: 32.0),
        ],
        preContext: '1 2 5',
      );
      expect(chosen?.text, '10');
    });

    test('prefers dictionary word over close-scoring non-word gibberish', () {
      final chosen = HandwritingOcrService.selectBestCandidate([
        (text: 'wpw', score: 95.0),
        (text: 'wow', score: 103.0),
      ]);
      expect(chosen?.text, 'wow');
    });

    test('does not override higher-scoring formula or acronym with close word',
        () {
      final chosen = HandwritingOcrService.selectBestCandidate([
        (text: 'H2O', score: 20.0),
        (text: 'two', score: 25.0),
      ]);
      expect(chosen?.text, 'H2O');
    });
  });
}
