import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import '../models/notebook_models.dart';
import '../theme/inkwell_theme.dart';
import 'stroke_smoother.dart';

class StrokeTessellator {
  static Path? buildFilledPath(Stroke stroke) {
    if (!stroke.isFilled || stroke.points.length < 3) return null;
    final path = Path()..moveTo(stroke.points.first.x, stroke.points.first.y);
    for (int i = 1; i < stroke.points.length; i++) {
      path.lineTo(stroke.points[i].x, stroke.points[i].y);
    }
    path.close();
    return path;
  }

  static Color parseStrokeColor(Stroke stroke) {
    final lowerTool = stroke.toolType.toLowerCase();
    final isHighlighter = lowerTool.contains('highlighter');
    final preset = PenPresetConfig.byId(lowerTool);
    final baseOpacity = isHighlighter
        ? (stroke.opacity < 0.99 ? stroke.opacity * 0.42 : 0.35)
        : (stroke.opacity *
                (lowerTool.contains('highlighter')
                    ? 0.35
                    : (preset.id == lowerTool ? preset.opacity : 1.0)))
            .clamp(0.05, 1.0);
    return _parseHexColor(stroke.colorHex, alphaOverride: baseOpacity);
  }

  static Vertices? tessellateBatch(List<Stroke> strokes) {
    final outlineStrokes = strokes.where((s) => !s.isFilled).toList();
    if (outlineStrokes.isEmpty) return null;

    final positions = <double>[];
    final colors = <int>[];

    for (final stroke in outlineStrokes) {
      final single = _tessellateRaw(
        stroke.points,
        colorHex: stroke.colorHex,
        lineWidth: stroke.lineWidth,
        toolType: stroke.toolType,
        opacity: stroke.opacity,
        fastLive: false,
      );
      if (single == null || single.positions.isEmpty) continue;

      if (positions.isNotEmpty) {
        final lastX = positions[positions.length - 2];
        final lastY = positions[positions.length - 1];
        final lastColor = colors.last;

        final firstX = single.positions[0];
        final firstY = single.positions[1];
        final firstColor = single.colors[0];

        positions.addAll([lastX, lastY, firstX, firstY]);
        colors.addAll([lastColor, firstColor]);
      }

      positions.addAll(single.positions);
      colors.addAll(single.colors);
    }

    if (positions.isEmpty) return null;

    return Vertices.raw(
      VertexMode.triangleStrip,
      Float32List.fromList(positions),
      colors: Int32List.fromList(colors),
    );
  }

  static Vertices? tessellateSingle(Stroke stroke) {
    if (stroke.isFilled) return null;
    if (stroke.points.isEmpty) return null;
    final prepared = StrokeSmoother.smooth(stroke.points,
        targetSegmentLength: 4.5, deduplicate: false);
    final raw = _tessellateRaw(
      prepared,
      colorHex: stroke.colorHex,
      lineWidth: stroke.lineWidth,
      toolType: stroke.toolType,
      opacity: stroke.opacity,
      fastLive: false,
      range: _RibbonRange(0, prepared.length - 1, 0, true, true),
    );
    if (raw == null || raw.positions.isEmpty) return null;

    return Vertices.raw(
      VertexMode.triangleStrip,
      Float32List.fromList(raw.positions),
      colors: Int32List.fromList(raw.colors),
    );
  }

  /// Zero-Stroke-allocation live-stroke tessellator with optional 1-point
  /// lookahead prediction. This legacy benchmark path still rebuilds its
  /// full mesh. The editor uses [IncrementalLiveMesh] instead.
  static Vertices? tessellateLiveBuffer(
    List<StrokePoint> rawPoints, {
    required String colorHex,
    required double lineWidth,
    required String toolType,
    double opacity = 1.0,
    bool appendPredictedPoint = true,
  }) {
    if (rawPoints.isEmpty) return null;
    List<StrokePoint> pts = rawPoints;
    if (appendPredictedPoint && rawPoints.length >= 3) {
      final a = rawPoints[rawPoints.length - 2];
      final b = rawPoints.last;
      final dx = (b.x - a.x).clamp(-22.0, 22.0);
      final dy = (b.y - a.y).clamp(-22.0, 22.0);
      if (dx * dx + dy * dy >= 4.0) {
        pts = [
          ...rawPoints,
          StrokePoint(
            x: b.x + dx * 0.65,
            y: b.y + dy * 0.65,
            pressure: b.pressure,
            altitude: b.altitude,
            azimuth: b.azimuth,
            timestamp: b.timestamp + 0.008,
          ),
        ];
      }
    }

    final raw = _tessellateRaw(
      pts,
      colorHex: colorHex,
      lineWidth: lineWidth,
      toolType: toolType,
      opacity: opacity,
      fastLive: true,
    );
    if (raw == null || raw.positions.isEmpty) return null;
    return Vertices.raw(
      VertexMode.triangleStrip,
      Float32List.fromList(raw.positions),
      colors: Int32List.fromList(raw.colors),
    );
  }

  static _RawStrip? _tessellateRaw(
    List<StrokePoint> inputPoints, {
    required String colorHex,
    required double lineWidth,
    required String toolType,
    required double opacity,
    required bool fastLive,
    _RibbonRange? range,
  }) {
    final lowerTool = toolType.toLowerCase();
    final isHighlighter = lowerTool.contains('highlighter');
    final isFlatHighlighter = lowerTool == 'highlighter_flat';
    final preset = PenPresetConfig.byId(lowerTool);
    final isKnownPreset = PenPresetConfig.all.any((p) => p.id == lowerTool);
    final pressureCurve = isKnownPreset ? preset.pressureCurve : 0.75;
    final tiltScale = isKnownPreset ? preset.tiltResponse : 0.85;
    final taperStrength = isKnownPreset ? preset.taper : 0.35;
    final smoothingWeight = isKnownPreset ? preset.smoothing : 0.35;

    final List<StrokePoint> points;
    if (range != null) {
      points = inputPoints;
    } else if (fastLive && inputPoints.length > 36) {
      // Smooth only the trailing segment; whole-mesh reconstruction is still O(n).
      final split = inputPoints.length - 28;
      final prefix = inputPoints.sublist(0, split);
      final tail = StrokeSmoother.smooth(
        inputPoints.sublist(split),
        targetSegmentLength: 4.5,
        stabilizer: 0.0,
      );
      points = [...prefix, ...tail];
    } else {
      points = StrokeSmoother.smooth(
        inputPoints,
        targetSegmentLength: fastLive ? 4.5 : 3.0,
        stabilizer:
            fastLive ? 0.0 : (isHighlighter ? 0.45 : smoothingWeight * 0.5),
      );
    }
    if (points.isEmpty) return null;

    final baseRadius = lineWidth * 0.5;
    final supportsTilt = !isHighlighter && tiltScale > 0.02;
    final baseOpacity = isHighlighter
        ? (opacity < 0.99 ? opacity * 0.42 : 0.35)
        : (opacity * (isKnownPreset ? preset.opacity : 1.0)).clamp(0.05, 1.0);
    final baseColor = _parseHexColor(colorHex, alphaOverride: baseOpacity);

    final pos = <double>[];
    final cols = <int>[];

    if (points.length == 1) {
      final p = points.first;
      final tilt = supportsTilt ? _normalizedTilt(p.altitude) * tiltScale : 0.0;
      final r = _effectiveRadius(
        base: baseRadius,
        pressure: p.pressure,
        pressureCurve: pressureCurve,
        tilt: tilt,
        alignment: 1.0,
        isHighlighter: isHighlighter,
        taperScale: 1.0,
      );
      final argb = _shadedColor(baseColor, tilt).toARGB32();
      const segments = 10;
      for (int i = 0; i <= segments; i++) {
        final angle = (i / segments) * 2.0 * math.pi;
        pos.addAll([p.x + math.cos(angle) * r, p.y + math.sin(angle) * r]);
        cols.add(argb);
        pos.addAll([p.x, p.y]);
        cols.add(argb);
      }
      return _RawStrip(pos, cols);
    }

    final t0 = _safeNormalize(
      points[1].x - points[0].x,
      points[1].y - points[0].y,
      1.0,
      0.0,
    );
    final n0 = Offset(-t0.dy, t0.dx);
    final tilt0 =
        supportsTilt ? _normalizedTilt(points[0].altitude) * tiltScale : 0.0;
    final align0 = _azimuthAlignment(n0, points[0].azimuth);
    final r0 = _effectiveRadius(
      base: baseRadius,
      pressure: points[0].pressure,
      pressureCurve: pressureCurve,
      tilt: tilt0,
      alignment: align0,
      isHighlighter: isHighlighter,
      taperScale: taperStrength > 0 ? (1.0 - 0.52 * taperStrength) : 1.0,
    );
    final argb0 = _shadedColor(baseColor, tilt0).toARGB32();

    if (!isFlatHighlighter && (range?.head ?? true)) {
      const capSteps = 5;
      final baseStartAngle = math.atan2(n0.dy, n0.dx);
      for (int k = 0; k <= capSteps; k++) {
        final theta = baseStartAngle + (k / capSteps) * math.pi;
        pos.addAll([
          points[0].x + math.cos(theta) * r0,
          points[0].y + math.sin(theta) * r0,
        ]);
        cols.add(argb0);
        pos.addAll([points[0].x, points[0].y]);
        cols.add(argb0);
      }
    }

    final nPts = points.length;
    for (int i = range?.first ?? 0; i <= (range?.last ?? nPts - 1); i++) {
      Offset normal;
      double miterScale = 1.0;

      if (i == 0) {
        normal = n0;
      } else if (i == nPts - 1) {
        final tEnd = _safeNormalize(
          points[i].x - points[i - 1].x,
          points[i].y - points[i - 1].y,
          1.0,
          0.0,
        );
        normal = Offset(-tEnd.dy, tEnd.dx);
      } else {
        final inDir = _safeNormalize(
          points[i].x - points[i - 1].x,
          points[i].y - points[i - 1].y,
          1.0,
          0.0,
        );
        final outDir = _safeNormalize(
          points[i + 1].x - points[i].x,
          points[i + 1].y - points[i].y,
          inDir.dx,
          inDir.dy,
        );
        final tangent = _safeNormalize(
          inDir.dx + outDir.dx,
          inDir.dy + outDir.dy,
          inDir.dx,
          inDir.dy,
        );
        normal = Offset(-tangent.dy, tangent.dx);

        final inNormal = Offset(-inDir.dy, inDir.dx);
        final dot = math.max(
          normal.dx * inNormal.dx + normal.dy * inNormal.dy,
          0.5,
        );
        miterScale = 1.0 / dot;
      }

      // Apply subtle nib-angle modulation for Fountain / Calligraphy / Dip pens.
      double nibFactor = 1.0;
      if (isKnownPreset && preset.texture == PenTextureKind.fountainNib) {
        const nibAngle = math.pi / 4.0;
        final nibAlignment =
            (normal.dx * math.cos(nibAngle) + normal.dy * math.sin(nibAngle))
                .abs();
        nibFactor = 0.55 + 0.68 * nibAlignment;
      }

      // Compute head/tail taper if preset specifies taper.
      final progress = i / math.max(nPts - 1, 1);
      double taperFactor = 1.0;
      if (range != null && taperStrength > 0.05 && !isHighlighter) {
        // Fixed-length taper, independent of total stroke length. A frozen
        // section never changes its width when new samples arrive.
        final absolute = range.offset + i;
        final fromEnd = range.last - i;
        if (absolute < 8) {
          taperFactor = 1.0 - taperStrength * 0.52 * (1.0 - absolute / 8);
        }
        if (range.tail && fromEnd < 8) {
          taperFactor = math.min(
              taperFactor, 1.0 - taperStrength * 0.62 * (1.0 - fromEnd / 8));
        }
      } else if (range == null &&
          taperStrength > 0.05 &&
          !isHighlighter &&
          nPts > 6) {
        if (progress < 0.1) {
          taperFactor = 1.0 - taperStrength * 0.55 * (1.0 - (progress / 0.1));
        } else if (progress > 0.88) {
          taperFactor = 1.0 - taperStrength * 0.62 * ((progress - 0.88) / 0.12);
        }
      }

      final tilt =
          supportsTilt ? _normalizedTilt(points[i].altitude) * tiltScale : 0.0;
      final alignment = _azimuthAlignment(normal, points[i].azimuth);
      final r = _effectiveRadius(
            base: baseRadius,
            pressure: points[i].pressure,
            pressureCurve: pressureCurve,
            tilt: tilt,
            alignment: alignment,
            isHighlighter: isHighlighter,
            taperScale: taperFactor,
          ) *
          nibFactor;
      final textureAlpha =
          _textureAlphaFactor(preset.texture, (range?.offset ?? 0) + i);
      final argb = _shadedColor(
        baseColor.withValues(
            alpha: (baseColor.a * textureAlpha).clamp(0.08, 1.0)),
        tilt,
      ).toARGB32();

      final offset = normal * (r * miterScale);
      pos.addAll([
        points[i].x + offset.dx,
        points[i].y + offset.dy,
        points[i].x - offset.dx,
        points[i].y - offset.dy,
      ]);
      cols.addAll([argb, argb]);
    }

    final last = points.length - 1;
    final tEnd = _safeNormalize(
      points[last].x - points[last - 1].x,
      points[last].y - points[last - 1].y,
      1.0,
      0.0,
    );
    final nEnd = Offset(-tEnd.dy, tEnd.dx);
    final tiltEnd =
        supportsTilt ? _normalizedTilt(points[last].altitude) * tiltScale : 0.0;
    final alignEnd = _azimuthAlignment(nEnd, points[last].azimuth);
    final rEnd = _effectiveRadius(
      base: baseRadius,
      pressure: points[last].pressure,
      pressureCurve: pressureCurve,
      tilt: tiltEnd,
      alignment: alignEnd,
      isHighlighter: isHighlighter,
      taperScale: taperStrength > 0 ? (1.0 - 0.62 * taperStrength) : 1.0,
    );
    final argbEnd = _shadedColor(baseColor, tiltEnd).toARGB32();

    if (!isFlatHighlighter && (range?.tail ?? true)) {
      const capSteps = 5;
      final baseEndAngle = math.atan2(-nEnd.dy, -nEnd.dx);
      for (int k = 0; k <= capSteps; k++) {
        final theta = baseEndAngle + (k / capSteps) * math.pi;
        pos.addAll([
          points[last].x + math.cos(theta) * rEnd,
          points[last].y + math.sin(theta) * rEnd,
        ]);
        cols.add(argbEnd);
        pos.addAll([points[last].x, points[last].y]);
        cols.add(argbEnd);
      }
    }

    return _RawStrip(pos, cols);
  }

  static double _textureAlphaFactor(PenTextureKind texture, int index) {
    switch (texture) {
      case PenTextureKind.chalkGrain:
        return 0.72 + 0.28 * (((index * 37) % 10) / 10.0);
      case PenTextureKind.crayonWax:
        return 0.78 + 0.22 * (((index * 19) % 7) / 7.0);
      case PenTextureKind.dryBrush:
        return 0.86 + 0.14 * (((index * 13) % 5) / 5.0);
      case PenTextureKind.sketchLine:
        return 0.80 + 0.20 * (((index * 23) % 6) / 6.0);
      case PenTextureKind.watercolorWash:
      case PenTextureKind.inkWash:
      case PenTextureKind.graphite:
      case PenTextureKind.fountainNib:
      case PenTextureKind.smooth:
        return 1.0;
    }
  }

  static double _normalizedTilt(double altitude) {
    const minAngle = 0.25;
    const threshold = 1.22;
    if (altitude >= threshold) return 0.0;
    return ((threshold - altitude) / (threshold - minAngle)).clamp(0.0, 1.0);
  }

  static double _azimuthAlignment(Offset normal, double azimuth) {
    final ax = math.cos(azimuth);
    final ay = math.sin(azimuth);
    return (normal.dx * ax + normal.dy * ay).abs();
  }

  static double _effectiveRadius({
    required double base,
    required double pressure,
    required double pressureCurve,
    required double tilt,
    required double alignment,
    required bool isHighlighter,
    required double taperScale,
  }) {
    if (isHighlighter) return base;
    final clampedPressure = pressure.clamp(0.1, 2.5);
    final flatFloor = 1.0 - pressureCurve * 0.65;
    final pressureFactor =
        flatFloor + (pressureCurve * 0.65) * math.pow(clampedPressure, 0.75);
    final tiltCurve = tilt * tilt;
    final tiltExpansion = 1.0 + tiltCurve * (0.4 + 3.0 * alignment);
    return math.max(base * pressureFactor * tiltExpansion * taperScale, 0.45);
  }

  static Color _shadedColor(Color base, double tilt) {
    if (tilt <= 0.0) return base;
    final alphaScale = 1.0 - (0.68 * math.pow(tilt, 1.15));
    return base.withValues(alpha: (base.a * alphaScale).clamp(0.05, 1.0));
  }

  static Offset _safeNormalize(double dx, double dy, double fbX, double fbY) {
    final len = math.sqrt((dx) * (dx) + (dy) * (dy));
    return len > 0.0001 ? Offset(dx / len, dy / len) : Offset(fbX, fbY);
  }

  static Color _parseHexColor(String hex, {required double alphaOverride}) {
    final cleaned = hex.replaceAll('#', '').trim();
    final rgb = int.tryParse(cleaned, radix: 16) ?? 0x000000;
    return Color.fromRGBO(
      (rgb >> 16) & 0xFF,
      (rgb >> 8) & 0xFF,
      rgb & 0xFF,
      alphaOverride,
    );
  }
}

class _RawStrip {
  final List<double> positions;
  final List<int> colors;
  _RawStrip(this.positions, this.colors);
}

/// Immutable range of prepared points with contextual samples on either side.
class _RibbonRange {
  final int first, last, offset;
  final bool head, tail;
  const _RibbonRange(this.first, this.last, this.offset, this.head, this.tail);
}

/// Reuses completed ribbon chunks and rebuilds only the unfinished tail.
/// Each chunk and its successor share an identical cross-section, using
/// Catmull-Rom halo samples for tangents. There are no interior end caps or
/// overlapping triangles, including for translucent highlighter ink.
class IncrementalLiveMesh {
  static const int chunkSamples = 64;
  static const int lookaheadSamples = 12;
  final String colorHex;
  final double lineWidth;
  final String toolType;
  final double opacity;
  final List<Vertices> _frozen = [];
  Vertices? tail;
  int _start = 0;
  int _preparedStart = 0;
  int _previousCount = 0;
  int lastProcessedSamples = 0;

  IncrementalLiveMesh({
    required this.colorHex,
    required this.lineWidth,
    required this.toolType,
    this.opacity = 1.0,
  });

  // Read-only view of completed meshes, rebuilt only when a chunk is sealed.
  List<Vertices> _sealed = const [];
  List<Vertices> get frozenChunks => _sealed;

  void reset() {
    _frozen.clear();
    _sealed = const [];
    tail = null;
    _start = 0;
    _preparedStart = 0;
    _previousCount = 0;
    lastProcessedSamples = 0;
  }

  /// The caller owns an append-only raw buffer; reset when editing or snapping it.
  void update(List<StrokePoint> points) {
    if (points.length < _previousCount) reset();
    lastProcessedSamples = 0;
    if (points.isEmpty) {
      reset();
      return;
    }
    var sealed = false;
    while (points.length - 1 - _start >= chunkSamples + lookaheadSamples) {
      final end = _start + chunkSamples;
      final range = _mesh(points, end, tailCap: false);
      if (range.mesh != null) _frozen.add(range.mesh!);
      _preparedStart += range.span;
      _start = end;
      sealed = true;
    }
    if (sealed) _sealed = List<Vertices>.unmodifiable(_frozen);
    tail = _mesh(points, points.length - 1, tailCap: true).mesh;
    _previousCount = points.length;
  }

  ({Vertices? mesh, int span}) _mesh(List<StrokePoint> points, int end,
      {required bool tailCap}) {
    // Two-point halos ensure both sides use the same smoothed neighbors at
    // a shared section; the actual emitted range excludes the halo.
    final left = math.max(0, _start - 2);
    final right = math.min(points.length, end + 3);
    lastProcessedSamples += right - left;
    final prepared = StrokeSmoother.smooth(points.sublist(left, right),
        targetSegmentLength: 4.5, deduplicate: false);
    final first = prepared.indexWhere((p) => identical(p, points[_start]));
    final last = prepared.lastIndexWhere((p) => identical(p, points[end]));
    if (first < 0 || last < first)
      throw StateError('Missing incremental ribbon anchor');
    final raw = StrokeTessellator._tessellateRaw(prepared,
        colorHex: colorHex,
        lineWidth: lineWidth,
        toolType: toolType,
        opacity: opacity,
        fastLive: false,
        range: _RibbonRange(
            first, last, _preparedStart - first, _start == 0, tailCap));
    final mesh = raw == null || raw.positions.isEmpty
        ? null
        : Vertices.raw(
            VertexMode.triangleStrip, Float32List.fromList(raw.positions),
            colors: Int32List.fromList(raw.colors));
    return (mesh: mesh, span: last - first);
  }
}
