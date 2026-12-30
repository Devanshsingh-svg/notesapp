import 'dart:collection';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:google_mlkit_digital_ink_recognition/google_mlkit_digital_ink_recognition.dart'
    as ink_ml;
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../engine/stroke_smoother.dart';
import '../engine/stroke_tessellator.dart';
import '../models/notebook_models.dart';
import 'english_word_lexicon.dart';
import 'notebook_search_service.dart';

class RecognizedHandwritingBlock {
  final String text;
  final Rect worldRect;

  const RecognizedHandwritingBlock({
    required this.text,
    required this.worldRect,
  });
}

enum OcrModelState { idle, downloading, ready, unavailable, error }

class OcrStageMetrics {
  final double modelReadinessMs;
  final double preprocessMs;
  final double inferenceMs;
  final double rankingMs;
  final bool usedDigitalInk;
  final int clusterCount;

  const OcrStageMetrics({
    this.modelReadinessMs = 0,
    this.preprocessMs = 0,
    this.inferenceMs = 0,
    this.rankingMs = 0,
    this.usedDigitalInk = false,
    this.clusterCount = 0,
  });

  double get totalMs => modelReadinessMs + preprocessMs + inferenceMs + rankingMs;
}

class OcrPageResult {
  final String fullText;
  final List<RecognizedHandwritingBlock> blocks;
  final Rect strokesBounds;
  final bool usedDigitalInk;
  final OcrStageMetrics? metrics;

  const OcrPageResult({
    required this.fullText,
    required this.blocks,
    required this.strokesBounds,
    this.usedDigitalInk = false,
    this.metrics,
  });
}

class HandwritingOcrService {
  HandwritingOcrService._();
  static final HandwritingOcrService instance = HandwritingOcrService._();

  static const String _inkModelTag = 'en-US';

  final TextRecognizer _visionRecognizer =
      TextRecognizer(script: TextRecognitionScript.latin);
  final ink_ml.DigitalInkRecognizer _digitalInkRecognizer =
      ink_ml.DigitalInkRecognizer(languageCode: _inkModelTag);
  final ink_ml.DigitalInkRecognizerModelManager _modelManager =
      ink_ml.DigitalInkRecognizerModelManager();

  final ValueNotifier<bool> digitalInkReady = ValueNotifier<bool>(false);
  final ValueNotifier<OcrModelState> modelState =
      ValueNotifier<OcrModelState>(OcrModelState.idle);
  final ValueNotifier<String?> lastModelError = ValueNotifier<String?>(null);
  final ValueNotifier<OcrStageMetrics?> lastMetrics =
      ValueNotifier<OcrStageMetrics?>(null);
  Future<bool>? _modelDownloadFuture;

  /// Ensures the on-device ML Kit Digital Ink model ('en-US') is downloaded.
  /// Safe to call repeatedly; concurrent calls share the same future.
  Future<bool> ensureDigitalInkModel() {
    if (digitalInkReady.value) return Future.value(true);
    return _modelDownloadFuture ??= _downloadDigitalInkModel();
  }

  /// Explicitly retry model download after an offline/network failure.
  Future<bool> retryModelDownload() {
    digitalInkReady.value = false;
    lastModelError.value = null;
    modelState.value = OcrModelState.idle;
    _modelDownloadFuture = null;
    return ensureDigitalInkModel();
  }

  bool _digitalInkWarmedUp = false;
  Future<void>? _warmupFuture;

  /// Pre-loads the TFLite LSTM Digital Ink recognizer so the first word
  /// converts without cold-start model initialization latency (~300ms).
  Future<void> warmupDigitalInk() {
    if (_digitalInkWarmedUp) return Future.value();
    return _warmupFuture ??= _performWarmup();
  }

  Future<void> _performWarmup() async {
    try {
      final ok = await ensureDigitalInkModel();
      if (!ok) return;
      final dummyStroke = ink_ml.Stroke()
        ..points.addAll([
          ink_ml.StrokePoint(x: 16, y: 16, t: 0),
          ink_ml.StrokePoint(x: 16, y: 40, t: 30),
        ]);
      final ink = ink_ml.Ink()..strokes.add(dummyStroke);
      await _digitalInkRecognizer.recognize(
        ink,
        context: ink_ml.DigitalInkRecognitionContext(
          writingArea: ink_ml.WritingArea(width: 160, height: 80),
        ),
      );
      _digitalInkWarmedUp = true;
    } catch (_) {
      // Non-fatal; first real recognition will initialize normally.
    } finally {
      _warmupFuture = null;
    }
  }

  Future<bool> _downloadDigitalInkModel() async {
    modelState.value = OcrModelState.downloading;
    lastModelError.value = null;
    try {
      final alreadyDownloaded =
          await _modelManager.isModelDownloaded(_inkModelTag);
      if (alreadyDownloaded) {
        digitalInkReady.value = true;
        modelState.value = OcrModelState.ready;
        return true;
      }
      final ok = await _modelManager.downloadModel(
        _inkModelTag,
        isWifiRequired: false,
      );
      digitalInkReady.value = ok;
      modelState.value = ok ? OcrModelState.ready : OcrModelState.unavailable;
      return ok;
    } catch (e) {
      lastModelError.value = e.toString();
      modelState.value = OcrModelState.error;
      debugPrint('Digital Ink model download skipped/failed: $e');
      return false;
    } finally {
      _modelDownloadFuture = null;
    }
  }

  static const int _maxThumbnailCache = 48;
  final LinkedHashMap<String, Uint8List> _thumbnailCache = LinkedHashMap();

  Future<Uint8List?> renderPageThumbnail(
    NotePage page, {
    int width = 240,
    int height = 320,
  }) async {
    final key =
        '${page.id}_${page.strokes.length}_${page.textBlocks.length}_${page.paperConfig.style.name}_${width}x$height';
    final hit = _thumbnailCache.remove(key);
    if (hit != null) {
      _thumbnailCache[key] = hit;
      return hit;
    }

    final rendered = await _renderStrokesPng(
      page.strokes,
      width: width,
      height: height,
    );
    final bytes = rendered?.bytes;
    if (bytes != null) {
      _thumbnailCache[key] = bytes;
      while (_thumbnailCache.length > _maxThumbnailCache) {
        _thumbnailCache.remove(_thumbnailCache.keys.first);
      }
    }
    return bytes;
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
      totalBounds = _unionBounds(strokes);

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
    image.dispose();
    final bytes = byteData?.buffer.asUint8List();
    if (bytes == null) return null;

    return _RenderedPage(
      bytes: bytes,
      totalBounds: totalBounds,
      padding: padding,
      scale: scale,
    );
  }

  Future<OcrPageResult> _recognizeWithVisionOcr(
    _RenderedPage rendered,
    String tempFileName,
  ) async {
    final tempDir = await getTemporaryDirectory();
    final tempFile = File(p.join(tempDir.path, tempFileName));
    await tempFile.writeAsBytes(rendered.bytes, flush: true);

    try {
      final inputImage = InputImage.fromFilePath(tempFile.path);
      final recognized = await _visionRecognizer.processImage(inputImage);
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
        usedDigitalInk: false,
      );
    } finally {
      if (await tempFile.exists()) {
        await tempFile.delete();
      }
    }
  }

  /// Recognizes [strokes] using the trajectory-based ML Kit Digital Ink engine
  /// (clustered by line/column for high accuracy), automatically falling back
  /// to high-contrast image OCR if the Digital Ink model isn't downloaded yet.
  Future<OcrPageResult> recognizeStrokeSubset(
    List<Stroke> strokes, {
    String? preContext,
    String tempKey = 'live',
  }) async {
    if (strokes.isEmpty) {
      return const OcrPageResult(
        fullText: '',
        blocks: [],
        strokesBounds: Rect.zero,
      );
    }

    final allBounds = _unionBounds(strokes);
    final readinessSw = Stopwatch()..start();
    final hasDigitalInk = await ensureDigitalInkModel();
    readinessSw.stop();
    final readinessMs = readinessSw.elapsedMicroseconds / 1000.0;

    if (hasDigitalInk) {
      final prepSw = Stopwatch()..start();
      final clusters = _clusterStrokesByLine(strokes);
      prepSw.stop();
      double preprocessMs = prepSw.elapsedMicroseconds / 1000.0;
      double inferenceMs = 0;
      double rankingMs = 0;
      final blocks = <RecognizedHandwritingBlock>[];
      var runningPreContext = preContext;

      for (final cluster in clusters) {
        final clusterBounds = _unionBounds(cluster);
        final timings = _ClusterTimings();
        final text = await _recognizeClusterDigitalInk(
          cluster,
          clusterBounds,
          preContext: runningPreContext,
          timings: timings,
        );
        preprocessMs += timings.preprocessMs;
        inferenceMs += timings.inferenceMs;
        rankingMs += timings.rankingMs;
        if (text.isEmpty || _looksLikeNonTextMark(cluster, clusterBounds, text)) {
          continue;
        }
        blocks.add(RecognizedHandwritingBlock(
          text: text,
          worldRect: clusterBounds,
        ));
        runningPreContext = text;
      }

      final metrics = OcrStageMetrics(
        modelReadinessMs: readinessMs,
        preprocessMs: preprocessMs,
        inferenceMs: inferenceMs,
        rankingMs: rankingMs,
        usedDigitalInk: true,
        clusterCount: clusters.length,
      );
      lastMetrics.value = metrics;

      if (blocks.isNotEmpty) {
        return OcrPageResult(
          fullText: blocks.map((b) => b.text).join('\n'),
          blocks: blocks,
          strokesBounds: allBounds,
          usedDigitalInk: true,
          metrics: metrics,
        );
      }
      return OcrPageResult(
        fullText: '',
        blocks: const [],
        strokesBounds: allBounds,
        usedDigitalInk: true,
        metrics: metrics,
      );
    }

    // Fallback: high-contrast cropped image OCR while offline before model download.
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
    return _recognizeWithVisionOcr(rendered, 'ocr_subset_$tempKey.png');
  }

  Future<String> _recognizeClusterDigitalInk(
    List<Stroke> cluster,
    Rect bounds, {
    String? preContext,
    _ClusterTimings? timings,
  }) async {
    if (cluster.isEmpty) return '';

    // Ignore tiny accidental taps/dots (e.g. stray mouse clicks).
    if (cluster.length == 1 && bounds.longestSide < 10.0) {
      return '';
    }

    final prepSw = Stopwatch()..start();
    final ink = ink_ml.Ink();
    double? firstTimestamp;
    for (final s in cluster) {
      for (final pt in s.points) {
        firstTimestamp = firstTimestamp == null
            ? pt.timestamp
            : math.min(firstTimestamp, pt.timestamp);
      }
    }
    final baseT = firstTimestamp ?? 0.0;

    // Normalize into a local origin with margin so ML Kit gets clean
    // positive coordinates regardless of where on the infinite canvas we wrote.
    const margin = 16.0;
    var lastT = 0;

    for (final s in cluster) {
      if (s.points.isEmpty) continue;
      // Resample & smooth jagged mouse/touch strokes before Digital Ink inference.
      final pts = s.points.length >= 4
          ? StrokeSmoother.smooth(s.points, targetSegmentLength: 4.5)
          : s.points;
      final mlStroke = ink_ml.Stroke();
      for (final pt in pts) {
        var tMs = ((pt.timestamp - baseT) * 1000.0).round();
        if (tMs < lastT) tMs = lastT + 1;
        lastT = tMs;
        mlStroke.points.add(ink_ml.StrokePoint(
          x: (pt.x - bounds.left) + margin,
          y: (pt.y - bounds.top) + margin,
          t: tMs,
        ));
      }
      if (mlStroke.points.isNotEmpty) {
        ink.strokes.add(mlStroke);
      }
    }

    if (ink.strokes.isEmpty) return '';

    final context = ink_ml.DigitalInkRecognitionContext(
      preContext: (preContext != null && preContext.isNotEmpty)
          ? preContext.substring(math.max(0, preContext.length - 24))
          : null,
      writingArea: ink_ml.WritingArea(
        width: math.max(bounds.width + margin * 2, 160.0),
        height: math.max(bounds.height + margin * 2, 80.0),
      ),
    );

    final inferSw = Stopwatch()..start();
    prepSw.stop();
    if (timings != null) {
      timings.preprocessMs += prepSw.elapsedMicroseconds / 1000.0;
    }
    final rawCandidates = await _digitalInkRecognizer.recognize(
      ink,
      context: context,
    );
    inferSw.stop();
    if (timings != null) {
      timings.inferenceMs += inferSw.elapsedMicroseconds / 1000.0;
    }
    if (rawCandidates.isEmpty) return '';

    final rankSw = Stopwatch()..start();
    final ranked = selectBestCandidate(
      rawCandidates
          .take(5)
          .map((c) => (text: c.text.trim(), score: c.score))
          .toList(),
      preContext: preContext,
    );
    rankSw.stop();
    if (timings != null) {
      timings.rankingMs += rankSw.elapsedMicroseconds / 1000.0;
    }
    if (ranked == null) return '';

    final text = ranked.text;
    // Reject low-confidence single-stroke garbage or stray punctuation taps.
    if (cluster.length == 1 &&
        ((text.length <= 2 && ranked.score > 220.0) ||
            (bounds.longestSide < 24.0 &&
                const {'.', ',', '-', '_', "'", '`'}.contains(text)))) {
      return '';
    }
    return text;
  }

  /// Re-ranks ML Kit Digital Ink top-N candidates using score margin,
  /// lexical cleanliness, and surrounding [preContext].
  static ({String text, double score})? selectBestCandidate(
    List<({String text, double score})> candidates, {
    String? preContext,
  }) {
    final nonEmpty = candidates
        .map((c) => (text: c.text.trim(), score: c.score))
        .where((c) => c.text.isNotEmpty)
        .toList();
    if (nonEmpty.isEmpty) return null;
    final topScore = nonEmpty.first.score;

    final prevWord = (preContext ?? '').trim().split(RegExp(r'\s+')).lastOrNull;
    final expectNumeric =
        prevWord != null && RegExp(r'^[\d.,+-]+$').hasMatch(prevWord);
    final afterSentenceEnd = prevWord != null &&
        (prevWord.endsWith('.') ||
            prevWord.endsWith('!') ||
            prevWord.endsWith('?'));

    final topIsStructuredOrTechnical =
        RegExp(r'[0-9_=+*/^()<>\\]').hasMatch(nonEmpty.first.text) ||
            (nonEmpty.first.text.length >= 2 &&
                nonEmpty.first.text == nonEmpty.first.text.toUpperCase() &&
                RegExp(r'[A-Z]').hasMatch(nonEmpty.first.text));

    ({String text, double score}) best = nonEmpty.first;
    double bestAdjusted = double.infinity;

    for (final c in nonEmpty) {
      // Only consider alternatives close in raw log-likelihood score, and avoid
      // overriding capitalized proper nouns, acronyms, formulas, or numeric tokens.
      if (c.score - topScore > (topIsStructuredOrTechnical ? 6.0 : 18.0)) {
        continue;
      }
      double adjusted = c.score;
      final t = c.text;
      final cleanLower =
          t.toLowerCase().replaceAll(RegExp(r'^[^\w]+|[^\w]+$'), '');
      final looksStructuredOrTechnical =
          RegExp(r'[0-9_=+*/^()<>\\]').hasMatch(t) ||
              (t.length >= 2 &&
                  t == t.toUpperCase() &&
                  RegExp(r'[A-Z]').hasMatch(t));

      // Prefer known English words over close-scoring non-word gibberish,
      // while avoiding clobbering formulas, acronyms, or technical identifiers.
      if (!topIsStructuredOrTechnical &&
          !looksStructuredOrTechnical &&
          cleanLower.isNotEmpty &&
          commonEnglishWords.contains(cleanLower)) {
        adjusted -= 15.0;
      } else if (!topIsStructuredOrTechnical &&
          RegExp(r"^[A-Za-z][A-Za-z'\-]*$").hasMatch(t)) {
        adjusted -= 5.0;
      } else if (RegExp(r'^[^\w\s]+$').hasMatch(t)) {
        adjusted += 10.0;
      }

      // Context-aware disambiguation (e.g., numeric lists vs prose).
      if (expectNumeric && RegExp(r'^\d+([.,]\d+)?$').hasMatch(t)) {
        adjusted -= 7.0;
      } else if (!expectNumeric &&
          afterSentenceEnd &&
          RegExp(r'^[A-Z]').hasMatch(t)) {
        adjusted -= 2.5;
      }

      if (adjusted < bestAdjusted) {
        bestAdjusted = adjusted;
        best = c;
      }
    }
    return best;
  }

  /// Groups strokes into horizontal line clusters (top-to-bottom, splitting
  /// wide horizontal gaps so side-by-side notes stay separate).
  List<List<Stroke>> _clusterStrokesByLine(List<Stroke> strokes) {
    if (strokes.length <= 1) return [strokes];

    final sortedByY = List<Stroke>.from(strokes)
      ..sort((a, b) => a.bounds.center.dy.compareTo(b.bounds.center.dy));

    final heights = sortedByY.map((s) => s.bounds.height).toList()..sort();
    // Use 75th-percentile height so small dots/crossbars don't shrink lineThreshold.
    final refH = heights[((heights.length - 1) * 0.75).round()];
    final lineThreshold = math.max(refH * 0.8, 34.0);
    final medianH = refH;

    final lines = <List<Stroke>>[];
    for (final stroke in sortedByY) {
      var placed = false;
      for (final line in lines) {
        final lineBounds = _unionBounds(line);
        final verticalOverlap = math.min(lineBounds.bottom, stroke.bounds.bottom) -
            math.max(lineBounds.top, stroke.bounds.top);
        final centerDy = (lineBounds.center.dy - stroke.bounds.center.dy).abs();
        if (verticalOverlap > 6.0 || centerDy <= lineThreshold) {
          line.add(stroke);
          placed = true;
          break;
        }
      }
      if (!placed) {
        lines.add([stroke]);
      }
    }

    // Order lines top-to-bottom and split huge horizontal gaps within a line.
    lines.sort((a, b) =>
        _unionBounds(a).top.compareTo(_unionBounds(b).top));

    final result = <List<Stroke>>[];
    for (final line in lines) {
      line.sort((a, b) => a.bounds.left.compareTo(b.bounds.left));
      var currentChunk = <Stroke>[line.first];
      var chunkBounds = line.first.bounds;
      for (final s in line.skip(1)) {
        final gap = s.bounds.left - chunkBounds.right;
        if (gap > math.max(medianH * 3.0, 140.0)) {
          // Restore chronological stroke order inside each chunk for Digital Ink.
          currentChunk.sort((a, b) => a.timestamp.compareTo(b.timestamp));
          result.add(currentChunk);
          currentChunk = [s];
          chunkBounds = s.bounds;
        } else {
          currentChunk.add(s);
          chunkBounds = chunkBounds.expandToInclude(s.bounds);
        }
      }
      currentChunk.sort((a, b) => a.timestamp.compareTo(b.timestamp));
      result.add(currentChunk);
    }

    return result;
  }

  /// Avoid turning single straight underlines / dividers into stray symbols.
  bool _looksLikeNonTextMark(List<Stroke> cluster, Rect bounds, String text) {
    if (cluster.length != 1) return false;
    final clean = text.trim();
    if (clean.length != 1) return false;
    const dividerSymbols = {'-', '_', '—', '|', '/', '\\', '.'};
    if (!dividerSymbols.contains(clean)) return false;
    final aspect = bounds.width / math.max(bounds.height, 1.0);
    return (bounds.width > 70 && aspect > 4.5) ||
        (bounds.height > 70 && aspect < 0.22);
  }

  Rect _unionBounds(List<Stroke> strokes) {
    var rect = strokes.first.bounds;
    for (final s in strokes.skip(1)) {
      rect = rect.expandToInclude(s.bounds);
    }
    return rect;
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

    final result = await recognizeStrokeSubset(
      page.strokes,
      tempKey: page.id,
    );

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

class _ClusterTimings {
  double preprocessMs = 0;
  double inferenceMs = 0;
  double rankingMs = 0;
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
