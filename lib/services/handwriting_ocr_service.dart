import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../engine/stroke_tessellator.dart';
import '../models/notebook_models.dart';
import 'notebook_search_service.dart';

class RecognizedHandwritingBlock {
  final String text;
  final Rect worldRect;

  const RecognizedHandwritingBlock({
    required this.text,
    required this.worldRect,
  });
}

class OcrPageResult {
  final String fullText;
  final List<RecognizedHandwritingBlock> blocks;
  final Rect strokesBounds;

  const OcrPageResult({
    required this.fullText,
    required this.blocks,
    required this.strokesBounds,
  });
}

class HandwritingOcrService {
  HandwritingOcrService._();
  static final HandwritingOcrService instance = HandwritingOcrService._();

  final TextRecognizer _recognizer =
      TextRecognizer(script: TextRecognitionScript.latin);

  Future<Uint8List?> renderPageThumbnail(
    NotePage page, {
    int width = 240,
    int height = 320,
  }) async {
    final rendered = await _renderStrokesPng(
      page.strokes,
      width: width,
      height: height,
    );
    return rendered?.bytes;
  }

  Future<_RenderedPage?> _renderStrokesPng(
    List<Stroke> strokes, {
    required int width,
    required int height,
    double minContentWidth = 300.0,
    double minContentHeight = 400.0,
    bool highContrastForOcr = false,
  }) async {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    final size = Size(width.toDouble(), height.toDouble());

    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = const Color(0xFFFFFFFF),
    );

    Rect totalBounds = Rect.zero;
    double scale = 1.0;
    const padding = 28.0;

    if (strokes.isNotEmpty) {
      totalBounds = strokes.first.bounds;
      for (final s in strokes.skip(1)) {
        totalBounds = totalBounds.expandToInclude(s.bounds);
      }

      final contentW = math.max(totalBounds.width + padding * 2, minContentWidth);
      final contentH = math.max(totalBounds.height + padding * 2, minContentHeight);
      scale = math.min(size.width / contentW, size.height / contentH);

      canvas.save();
      canvas.scale(scale);
      canvas.translate(
        -totalBounds.left + padding,
        -totalBounds.top + padding,
      );

      final ocrStrokes = highContrastForOcr
          ? strokes
              .map((s) => Stroke(
                    id: s.id,
                    points: s.points,
                    colorHex: '#111827',
                    lineWidth: math.max(s.lineWidth, 3.5),
                    toolType: 'pen',
                    timestamp: s.timestamp,
                  ))
              .toList()
          : strokes;
      final vertices = StrokeTessellator.tessellateBatch(ocrStrokes);
      if (vertices != null) {
        canvas.drawVertices(
          vertices,
          BlendMode.srcOver,
          Paint()..isAntiAlias = true,
        );
      }
      canvas.restore();
    }

    final picture = recorder.endRecording();
    final image = await picture.toImage(width, height);
    final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
    final bytes = byteData?.buffer.asUint8List();
    if (bytes == null) return null;

    return _RenderedPage(
      bytes: bytes,
      totalBounds: totalBounds,
      padding: padding,
      scale: scale,
    );
  }

  Future<OcrPageResult> _recognizeRendered(
    _RenderedPage rendered,
    String tempFileName,
  ) async {
    final tempDir = await getTemporaryDirectory();
    final tempFile = File(p.join(tempDir.path, tempFileName));
    await tempFile.writeAsBytes(rendered.bytes, flush: true);

    try {
      final inputImage = InputImage.fromFilePath(tempFile.path);
      final recognized = await _recognizer.processImage(inputImage);
      final extracted = recognized.text.trim();

      final blocks = <RecognizedHandwritingBlock>[];
      for (final block in recognized.blocks) {
        final text = block.text.trim();
        if (text.isEmpty) continue;
        final box = block.boundingBox;
        final worldRect = Rect.fromLTRB(
          (box.left / rendered.scale) + rendered.totalBounds.left - rendered.padding,
          (box.top / rendered.scale) + rendered.totalBounds.top - rendered.padding,
          (box.right / rendered.scale) + rendered.totalBounds.left - rendered.padding,
          (box.bottom / rendered.scale) + rendered.totalBounds.top - rendered.padding,
        );
        blocks.add(RecognizedHandwritingBlock(text: text, worldRect: worldRect));
      }

      return OcrPageResult(
        fullText: extracted,
        blocks: blocks,
        strokesBounds: rendered.totalBounds,
      );
    } finally {
      if (await tempFile.exists()) {
        await tempFile.delete();
      }
    }
  }

  /// Fast cropped OCR for live "convert as you write" stroke clusters.
  Future<OcrPageResult> recognizeStrokeSubset(
    List<Stroke> strokes, {
    String tempKey = 'live',
  }) async {
    if (strokes.isEmpty) {
      return const OcrPageResult(
        fullText: '',
        blocks: [],
        strokesBounds: Rect.zero,
      );
    }
    final rendered = await _renderStrokesPng(
      strokes,
      width: 960,
      height: 540,
      minContentWidth: 160.0,
      minContentHeight: 90.0,
      highContrastForOcr: true,
    );
    if (rendered == null) {
      return const OcrPageResult(
        fullText: '',
        blocks: [],
        strokesBounds: Rect.zero,
      );
    }
    return _recognizeRendered(rendered, 'ocr_subset_$tempKey.png');
  }

  Future<OcrPageResult> recognizePageWithBlocks(
    Notebook notebook,
    NotePage page,
  ) async {
    final existingBlocksText =
        page.textBlocks.map((b) => b.text.trim()).where((t) => t.isNotEmpty).join('\n');

    if (page.strokes.isEmpty) {
      page.searchableText = existingBlocksText;
      await NotebookSearchService.instance.indexPage(notebook, page);
      return const OcrPageResult(
        fullText: '',
        blocks: [],
        strokesBounds: Rect.zero,
      );
    }

    final rendered = await _renderStrokesPng(
      page.strokes,
      width: 1080,
      height: 1440,
      highContrastForOcr: true,
    );
    if (rendered == null) {
      return OcrPageResult(
        fullText: page.searchableText,
        blocks: const [],
        strokesBounds: Rect.zero,
      );
    }

    final result = await _recognizeRendered(rendered, 'ocr_${page.id}.png');
    page.searchableText = [result.fullText, existingBlocksText]
        .where((s) => s.isNotEmpty)
        .join('\n');
    await NotebookSearchService.instance.indexPage(notebook, page);
    return result;
  }

  Future<String> recognizeAndIndexPage(Notebook notebook, NotePage page) async {
    final res = await recognizePageWithBlocks(notebook, page);
    return res.fullText;
  }
}

class _RenderedPage {
  final Uint8List bytes;
  final Rect totalBounds;
  final double padding;
  final double scale;

  const _RenderedPage({
    required this.bytes,
    required this.totalBounds,
    required this.padding,
    required this.scale,
  });
}
