import 'dart:collection';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

/// Singleton telemetry collector tracking live frame timings, input-to-paint
/// latency, SQLite persistence timings, canvas tile residency, and custom
/// performance marks (`notebook_open`, `page_switch`, `popover_open`, `undo`, `first_ink`).
class InkwellPerfMonitor {
  InkwellPerfMonitor._();
  static final InkwellPerfMonitor instance = InkwellPerfMonitor._();

  final ValueNotifier<bool> overlayVisible = ValueNotifier(false);
  final ValueNotifier<int> statsRevision = ValueNotifier(0);

  final ListQueue<double> _frameTotalMs = ListQueue(120);
  final ListQueue<double> _frameBuildMs = ListQueue(120);
  final ListQueue<double> _frameRasterMs = ListQueue(120);
  FrameCapture? _capture;
  bool get isCapturing => _capture != null;
  Map<String, Object?>? lastCapture;

  void startCapture(double refreshHz) {
    startFrameTracking();
    resetCounters();
    _capture = FrameCapture(refreshHz: refreshHz);
    lastCapture = null;
    statsRevision.value++;
  }

  Map<String, Object?>? finishCapture() {
    final capture = _capture;
    if (capture == null) return null;
    _capture = null;
    final summary = capture.summary();
    lastCapture = summary;
    statsRevision.value++;
    return summary;
  }

  void markInkSample() {
    _capture?.acceptedInkSamples++;
  }

  void recordLiveMeshMs(double ms) {
    _capture?.recordMesh(ms);
  }

  int get frameSampleCount => _frameTotalMs.length;
  int get firstInkSampleCount => _inputLatencyMs.length;
  double percentileBuildMs(double p) => _percentile(_frameBuildMs, p);
  double percentileRasterMs(double p) => _percentile(_frameRasterMs, p);
  final ListQueue<double> _inputLatencyMs = ListQueue(64);
  final Map<String, double> _lastMeasureMs = {};
  final Map<String, int> _rebuildCounts = {};

  int _activeTileCount = 0;
  int _tileCacheBytes = 0;
  int _longFrameCount = 0;
  bool _listeningTimings = false;
  DateTime _lastNotify = DateTime.fromMillisecondsSinceEpoch(0);

  void toggleOverlay() {
    overlayVisible.value = !overlayVisible.value;
    if (overlayVisible.value) startFrameTracking();
  }

  void startFrameTracking() {
    if (_listeningTimings) return;
    _listeningTimings = true;
    try {
      SchedulerBinding.instance.addTimingsCallback(_onReportTimings);
    } catch (_) {
      // Safe no-op under headless tests without full SchedulerBinding hooks.
    }
  }

  void _onReportTimings(List<FrameTiming> timings) {
    for (final timing in timings) {
      final totalMs = timing.totalSpan.inMicroseconds / 1000.0;
      final buildMs = timing.buildDuration.inMicroseconds / 1000.0;
      final rasterMs = timing.rasterDuration.inMicroseconds / 1000.0;
      if (_frameTotalMs.length >= 120) {
        _frameTotalMs.removeFirst();
        _frameBuildMs.removeFirst();
        _frameRasterMs.removeFirst();
      }
      _frameTotalMs.addLast(totalMs);
      _frameBuildMs.addLast(buildMs);
      _frameRasterMs.addLast(rasterMs);
      _capture?.recordFrame(
          buildMs: buildMs, rasterMs: rasterMs, totalMs: totalMs);
      if (totalMs > 50.0) _longFrameCount++;
    }
    _throttledNotify();
  }

  void recordInputToPaintMs(double ms) {
    if (_inputLatencyMs.length >= 64) _inputLatencyMs.removeFirst();
    _inputLatencyMs.addLast(ms);
    _capture?.recordFirstInk(ms);
    _throttledNotify();
  }

  void recordMeasure(String label, double ms) {
    _lastMeasureMs[label] = ms;
    _throttledNotify();
  }

  void recordRebuild(String widgetName) {
    _rebuildCounts[widgetName] = (_rebuildCounts[widgetName] ?? 0) + 1;
  }

  void updateTileStats({required int count, required int bytes}) {
    _activeTileCount = count;
    _tileCacheBytes = bytes;
  }

  void _throttledNotify() {
    if (!overlayVisible.value) return;
    final now = DateTime.now();
    if (now.difference(_lastNotify).inMilliseconds >= 200) {
      _lastNotify = now;
      statsRevision.value++;
    }
  }

  double percentileFrameMs(double p) => _percentile(_frameTotalMs, p);
  double percentileInputMs(double p) => _percentile(_inputLatencyMs, p);
  int get longFrameCount => _longFrameCount;
  int get activeTileCount => _activeTileCount;
  int get tileCacheMb => (_tileCacheBytes / (1024 * 1024)).round();
  double get tileCacheExactMb => _tileCacheBytes / (1024 * 1024);
  Map<String, double> get lastMeasures => Map.unmodifiable(_lastMeasureMs);
  Map<String, int> get rebuildCounts => Map.unmodifiable(_rebuildCounts);

  int get rssMb {
    try {
      return (ProcessInfo.currentRss / (1024 * 1024)).round();
    } catch (_) {
      return 0;
    }
  }

  List<double> get recentFrameSamples => List.unmodifiable(_frameTotalMs);

  void resetCounters() {
    _frameTotalMs.clear();
    _frameBuildMs.clear();
    _frameRasterMs.clear();
    _inputLatencyMs.clear();
    _longFrameCount = 0;
    _rebuildCounts.clear();
    statsRevision.value++;
  }

  static double _percentile(ListQueue<double> samples, double p) {
    if (samples.isEmpty) return 0.0;
    final sorted = samples.toList()..sort();
    final idx = ((sorted.length - 1) * p).round().clamp(0, sorted.length - 1);
    return sorted[idx];
  }
}

/// A bounded, explicit device-observation session. Times are Flutter pipeline
/// durations, not display presentation intervals or physical stylus latency.
class FrameCapture {
  static const int maxSamples = 12000;
  final double refreshHz;
  final Stopwatch _clock = Stopwatch()..start();
  final List<double> _build = [],
      _raster = [],
      _total = [],
      _mesh = [],
      _firstInk = [];
  int acceptedInkSamples = 0;
  int droppedFrameSamples = 0;
  int overBudgetStageFrames = 0;

  FrameCapture({required this.refreshHz});

  double? get budgetMs =>
      refreshHz.isFinite && refreshHz > 0 ? 1000 / refreshHz : null;

  void recordFrame(
      {required double buildMs,
      required double rasterMs,
      required double totalMs}) {
    if (!buildMs.isFinite ||
        !rasterMs.isFinite ||
        !totalMs.isFinite ||
        buildMs < 0 ||
        rasterMs < 0 ||
        totalMs < 0) return;
    if (_total.length >= maxSamples) {
      droppedFrameSamples++;
      return;
    }
    _build.add(buildMs);
    _raster.add(rasterMs);
    _total.add(totalMs);
    final budget = budgetMs;
    if (budget != null && (buildMs > budget || rasterMs > budget))
      overBudgetStageFrames++;
  }

  void recordMesh(double ms) {
    if (ms.isFinite && ms >= 0 && _mesh.length < maxSamples) _mesh.add(ms);
  }

  void recordFirstInk(double ms) {
    if (ms.isFinite && ms >= 0 && _firstInk.length < maxSamples)
      _firstInk.add(ms);
  }

  static Map<String, Object?> _stats(List<double> samples) {
    final sorted = List<double>.of(samples)..sort();
    double? pct(double p) => sorted.isEmpty
        ? null
        : sorted[(sorted.length * p).ceil().clamp(1, sorted.length) - 1];
    return {
      'count': sorted.length,
      'p50Ms': pct(.5),
      'p95Ms': pct(.95),
      'p99Ms': pct(.99)
    };
  }

  Map<String, Object?> summary() => {
        'schemaVersion': 1,
        'durationMs': _clock.elapsedMilliseconds,
        'reportedRefreshHz': budgetMs == null ? null : refreshHz,
        'stageBudgetMs': budgetMs,
        'validFrameData': _total.isNotEmpty && droppedFrameSamples == 0,
        'frameCount': _total.length,
        'droppedFrameSamples': droppedFrameSamples,
        'build': _stats(_build),
        'raster': _stats(_raster),
        'totalSpan': _stats(_total),
        'stageOverBudgetCount':
            _total.isEmpty || budgetMs == null ? null : overBudgetStageFrames,
        'stageOverBudgetPercent': _total.isEmpty || budgetMs == null
            ? null
            : 100.0 * overBudgetStageFrames / _total.length,
        'acceptedInkSamples': acceptedInkSamples,
        'liveMeshCpu': _stats(_mesh),
        'firstInkToFrameworkPostFrame': _stats(_firstInk),
      };
}
