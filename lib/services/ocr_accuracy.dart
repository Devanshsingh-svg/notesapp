import 'dart:math' as math;

/// Device-independent scoring primitives. Character counts are Unicode code
/// points rather than UTF-16 code units; whitespace-tokenized words are used
/// for WER. Corpus rates use micro-averaged edit and reference counts.
class OcrAccuracy {
  static List<int> characters(String value) => value.trim().runes.toList();
  static List<String> words(String value) =>
      value.trim().isEmpty ? [] : value.trim().split(RegExp(r'\s+'));

  static int distance<T>(List<T> reference, List<T> hypothesis) {
    var previous = List<int>.generate(hypothesis.length + 1, (i) => i);
    var current = List<int>.filled(hypothesis.length + 1, 0);
    for (var i = 1; i <= reference.length; i++) {
      current[0] = i;
      for (var j = 1; j <= hypothesis.length; j++) {
        current[j] = math.min(math.min(previous[j] + 1, current[j - 1] + 1),
            previous[j - 1] + (reference[i - 1] == hypothesis[j - 1] ? 0 : 1));
      }
      final swap = previous;
      previous = current;
      current = swap;
    }
    return previous.last;
  }

  static double rate(int edits, int referenceLength) =>
      referenceLength == 0 ? (edits == 0 ? 0.0 : 1.0) : edits / referenceLength;

  static double cer(String reference, String hypothesis) {
    final ref = characters(reference);
    return rate(distance(ref, characters(hypothesis)), ref.length);
  }

  static double wer(String reference, String hypothesis) {
    final ref = words(reference);
    return rate(distance(ref, words(hypothesis)), ref.length);
  }
}

/// Scores only observations supplied by the tester, never simulated accuracy.
class OcrBenchmark {
  static Map<String, Object?> summarize(List<Map<String, dynamic>> samples) {
    if (samples.isEmpty) throw ArgumentError('At least one sample is required');
    final durations = <double>[];
    final ids = <String>{};
    var charEdits = 0, charCount = 0, wordEdits = 0, wordCount = 0;
    var exactMatches = 0, emptyReferenceFalsePositives = 0;
    for (final sample in samples) {
      final id = sample['id'];
      final ref = sample['reference'];
      final hyp = sample['hypothesis'];
      final elapsed = sample['elapsedMs'];
      if (id is! String ||
          id.trim().isEmpty ||
          !ids.add(id) ||
          ref is! String ||
          hyp is! String ||
          elapsed is! num ||
          !elapsed.isFinite ||
          elapsed < 0) {
        throw FormatException(
            'Each sample needs a unique id, reference, hypothesis and finite non-negative elapsedMs');
      }
      final chars = OcrAccuracy.characters(ref);
      final words = OcrAccuracy.words(ref);
      charCount += chars.length;
      wordCount += words.length;
      charEdits += OcrAccuracy.distance(chars, OcrAccuracy.characters(hyp));
      wordEdits += OcrAccuracy.distance(words, OcrAccuracy.words(hyp));
      if (ref.trim() == hyp.trim()) exactMatches++;
      if (ref.trim().isEmpty && hyp.trim().isNotEmpty)
        emptyReferenceFalsePositives++;
      durations.add(elapsed.toDouble());
    }
    durations.sort();
    return {
      'samples': samples.length,
      'characterErrorRate': charCount == 0 ? null : charEdits / charCount,
      'wordErrorRate': wordCount == 0 ? null : wordEdits / wordCount,
      'characterEdits': charEdits,
      'referenceCharacters': charCount,
      'wordEdits': wordEdits,
      'referenceWords': wordCount,
      'exactMatches': exactMatches,
      'emptyReferenceFalsePositives': emptyReferenceFalsePositives,
      'p50Ms': durations[(durations.length * 0.50).ceil() - 1],
      'p95Ms': durations[(durations.length * 0.95).ceil() - 1],
    };
  }
}
