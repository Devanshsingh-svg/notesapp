import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../canvas/canvas_renderer.dart';
import '../canvas/stroke_spatial_index.dart';
import '../canvas/stroke_tile_cache.dart';
import '../engine/input_controller.dart';
import '../engine/stroke_tessellator.dart';
import '../models/notebook_models.dart';
import '../services/handwriting_ocr_service.dart';

enum CanvasToolMode {
  pen,
  pencil,
  highlighter,
  precisionEraser,
  strokeEraser,
}

class InfiniteNoteCanvas extends StatefulWidget {
  final NotePage page;
  final CanvasToolMode toolMode;
  final String selectedColorHex;
  final double lineWidth;
  final DrawingInputMode inputMode;
  final double simulatedTiltDegrees;
  final bool autoConvertToFont;
  final String activeFontFamily;
  final VoidCallback onHistoryChanged;
  final ValueChanged<double>? onZoomChanged;

  const InfiniteNoteCanvas({
    super.key,
    required this.page,
    required this.toolMode,
    required this.selectedColorHex,
    required this.lineWidth,
    required this.inputMode,
    required this.simulatedTiltDegrees,
    this.autoConvertToFont = false,
    this.activeFontFamily = 'Caveat',
    required this.onHistoryChanged,
    this.onZoomChanged,
  });

  @override
  State<InfiniteNoteCanvas> createState() => InfiniteNoteCanvasState();
}

class _CanvasHistoryEntry {
  final List<Stroke> strokes;
  final List<TextNoteBlock> textBlocks;

  _CanvasHistoryEntry({
    required List<Stroke> strokes,
    required List<TextNoteBlock> textBlocks,
  })  : strokes = List<Stroke>.from(strokes),
        textBlocks = textBlocks
            .map((b) => TextNoteBlock(
                  id: b.id,
                  text: b.text,
                  x: b.x,
                  y: b.y,
                  fontFamily: b.fontFamily,
                  fontSize: b.fontSize,
                  colorHex: b.colorHex,
                ))
            .toList();
}

class InfiniteNoteCanvasState extends State<InfiniteNoteCanvas> {
  final InputTouchFilter _touchFilter = InputTouchFilter();
  final VelocityPressureEstimator _pressureEstimator = VelocityPressureEstimator();

  ui.FragmentShader? _grainShader;

  Offset _cameraOffset = Offset.zero;
  double _zoom = 1.0;
  Offset _focalStart = Offset.zero;
  Offset _offsetStart = Offset.zero;
  double _zoomStart = 1.0;
  Size _screenSize = Size.zero;

  /// Committed strokes are rasterized into tiles; the live stroke is drawn
  /// incrementally on top.
  ui.Vertices? _activeVertices;
  Stroke? _currentStroke;
  Offset? _eraserCursorWorld;

  final StrokeSpatialIndex _spatialIndex = StrokeSpatialIndex();
  late final StrokeTileCache _tileCache;
  final Set<TileKey> _pendingTiles = {};

  int _zoomBucket = 4;
  int _textRevision = 0;

  final List<String> _pendingAutoConvertIds = [];
  Timer? _autoConvertTimer;
  bool _isAutoConverting = false;

  bool get canUndo => _undoStack.isNotEmpty;
  bool get canRedo => _redoStack.isNotEmpty;
  double get zoom => _zoom;

  final List<_CanvasHistoryEntry> _undoStack = [];
  final List<_CanvasHistoryEntry> _redoStack = [];

  @override
  void initState() {
    super.initState();
    _tileCache = StrokeTileCache(rasterize: _rasterizeTile);
    _loadGrainShader();
    _rebuildIndex();
  }

  @override
  void dispose() {
    _autoConvertTimer?.cancel();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant InfiniteNoteCanvas oldWidget) {
    super.didUpdateWidget(oldWidget);
    _touchFilter.inputMode = widget.inputMode;
    if (oldWidget.page.id != widget.page.id ||
        (oldWidget.autoConvertToFont && !widget.autoConvertToFont)) {
      _autoConvertTimer?.cancel();
      _pendingAutoConvertIds.clear();
    }
    final bucket = _bucketForZoom(_zoom);
    if (oldWidget.page.id != widget.page.id || bucket != _zoomBucket) {
      _zoomBucket = bucket;
      _pendingTiles.clear();
      _rebuildIndex();
    }
  }

  Future<void> _loadGrainShader() async {
    try {
      final program = await ui.FragmentProgram.fromAsset('shaders/paper_grain.frag');
      if (mounted) {
        setState(() {
          _grainShader = program.fragmentShader();
        });
      }
    } catch (e) {
      debugPrint('Paper grain shader fallback active: $e');
    }
  }

  Offset _screenToWorld(Offset screenPos) => (screenPos - _cameraOffset) / _zoom;

  int _bucketForZoom(double z) => (z * 4).round().clamp(0, 6);

  Rect _visibleWorld() => Rect.fromLTWH(
        -_cameraOffset.dx / _zoom,
        -_cameraOffset.dy / _zoom,
        _screenSize.width / _zoom,
        _screenSize.height / _zoom,
      );

  void resetZoom() {
    setState(() {
      _cameraOffset = Offset.zero;
      _zoom = 1.0;
      _zoomBucket = _bucketForZoom(1.0);
    });
    widget.onZoomChanged?.call(1.0);
    _pendingTiles.clear();
    _rebuildIndex();
  }

  void refreshFromModel() {
    _rebuildIndex();
    setState(() {});
  }

  /// Rebuild the spatial index from the current page and drop stale tiles.
  void _rebuildIndex() {
    _tileCache.disposePage(widget.page.id);
    _spatialIndex.clear();
    for (final s in widget.page.strokes) {
      _spatialIndex.insert(s);
    }
    _ensureTiles(_visibleWorld());
  }

  /// Mark every tile overlapping [worldRect] dirty so it gets re-rasterized.
  void _markDirty(Rect worldRect) {
    _tileCache.markDirty(widget.page.id, worldRect);
    _ensureTiles(_visibleWorld());
  }

  /// Kick off rasterization for any visible tile that isn't resident or already
  /// pending. Completed tiles trigger a repaint via [setState].
  void _ensureTiles(Rect visibleWorld) {
    if (_screenSize.isEmpty) return;
    final tx0 = StrokeTileCache.tileCoord(visibleWorld.left);
    final ty0 = StrokeTileCache.tileCoord(visibleWorld.top);
    final tx1 = StrokeTileCache.tileCoord(visibleWorld.right);
    final ty1 = StrokeTileCache.tileCoord(visibleWorld.bottom);
    var scheduled = 0;
    for (var ty = ty0; ty <= ty1; ty++) {
      for (var tx = tx0; tx <= tx1; tx++) {
        if (scheduled > 16) break;
        final key = TileKey(
          pageId: widget.page.id,
          tileX: tx,
          tileY: ty,
          zoomBucket: _zoomBucket,
        );
        if (_tileCache.resident(key) != null || _pendingTiles.contains(key)) {
          continue;
        }
        _pendingTiles.add(key);
        scheduled++;
        _tileCache.getTile(key).then((_) {
          if (!mounted) return;
          _pendingTiles.remove(key);
          setState(() {});
        });
      }
      if (scheduled > 16) break;
    }
  }

  void _pushUndoSnapshot() {
    _undoStack.add(_CanvasHistoryEntry(
      strokes: widget.page.strokes,
      textBlocks: widget.page.textBlocks,
    ));
    _redoStack.clear();
  }

  void undo() {
    if (_undoStack.isEmpty) return;
    _autoConvertTimer?.cancel();
    _pendingAutoConvertIds.clear();
    _redoStack.add(_CanvasHistoryEntry(
      strokes: widget.page.strokes,
      textBlocks: widget.page.textBlocks,
    ));
    final prev = _undoStack.removeLast();
    widget.page.strokes = prev.strokes;
    widget.page.textBlocks = prev.textBlocks;
    _textRevision++;
    _rebuildIndex();
    widget.onHistoryChanged();
    setState(() {});
  }

  void redo() {
    if (_redoStack.isEmpty) return;
    _autoConvertTimer?.cancel();
    _pendingAutoConvertIds.clear();
    _undoStack.add(_CanvasHistoryEntry(
      strokes: widget.page.strokes,
      textBlocks: widget.page.textBlocks,
    ));
    final next = _redoStack.removeLast();
    widget.page.strokes = next.strokes;
    widget.page.textBlocks = next.textBlocks;
    _textRevision++;
    _rebuildIndex();
    widget.onHistoryChanged();
    setState(() {});
  }

  void applyOcrTextBlocks(
    List<TextNoteBlock> blocks, {
    bool replaceStrokes = true,
  }) {
    _autoConvertTimer?.cancel();
    _pendingAutoConvertIds.clear();
    _pushUndoSnapshot();
    if (replaceStrokes && widget.page.strokes.isNotEmpty) {
      widget.page.strokes = [];
      _rebuildIndex();
    }
    widget.page.textBlocks.addAll(blocks);
    _textRevision++;
    widget.onHistoryChanged();
    setState(() {});
  }

  void clearPage() {
    if (widget.page.strokes.isEmpty && widget.page.textBlocks.isEmpty) return;
    _autoConvertTimer?.cancel();
    _pendingAutoConvertIds.clear();
    _pushUndoSnapshot();
    widget.page.strokes = [];
    widget.page.textBlocks = [];
    _textRevision++;
    _rebuildIndex();
    widget.onHistoryChanged();
    setState(() {});
  }

  void _onPointerDown(PointerDownEvent event) {
    _touchFilter.inputMode = widget.inputMode;
    _touchFilter.registerPointerDown(event);
    if (!_touchFilter.shouldAcceptDrawingEvent(event)) return;

    _autoConvertTimer?.cancel();
    final worldPos = _screenToWorld(event.localPosition);

    if (widget.toolMode == CanvasToolMode.strokeEraser ||
        widget.toolMode == CanvasToolMode.precisionEraser) {
      setState(() => _eraserCursorWorld = worldPos);
      _applyEraser(worldPos);
      return;
    }

    _pressureEstimator.reset();
    final isHighlighter = widget.toolMode == CanvasToolMode.highlighter;
    final isPencil = widget.toolMode == CanvasToolMode.pencil;
    final effectiveTilt = isPencil
        ? math.min(widget.simulatedTiltDegrees, 42.0)
        : widget.simulatedTiltDegrees;
    final simTiltRad = effectiveTilt * math.pi / 180.0;

    final firstPoint = UnifiedStylusAdapter.toStrokePoint(
      event: event,
      canvasPos: worldPos,
      pressureEstimator: _pressureEstimator,
      simulatedTiltRadians: simTiltRad,
    );

    _currentStroke = Stroke(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      points: [firstPoint],
      colorHex: widget.selectedColorHex,
      lineWidth: isHighlighter ? math.max(widget.lineWidth * 3.2, 16.0) : widget.lineWidth,
      toolType: isHighlighter ? 'highlighter' : (isPencil ? 'pencil' : 'pen'),
      timestamp: firstPoint.timestamp,
    );

    _activeVertices = StrokeTessellator.tessellateSingle(_currentStroke!);
    setState(() {});
  }

  void _onPointerMove(PointerMoveEvent event) {
    if (!_touchFilter.shouldAcceptDrawingEvent(event)) return;
    final worldPos = _screenToWorld(event.localPosition);

    if (widget.toolMode == CanvasToolMode.strokeEraser ||
        widget.toolMode == CanvasToolMode.precisionEraser) {
      setState(() => _eraserCursorWorld = worldPos);
      _applyEraser(worldPos);
      return;
    }

    if (_currentStroke == null) return;
    final isPencil = widget.toolMode == CanvasToolMode.pencil;
    final effectiveTilt = isPencil
        ? math.min(widget.simulatedTiltDegrees, 42.0)
        : widget.simulatedTiltDegrees;
    final simTiltRad = effectiveTilt * math.pi / 180.0;

    final pt = UnifiedStylusAdapter.toStrokePoint(
      event: event,
      canvasPos: worldPos,
      pressureEstimator: _pressureEstimator,
      simulatedTiltRadians: simTiltRad,
    );

    final updatedPoints = [..._currentStroke!.points, pt];
    _currentStroke = Stroke(
      id: _currentStroke!.id,
      points: updatedPoints,
      colorHex: _currentStroke!.colorHex,
      lineWidth: _currentStroke!.lineWidth,
      toolType: _currentStroke!.toolType,
      timestamp: _currentStroke!.timestamp,
    );

    _activeVertices = StrokeTessellator.tessellateSingle(_currentStroke!);
    setState(() {});
  }

  void _onPointerUp(PointerUpEvent event) {
    _touchFilter.registerPointerUpOrCancel(event);

    if (_eraserCursorWorld != null) {
      setState(() => _eraserCursorWorld = null);
    }

    if (_currentStroke != null) {
      final stroke = _currentStroke!;
      _pushUndoSnapshot();
      widget.page.strokes.add(stroke);
      _spatialIndex.insert(stroke);
      _markDirty(stroke.bounds);
      _currentStroke = null;
      _activeVertices = null;
      widget.onHistoryChanged();
      setState(() {});

      if (widget.autoConvertToFont &&
          (widget.toolMode == CanvasToolMode.pen ||
              widget.toolMode == CanvasToolMode.pencil ||
              widget.toolMode == CanvasToolMode.highlighter)) {
        _pendingAutoConvertIds.add(stroke.id);
        final delayMs =
            HandwritingOcrService.instance.digitalInkReady.value ? 950 : 1150;
        _autoConvertTimer?.cancel();
        _autoConvertTimer = Timer(Duration(milliseconds: delayMs), _runAutoConvert);
      }
    }
  }

  Future<void> _runAutoConvert() async {
    if (_isAutoConverting || _currentStroke != null) return;
    if (_pendingAutoConvertIds.isEmpty) return;

    final pendingIds = Set<String>.from(_pendingAutoConvertIds);
    final pendingStrokes =
        widget.page.strokes.where((s) => pendingIds.contains(s.id)).toList();
    if (pendingStrokes.isEmpty) {
      _pendingAutoConvertIds.clear();
      return;
    }

    _pendingAutoConvertIds.clear();
    _isAutoConverting = true;
    try {
      final preContext = widget.page.textBlocks.isNotEmpty
          ? widget.page.textBlocks.last.text
          : null;
      final result = await HandwritingOcrService.instance.recognizeStrokeSubset(
        pendingStrokes,
        preContext: preContext,
        tempKey: widget.page.id,
      );
      if (!mounted || result.fullText.isEmpty) return;

      final stillPresent =
          widget.page.strokes.any((s) => pendingIds.contains(s.id));
      if (!stillPresent) return;

      _pushUndoSnapshot();
      for (final s in pendingStrokes) {
        _spatialIndex.remove(s.id);
      }
      widget.page.strokes.removeWhere((s) => pendingIds.contains(s.id));
      _markDirty(result.strokesBounds);

      final colorHex = pendingStrokes.last.colorHex;
      if (result.blocks.isNotEmpty) {
        for (int i = 0; i < result.blocks.length; i++) {
          final b = result.blocks[i];
          final lines = b.text.split('\n').length;
          final estimatedSize =
              ((b.worldRect.height / math.max(lines, 1)) * 0.72)
                  .clamp(18.0, 40.0);
          widget.page.textBlocks.add(TextNoteBlock(
            id: 'auto_${DateTime.now().microsecondsSinceEpoch}_$i',
            text: b.text,
            x: b.worldRect.left,
            y: b.worldRect.top,
            fontFamily: widget.activeFontFamily,
            fontSize: estimatedSize,
            colorHex: colorHex,
          ));
        }
      } else {
        widget.page.textBlocks.add(TextNoteBlock(
          id: 'auto_${DateTime.now().microsecondsSinceEpoch}',
          text: result.fullText,
          x: result.strokesBounds.left,
          y: result.strokesBounds.top,
          fontFamily: widget.activeFontFamily,
          fontSize: 24.0,
          colorHex: colorHex,
        ));
      }

      _textRevision++;
      widget.onHistoryChanged();
      setState(() {});
    } finally {
      _isAutoConverting = false;
      if (_pendingAutoConvertIds.isNotEmpty && _currentStroke == null) {
        _autoConvertTimer?.cancel();
        _autoConvertTimer =
            Timer(const Duration(milliseconds: 1200), _runAutoConvert);
      }
    }
  }

  void _onPointerCancel(PointerCancelEvent event) {
    _touchFilter.registerPointerUpOrCancel(event);
    _currentStroke = null;
    _activeVertices = null;
    _eraserCursorWorld = null;
    setState(() {});
  }

  void _applyEraser(Offset worldPos) {
    final radius = 18.0 / _zoom;
    final hitBox = Rect.fromCircle(center: worldPos, radius: radius);

    final previous = List<Stroke>.from(widget.page.strokes);

    if (widget.toolMode == CanvasToolMode.strokeEraser) {
      final hitIds = _spatialIndex.hitTestCircle(worldPos, radius);
      final hitText = widget.page.textBlocks.any((b) {
        final lines = b.text.split('\n');
        final maxCols = lines.fold<int>(1, (m, l) => math.max(m, l.length));
        final approxRect = Rect.fromLTWH(
          b.x,
          b.y,
          maxCols * b.fontSize * 0.65,
          lines.length * b.fontSize * 1.35,
        ).inflate(radius);
        return approxRect.contains(worldPos);
      });
      if (hitIds.isNotEmpty || hitText) {
        _pushUndoSnapshot();
      }
      if (hitIds.isNotEmpty) {
        widget.page.strokes.removeWhere((s) => hitIds.contains(s.id));
        for (final id in hitIds) {
          _spatialIndex.remove(id);
        }
        for (final id in hitIds) {
          final s = previous.firstWhere((p) => p.id == id);
          _markDirty(s.bounds);
        }
      }
      if (hitText) {
        widget.page.textBlocks.removeWhere((b) {
          final lines = b.text.split('\n');
          final maxCols = lines.fold<int>(1, (m, l) => math.max(m, l.length));
          final approxRect = Rect.fromLTWH(
            b.x,
            b.y,
            maxCols * b.fontSize * 0.65,
            lines.length * b.fontSize * 1.35,
          ).inflate(radius);
          return approxRect.contains(worldPos);
        });
        _textRevision++;
      }
      if (hitIds.isNotEmpty || hitText) {
        widget.onHistoryChanged();
        setState(() {});
      }
      return;
    }

    // Precision eraser: cut segments at the cursor, only for strokes whose
    // expanded AABB overlaps the eraser footprint (candidates from the index).
    final candidateIds = _spatialIndex.queryRect(hitBox);
    if (candidateIds.isEmpty) return;

    final updated = <Stroke>[];
    for (final stroke in previous) {
      if (!candidateIds.contains(stroke.id)) {
        updated.add(stroke);
        continue;
      }
      final segments = <List<StrokePoint>>[];
      var currentSeg = <StrokePoint>[];
      for (final pt in stroke.points) {
        if ((pt.offset - worldPos).distance <= radius) {
          if (currentSeg.isNotEmpty) {
            segments.add(currentSeg);
            currentSeg = [];
          }
        } else {
          currentSeg.add(pt);
        }
      }
      if (currentSeg.isNotEmpty) segments.add(currentSeg);
      for (int i = 0; i < segments.length; i++) {
        if (segments[i].length > 1) {
          updated.add(Stroke(
            id: (i == 0 && segments.length == 1)
                ? stroke.id
                : '${stroke.id}_seg_$i',
            points: segments[i],
            colorHex: stroke.colorHex,
            lineWidth: stroke.lineWidth,
            toolType: stroke.toolType,
            timestamp: stroke.timestamp,
          ));
        }
      }
    }

    if (updated.length != previous.length ||
        !_sameStrokeIds(previous, updated)) {
      final removedIds = previous
          .where((p) => !updated.any((u) => u.id == p.id))
          .map((p) => p.id)
          .toSet();
      for (final id in removedIds) {
        _spatialIndex.remove(id);
      }
      for (final s in previous) {
        if (removedIds.contains(s.id)) {
          _markDirty(s.bounds);
        }
      }
      _pushUndoSnapshot();
      widget.page.strokes = updated;
      widget.onHistoryChanged();
      setState(() {});
    }
  }

  bool _sameStrokeIds(List<Stroke> a, List<Stroke> b) {
    if (a.length != b.length) return false;
    for (int i = 0; i < a.length; i++) {
      if (a[i].id != b[i].id || a[i].points.length != b[i].points.length) {
        return false;
      }
    }
    return true;
  }

  /// Renders one cache tile: all committed strokes overlapping the tile's world
  /// rect, tessellated and drawn into an offscreen [ui.Image].
  Future<ui.Image> _rasterizeTile(TileKey key) async {
    final scale = (key.zoomBucket / 2.0).clamp(1.0, 3.0);
    final tileLogical = kTileSize.toDouble();
    final worldRect = Rect.fromLTWH(
      key.tileX * tileLogical,
      key.tileY * tileLogical,
      tileLogical,
      tileLogical,
    );
    final imageSize = (tileLogical * scale).round();

    final ids = _spatialIndex.queryRect(worldRect);
    final strokes = <Stroke>[];
    for (final id in ids) {
      final s = _spatialIndex.stroke(id);
      if (s != null) strokes.add(s);
    }

    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.save();
    canvas.clipRect(
      Rect.fromLTWH(0, 0, imageSize.toDouble(), imageSize.toDouble()),
    );
    canvas.scale(scale);
    canvas.translate(-worldRect.left, -worldRect.top);

    final solidPaint = Paint()..isAntiAlias = true;
    Paint? grainPaint;
    final shader = _grainShader;
    if (shader != null) {
      shader
        ..setFloat(0, -worldRect.left * scale)
        ..setFloat(1, -worldRect.top * scale)
        ..setFloat(2, scale)
        ..setFloat(3, 1.0)
        ..setFloat(4, 0.85);
      grainPaint = Paint()
        ..isAntiAlias = true
        ..shader = shader;
    }

    for (final stroke in strokes) {
      final isHighlighter = stroke.toolType.toLowerCase() == 'highlighter';
      final vertices = StrokeTessellator.tessellateSingle(stroke);
      if (vertices == null) continue;

      if (stroke.hasTiltShading && grainPaint != null) {
        canvas.drawVertices(vertices, BlendMode.modulate, grainPaint);
      } else {
        final paint = solidPaint
          ..color = _parseStrokeColor(stroke.colorHex)
              .withValues(alpha: isHighlighter ? 0.35 : 1.0);
        canvas.drawVertices(vertices, BlendMode.srcOver, paint);
      }
    }
    canvas.restore();

    final picture = recorder.endRecording();
    final image = await picture.toImage(imageSize, imageSize);
    return image;
  }

  @override
  Widget build(BuildContext context) {
    _screenSize = MediaQuery.sizeOf(context);
    final dpr = MediaQuery.devicePixelRatioOf(context);
    _ensureTiles(_visibleWorld());

    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: _onPointerDown,
      onPointerMove: _onPointerMove,
      onPointerUp: _onPointerUp,
      onPointerCancel: _onPointerCancel,
      onPointerSignal: (signal) {
        if (signal is PointerScrollEvent) {
          final scaleFactor = signal.scrollDelta.dy > 0 ? 0.92 : 1.08;
          final newZoom = (_zoom * scaleFactor).clamp(0.25, 5.0);
          final focal = signal.localPosition;
          final bucket = _bucketForZoom(newZoom);
          setState(() {
            _cameraOffset = focal - ((focal - _cameraOffset) / _zoom) * newZoom;
            _zoom = newZoom;
            _zoomBucket = bucket;
          });
          widget.onZoomChanged?.call(newZoom);
          _pendingTiles.clear();
          _ensureTiles(_visibleWorld());
        }
      },
      child: GestureDetector(
        onScaleStart: (details) {
          if (widget.inputMode == DrawingInputMode.universalStylus &&
              details.pointerCount < 2) {
            return;
          }
          _focalStart = details.localFocalPoint;
          _offsetStart = _cameraOffset;
          _zoomStart = _zoom;
        },
        onScaleUpdate: (details) {
          if (widget.inputMode == DrawingInputMode.universalStylus &&
              details.pointerCount < 2) {
            return;
          }
          final newZoom = (_zoomStart * details.scale).clamp(0.25, 5.0);
          final focalDelta = details.localFocalPoint - _focalStart;
          final bucket = _bucketForZoom(newZoom);
          setState(() {
            _zoom = newZoom;
            _cameraOffset = _offsetStart + focalDelta;
            _zoomBucket = bucket;
          });
          widget.onZoomChanged?.call(newZoom);
          _pendingTiles.clear();
          _ensureTiles(_visibleWorld());
        },
        child: CustomPaint(
          painter: CanvasRenderer(
            paperConfig: widget.page.paperConfig,
            cameraOffset: _cameraOffset,
            zoom: _zoom,
            devicePixelRatio: dpr,
            tileCache: _tileCache,
            pageId: widget.page.id,
            zoomBucket: _zoomBucket,
            cacheRevision: _tileCache.rasterizeCount,
            textBlocks: widget.page.textBlocks,
            textRevision: _textRevision,
            grainShader: _grainShader,
            activeVertices: _activeVertices,
            activeIsTilted: _currentStroke?.hasTiltShading ?? false,
            eraserCursorWorld: _eraserCursorWorld,
            eraserRadius: 18.0 / _zoom,
          ),
          size: Size.infinite,
        ),
      ),
    );
  }
}

Color _parseStrokeColor(String hex) {
  final clean = hex.replaceAll('#', '').trim();
  final rgb = int.tryParse(clean, radix: 16) ?? 0x000000;
  return Color.fromRGBO(
    (rgb >> 16) & 0xFF,
    (rgb >> 8) & 0xFF,
    rgb & 0xFF,
    1.0,
  );
}
