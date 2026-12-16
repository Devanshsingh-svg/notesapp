import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

class NativeMediaService {
  NativeMediaService._();
  static final NativeMediaService instance = NativeMediaService._();

  static const MethodChannel _channel =
      MethodChannel('com.example.custom_note_app/native_tools');

  Future<List<String>> renderPdfToImages(String pdfPath, String notebookId) async {
    final docs = await getApplicationDocumentsDirectory();
    final outDir = p.join(docs.path, 'pdf_pages', notebookId);
    final result = await _channel.invokeMethod<List<dynamic>>(
      'renderPdfPages',
      {'pdfPath': pdfPath, 'outputDir': outDir},
    );
    return (result ?? const []).cast<String>();
  }

  Future<String> startAudioRecording(String notebookId) async {
    final docs = await getApplicationDocumentsDirectory();
    final audioDir = Directory(p.join(docs.path, 'audio', notebookId));
    if (!await audioDir.exists()) {
      await audioDir.create(recursive: true);
    }
    final path = p.join(
      audioDir.path,
      'rec_${DateTime.now().millisecondsSinceEpoch}.m4a',
    );
    await _channel.invokeMethod('startAudioRecording', {'outputPath': path});
    return path;
  }

  Future<int> stopAudioRecording() async {
    final ms = await _channel.invokeMethod<int>('stopAudioRecording');
    return ms ?? 0;
  }

  Future<int> playAudio(String path, {int seekMs = 0}) async {
    final duration = await _channel.invokeMethod<int>(
      'playAudio',
      {'path': path, 'seekMs': seekMs},
    );
    return duration ?? 0;
  }

  Future<void> pauseAudio() => _channel.invokeMethod('pauseAudio');
  Future<void> stopAudio() => _channel.invokeMethod('stopAudio');

  Future<({bool playing, int positionMs, int durationMs})> getAudioStatus() async {
    final res = await _channel.invokeMethod<Map<dynamic, dynamic>>('getAudioStatus');
    return (
      playing: (res?['playing'] as bool?) ?? false,
      positionMs: (res?['positionMs'] as int?) ?? 0,
      durationMs: (res?['durationMs'] as int?) ?? 0,
    );
  }

  Future<String> imagesToPdf(List<String> imagePaths, String outputPath) async {
    final res = await _channel.invokeMethod<String>(
      'imagesToPdf',
      {'imagePaths': imagePaths, 'outputPath': outputPath},
    );
    return res ?? outputPath;
  }
}
