import 'dart:math' as math;
import '../models/notebook_models.dart';

class StrokeSmoother {
  static List<StrokePoint> smooth(
    List<StrokePoint> points, {
    double targetSegmentLength = 3.0,
    double stabilizer = 0.0,
    bool deduplicate = true,
  }) {
    if (points.length < 3) return points;

    final cleaned = <StrokePoint>[points.first];
    for (int i = 1; i < points.length; i++) {
      final prev = cleaned.last;
      final curr = points[i];
      if (!deduplicate ||
          math.sqrt((curr.x - prev.x) * (curr.x - prev.x) +
                  (curr.y - prev.y) * (curr.y - prev.y)) >
              0.25) {
        cleaned.add(curr);
      }
    }
    if (cleaned.length < 3) return cleaned;

    // Optional real-time stabilizer pass weighted by Inkwell's Smoothing slider (0..1).
    List<StrokePoint> input = cleaned;
    if (stabilizer > 0.01 && cleaned.length >= 4) {
      final passes = stabilizer > 0.65 ? 2 : 1;
      final strength = (stabilizer * 0.42).clamp(0.05, 0.45);
      var work = List<StrokePoint>.from(cleaned);
      for (int pass = 0; pass < passes; pass++) {
        final next = <StrokePoint>[work.first];
        for (int i = 1; i < work.length - 1; i++) {
          final prev = work[i - 1];
          final curr = work[i];
          final nxt = work[i + 1];
          final centerWeight = 1.0 - strength;
          final sideWeight = strength * 0.5;
          next.add(StrokePoint(
            x: prev.x * sideWeight + curr.x * centerWeight + nxt.x * sideWeight,
            y: prev.y * sideWeight + curr.y * centerWeight + nxt.y * sideWeight,
            pressure: curr.pressure,
            altitude: curr.altitude,
            azimuth: curr.azimuth,
            timestamp: curr.timestamp,
          ));
        }
        next.add(work.last);
        work = next;
      }
      input = work;
    }

    final firstPhantom = _reflect(input[1], across: input[0]);
    final lastPhantom = _reflect(
      input[input.length - 2],
      across: input[input.length - 1],
    );

    final control = <StrokePoint>[firstPhantom, ...input, lastPhantom];
    final smoothed = <StrokePoint>[input.first];

    for (int i = 0; i < control.length - 3; i++) {
      final p0 = control[i];
      final p1 = control[i + 1];
      final p2 = control[i + 2];
      final p3 = control[i + 3];

      final d01 = math
          .sqrt((p1.x - p0.x) * (p1.x - p0.x) + (p1.y - p0.y) * (p1.y - p0.y));
      final d12 = math
          .sqrt((p2.x - p1.x) * (p2.x - p1.x) + (p2.y - p1.y) * (p2.y - p1.y));
      final d23 = math
          .sqrt((p3.x - p2.x) * (p3.x - p2.x) + (p3.y - p2.y) * (p3.y - p2.y));

      final steps = (d12 / targetSegmentLength).ceil().clamp(1, 16);
      if (steps == 1) {
        smoothed.add(p2);
        continue;
      }

      const double t0 = 0.0;
      final double t1 = t0 + math.max(math.sqrt(d01), 0.0001);
      final double t2 = t1 + math.max(math.sqrt(d12), 0.0001);
      final double t3 = t2 + math.max(math.sqrt(d23), 0.0001);

      for (int step = 1; step <= steps; step++) {
        if (step == steps) {
          smoothed.add(p2);
          break;
        }

        final u = step / steps;
        final t = t1 + u * (t2 - t1);

        final a1x =
            ((t1 - t) / (t1 - t0)) * p0.x + ((t - t0) / (t1 - t0)) * p1.x;
        final a1y =
            ((t1 - t) / (t1 - t0)) * p0.y + ((t - t0) / (t1 - t0)) * p1.y;

        final a2x =
            ((t2 - t) / (t2 - t1)) * p1.x + ((t - t1) / (t2 - t1)) * p2.x;
        final a2y =
            ((t2 - t) / (t2 - t1)) * p1.y + ((t - t1) / (t2 - t1)) * p2.y;

        final a3x =
            ((t3 - t) / (t3 - t2)) * p2.x + ((t - t2) / (t3 - t2)) * p3.x;
        final a3y =
            ((t3 - t) / (t3 - t2)) * p2.y + ((t - t2) / (t3 - t2)) * p3.y;

        final b1x = ((t2 - t) / (t2 - t0)) * a1x + ((t - t0) / (t2 - t0)) * a2x;
        final b1y = ((t2 - t) / (t2 - t0)) * a1y + ((t - t0) / (t2 - t0)) * a2y;

        final b2x = ((t3 - t) / (t3 - t1)) * a2x + ((t - t1) / (t3 - t1)) * a3x;
        final b2y = ((t3 - t) / (t3 - t1)) * a2y + ((t - t1) / (t3 - t1)) * a3y;

        final cx = ((t2 - t) / (t2 - t1)) * b1x + ((t - t1) / (t2 - t1)) * b2x;
        final cy = ((t2 - t) / (t2 - t1)) * b1y + ((t - t1) / (t2 - t1)) * b2y;

        smoothed.add(StrokePoint(
          x: cx,
          y: cy,
          pressure: p1.pressure + (p2.pressure - p1.pressure) * u,
          altitude: p1.altitude + (p2.altitude - p1.altitude) * u,
          azimuth: _interpolateAngle(p1.azimuth, p2.azimuth, u),
          timestamp: p1.timestamp + (p2.timestamp - p1.timestamp) * u,
        ));
      }
    }

    return smoothed;
  }

  static StrokePoint _reflect(StrokePoint point,
      {required StrokePoint across}) {
    return StrokePoint(
      x: 2.0 * across.x - point.x,
      y: 2.0 * across.y - point.y,
      pressure: across.pressure,
      altitude: across.altitude,
      azimuth: across.azimuth,
      timestamp: across.timestamp,
    );
  }

  static double _interpolateAngle(double a, double b, double t) {
    final delta = math.atan2(math.sin(b - a), math.cos(b - a));
    return a + delta * t;
  }

  /// Refines raw handwriting points by removing hand/mouse jitter while
  /// preserving sharp letter corners and adding subtle calligraphic taper.
  static List<StrokePoint> beautifyPoints(List<StrokePoint> points) {
    if (points.length < 4) return points;

    // 1. Remove micro-jitter duplicates.
    final deduped = <StrokePoint>[points.first];
    for (int i = 1; i < points.length; i++) {
      final prev = deduped.last;
      final curr = points[i];
      final dx = curr.x - prev.x;
      final dy = curr.y - prev.y;
      final d = math.sqrt(dx * dx + dy * dy);
      if (d >= 1.5 || i == points.length - 1) {
        deduped.add(curr);
      }
    }
    if (deduped.length < 4) return smooth(deduped);

    // 2. Corner-preserving Laplacian smoothing (2 passes).
    var work = List<StrokePoint>.from(deduped);
    for (int pass = 0; pass < 2; pass++) {
      final next = <StrokePoint>[work.first];
      for (int i = 1; i < work.length - 1; i++) {
        final prev = work[i - 1];
        final curr = work[i];
        final nxt = work[i + 1];

        final v1x = curr.x - prev.x;
        final v1y = curr.y - prev.y;
        final v2x = nxt.x - curr.x;
        final v2y = nxt.y - curr.y;
        final len1 = math.sqrt(v1x * v1x + v1y * v1y);
        final len2 = math.sqrt(v2x * v2x + v2y * v2y);

        // Preserve sharp corners (e.g. 'A', 'M', 't', '7')
        double dotCos = 1.0;
        if (len1 > 0.001 && len2 > 0.001) {
          dotCos = ((v1x * v2x + v1y * v2y) / (len1 * len2)).clamp(-1.0, 1.0);
        }
        if (dotCos < 0.45) {
          next.add(curr);
          continue;
        }

        next.add(StrokePoint(
          x: prev.x * 0.22 + curr.x * 0.56 + nxt.x * 0.22,
          y: prev.y * 0.22 + curr.y * 0.56 + nxt.y * 0.22,
          pressure: curr.pressure,
          altitude: curr.altitude,
          azimuth: curr.azimuth,
          timestamp: curr.timestamp,
        ));
      }
      next.add(work.last);
      work = next;
    }

    // 3. Calligraphic pressure normalization: subtle downstroke emphasis & clean taper.
    final n = work.length;
    final styled = <StrokePoint>[];
    for (int i = 0; i < n; i++) {
      final curr = work[i];
      final progress = i / math.max(n - 1, 1);
      final edgeTaper = progress < 0.12
          ? 0.58 + (progress / 0.12) * 0.42
          : (progress > 0.88 ? 0.58 + ((1.0 - progress) / 0.12) * 0.42 : 1.0);

      double dirFactor = 1.0;
      if (i > 0 && i < n - 1) {
        final dy = work[i + 1].y - work[i - 1].y;
        final dx = work[i + 1].x - work[i - 1].x;
        final dist = math.sqrt(dx * dx + dy * dy);
        if (dist > 0.001) {
          // Downstrokes (dy > 0) get slightly fuller ink; upstrokes slightly lighter.
          dirFactor = 0.94 + (dy / dist) * 0.16;
        }
      }

      final blendedPressure =
          (curr.pressure * 0.35 + (dirFactor * edgeTaper) * 0.65)
              .clamp(0.32, 1.15);

      styled.add(StrokePoint(
        x: curr.x,
        y: curr.y,
        pressure: blendedPressure,
        altitude: curr.altitude,
        azimuth: curr.azimuth,
        timestamp: curr.timestamp,
      ));
    }

    return smooth(styled, targetSegmentLength: 2.5);
  }

  /// Returns a new [Stroke] with beautified points, preserving metadata.
  static Stroke beautifyStroke(Stroke stroke) {
    if (stroke.points.length < 4) return stroke;
    return Stroke(
      id: stroke.id,
      points: beautifyPoints(stroke.points),
      colorHex: stroke.colorHex,
      lineWidth: stroke.lineWidth,
      toolType: stroke.toolType,
      timestamp: stroke.timestamp,
      audioOffsetMs: stroke.audioOffsetMs,
      audioRecordingId: stroke.audioRecordingId,
      opacity: stroke.opacity,
      isFilled: stroke.isFilled,
    );
  }
}
