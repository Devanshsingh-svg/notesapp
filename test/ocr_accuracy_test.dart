import 'package:custom_note_app/services/ocr_accuracy.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('CER uses Unicode code point denominator', () {
    expect(OcrAccuracy.cer('A😀', 'A'), 0.5);
    expect(OcrAccuracy.wer('alpha beta', 'alpha'), 0.5);
  });
  test('corpus metrics weight each reference unit and report p95', () {
    final result = OcrBenchmark.summarize([
      {'id': 'a', 'reference': 'a', 'hypothesis': 'b', 'elapsedMs': 100},
      {'id': 'b', 'reference': 'abcd', 'hypothesis': 'abcd', 'elapsedMs': 500},
      {'id': 'c', 'reference': '', 'hypothesis': 'x', 'elapsedMs': 200},
    ]);
    expect(result['characterErrorRate'], closeTo(0.4, 0.001));
    expect(result['wordErrorRate'], 1.0);
    expect(result['p95Ms'], 500);
    expect(result['emptyReferenceFalsePositives'], 1);
  });
  test('empty references report undefined corpus rate and false positives', () {
    final result = OcrBenchmark.summarize([
      {'id': 'mark', 'reference': '', 'hypothesis': 'noise', 'elapsedMs': 7},
    ]);
    expect(result['characterErrorRate'], isNull);
    expect(result['emptyReferenceFalsePositives'], 1);
  });
  test('duplicate observations cannot inflate the sample count', () {
    final sample = {
      'id': 'same',
      'reference': 'a',
      'hypothesis': 'a',
      'elapsedMs': 2
    };
    expect(
        () => OcrBenchmark.summarize([sample, sample]), throwsFormatException);
  });
}
