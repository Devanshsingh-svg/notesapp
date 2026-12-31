import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../engine/stroke_tessellator.dart';
import '../models/notebook_models.dart';
import '../perf/inkwell_perf_monitor.dart';

/// Toggleable via Ctrl+Shift+P anywhere in the app. Renders inside a dedicated
/// [RepaintBoundary] using an isolated listener so the host widget tree never rebuilds.
class InkwellPerfOverlay extends StatefulWidget {
  const InkwellPerfOverlay({super.key});

  @override
  State<InkwellPerfOverlay> createState() => _InkwellPerfOverlayState();
}

class _InkwellPerfOverlayState extends State<InkwellPerfOverlay> {
  String? _benchResult;
  bool _finishingCapture = false;

  Future<void> _toggleCapture() async {
    final mon = InkwellPerfMonitor.instance;
    if (!mon.isCapturing) {
      mon.startCapture(View.of(context).display.refreshRate);
      return;
    }
    setState(() => _finishingCapture = true);
    // Timings are delivered in batches; allow the last batch to arrive.
    await Future<void>.delayed(const Duration(milliseconds: 1200));
    final result = mon.finishCapture();
    if (result != null) {
      final json = jsonEncode(result);
      debugPrint('INKWELL_FRAME_CAPTURE $json', wrapWidth: 100000);
      try {
        await Clipboard.setData(ClipboardData(text: json));
      } catch (_) {
        // The complete JSON remains available in the tagged device log.
      }
    }
    if (mounted) setState(() => _finishingCapture = false);
  }

  Future<void> _runSyntheticStrokeBenchmark() async {
    final frameTimesMs = <double>[];
    final points = <StrokePoint>[];
    final sw = Stopwatch();
    final mesh = IncrementalLiveMesh(
        colorHex: '#3D5AFE', lineWidth: 3.2, toolType: 'gel');

    // Simulate 120Hz stroke sampling for 240 points (~2s synthetic burst).
    for (int i = 0; i < 240; i++) {
      points.add(StrokePoint(
        x: 40.0 + (i % 80) * 6.5,
        y: 120.0 + math.sin(i * 0.18) * 40.0 + (i ~/ 80) * 60.0,
        pressure: 0.4 + 0.5 * math.sin(i * 0.1).abs(),
        timestamp: i / 120.0,
      ));
      sw
        ..reset()
        ..start();
      mesh.update(points);
      sw.stop();
      frameTimesMs.add(sw.elapsedMicroseconds / 1000.0);
    }

    frameTimesMs.sort();
    double pct(double p) =>
        frameTimesMs[((frameTimesMs.length - 1) * p).round()];

    if (mounted) {
      setState(() {
        _benchResult =
            '240-pt live bench · p50=${pct(0.50).toStringAsFixed(2)}ms '
            'p95=${pct(0.95).toStringAsFixed(2)}ms '
            'p99=${pct(0.99).toStringAsFixed(2)}ms';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final mon = InkwellPerfMonitor.instance;
    return ValueListenableBuilder<bool>(
      valueListenable: mon.overlayVisible,
      builder: (_, visible, __) {
        if (!visible) return const SizedBox.shrink();
        return Positioned(
          top: 64,
          right: 14,
          child: RepaintBoundary(
            child: ValueListenableBuilder<int>(
              valueListenable: mon.statsRevision,
              builder: (_, __, ___) {
                final frames = mon.recentFrameSamples;
                final p50 = mon.percentileFrameMs(0.50);
                final p95 = mon.percentileFrameMs(0.95);
                final p99 = mon.percentileFrameMs(0.99);
                final inP50 = mon.percentileInputMs(0.50);
                final inP95 = mon.percentileInputMs(0.95);
                final measures = mon.lastMeasures;

                return Material(
                  color: Colors.transparent,
                  child: Container(
                    width: 290,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xEC111318),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: const Color(0xFF7C93FF).withValues(alpha: 0.45),
                      ),
                      boxShadow: const [
                        BoxShadow(
                          color: Color(0x44000000),
                          blurRadius: 20,
                          offset: Offset(0, 8),
                        ),
                      ],
                    ),
                    child: DefaultTextStyle(
                      style: const TextStyle(
                        fontFamily: 'JetBrainsMono',
                        fontSize: 11,
                        color: Color(0xFFECEDEF),
                        height: 1.35,
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              const Icon(Icons.speed_rounded,
                                  size: 15, color: Color(0xFF5FD3A0)),
                              const SizedBox(width: 6),
                              const Expanded(
                                child: Text(
                                  'INKWELL PERF HUD',
                                  style: TextStyle(
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: 0.5,
                                    color: Color(0xFF7C93FF),
                                  ),
                                ),
                              ),
                              InkWell(
                                onTap: mon.resetCounters,
                                child: const Padding(
                                  padding: EdgeInsets.symmetric(horizontal: 6),
                                  child: Text('RST',
                                      style:
                                          TextStyle(color: Color(0xFF9AA0AB))),
                                ),
                              ),
                              InkWell(
                                onTap: mon.toggleOverlay,
                                child: const Icon(Icons.close_rounded,
                                    size: 16, color: Color(0xFF9AA0AB)),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Text(mon.frameSampleCount == 0
                              ? 'No Flutter frame samples yet'
                              : 'Frames: ${mon.frameSampleCount}  total p50=${p50.toStringAsFixed(1)}ms  p95=${p95.toStringAsFixed(1)}ms'),
                          if (mon.frameSampleCount > 0)
                            Text(
                                'Build p95=${mon.percentileBuildMs(.95).toStringAsFixed(1)}ms  raster p95=${mon.percentileRasterMs(.95).toStringAsFixed(1)}ms'),
                          if (mon.frameSampleCount > 0)
                            Text(
                              'p99=${p99.toStringAsFixed(1)}ms  '
                              'Long(>50ms): ${mon.longFrameCount}',
                              style: TextStyle(
                                color: mon.longFrameCount > 0
                                    ? const Color(0xFFFF7B7B)
                                    : const Color(0xFF5FD3A0),
                              ),
                            ),
                          const SizedBox(height: 6),
                          SizedBox(
                            height: 26,
                            width: double.infinity,
                            child: CustomPaint(
                              painter: _FrameHistogramPainter(frames),
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(mon.firstInkSampleCount == 0
                              ? 'No first-ink UI samples yet'
                              : 'First ink UI: p50=${inP50.toStringAsFixed(1)}ms p95=${inP95.toStringAsFixed(1)}ms'),
                          Text(
                            'Tiles: ${mon.activeTileCount}/64 (${mon.tileCacheExactMb.toStringAsFixed(1)} MB)  '
                            'RSS: ${mon.rssMb} MB',
                          ),
                          if (measures.isNotEmpty) ...[
                            const SizedBox(height: 4),
                            Text(
                              measures.entries
                                  .map((e) =>
                                      '${e.key}:${e.value.toStringAsFixed(1)}ms')
                                  .join('  '),
                              style: const TextStyle(color: Color(0xFF9AA0AB)),
                            ),
                          ],
                          const SizedBox(height: 8),
                          Row(children: [
                            Expanded(
                                child: OutlinedButton(
                              onPressed:
                                  _finishingCapture ? null : _toggleCapture,
                              child: Text(_finishingCapture
                                  ? 'Collecting final frames...'
                                  : mon.isCapturing
                                      ? 'Stop & copy capture'
                                      : 'Start frame capture'),
                            )),
                          ]),
                          if (mon.lastCapture != null)
                            Text(mon.lastCapture!['validFrameData'] == true
                                ? 'Capture complete: ${mon.lastCapture!['frameCount']} frames'
                                : 'Capture incomplete: no valid frame data'),
                          Row(
                            children: [
                              Expanded(
                                child: OutlinedButton(
                                  style: OutlinedButton.styleFrom(
                                    visualDensity: VisualDensity.compact,
                                    foregroundColor: const Color(0xFF7C93FF),
                                    side: const BorderSide(
                                        color: Color(0xFF3D5AFE)),
                                  ),
                                  onPressed: _runSyntheticStrokeBenchmark,
                                  child: const Text('Run 240-pt Bench',
                                      style: TextStyle(fontSize: 10.5)),
                                ),
                              ),
                            ],
                          ),
                          if (_benchResult != null) ...[
                            const SizedBox(height: 4),
                            Text(
                              _benchResult!,
                              style: const TextStyle(
                                fontSize: 10,
                                color: Color(0xFF5FD3A0),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        );
      },
    );
  }
}

class _FrameHistogramPainter extends CustomPainter {
  final List<double> samples;
  const _FrameHistogramPainter(this.samples);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = const Color(0xFF1C1F26),
    );
    if (samples.isEmpty) return;
    final count = samples.length;
    final barW = math.max(size.width / math.max(count, 40), 2.0);
    for (int i = 0; i < count; i++) {
      final ms = samples[i];
      final h = ((ms / 33.3) * size.height).clamp(2.0, size.height);
      final color = ms <= 16.7
          ? const Color(0xFF5FD3A0)
          : (ms <= 25.0 ? const Color(0xFFF5B83D) : const Color(0xFFFF7B7B));
      canvas.drawRect(
        Rect.fromLTWH(i * barW, size.height - h, barW - 0.5, h),
        Paint()..color = color,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _FrameHistogramPainter oldDelegate) => true;
}
