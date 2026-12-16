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
      if (_frameTotalMs.length >= 120) _frameTotalMs.removeFirst();
      _frameTotalMs.addLast(totalMs);
      if (totalMs > 50.0) _longFrameCount++;
    }
    _throttledNotify();
  }

  void recordInputToPaintMs(double ms) {
    if (_inputLatencyMs.length >= 64) _inputLatencyMs.removeFirst();
    _inputLatencyMs.addLast(ms);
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

  double get averageFps {
    if (_frameTotalMs.isEmpty) return 60.0;
    final avgMs = _frameTotalMs.reduce((a, b) => a + b) / _frameTotalMs.length;
    if (avgMs <= 0.1) return 120.0;
    return (1000.0 / avgMs).clamp(1.0, 120.0);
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
