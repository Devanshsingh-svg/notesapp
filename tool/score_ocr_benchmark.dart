import 'dart:convert';
import 'dart:io';

import '../lib/services/ocr_accuracy.dart';

void main(List<String> args) {
  if (args.length != 1) {
    stderr.writeln(
        'Usage: dart run tool/score_ocr_benchmark.dart <observations.json>');
    exitCode = 64;
    return;
  }
  try {
    final json = jsonDecode(File(args.single).readAsStringSync())
        as Map<String, dynamic>;
    final metadata = json['metadata'] as Map<String, dynamic>;
    for (final key in [
      'commit',
      'device',
      'os',
      'buildMode',
      'model',
      'modelState',
      'dataset'
    ]) {
      final value = metadata[key];
      if (value is! String || value.trim().isEmpty)
        throw FormatException('Missing metadata: $key');
    }
    final samples = (json['samples'] as List).cast<Map<String, dynamic>>();
    final grouped = <String, List<Map<String, dynamic>>>{};
    for (final sample in samples) {
      final category = sample['category'];
      if (category is! String || category.trim().isEmpty)
        throw const FormatException('Missing sample category');
      grouped.putIfAbsent(category, () => []).add(sample);
    }
    final report = {
      'metadata': metadata,
      'overall': OcrBenchmark.summarize(samples),
      'byCategory': {
        for (final entry in grouped.entries)
          entry.key: OcrBenchmark.summarize(entry.value)
      },
    };
    stdout.writeln(const JsonEncoder.withIndent('  ').convert(report));
  } catch (error) {
    stderr.writeln('Invalid benchmark observations: $error');
    exitCode = 65;
  }
}
