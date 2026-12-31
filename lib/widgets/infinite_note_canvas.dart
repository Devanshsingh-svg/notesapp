import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/scheduler.dart';

import '../canvas/canvas_renderer.dart';
import '../canvas/stroke_spatial_index.dart';
import '../canvas/stroke_tile_cache.dart';
import '../engine/input_controller.dart';
import '../engine/stroke_smoother.dart';
import '../engine/stroke_tessellator.dart';
import '../models/notebook_models.dart';
import '../perf/inkwell_perf_monitor.dart';
import '../services/handwriting_ocr_service.dart';
import '../services/live_ocr_review.dart';
import 'handwriting_review_sheet.dart';

typedef LiveOcrRecognizer = Future<OcrPageResult?> Function(
  OcrRequestToken token,
  List<Stroke> strokes,
  double debounceMs,
  String? preContext,
);

enum CanvasToolMode {
  pen,
  pencil,
  highlighter,
  precisionEraser,
  strokeEraser,
  lasso,
  shape,
  textBox,
  sticker,
  stickyNote,
  laser,
  pan,
}

enum CanvasShapeType {
  line('Line'),
  curve('Curve'),
  rectangle('Rectangle'),
  circle('Circle'),
  triangle('Triangle'),
  arrow('Arrow'),
  star('Star'),
  speechBubble('Bubble'),
  graphAxes('Axes');

  final String label;
  const CanvasShapeType(this.label);
}

enum PenBrushStyle {
  standard('Standard'),
  fountain('Fountain'),
  dashed('Dashed');

  final String label;
  const PenBrushStyle(this.label);
}

class InfiniteNoteCanvas extends StatefulWidget {
  final NotePage page;
  final CanvasToolMode toolMode;
  final CanvasShapeType shapeType;
  final PenBrushStyle brushStyle;
  final String activePenId;
  final String selectedColorHex;
  final double lineWidth;
  final double strokeOpacity;
  final double stabilizerStrength;
  final double eraserSize;
  final bool eraserPencilOnly;
  final bool flatHighlighter;
  final bool highlighterStraightLine;
  final bool snapFreehandToShape;
  final bool shapeFilled;
  final DrawingInputMode inputMode;
  final double simulatedTiltDegrees;
  final bool autoConvertToFont;

  /// Disable for explicit proposal review in host integrations.
  final bool autoApplyRecognizedText;

  /// Bottom clearance reserved for controls owned by the host workspace.
  final double reviewBottomInset;

  /// Optional recognition adapter for platform integration and deterministic tests.
  final LiveOcrRecognizer? liveOcrRecognizer;
  final bool beautifyHandwriting;
  final bool eraseHighlighterOnly;
  final String activeFontFamily;
  final String selectedSticker;
  final bool showRuler;
  final bool karaokeSyncMode;
  final int? Function()? activeAudioOffsetProvider;
  final String? Function()? activeAudioRecordingIdProvider;
  final ValueChanged<int>? onStrokeAudioSeek;
  final void Function(String? recordingId, int offsetMs)?
      onStrokeAudioSeekWithRecording;
  final ValueChanged<bool>? onSelectionChanged;
  final VoidCallback? onThreeFingerTap;
  final void Function(CanvasImageItem image)? onImageTapped;
  final Future<void> Function(Offset worldPos, TextNoteBlock? existing)?
      onTextBoxRequested;
  final Future<void> Function(Offset worldPos, StickyNoteItem? existing)?
      onStickyNoteRequested;
  final VoidCallback onHistoryChanged;
  final ValueChanged<double>? onZoomChanged;

  const InfiniteNoteCanvas({
    super.key,
    required this.page,
    required this.toolMode,
    this.shapeType = CanvasShapeType.line,
    this.brushStyle = PenBrushStyle.standard,
    this.activePenId = 'gel',
    required this.selectedColorHex,
    required this.lineWidth,
    this.strokeOpacity = 1.0,
    this.stabilizerStrength = 0.35,
    this.eraserSize = 18.0,
    this.eraserPencilOnly = false,
    this.flatHighlighter = false,
    this.highlighterStraightLine = true,
    this.snapFreehandToShape = true,
    this.shapeFilled = false,
    required this.inputMode,
    required this.simulatedTiltDegrees,
    this.autoConvertToFont = false,
    this.autoApplyRecognizedText = true,
    this.reviewBottomInset = 12,
    this.liveOcrRecognizer,
    this.beautifyHandwriting = false,
    this.eraseHighlighterOnly = false,
    this.activeFontFamily = 'Caveat',
    this.selectedSticker = '⭐',
    this.showRuler = false,
    this.karaokeSyncMode = false,
    this.activeAudioOffsetProvider,
    this.activeAudioRecordingIdProvider,
    this.onStrokeAudioSeek,
    this.onStrokeAudioSeekWithRecording,
    this.onSelectionChanged,
    this.onThreeFingerTap,
    this.onImageTapped,
    this.onTextBoxRequested,
    this.onStickyNoteRequested,
    required this.onHistoryChanged,
    this.onZoomChanged,
  });

  @override
  State<InfiniteNoteCanvas> createState() => InfiniteNoteCanvasState();
}

/// Compact history entry storing O(1) stroke/text/sticker deltas for single
/// draw/erase actions, with snapshot fallback only for bulk page operations.
class _CanvasHistoryEntry {
  final Stroke? addedStroke;
  final Stroke? removedStroke;
  final TextNoteBlock? addedText;
  final TextNoteBlock? removedText;
  final StickerItem? addedSticker;
  final StickerItem? removedSticker;
  final List<Stroke>? snapshotStrokes;
  final List<TextNoteBlock>? snapshotTexts;
  final List<StickerItem>? snapshotStickers;

  bool get isSnapshot => snapshotStrokes != null;

  _CanvasHistoryEntry.delta({
    this.addedStroke,
    this.removedStroke,
    this.addedSticker,
  })  : addedText = null,
        removedText = null,
        removedSticker = null,
        snapshotStrokes = null,
        snapshotTexts = null,
        snapshotStickers = null;

  _CanvasHistoryEntry.snapshot({
    required List<Stroke> strokes,
    required List<TextNoteBlock> textBlocks,
    required List<StickerItem> stickers,
  })  : addedStroke = null,
        removedStroke = null,
        addedText = null,
        removedText = null,
        addedSticker = null,
        removedSticker = null,
        snapshotStrokes = List<Stroke>.from(strokes),
        snapshotTexts = textBlocks
            .map(
              (b) => TextNoteBlock(
                id: b.id,
                text: b.text,
                x: b.x,
                y: b.y,
                fontFamily: b.fontFamily,
                fontSize: b.fontSize,
                colorHex: b.colorHex,
                textAlign: b.textAlign,
                listType: b.listType,
              ),
            )
            .toList(),
        snapshotStickers = stickers
            .map(
              (s) => StickerItem(
                id: s.id,
                content: s.content,
                x: s.x,
                y: s.y,
                size: s.size,
              ),
            )
            .toList();
}

class InfiniteNoteCanvasState extends State<InfiniteNoteCanvas>
    with TickerProviderStateMixin {
  static const int maxUndoSteps = 200;
  static final List<Stroke> _clipboardStrokes = [];
  static final List<TextNoteBlock> _clipboardTexts = [];
  static final List<StickerItem> _clipboardStickers = [];

  final InputTouchFilter _touchFilter = InputTouchFilter();
  final VelocityPressureEstimator _pressureEstimator =
      VelocityPressureEstimator();

  final CanvasRenderFrameState _frameState = CanvasRenderFrameState();

  ui.FragmentShader? _grainShader;
  ui.Image? _bgPageImage;
  String? _loadedBgPath;

  Offset get _cameraOffset => _frameState.cameraOffset;
  set _cameraOffset(Offset v) => _frameState.cameraOffset = v;
  double get _zoom => _frameState.zoom;
  set _zoom(double v) => _frameState.zoom = v;
  Offset _focalStart = Offset.zero;
  Offset _offsetStart = Offset.zero;
  double _zoomStart = 1.0;
  bool _isScalingOrPanning = false;
  Size _screenSize = Size.zero;

  // Mutable hot-path active stroke buffer (zero per-move list/Stroke allocation)
  final List<StrokePoint> _activePoints = [];
  String? _activeStrokeId;
  String _activeStrokeColorHex = '#222222';
  double _activeStrokeWidth = 3.0;
  String _activeStrokeToolType = 'gel';
  double _activeStrokeTimestamp = 0.0;
  int? _activeStrokeAudioOffsetMs;
  String? _activeStrokeAudioRecordingId;
  double _activeStrokeOpacity = 1.0;
  bool _activeStrokeIsFilled = false;
  bool _isDrawingLiveStroke = false;
  int? _interactionPointer;
  PointerDeviceKind? _interactionKind;
  int? _liveMeshFrameId;
  IncrementalLiveMesh? _incrementalMesh;

  void _updateLiveMesh({bool reset = false}) {
    if (reset || _incrementalMesh == null) {
      _incrementalMesh = IncrementalLiveMesh(
        colorHex: _activeStrokeColorHex,
        lineWidth: _activeStrokeWidth,
        toolType: _activeStrokeToolType,
        opacity: _activeStrokeOpacity,
      );
    }
    final mesh = _incrementalMesh!;
    final sw = Stopwatch()..start();
    mesh.update(_activePoints);
    sw.stop();
    _frameState.activeMeshChunks = mesh.frozenChunks;
    _frameState.activeVertices = mesh.tail;
    InkwellPerfMonitor.instance
        .recordLiveMeshMs(sw.elapsedMicroseconds / 1000.0);
  }

  bool get _stylusInteraction =>
      _interactionKind == PointerDeviceKind.stylus ||
      _interactionKind == PointerDeviceKind.invertedStylus;

  void _cancelLiveMeshFrame() {
    final id = _liveMeshFrameId;
    if (id != null) SchedulerBinding.instance.cancelFrameCallbackWithId(id);
    _liveMeshFrameId = null;
  }

  // Retain every accepted input point, but tessellate at most once per display frame.
  void _scheduleLiveMesh() {
    if (_liveMeshFrameId != null) return;
    _liveMeshFrameId = SchedulerBinding.instance.scheduleFrameCallback((_) {
      _liveMeshFrameId = null;
      if (!mounted || !_isDrawingLiveStroke || _activePoints.isEmpty) return;
      _updateLiveMesh();
      _frameState.notifyLiveOnly();
    });
  }

  // Legacy holder for shape preview tool
  Stroke? _currentStroke;

  // Hold-still straight-line / snap-shape recognition
  Timer? _holdStillTimer;
  Offset? _holdAnchorWorld;
  bool _snappedDuringHold = false;

  // Multi-finger focus mode gesture detection + Pan inertia
  final Set<int> _activeTouchPointers = {};
  int _maxTouchPointersInGesture = 0;
  DateTime? _touchGestureStart;
  bool _panDragging = false;
  Offset? _lastPanScreen;
  Offset _panVelocity = Offset.zero;
  DateTime? _lastPanTime;
  late final AnimationController _panInertiaCtrl;
  Offset _inertiaOrigin = Offset.zero;
  Timer? _zoomDebounceTimer;

  // Shape drawing state
  Offset? _shapeStartWorld;

  // Lasso & selection state
  final List<Offset> _lassoPoints = [];
  Set<String> _selectedStrokeIds = {};
  Set<String> _selectedTextIds = {};
  Set<String> _selectedStickerIds = {};
  bool _draggingSelection = false;
  Offset? _lastDragWorld;

  // Text / Sticker / StickyNote / Image dragging
  TextNoteBlock? _draggingTextBlock;
  StickerItem? _draggingSticker;
  StickyNoteItem? _draggingStickyNote;
  CanvasImageItem? _draggingImage;
  Offset? _tapDownWorld;
  bool _dragMoved = false;

  // Laser pointer trail
  final List<Offset> _laserTrail = [];
  Timer? _laserClearTimer;

  // Decoded canvas images
  final Map<String, ui.Image> _decodedImages = {};

  // Interactive ruler state (screen space)
  bool _draggingRuler = false;
  bool _rotatingRuler = false;
  Offset? _lastRulerScreen;

  final StrokeSpatialIndex _spatialIndex = StrokeSpatialIndex();
  late final StrokeTileCache _tileCache;
  final Map<TileKey, Object> _pendingTiles = {};
  // Bounded LRU, keyed by stroke identity. Edits create new Stroke objects.
  final LinkedHashMap<Stroke, ui.Vertices> _committedMeshCache =
      LinkedHashMap();
  int _meshCachePoints = 0;
  bool _tileRefreshScheduled = false;
  Timer? _tileIdleTimer;
  static const _tileEditIdleDelay = Duration(milliseconds: 180);

  ui.Vertices? _committedMesh(Stroke stroke) {
    final hit = _committedMeshCache.remove(stroke);
    if (hit != null) {
      _committedMeshCache[stroke] = hit;
      return hit;
    }
    final mesh = StrokeTessellator.tessellateSingle(stroke);
    if (mesh == null || stroke.points.length > 60000) return mesh;
    _committedMeshCache[stroke] = mesh;
    _meshCachePoints += stroke.points.length;
    while (_committedMeshCache.length > 384 || _meshCachePoints > 60000) {
      final victim = _committedMeshCache.keys.first;
      _committedMeshCache.remove(victim);
      _meshCachePoints -= victim.points.length;
    }
    return mesh;
  }

  void _scheduleTileRefresh() {
    if (_tileRefreshScheduled) return;
    _tileRefreshScheduled = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _tileRefreshScheduled = false;
      if (mounted && !_isDrawingLiveStroke) _ensureTiles(_visibleWorld());
    });
  }

  int get _zoomBucket => _frameState.zoomBucket;
  set _zoomBucket(int v) => _frameState.zoomBucket = v;
  int get _overlayRevision => _frameState.overlayRevision;
  set _overlayRevision(int v) => _frameState.overlayRevision = v;

  final List<String> _pendingAutoConvertIds = [];
  Timer? _autoConvertTimer;
  bool _isAutoConverting = false;
  int _ocrRevision = 0;
  double _lastAutoConvertDebounceMs = 0;
  static const int _maxLivePendingStrokes = 96;
  static const int _maxLiveDrafts = 8;
  final ValueNotifier<List<LiveOcrDraft>> _liveOcrDrafts = ValueNotifier(
    const [],
  );
  final ValueNotifier<bool> _liveOcrWorking = ValueNotifier(false);
  final ValueNotifier<bool> _liveOcrFailure = ValueNotifier(false);
  List<Stroke> _failedAutoStrokes = const [];

  void _retryFailedAutoOcr() {
    final live = {for (final stroke in widget.page.strokes) stroke.id: stroke};
    for (final stroke in _failedAutoStrokes) {
      if (identical(live[stroke.id], stroke) &&
          !_pendingAutoConvertIds.contains(stroke.id)) {
        _pendingAutoConvertIds.add(stroke.id);
      }
    }
    _failedAutoStrokes = const [];
    _liveOcrFailure.value = false;
    if (_pendingAutoConvertIds.isEmpty) return;
    if (!_liveModelReady) {
      HandwritingOcrService.instance.retryModelDownload();
      return;
    }
    _autoConvertTimer?.cancel();
    _autoConvertTimer =
        Timer(const Duration(milliseconds: 700), _runAutoConvert);
  }

  bool get _liveModelReady =>
      widget.liveOcrRecognizer != null ||
      HandwritingOcrService.instance.digitalInkReady.value;

  void _onOcrModelReady() {
    if (!mounted ||
        !widget.autoConvertToFont ||
        !_liveModelReady ||
        _pendingAutoConvertIds.isEmpty) return;
    _autoConvertTimer?.cancel();
    _lastAutoConvertDebounceMs = 350;
    _autoConvertTimer = Timer(
      const Duration(milliseconds: 350),
      _runAutoConvert,
    );
  }

  void _clearLiveOcrDrafts() {
    if (_liveOcrDrafts.value.isNotEmpty) _liveOcrDrafts.value = const [];
    _failedAutoStrokes = const [];
    _liveOcrFailure.value = false;
  }

  bool get canUndo => _undoStack.isNotEmpty;
  bool get canRedo => _redoStack.isNotEmpty;
  bool get canPaste =>
      _clipboardStrokes.isNotEmpty ||
      _clipboardTexts.isNotEmpty ||
      _clipboardStickers.isNotEmpty;
  bool get hasSelection =>
      _selectedStrokeIds.isNotEmpty ||
      _selectedTextIds.isNotEmpty ||
      _selectedStickerIds.isNotEmpty;
  double get zoom => _frameState.zoom;

  Offset? get _eraserCursorWorld => _frameState.eraserCursorWorld;
  set _eraserCursorWorld(Offset? v) => _frameState.eraserCursorWorld = v;
  set _activeVertices(ui.Vertices? v) {
    _incrementalMesh = null;
    _frameState.activeMeshChunks = const [];
    _frameState.activeVertices = v;
  }

  Path? get _lassoPath => _frameState.lassoPath;
  set _lassoPath(Path? v) => _frameState.lassoPath = v;
  Rect? get _selectionBounds => _frameState.selectionBounds;
  set _selectionBounds(Rect? v) => _frameState.selectionBounds = v;
  Offset get _rulerCenter => _frameState.rulerCenter;
  set _rulerCenter(Offset v) => _frameState.rulerCenter = v;
  double get _rulerAngleRad => _frameState.rulerAngleRad;
  set _rulerAngleRad(double v) => _frameState.rulerAngleRad = v;
  set _laserPoint(Offset? v) => _frameState.laserPoint = v;
  Offset? get _hoverWorld => _frameState.hoverPoint;
  set _hoverWorld(Offset? v) => _frameState.hoverPoint = v;

  final List<_CanvasHistoryEntry> _undoStack = [];
  final List<_CanvasHistoryEntry> _redoStack = [];
  Offset _inertiaDir = Offset.zero;

  void _onInertiaTick() {
    if (!mounted) return;
    _cameraOffset = _inertiaOrigin + _inertiaDir * _panInertiaCtrl.value;
    _frameState.notifyFrame();
  }

  @override
  void initState() {
    super.initState();
    _touchFilter.inputMode = widget.inputMode;
    HandwritingOcrService.instance.digitalInkReady.addListener(
      _onOcrModelReady,
    );
    _tileCache = StrokeTileCache(rasterize: _rasterizeTile);
    _panInertiaCtrl = AnimationController.unbounded(vsync: this)
      ..addListener(_onInertiaTick);
    _loadGrainShader();
    _loadBackgroundImageIfNeeded();
    _decodePageImagesIfNeeded();
    _rebuildIndex();
  }

  @override
  void dispose() {
    _cancelLiveMeshFrame();
    _autoConvertTimer?.cancel();
    HandwritingOcrService.instance.digitalInkReady.removeListener(
      _onOcrModelReady,
    );
    _liveOcrDrafts.dispose();
    _liveOcrWorking.dispose();
    _liveOcrFailure.dispose();
    _ocrRevision++;
    HandwritingOcrService.instance.invalidatePendingProvisional(
      pageId: widget.page.id,
    );
    _laserClearTimer?.cancel();
    _holdStillTimer?.cancel();
    _zoomDebounceTimer?.cancel();
    _tileIdleTimer?.cancel();
    _panInertiaCtrl.dispose();
    _tileCache.disposeAll();
    _bgPageImage?.dispose();
    for (final image in _decodedImages.values) {
      image.dispose();
    }
    _decodedImages.clear();
    _grainShader?.dispose();
    _frameState.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant InfiniteNoteCanvas oldWidget) {
    super.didUpdateWidget(oldWidget);
    _touchFilter.inputMode = widget.inputMode;
    if (oldWidget.page.id != widget.page.id) {
      _tileIdleTimer?.cancel();
      _tileIdleTimer = null;
      // History belongs to a page. Reusing it can alter a different page.
      _undoStack.clear();
      _redoStack.clear();
      clearSelection();
      _panInertiaCtrl.stop();
      _isScalingOrPanning = false;
      _cancelInteraction();
      _pendingTiles.removeWhere((k, _) => k.pageId == oldWidget.page.id);
      _tileCache.disposePage(oldWidget.page.id);
      _committedMeshCache.clear();
      _meshCachePoints = 0;
    }
    if (oldWidget.page.id != widget.page.id ||
        (oldWidget.autoConvertToFont && !widget.autoConvertToFont)) {
      _autoConvertTimer?.cancel();
      _pendingAutoConvertIds.clear();
      _clearLiveOcrDrafts();
      _ocrRevision++;
      HandwritingOcrService.instance.invalidatePendingProvisional(
        pageId: oldWidget.page.id,
      );
    }
    if (oldWidget.page.id != widget.page.id ||
        oldWidget.toolMode != widget.toolMode) {
      if (widget.toolMode != CanvasToolMode.lasso && hasSelection) {
        clearSelection();
      }
    }
    if (oldWidget.page.backgroundImagePath != widget.page.backgroundImagePath) {
      _loadBackgroundImageIfNeeded();
    }
    if (oldWidget.page.id != widget.page.id) {
      _decodePageImagesIfNeeded();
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
      final program = await ui.FragmentProgram.fromAsset(
        'shaders/paper_grain.frag',
      );
      if (mounted) {
        setState(() {
          _grainShader = program.fragmentShader();
        });
      }
    } catch (e) {
      debugPrint('Paper grain shader fallback active: $e');
    }
  }

  Future<void> _loadBackgroundImageIfNeeded() async {
    final path = widget.page.backgroundImagePath;
    if (path == _loadedBgPath) return;
    _loadedBgPath = path;
    if (path == null || path.isEmpty) {
      _bgPageImage?.dispose();
      if (mounted) setState(() => _bgPageImage = null);
      return;
    }
    try {
      final file = File(path);
      if (!await file.exists()) return;
      final bytes = await file.readAsBytes();
      final completer = Completer<ui.Image>();
      ui.decodeImageFromList(bytes, completer.complete);
      final img = await completer.future;
      if (mounted && _loadedBgPath == path) {
        _bgPageImage?.dispose();
        setState(() => _bgPageImage = img);
      } else {
        img.dispose();
      }
    } catch (e) {
      debugPrint('PDF background load failed: $e');
    }
  }

  Offset _screenToWorld(Offset screenPos) =>
      (screenPos - _cameraOffset) / _zoom;

  int _bucketForZoom(double z) => (z * 4).round().clamp(0, 6);

  Rect _visibleWorld() => Rect.fromLTWH(
        -_cameraOffset.dx / _zoom,
        -_cameraOffset.dy / _zoom,
        _screenSize.width / _zoom,
        _screenSize.height / _zoom,
      );

  void resetZoom() {
    _cameraOffset = Offset.zero;
    _zoom = 1.0;
    _zoomBucket = _bucketForZoom(1.0);
    _pendingTiles.clear();
    _rebuildIndex();
    _frameState.notifyFrame();
    widget.onZoomChanged?.call(1.0);
  }

  void _scheduleDebouncedZoomTiles() {
    _zoomDebounceTimer?.cancel();
    _zoomDebounceTimer = Timer(const Duration(milliseconds: 120), () {
      if (!mounted) return;
      _zoomBucket = _bucketForZoom(_zoom);
      _pendingTiles.clear();
      _ensureTiles(_visibleWorld());
      _frameState.notifyFrame();
    });
  }

  void _startPanInertia(Offset velocityPxPerSec) {
    final speed = velocityPxPerSec.distance;
    if (speed < 60.0) {
      _ensureTiles(_visibleWorld());
      return;
    }
    _inertiaDir = velocityPxPerSec / speed;
    _inertiaOrigin = _cameraOffset;
    _panInertiaCtrl.stop();
    _panInertiaCtrl
        .animateWith(FrictionSimulation(0.08, 0.0, speed.clamp(0.0, 3200.0)))
        .whenComplete(() {
      if (mounted) _ensureTiles(_visibleWorld());
    });
  }

  Future<void> _decodePageImagesIfNeeded() async {
    final pageId = widget.page.id;
    final retainedIds = widget.page.images.map((item) => item.id).toSet();
    final removed =
        _decodedImages.keys.where((id) => !retainedIds.contains(id)).toList();
    for (final id in removed) {
      _decodedImages.remove(id)?.dispose();
    }
    for (final item in widget.page.images) {
      if (_decodedImages.containsKey(item.id)) continue;
      try {
        final file = File(item.filePath);
        if (!await file.exists()) continue;
        final bytes = await file.readAsBytes();
        final completer = Completer<ui.Image>();
        ui.decodeImageFromList(bytes, completer.complete);
        final img = await completer.future;
        if (mounted &&
            widget.page.id == pageId &&
            widget.page.images.any((image) => image.id == item.id)) {
          _decodedImages.remove(item.id)?.dispose();
          setState(() => _decodedImages[item.id] = img);
        } else {
          img.dispose();
        }
      } catch (e) {
        debugPrint('Canvas image decode failed: $e');
      }
    }
  }

  Future<void> addCanvasImage(String filePath) async {
    final centerWorld = _screenToWorld(
      Offset(_screenSize.width * 0.5, _screenSize.height * 0.45),
    );
    double w = 240.0;
    double h = 180.0;
    ui.Image? decoded;
    try {
      final bytes = await File(filePath).readAsBytes();
      final completer = Completer<ui.Image>();
      ui.decodeImageFromList(bytes, completer.complete);
      decoded = await completer.future;
      final aspect = decoded.height / math.max(decoded.width, 1);
      w = 260.0;
      h = (w * aspect).clamp(90.0, 420.0);
    } catch (_) {}

    final item = CanvasImageItem(
      id: 'img_${DateTime.now().microsecondsSinceEpoch}',
      filePath: filePath,
      x: centerWorld.dx - w / 2,
      y: centerWorld.dy - h / 2,
      width: w,
      height: h,
    );
    widget.page.images.add(item);
    if (decoded != null) {
      _decodedImages[item.id] = decoded;
    }
    _overlayRevision++;
    widget.onHistoryChanged();
    if (mounted) setState(() {});
  }

  void upsertStickyNote(StickyNoteItem note, {bool delete = false}) {
    final idx = widget.page.stickyNotes.indexWhere((n) => n.id == note.id);
    if (delete) {
      if (idx != -1) widget.page.stickyNotes.removeAt(idx);
    } else if (idx != -1) {
      widget.page.stickyNotes[idx] = note;
    } else {
      widget.page.stickyNotes.add(note);
    }
    _overlayRevision++;
    widget.onHistoryChanged();
    setState(() {});
  }

  void refreshFromModel() {
    _overlayRevision++;
    _loadBackgroundImageIfNeeded();
    _decodePageImagesIfNeeded();
    _rebuildIndex();
    setState(() {});
  }

  void _rebuildIndex() {
    _pendingTiles.removeWhere((key, _) => key.pageId == widget.page.id);
    _tileCache.disposePage(widget.page.id);
    _spatialIndex.clear();
    for (final s in widget.page.strokes) {
      _spatialIndex.insert(s);
    }
    _ensureTiles(_visibleWorld());
  }

  void _markDirty(Rect worldRect) {
    _tileCache.markDirty(widget.page.id, worldRect);
    // Rapid pen lifts/eraser moves often dirty the same tile repeatedly.
    // Keep displaying authoritative vectors, and rasterize only after the
    // edit burst settles. This avoids queuing offscreen GPU work during ink.
    _tileIdleTimer?.cancel();
    _tileIdleTimer = Timer(_tileEditIdleDelay, () {
      _tileIdleTimer = null;
      if (mounted) _ensureTiles(_visibleWorld());
    });
  }

  void _ensureTiles(Rect visibleWorld) {
    if (_screenSize.isEmpty ||
        _tileIdleTimer != null ||
        _isDrawingLiveStroke ||
        _pendingTiles.length >= 4) return;
    final tx0 = StrokeTileCache.tileCoord(visibleWorld.left);
    final ty0 = StrokeTileCache.tileCoord(visibleWorld.top);
    final tx1 = StrokeTileCache.tileCoord(visibleWorld.right);
    final ty1 = StrokeTileCache.tileCoord(visibleWorld.bottom);
    final visibleTileCount = (tx1 - tx0 + 1) * (ty1 - ty0 + 1);
    final rasterScale = (_zoomBucket / 2.0).clamp(1.0, 3.0);
    final bytesPerTile = (kTileSize * rasterScale).round() *
        (kTileSize * rasterScale).round() *
        4;
    final canFillViewport = visibleTileCount <=
        math.min(kTileCacheMaxTiles, kTileCacheCapBytes ~/ bytesPerTile);
    for (var ty = ty0; ty <= ty1; ty++) {
      for (var tx = tx0; tx <= tx1; tx++) {
        if (_pendingTiles.length >= 4) break;
        final key = TileKey(
          pageId: widget.page.id,
          tileX: tx,
          tileY: ty,
          zoomBucket: _zoomBucket,
        );
        if (_tileCache.resident(key) != null ||
            _pendingTiles.containsKey(key)) {
          continue;
        }
        final tileWorld = Rect.fromLTWH(
          tx * kTileSize.toDouble(),
          ty * kTileSize.toDouble(),
          kTileSize.toDouble(),
          kTileSize.toDouble(),
        ).inflate(36.0);
        if (_spatialIndex.queryRect(tileWorld).isEmpty) {
          if (_tileCache.hasEntry(key)) {
            _tileCache.disposeTile(key);
          }
          continue;
        }
        final request = Object();
        _pendingTiles[key] = request;
        _tileCache.getTile(key).then(
          (image) {
            if (!mounted || !identical(_pendingTiles[key], request)) return;
            _pendingTiles.remove(key);
            _frameState.notifyFrame();
            if (canFillViewport &&
                key.pageId == widget.page.id &&
                key.zoomBucket == _zoomBucket) {
              _scheduleTileRefresh();
            }
          },
          onError: (Object error, StackTrace stack) {
            if (identical(_pendingTiles[key], request)) {
              _pendingTiles.remove(key);
            }
            debugPrint('Tile rasterization failed: $error');
          },
        );
      }
      if (_pendingTiles.length >= 4) break;
    }
  }

  void _pushDeltaUndo(_CanvasHistoryEntry delta) {
    if (_undoStack.length >= maxUndoSteps) {
      _undoStack.removeAt(0);
    }
    _undoStack.add(delta);
    _redoStack.clear();
  }

  void _pushUndoSnapshot() {
    _pushDeltaUndo(
      _CanvasHistoryEntry.snapshot(
        strokes: widget.page.strokes,
        textBlocks: widget.page.textBlocks,
        stickers: widget.page.stickers,
      ),
    );
  }

  void undo() {
    if (_undoStack.isEmpty) return;
    final sw = Stopwatch()..start();
    _autoConvertTimer?.cancel();
    _pendingAutoConvertIds.clear();
    _clearLiveOcrDrafts();
    _ocrRevision++;
    HandwritingOcrService.instance.invalidatePendingProvisional(
      pageId: widget.page.id,
    );
    clearSelection();
    final entry = _undoStack.removeLast();
    if (entry.isSnapshot) {
      _redoStack.add(
        _CanvasHistoryEntry.snapshot(
          strokes: widget.page.strokes,
          textBlocks: widget.page.textBlocks,
          stickers: widget.page.stickers,
        ),
      );
      widget.page.strokes = entry.snapshotStrokes!;
      widget.page.textBlocks = entry.snapshotTexts!;
      widget.page.stickers = entry.snapshotStickers!;
      _overlayRevision++;
      _rebuildIndex();
    } else {
      _redoStack.add(entry);
      if (entry.addedStroke != null) {
        final s = entry.addedStroke!;
        widget.page.strokes.removeWhere((item) => item.id == s.id);
        _spatialIndex.remove(s.id);
        _markDirty(s.bounds);
      }
      if (entry.removedStroke != null) {
        final s = entry.removedStroke!;
        widget.page.strokes.add(s);
        _spatialIndex.insert(s);
        _markDirty(s.bounds);
      }
      if (entry.addedSticker != null) {
        widget.page.stickers.removeWhere(
          (st) => st.id == entry.addedSticker!.id,
        );
        _overlayRevision++;
      }
      if (entry.removedSticker != null) {
        widget.page.stickers.add(entry.removedSticker!);
        _overlayRevision++;
      }
      if (entry.addedText != null) {
        widget.page.textBlocks.removeWhere((b) => b.id == entry.addedText!.id);
        _overlayRevision++;
      }
      if (entry.removedText != null) {
        widget.page.textBlocks.add(entry.removedText!);
        _overlayRevision++;
      }
      _frameState.notifyFrame();
    }
    sw.stop();
    InkwellPerfMonitor.instance.recordMeasure(
      'undo',
      sw.elapsedMicroseconds / 1000.0,
    );
    widget.onHistoryChanged();
    setState(() {});
  }

  void redo() {
    if (_redoStack.isEmpty) return;
    final sw = Stopwatch()..start();
    _autoConvertTimer?.cancel();
    _pendingAutoConvertIds.clear();
    _clearLiveOcrDrafts();
    _ocrRevision++;
    HandwritingOcrService.instance.invalidatePendingProvisional(
      pageId: widget.page.id,
    );
    clearSelection();
    final entry = _redoStack.removeLast();
    if (entry.isSnapshot) {
      _undoStack.add(
        _CanvasHistoryEntry.snapshot(
          strokes: widget.page.strokes,
          textBlocks: widget.page.textBlocks,
          stickers: widget.page.stickers,
        ),
      );
      widget.page.strokes = entry.snapshotStrokes!;
      widget.page.textBlocks = entry.snapshotTexts!;
      widget.page.stickers = entry.snapshotStickers!;
      _overlayRevision++;
      _rebuildIndex();
    } else {
      _undoStack.add(entry);
      if (entry.removedStroke != null) {
        final s = entry.removedStroke!;
        widget.page.strokes.removeWhere((item) => item.id == s.id);
        _spatialIndex.remove(s.id);
        _markDirty(s.bounds);
      }
      if (entry.addedStroke != null) {
        final s = entry.addedStroke!;
        widget.page.strokes.add(s);
        _spatialIndex.insert(s);
        _markDirty(s.bounds);
      }
      if (entry.removedSticker != null) {
        widget.page.stickers.removeWhere(
          (st) => st.id == entry.removedSticker!.id,
        );
        _overlayRevision++;
      }
      if (entry.addedSticker != null) {
        widget.page.stickers.add(entry.addedSticker!);
        _overlayRevision++;
      }
      if (entry.removedText != null) {
        widget.page.textBlocks.removeWhere(
          (b) => b.id == entry.removedText!.id,
        );
        _overlayRevision++;
      }
      if (entry.addedText != null) {
        widget.page.textBlocks.add(entry.addedText!);
        _overlayRevision++;
      }
      _frameState.notifyFrame();
    }
    sw.stop();
    InkwellPerfMonitor.instance.recordMeasure(
      'redo',
      sw.elapsedMicroseconds / 1000.0,
    );
    widget.onHistoryChanged();
    setState(() {});
  }

  void applyOcrTextBlocks(
    List<TextNoteBlock> blocks, {
    Set<String> replaceStrokeIds = const {},
  }) {
    _autoConvertTimer?.cancel();
    _pendingAutoConvertIds.clear();
    _clearLiveOcrDrafts();
    _ocrRevision++;
    HandwritingOcrService.instance.invalidatePendingProvisional(
      pageId: widget.page.id,
    );
    _pushUndoSnapshot();
    if (replaceStrokeIds.isNotEmpty) {
      widget.page.strokes.removeWhere(
        (stroke) => replaceStrokeIds.contains(stroke.id),
      );
      _rebuildIndex();
    }
    widget.page.textBlocks.addAll(blocks);
    _overlayRevision++;
    widget.onHistoryChanged();
    setState(() {});
  }

  void upsertTextBlock(TextNoteBlock block, {bool delete = false}) {
    _pushUndoSnapshot();
    widget.page.textBlocks.removeWhere((b) => b.id == block.id);
    if (!delete && block.text.trim().isNotEmpty) {
      widget.page.textBlocks.add(block);
    }
    _overlayRevision++;
    widget.onHistoryChanged();
    setState(() {});
  }

  void clearPage() {
    if (widget.page.strokes.isEmpty &&
        widget.page.textBlocks.isEmpty &&
        widget.page.stickers.isEmpty) {
      return;
    }
    _autoConvertTimer?.cancel();
    _pendingAutoConvertIds.clear();
    _clearLiveOcrDrafts();
    _ocrRevision++;
    HandwritingOcrService.instance.invalidatePendingProvisional(
      pageId: widget.page.id,
    );
    clearSelection();
    _pushUndoSnapshot();
    widget.page.strokes = [];
    widget.page.textBlocks = [];
    widget.page.stickers = [];
    _overlayRevision++;
    _rebuildIndex();
    widget.onHistoryChanged();
    setState(() {});
  }

  // ---- Lasso Selection Actions ----

  void clearSelection() {
    if (!hasSelection && _selectionBounds == null) return;
    _selectedStrokeIds.clear();
    _selectedTextIds.clear();
    _selectedStickerIds.clear();
    _selectionBounds = null;
    widget.onSelectionChanged?.call(false);
    setState(() {});
  }

  void recolorSelection(String colorHex) {
    if (!hasSelection) return;
    _pushUndoSnapshot();
    for (int i = 0; i < widget.page.strokes.length; i++) {
      final s = widget.page.strokes[i];
      if (_selectedStrokeIds.contains(s.id)) {
        final updated = Stroke(
          id: s.id,
          points: s.points,
          colorHex: colorHex,
          lineWidth: s.lineWidth,
          toolType: s.toolType,
          timestamp: s.timestamp,
          audioOffsetMs: s.audioOffsetMs,
          audioRecordingId: s.audioRecordingId,
          opacity: s.opacity,
          isFilled: s.isFilled,
        );
        widget.page.strokes[i] = updated;
        _spatialIndex.insert(updated);
        _markDirty(updated.bounds);
      }
    }
    for (final b in widget.page.textBlocks) {
      if (_selectedTextIds.contains(b.id)) {
        b.colorHex = colorHex;
      }
    }
    _overlayRevision++;
    widget.onHistoryChanged();
    setState(() {});
  }

  /// Refines strokes on the page (or only Lasso-selected strokes) using
  /// [StrokeSmoother.beautifyStroke]. Returns the number of refined strokes.
  int beautifyStrokes({bool onlySelected = false}) {
    final targetIds = onlySelected
        ? _selectedStrokeIds
        : widget.page.strokes.map((s) => s.id).toSet();
    if (targetIds.isEmpty) return 0;

    int count = 0;
    _pushUndoSnapshot();
    for (int i = 0; i < widget.page.strokes.length; i++) {
      final s = widget.page.strokes[i];
      if (!targetIds.contains(s.id) || s.points.length < 4) continue;
      if (s.toolType.toLowerCase().contains('highlighter')) continue;
      final refined = StrokeSmoother.beautifyStroke(s);
      widget.page.strokes[i] = refined;
      _spatialIndex.insert(refined);
      _markDirty(s.bounds.expandToInclude(refined.bounds));
      count++;
    }
    if (count > 0) {
      if (onlySelected) _recomputeSelectionBounds();
      widget.onHistoryChanged();
      setState(() {});
    }
    return count;
  }

  void copySelection() {
    if (!hasSelection) return;
    _clipboardStrokes
      ..clear()
      ..addAll(
        widget.page.strokes
            .where((s) => _selectedStrokeIds.contains(s.id))
            .map((s) => s.cloneWithNewId(s.id)),
      );
    _clipboardTexts
      ..clear()
      ..addAll(
        widget.page.textBlocks
            .where((b) => _selectedTextIds.contains(b.id))
            .map((b) => b.cloneWithNewId(b.id)),
      );
    _clipboardStickers
      ..clear()
      ..addAll(
        widget.page.stickers
            .where((st) => _selectedStickerIds.contains(st.id))
            .map((st) => st.cloneWithNewId(st.id)),
      );
  }

  void cutSelection() {
    if (!hasSelection) return;
    copySelection();
    deleteSelection();
  }

  void pasteSelection() {
    if (!canPaste) return;
    _pushUndoSnapshot();
    const offset = Offset(32, 32);
    final now = DateTime.now().microsecondsSinceEpoch;
    final newStrokeIds = <String>{};
    final newTextIds = <String>{};
    final newStickerIds = <String>{};

    for (var i = 0; i < _clipboardStrokes.length; i++) {
      final nid = 'paste_${now}_s$i';
      final copy = _clipboardStrokes[i].translated(offset, newId: nid);
      widget.page.strokes.add(copy);
      _spatialIndex.insert(copy);
      _markDirty(copy.bounds);
      newStrokeIds.add(nid);
    }
    for (var i = 0; i < _clipboardTexts.length; i++) {
      final nid = 'paste_${now}_t$i';
      final copy = _clipboardTexts[i].cloneWithNewId(nid)
        ..x += offset.dx
        ..y += offset.dy;
      widget.page.textBlocks.add(copy);
      newTextIds.add(nid);
    }
    for (var i = 0; i < _clipboardStickers.length; i++) {
      final nid = 'paste_${now}_k$i';
      final copy = _clipboardStickers[i].cloneWithNewId(nid)
        ..x += offset.dx
        ..y += offset.dy;
      widget.page.stickers.add(copy);
      newStickerIds.add(nid);
    }

    _selectedStrokeIds = newStrokeIds;
    _selectedTextIds = newTextIds;
    _selectedStickerIds = newStickerIds;
    _recomputeSelectionBounds();
    _overlayRevision++;
    widget.onHistoryChanged();
    widget.onSelectionChanged?.call(hasSelection);
    setState(() {});
  }

  void bringSelectionToFront() {
    if (!hasSelection) return;
    _pushUndoSnapshot();
    final selectedStrokes = widget.page.strokes
        .where((s) => _selectedStrokeIds.contains(s.id))
        .toList();
    widget.page.strokes.removeWhere((s) => _selectedStrokeIds.contains(s.id));
    widget.page.strokes.addAll(selectedStrokes);
    for (final s in selectedStrokes) {
      _markDirty(s.bounds);
    }
    _rebuildIndex();
    widget.onHistoryChanged();
    setState(() {});
  }

  void sendSelectionToBack() {
    if (!hasSelection) return;
    _pushUndoSnapshot();
    final selectedStrokes = widget.page.strokes
        .where((s) => _selectedStrokeIds.contains(s.id))
        .toList();
    widget.page.strokes.removeWhere((s) => _selectedStrokeIds.contains(s.id));
    widget.page.strokes.insertAll(0, selectedStrokes);
    for (final s in selectedStrokes) {
      _markDirty(s.bounds);
    }
    _rebuildIndex();
    widget.onHistoryChanged();
    setState(() {});
  }

  void scaleSelection(double factor) {
    if (!hasSelection || _selectionBounds == null) return;
    _pushUndoSnapshot();
    final center = _selectionBounds!.center;
    for (int i = 0; i < widget.page.strokes.length; i++) {
      final s = widget.page.strokes[i];
      if (!_selectedStrokeIds.contains(s.id)) continue;
      _markDirty(s.bounds);
      final updated = Stroke(
        id: s.id,
        points: s.points
            .map(
              (p) => StrokePoint(
                x: center.dx + (p.x - center.dx) * factor,
                y: center.dy + (p.y - center.dy) * factor,
                pressure: p.pressure,
                altitude: p.altitude,
                azimuth: p.azimuth,
                timestamp: p.timestamp,
              ),
            )
            .toList(),
        colorHex: s.colorHex,
        lineWidth: (s.lineWidth * factor).clamp(0.5, 48.0),
        toolType: s.toolType,
        timestamp: s.timestamp,
        audioOffsetMs: s.audioOffsetMs,
        audioRecordingId: s.audioRecordingId,
        opacity: s.opacity,
        isFilled: s.isFilled,
      );
      widget.page.strokes[i] = updated;
      _spatialIndex.insert(updated);
      _markDirty(updated.bounds);
    }
    for (final b in widget.page.textBlocks) {
      if (_selectedTextIds.contains(b.id)) {
        b.x = center.dx + (b.x - center.dx) * factor;
        b.y = center.dy + (b.y - center.dy) * factor;
        b.fontSize = (b.fontSize * factor).clamp(10.0, 96.0);
      }
    }
    for (final st in widget.page.stickers) {
      if (_selectedStickerIds.contains(st.id)) {
        st.x = center.dx + (st.x - center.dx) * factor;
        st.y = center.dy + (st.y - center.dy) * factor;
        st.size = (st.size * factor).clamp(18.0, 140.0);
      }
    }
    _recomputeSelectionBounds();
    _overlayRevision++;
    widget.onHistoryChanged();
    setState(() {});
  }

  void rotateSelection(double angleRad) {
    if (!hasSelection || _selectionBounds == null) return;
    _pushUndoSnapshot();
    final center = _selectionBounds!.center;
    final cosA = math.cos(angleRad);
    final sinA = math.sin(angleRad);
    for (int i = 0; i < widget.page.strokes.length; i++) {
      final s = widget.page.strokes[i];
      if (!_selectedStrokeIds.contains(s.id)) continue;
      _markDirty(s.bounds);
      final updated = Stroke(
        id: s.id,
        points: s.points.map((p) {
          final dx = p.x - center.dx;
          final dy = p.y - center.dy;
          return StrokePoint(
            x: center.dx + dx * cosA - dy * sinA,
            y: center.dy + dx * sinA + dy * cosA,
            pressure: p.pressure,
            altitude: p.altitude,
            azimuth: p.azimuth,
            timestamp: p.timestamp,
          );
        }).toList(),
        colorHex: s.colorHex,
        lineWidth: s.lineWidth,
        toolType: s.toolType,
        timestamp: s.timestamp,
        audioOffsetMs: s.audioOffsetMs,
        audioRecordingId: s.audioRecordingId,
        opacity: s.opacity,
        isFilled: s.isFilled,
      );
      widget.page.strokes[i] = updated;
      _spatialIndex.insert(updated);
      _markDirty(updated.bounds);
    }
    _recomputeSelectionBounds();
    widget.onHistoryChanged();
    setState(() {});
  }

  Future<String> extractSelectionSummary() async {
    final parts = <String>[];
    for (final b in widget.page.textBlocks) {
      if (_selectedTextIds.contains(b.id) && b.text.trim().isNotEmpty) {
        parts.add(b.text.trim());
      }
    }
    final selectedStrokes = widget.page.strokes
        .where((s) => _selectedStrokeIds.contains(s.id))
        .toList();
    if (selectedStrokes.isNotEmpty) {
      final token = OcrRequestToken(
        pageId: widget.page.id,
        revision: ++_ocrRevision,
      );
      final ocr = await HandwritingOcrService.instance.recognizeCoordinated(
        token: token,
        strokesSnapshot: List<Stroke>.from(selectedStrokes),
      );
      if (ocr != null && ocr.fullText.trim().isNotEmpty) {
        parts.add(ocr.fullText.trim());
      }
    }
    return parts.join('\n').trim();
  }

  void updateCanvasImage(CanvasImageItem updated) {
    final idx = widget.page.images.indexWhere((e) => e.id == updated.id);
    if (idx >= 0) {
      widget.page.images[idx] = updated;
      _overlayRevision++;
      widget.onHistoryChanged();
      setState(() {});
    }
  }

  void deleteCanvasImage(String id) {
    widget.page.images.removeWhere((e) => e.id == id);
    _decodedImages.remove(id)?.dispose();
    _overlayRevision++;
    widget.onHistoryChanged();
    setState(() {});
  }

  void duplicateSelection() {
    if (!hasSelection) return;
    _pushUndoSnapshot();
    const offset = Offset(28, 28);
    final newStrokeIds = <String>{};
    final newTextIds = <String>{};
    final newStickerIds = <String>{};
    final now = DateTime.now().microsecondsSinceEpoch;

    final clonedStrokes = <Stroke>[];
    for (final s in widget.page.strokes) {
      if (_selectedStrokeIds.contains(s.id)) {
        final nid = '${s.id}_dup_$now';
        final copy = s.translated(offset, newId: nid);
        clonedStrokes.add(copy);
        newStrokeIds.add(nid);
      }
    }
    for (final c in clonedStrokes) {
      widget.page.strokes.add(c);
      _spatialIndex.insert(c);
      _markDirty(c.bounds);
    }

    final clonedTexts = <TextNoteBlock>[];
    for (final b in widget.page.textBlocks) {
      if (_selectedTextIds.contains(b.id)) {
        final nid = '${b.id}_dup_$now';
        final copy = b.cloneWithNewId(nid)
          ..x += offset.dx
          ..y += offset.dy;
        clonedTexts.add(copy);
        newTextIds.add(nid);
      }
    }
    widget.page.textBlocks.addAll(clonedTexts);

    final clonedStickers = <StickerItem>[];
    for (final st in widget.page.stickers) {
      if (_selectedStickerIds.contains(st.id)) {
        final nid = '${st.id}_dup_$now';
        final copy = st.cloneWithNewId(nid)
          ..x += offset.dx
          ..y += offset.dy;
        clonedStickers.add(copy);
        newStickerIds.add(nid);
      }
    }
    widget.page.stickers.addAll(clonedStickers);

    _selectedStrokeIds = newStrokeIds;
    _selectedTextIds = newTextIds;
    _selectedStickerIds = newStickerIds;
    _recomputeSelectionBounds();
    _overlayRevision++;
    widget.onHistoryChanged();
    setState(() {});
  }

  void deleteSelection() {
    if (!hasSelection) return;
    _pushUndoSnapshot();
    for (final s in widget.page.strokes) {
      if (_selectedStrokeIds.contains(s.id)) {
        _spatialIndex.remove(s.id);
        _markDirty(s.bounds);
      }
    }
    widget.page.strokes.removeWhere((s) => _selectedStrokeIds.contains(s.id));
    widget.page.textBlocks.removeWhere((b) => _selectedTextIds.contains(b.id));
    widget.page.stickers.removeWhere(
      (st) => _selectedStickerIds.contains(st.id),
    );
    _overlayRevision++;
    clearSelection();
    widget.onHistoryChanged();
    setState(() {});
  }

  Future<String> convertSelectionToFont(String fontFamily) async {
    final startPageId = widget.page.id;
    final token = OcrRequestToken(
      pageId: startPageId,
      revision: ++_ocrRevision,
    );
    final selectedStrokes = widget.page.strokes
        .where((s) => _selectedStrokeIds.contains(s.id))
        .toList();
    if (selectedStrokes.isEmpty) return '';

    final result = await HandwritingOcrService.instance.recognizeCoordinated(
      token: token,
      strokesSnapshot: List<Stroke>.from(selectedStrokes),
    );
    if (!mounted ||
        result == null ||
        result.fullText.isEmpty ||
        widget.page.id != startPageId ||
        _ocrRevision != token.revision) {
      return '';
    }

    final recognized = result.matchingBlocks(
      selectedStrokes,
      widget.page.strokes,
    );
    final matchedIds =
        recognized.expand((block) => block.sourceStrokeIds).toSet();
    if (matchedIds.isEmpty) return '';
    _pushUndoSnapshot();
    for (final s in selectedStrokes) {
      if (!matchedIds.contains(s.id)) continue;
      _spatialIndex.remove(s.id);
      _markDirty(s.bounds);
    }
    widget.page.strokes.removeWhere((s) => matchedIds.contains(s.id));

    final colorHex = selectedStrokes.last.colorHex;
    final newIds = <String>{};
    if (recognized.isNotEmpty) {
      for (int i = 0; i < recognized.length; i++) {
        final b = recognized[i];
        final lines = b.text.split('\n').length;
        final size = ((b.worldRect.height / math.max(lines, 1)) * 0.78).clamp(
          18.0,
          42.0,
        );
        final id = 'lasso_${DateTime.now().microsecondsSinceEpoch}_$i';
        widget.page.textBlocks.add(
          TextNoteBlock(
            id: id,
            text: b.text,
            x: b.worldRect.left,
            y: b.worldRect.top,
            fontFamily: fontFamily,
            fontSize: size,
            colorHex: colorHex,
          ),
        );
        newIds.add(id);
      }
    }

    _selectedStrokeIds.removeAll(matchedIds);
    _selectedTextIds = newIds;
    _recomputeSelectionBounds();
    _overlayRevision++;
    widget.onHistoryChanged();
    setState(() {});
    return recognized.map((block) => block.text).join('\n');
  }

  // ---- Pointer Handling ----

  bool _hitTestRuler(Offset screenPos) {
    if (!widget.showRuler) return false;
    final center = _rulerCenter == Offset.zero
        ? Offset(_screenSize.width * 0.5, _screenSize.height * 0.55)
        : _rulerCenter;
    final rel = screenPos - center;
    final cosA = math.cos(-_rulerAngleRad);
    final sinA = math.sin(-_rulerAngleRad);
    final lx = rel.dx * cosA - rel.dy * sinA;
    final ly = rel.dx * sinA + rel.dy * cosA;
    return lx.abs() <= 215 && ly.abs() <= 32;
  }

  void _onPointerDown(PointerDownEvent event) {
    if (event.kind == PointerDeviceKind.touch) {
      if (_activeTouchPointers.isEmpty) {
        _touchGestureStart = DateTime.now();
        _maxTouchPointersInGesture = 1;
      }
      _activeTouchPointers.add(event.pointer);
      if (_activeTouchPointers.length > _maxTouchPointersInGesture) {
        _maxTouchPointersInGesture = _activeTouchPointers.length;
      }
    }

    _touchFilter.inputMode = widget.inputMode;
    _touchFilter.registerPointerDown(event);
    final isStylus = event.kind == PointerDeviceKind.stylus ||
        event.kind == PointerDeviceKind.invertedStylus;
    final isTouch = event.kind == PointerDeviceKind.touch;
    final accepted = widget.toolMode == CanvasToolMode.pan ||
        _touchFilter.shouldAcceptDrawingEvent(event);

    if (_interactionPointer != null) {
      // A second finger can promote a finger gesture into pinch-to-zoom, but
      // never steal a stylus stroke. A real stylus takes priority over touch.
      final startsPinch = accepted &&
          isTouch &&
          _interactionKind == PointerDeviceKind.touch &&
          _activeTouchPointers.length >= 2;
      if (startsPinch || (isStylus && !_stylusInteraction)) {
        _cancelInteraction();
      } else {
        return;
      }
      if (startsPinch) return;
    }
    if (!accepted || (isTouch && _activeTouchPointers.length >= 2)) return;
    if (isTouch &&
        widget.eraserPencilOnly &&
        (widget.toolMode == CanvasToolMode.strokeEraser ||
            widget.toolMode == CanvasToolMode.precisionEraser)) return;
    _interactionPointer = event.pointer;
    _interactionKind = event.kind;
    // Camera inertia must stop before converting screen positions to ink.
    _panInertiaCtrl.stop();
    _isScalingOrPanning = false;

    if (widget.toolMode == CanvasToolMode.pan) {
      _panDragging = true;
      _panVelocity = Offset.zero;
      _lastPanScreen = event.localPosition;
      _lastPanTime = DateTime.now();
      return;
    }

    // Interactive ruler hit test in screen space
    if (_hitTestRuler(event.localPosition)) {
      if (_rulerCenter == Offset.zero) {
        _rulerCenter = Offset(
          _screenSize.width * 0.5,
          _screenSize.height * 0.55,
        );
      }
      final rel = event.localPosition - _rulerCenter;
      final cosA = math.cos(-_rulerAngleRad);
      final sinA = math.sin(-_rulerAngleRad);
      final lx = rel.dx * cosA - rel.dy * sinA;
      _rotatingRuler = lx.abs() > 140;
      _draggingRuler = !_rotatingRuler;
      _lastRulerScreen = event.localPosition;
      return;
    }

    _autoConvertTimer?.cancel();
    _holdStillTimer?.cancel();
    _snappedDuringHold = false;
    final worldPos = _screenToWorld(event.localPosition);

    // Spatial word-break trigger: if user starts writing a new word/line far
    // from pending strokes, convert the previous word immediately (~20ms).
    if (widget.autoConvertToFont &&
        _pendingAutoConvertIds.isNotEmpty &&
        !_isAutoConverting &&
        (widget.toolMode == CanvasToolMode.pen ||
            widget.toolMode == CanvasToolMode.pencil ||
            widget.toolMode == CanvasToolMode.highlighter)) {
      Rect? pendingBounds;
      for (final s in widget.page.strokes) {
        if (!_pendingAutoConvertIds.contains(s.id)) continue;
        pendingBounds = pendingBounds == null
            ? s.bounds
            : pendingBounds.expandToInclude(s.bounds);
      }
      if (pendingBounds != null) {
        final newWordRight = worldPos.dx - pendingBounds.right > 52.0;
        final newWordLeft = pendingBounds.left - worldPos.dx > 90.0;
        final newLine = (worldPos.dy - pendingBounds.center.dy).abs() >
            math.max(pendingBounds.height * 0.9, 44.0);
        if (newWordRight || newWordLeft || newLine) {
          unawaited(_runAutoConvert());
        }
      }
    }

    // Karaoke audio sync: tapping an existing stroke with recorded audio offset
    if (widget.karaokeSyncMode &&
        (widget.onStrokeAudioSeekWithRecording != null ||
            widget.onStrokeAudioSeek != null)) {
      final hits = _spatialIndex.hitTestCircle(worldPos, 24.0 / _zoom);
      for (final id in hits) {
        final s = _spatialIndex.stroke(id);
        if (s?.audioOffsetMs != null) {
          if (widget.onStrokeAudioSeekWithRecording != null) {
            widget.onStrokeAudioSeekWithRecording!(
              s!.audioRecordingId,
              s.audioOffsetMs!,
            );
          } else {
            widget.onStrokeAudioSeek!(s!.audioOffsetMs!);
          }
          return;
        }
      }
    }

    if (widget.toolMode == CanvasToolMode.strokeEraser ||
        widget.toolMode == CanvasToolMode.precisionEraser) {
      final isStylus = event.kind == PointerDeviceKind.stylus ||
          event.kind == PointerDeviceKind.invertedStylus;
      if (widget.eraserPencilOnly &&
          !isStylus &&
          event.kind == PointerDeviceKind.touch) {
        return;
      }
      _eraserCursorWorld = worldPos;
      _frameState.eraserRadius = widget.eraserSize / _zoom;
      _frameState.notifyLiveOnly();
      _applyEraser(worldPos);
      return;
    }

    if (widget.toolMode == CanvasToolMode.lasso) {
      if (hasSelection &&
          _selectionBounds != null &&
          _selectionBounds!.inflate(12 / _zoom).contains(worldPos)) {
        _pushUndoSnapshot();
        _draggingSelection = true;
        _lastDragWorld = worldPos;
        return;
      }
      clearSelection();
      _lassoPoints
        ..clear()
        ..add(worldPos);
      _lassoPath = Path()..moveTo(worldPos.dx, worldPos.dy);
      _frameState.notifyLiveOnly();
      return;
    }

    if (widget.toolMode == CanvasToolMode.textBox) {
      _tapDownWorld = worldPos;
      _dragMoved = false;
      _draggingTextBlock = _hitTestTextBlock(worldPos);
      _lastDragWorld = worldPos;
      if (_draggingTextBlock != null) {
        _pushUndoSnapshot();
      }
      return;
    }

    if (widget.toolMode == CanvasToolMode.sticker) {
      _tapDownWorld = worldPos;
      _dragMoved = false;
      _draggingSticker = _hitTestSticker(worldPos);
      _lastDragWorld = worldPos;
      if (_draggingSticker != null) {
        _pushUndoSnapshot();
      }
      return;
    }

    if (widget.toolMode == CanvasToolMode.stickyNote) {
      _tapDownWorld = worldPos;
      _dragMoved = false;
      _draggingStickyNote = _hitTestStickyNote(worldPos);
      _lastDragWorld = worldPos;
      return;
    }

    if (widget.toolMode == CanvasToolMode.laser) {
      _laserClearTimer?.cancel();
      _laserPoint = worldPos;
      _laserTrail
        ..clear()
        ..add(worldPos);
      _frameState.laserTrail = _laserTrail;
      _frameState.notifyLiveOnly();
      return;
    }

    // Allow tapping / dragging inserted images (respect locked state).
    final hitImg = _hitTestCanvasImage(worldPos);
    if (hitImg != null) {
      if (hitImg.locked ||
          widget.toolMode == CanvasToolMode.lasso ||
          widget.toolMode == CanvasToolMode.textBox ||
          widget.toolMode == CanvasToolMode.sticker) {
        _draggingImage = hitImg;
        _tapDownWorld = worldPos;
        _lastDragWorld = worldPos;
        _dragMoved = false;
        return;
      }
    }

    if (widget.toolMode == CanvasToolMode.shape) {
      _shapeStartWorld = worldPos;
      _currentStroke = _buildShapeStroke(worldPos, worldPos);
      _activeVertices = StrokeTessellator.tessellateSingle(_currentStroke!);
      _frameState.activeIsTilted = _currentStroke!.hasTiltShading;
      _frameState.activeFilledPath = _currentStroke!.isFilled
          ? StrokeTessellator.buildFilledPath(_currentStroke!)
          : null;
      _frameState.activeFilledColor = _currentStroke!.isFilled
          ? StrokeTessellator.parseStrokeColor(_currentStroke!)
          : null;
      _frameState.notifyFrame();
      return;
    }

    // Standard drawing (pen / pencil / highlighter) — mutable buffer, 0 rebuilds.
    final latencySw = Stopwatch()..start();
    _pressureEstimator.reset();
    final isHighlighter = widget.toolMode == CanvasToolMode.highlighter;
    final isPencil = widget.toolMode == CanvasToolMode.pencil;
    final effectiveTilt = isPencil
        ? math.min(widget.simulatedTiltDegrees, 42.0)
        : widget.simulatedTiltDegrees;
    final simTiltRad = effectiveTilt * math.pi / 180.0;

    final snappedWorld = _snapToRulerIfClose(worldPos);
    final firstPoint = UnifiedStylusAdapter.toStrokePoint(
      event: event,
      canvasPos: snappedWorld,
      pressureEstimator: _pressureEstimator,
      simulatedTiltRadians: simTiltRad,
    );

    final widthMul = widget.brushStyle == PenBrushStyle.fountain &&
            widget.toolMode == CanvasToolMode.pen
        ? 1.25
        : 1.0;

    final resolvedToolType = isHighlighter
        ? (widget.flatHighlighter ? 'highlighter_flat' : 'highlighter')
        : (isPencil ? 'pencil' : widget.activePenId);

    _activeStrokeId = DateTime.now().microsecondsSinceEpoch.toString();
    _activeStrokeColorHex = widget.selectedColorHex;
    _activeStrokeWidth = isHighlighter
        ? math.max(widget.lineWidth * 3.2, 16.0)
        : widget.lineWidth * widthMul;
    _activeStrokeToolType = resolvedToolType;
    _activeStrokeTimestamp = firstPoint.timestamp;
    _activeStrokeAudioOffsetMs = widget.activeAudioOffsetProvider?.call();
    _activeStrokeAudioRecordingId =
        widget.activeAudioRecordingIdProvider?.call();
    _activeStrokeOpacity = widget.strokeOpacity;
    _activeStrokeIsFilled = false;
    _isDrawingLiveStroke = true;
    InkwellPerfMonitor.instance.markInkSample();

    _activePoints
      ..clear()
      ..add(firstPoint);

    _holdAnchorWorld = snappedWorld;
    _updateLiveMesh(reset: true);
    _frameState.activeIsTilted = !isHighlighter && firstPoint.altitude < 1.22;
    _frameState.activeFilledPath = null;
    _frameState.activeFilledColor = null;
    _frameState.notifyLiveOnly();

    SchedulerBinding.instance.addPostFrameCallback((_) {
      latencySw.stop();
      InkwellPerfMonitor.instance.recordInputToPaintMs(
        latencySw.elapsedMicroseconds / 1000.0,
      );
    });
  }

  void _onPointerMove(PointerMoveEvent event) {
    if (_interactionPointer != event.pointer) return;
    if (widget.toolMode == CanvasToolMode.pan && _panDragging) {
      final now = DateTime.now();
      final delta =
          event.localPosition - (_lastPanScreen ?? event.localPosition);
      if (_lastPanTime != null) {
        final dt = math.max(
          now.difference(_lastPanTime!).inMicroseconds / 1e6,
          0.004,
        );
        final instantV = delta / dt;
        _panVelocity = _panVelocity * 0.65 + instantV * 0.35;
      }
      _lastPanTime = now;
      _lastPanScreen = event.localPosition;
      _cameraOffset += delta;
      _frameState.notifyFrame();
      return;
    }

    if (!_touchFilter.shouldAcceptDrawingEvent(event)) return;

    if (_draggingRuler || _rotatingRuler) {
      final prev = _lastRulerScreen ?? event.localPosition;
      if (_draggingRuler) {
        _rulerCenter += (event.localPosition - prev);
      } else {
        final a1 = (prev - _rulerCenter).direction;
        final a2 = (event.localPosition - _rulerCenter).direction;
        _rulerAngleRad += (a2 - a1);
      }
      _lastRulerScreen = event.localPosition;
      _frameState.notifyLiveOnly();
      return;
    }

    final worldPos = _screenToWorld(event.localPosition);
    _hoverWorld = worldPos;

    if (widget.toolMode == CanvasToolMode.strokeEraser ||
        widget.toolMode == CanvasToolMode.precisionEraser) {
      _eraserCursorWorld = worldPos;
      _frameState.eraserRadius = widget.eraserSize / _zoom;
      _frameState.notifyLiveOnly();
      _applyEraser(worldPos);
      return;
    }

    if (widget.toolMode == CanvasToolMode.lasso) {
      if (_draggingSelection && _lastDragWorld != null) {
        final delta = worldPos - _lastDragWorld!;
        _lastDragWorld = worldPos;
        _translateSelection(delta);
        return;
      }
      if (_lassoPath != null) {
        _lassoPoints.add(worldPos);
        _lassoPath!.lineTo(worldPos.dx, worldPos.dy);
        _frameState.notifyLiveOnly();
      }
      return;
    }

    if (widget.toolMode == CanvasToolMode.textBox &&
        _draggingTextBlock != null &&
        _lastDragWorld != null) {
      final delta = worldPos - _lastDragWorld!;
      if ((worldPos - (_tapDownWorld ?? worldPos)).distance > 4) {
        _dragMoved = true;
      }
      _draggingTextBlock!.x += delta.dx;
      _draggingTextBlock!.y += delta.dy;
      _lastDragWorld = worldPos;
      _overlayRevision++;
      _frameState.notifyFrame();
      return;
    }

    if (widget.toolMode == CanvasToolMode.sticker &&
        _draggingSticker != null &&
        _lastDragWorld != null) {
      final delta = worldPos - _lastDragWorld!;
      if ((worldPos - (_tapDownWorld ?? worldPos)).distance > 4) {
        _dragMoved = true;
      }
      _draggingSticker!.x += delta.dx;
      _draggingSticker!.y += delta.dy;
      _lastDragWorld = worldPos;
      _overlayRevision++;
      _frameState.notifyFrame();
      return;
    }

    if (widget.toolMode == CanvasToolMode.stickyNote &&
        _draggingStickyNote != null &&
        _lastDragWorld != null) {
      final delta = worldPos - _lastDragWorld!;
      if ((worldPos - (_tapDownWorld ?? worldPos)).distance > 4) {
        _dragMoved = true;
      }
      _draggingStickyNote!.x += delta.dx;
      _draggingStickyNote!.y += delta.dy;
      _lastDragWorld = worldPos;
      _overlayRevision++;
      _frameState.notifyFrame();
      return;
    }

    if (_draggingImage != null && _lastDragWorld != null) {
      if (_draggingImage!.locked) {
        _lastDragWorld = worldPos;
        return;
      }
      final delta = worldPos - _lastDragWorld!;
      if ((worldPos - (_tapDownWorld ?? worldPos)).distance > 4) {
        _dragMoved = true;
      }
      _draggingImage!.x += delta.dx;
      _draggingImage!.y += delta.dy;
      _lastDragWorld = worldPos;
      _overlayRevision++;
      _frameState.notifyFrame();
      return;
    }

    if (widget.toolMode == CanvasToolMode.laser) {
      _laserPoint = worldPos;
      _laserTrail.add(worldPos);
      if (_laserTrail.length > 26) _laserTrail.removeAt(0);
      _frameState.laserTrail = _laserTrail;
      _frameState.notifyLiveOnly();
      return;
    }

    if (widget.toolMode == CanvasToolMode.shape && _shapeStartWorld != null) {
      _currentStroke = _buildShapeStroke(_shapeStartWorld!, worldPos);
      _activeVertices = StrokeTessellator.tessellateSingle(_currentStroke!);
      _frameState.activeFilledPath = _currentStroke!.isFilled
          ? StrokeTessellator.buildFilledPath(_currentStroke!)
          : null;
      _frameState.activeFilledColor = _currentStroke!.isFilled
          ? StrokeTessellator.parseStrokeColor(_currentStroke!)
          : null;
      _frameState.notifyLiveOnly();
      return;
    }

    if (!_isDrawingLiveStroke) return;
    if (_snappedDuringHold) return;

    final snappedWorld = _snapToRulerIfClose(worldPos);
    // Coalesce micro-jitter samples < 0.65px in screen space.
    if (_activePoints.isNotEmpty) {
      final last = _activePoints.last;
      final dx = snappedWorld.dx - last.x;
      final dy = snappedWorld.dy - last.y;
      if ((dx * dx + dy * dy) * (_zoom * _zoom) < 0.42) return;
    }

    final isPencil = widget.toolMode == CanvasToolMode.pencil;
    final effectiveTilt = isPencil
        ? math.min(widget.simulatedTiltDegrees, 42.0)
        : widget.simulatedTiltDegrees;
    final simTiltRad = effectiveTilt * math.pi / 180.0;

    final pt = UnifiedStylusAdapter.toStrokePoint(
      event: event,
      canvasPos: snappedWorld,
      pressureEstimator: _pressureEstimator,
      simulatedTiltRadians: simTiltRad,
    );

    _activePoints.add(pt);
    InkwellPerfMonitor.instance.markInkSample();
    if (pt.altitude < 1.22 && _activeStrokeToolType != 'highlighter') {
      _frameState.activeIsTilted = true;
    }

    // Restart hold-still timer for Highlighter straight line / Pen snap-to-shape.
    final anchor = _holdAnchorWorld;
    if (anchor == null || (snappedWorld - anchor).distance > 7.5 / _zoom) {
      _holdAnchorWorld = snappedWorld;
      _holdStillTimer?.cancel();
      final canHoldSnap = !widget.autoConvertToFont &&
          ((widget.toolMode == CanvasToolMode.highlighter &&
                  widget.highlighterStraightLine) ||
              ((widget.toolMode == CanvasToolMode.pen ||
                      widget.toolMode == CanvasToolMode.pencil) &&
                  widget.snapFreehandToShape));
      if (canHoldSnap) {
        _holdStillTimer = Timer(
          const Duration(milliseconds: 540),
          _onPointerHeldStill,
        );
      }
    }

    _scheduleLiveMesh();
  }

  void _onPointerHeldStill() {
    if (!mounted || !_isDrawingLiveStroke) return;
    if (_activePoints.length < 4) return;
    final isHighlighter = widget.toolMode == CanvasToolMode.highlighter;
    if (isHighlighter && widget.highlighterStraightLine) {
      final a = _activePoints.first.offset;
      final b = _activePoints.last.offset;
      if ((b - a).distance < 12) return;
      final pts = List.generate(20, (i) {
        final p = Offset.lerp(a, b, i / 19)!;
        return StrokePoint(
          x: p.dx,
          y: p.dy,
          pressure: 1.0,
          timestamp: _activeStrokeTimestamp,
        );
      });
      _snappedDuringHold = true;
      _activePoints
        ..clear()
        ..addAll(pts);
      _updateLiveMesh(reset: true);
      _frameState.notifyLiveOnly();
      return;
    }

    if (!isHighlighter && widget.snapFreehandToShape) {
      final snappedPts = _tryRecognizeFreehandShape(_activePoints);
      if (snappedPts == null) return;
      _snappedDuringHold = true;
      _activePoints
        ..clear()
        ..addAll(snappedPts);
      _updateLiveMesh(reset: true);
      _frameState.notifyLiveOnly();
    }
  }

  List<StrokePoint>? _tryRecognizeFreehandShape(List<StrokePoint> pts) {
    if (pts.length < 5) return null;
    double perimeter = 0.0;
    double minX = pts.first.x, maxX = pts.first.x;
    double minY = pts.first.y, maxY = pts.first.y;
    for (int i = 0; i < pts.length; i++) {
      final p = pts[i];
      if (p.x < minX) minX = p.x;
      if (p.x > maxX) maxX = p.x;
      if (p.y < minY) minY = p.y;
      if (p.y > maxY) maxY = p.y;
      if (i > 0) {
        perimeter += (p.offset - pts[i - 1].offset).distance;
      }
    }
    if (perimeter < 28.0) return null;
    final endDist = (pts.last.offset - pts.first.offset).distance;
    final ts = pts.first.timestamp;

    // 1. Straight line check
    if (endDist / perimeter >= 0.84) {
      return List.generate(20, (i) {
        final o = Offset.lerp(pts.first.offset, pts.last.offset, i / 19)!;
        return StrokePoint(x: o.dx, y: o.dy, pressure: 0.9, timestamp: ts);
      });
    }

    // Must be relatively closed for geometric closed shapes
    if (endDist > perimeter * 0.34) return null;
    final rect = Rect.fromLTRB(minX, minY, maxX, maxY);
    if (rect.width < 16 && rect.height < 16) return null;

    // Check circularity vs rectangularity
    final center = rect.center;
    final rx = math.max(rect.width * 0.5, 4.0);
    final ry = math.max(rect.height * 0.5, 4.0);
    double ellipseErr = 0.0;
    for (final p in pts) {
      final nx = (p.x - center.dx) / rx;
      final ny = (p.y - center.dy) / ry;
      final r = math.sqrt(nx * nx + ny * ny);
      ellipseErr += (r - 1.0).abs();
    }
    ellipseErr /= pts.length;

    if (ellipseErr < 0.22) {
      return List.generate(49, (i) {
        final a = (i / 48) * 2 * math.pi;
        return StrokePoint(
          x: center.dx + math.cos(a) * rx,
          y: center.dy + math.sin(a) * ry,
          pressure: 0.9,
          timestamp: ts,
        );
      });
    }

    // Crisp rectangle fallback
    final corners = [
      rect.topLeft,
      rect.topRight,
      rect.bottomRight,
      rect.bottomLeft,
      rect.topLeft,
    ];
    final out = <StrokePoint>[];
    for (int c = 0; c < 4; c++) {
      for (int i = 0; i <= 10; i++) {
        final o = Offset.lerp(corners[c], corners[c + 1], i / 10)!;
        out.add(StrokePoint(x: o.dx, y: o.dy, pressure: 0.9, timestamp: ts));
      }
    }
    return out;
  }

  void _onPointerUp(PointerUpEvent event) {
    if (event.kind == PointerDeviceKind.touch) {
      _activeTouchPointers.remove(event.pointer);
      if (_activeTouchPointers.isEmpty) {
        final durMs = _touchGestureStart == null
            ? 999
            : DateTime.now().difference(_touchGestureStart!).inMilliseconds;
        if (!_stylusInteraction &&
            _maxTouchPointersInGesture == 3 &&
            durMs < 460) {
          widget.onThreeFingerTap?.call();
        }
        _maxTouchPointersInGesture = 0;
        _touchGestureStart = null;
      }
    }

    _touchFilter.registerPointerUpOrCancel(event);
    if (_interactionPointer != event.pointer) return;
    _interactionPointer = null;
    _interactionKind = null;
    _cancelLiveMeshFrame();
    _holdStillTimer?.cancel();
    _holdAnchorWorld = null;
    _snappedDuringHold = false;

    if (widget.toolMode == CanvasToolMode.pan) {
      _panDragging = false;
      _lastPanScreen = null;
      _lastPanTime = null;
      _startPanInertia(_panVelocity);
      return;
    }

    if (_draggingRuler || _rotatingRuler) {
      _draggingRuler = false;
      _rotatingRuler = false;
      _lastRulerScreen = null;
      return;
    }

    if (_eraserCursorWorld != null) {
      _eraserCursorWorld = null;
      _frameState.notifyLiveOnly();
    }

    if (widget.toolMode == CanvasToolMode.lasso) {
      if (_draggingSelection) {
        _draggingSelection = false;
        _lastDragWorld = null;
        widget.onHistoryChanged();
        return;
      }
      if (_lassoPoints.length > 2) {
        _selectInsideLasso(_lassoPoints);
      }
      _lassoPoints.clear();
      _lassoPath = null;
      _frameState.notifyLiveOnly();
      return;
    }

    if (widget.toolMode == CanvasToolMode.textBox) {
      final tappedBlock = _draggingTextBlock;
      final moved = _dragMoved;
      final tapWorld = _tapDownWorld ?? _screenToWorld(event.localPosition);
      _draggingTextBlock = null;
      _tapDownWorld = null;
      _lastDragWorld = null;
      if (moved) {
        widget.onHistoryChanged();
      } else {
        widget.onTextBoxRequested?.call(tapWorld, tappedBlock);
      }
      return;
    }

    if (widget.toolMode == CanvasToolMode.sticker) {
      final moved = _dragMoved;
      final existed = _draggingSticker != null;
      final tapWorld = _tapDownWorld ?? _screenToWorld(event.localPosition);
      _draggingSticker = null;
      _tapDownWorld = null;
      _lastDragWorld = null;
      if (existed && moved) {
        widget.onHistoryChanged();
      } else if (!existed) {
        final item = StickerItem(
          id: 'stk_${DateTime.now().microsecondsSinceEpoch}',
          content: widget.selectedSticker,
          x: tapWorld.dx - 22,
          y: tapWorld.dy - 22,
          size: 44.0,
        );
        _pushDeltaUndo(_CanvasHistoryEntry.delta(addedSticker: item));
        widget.page.stickers.add(item);
        _overlayRevision++;
        widget.onHistoryChanged();
        setState(() {});
      }
      return;
    }

    if (widget.toolMode == CanvasToolMode.stickyNote) {
      final tappedNote = _draggingStickyNote;
      final moved = _dragMoved;
      final tapWorld = _tapDownWorld ?? _screenToWorld(event.localPosition);
      _draggingStickyNote = null;
      _tapDownWorld = null;
      _lastDragWorld = null;
      if (moved) {
        widget.onHistoryChanged();
      } else {
        widget.onStickyNoteRequested?.call(tapWorld, tappedNote);
      }
      return;
    }

    if (_draggingImage != null) {
      final tappedImg = _draggingImage!;
      final moved = _dragMoved;
      _draggingImage = null;
      _tapDownWorld = null;
      _lastDragWorld = null;
      if (moved) {
        widget.onHistoryChanged();
      } else {
        widget.onImageTapped?.call(tappedImg);
      }
      return;
    }

    if (widget.toolMode == CanvasToolMode.laser) {
      _laserClearTimer?.cancel();
      _laserClearTimer = Timer(const Duration(milliseconds: 1100), () {
        if (mounted) {
          _laserPoint = null;
          _laserTrail.clear();
          _frameState.laserTrail = const [];
          _frameState.notifyLiveOnly();
        }
      });
      return;
    }

    if (widget.toolMode == CanvasToolMode.shape) {
      _shapeStartWorld = null;
    }

    Stroke? finalizedStroke = _currentStroke;
    if (_isDrawingLiveStroke && _activePoints.isNotEmpty) {
      finalizedStroke = Stroke(
        id: _activeStrokeId ?? DateTime.now().microsecondsSinceEpoch.toString(),
        points: List<StrokePoint>.from(_activePoints),
        colorHex: _activeStrokeColorHex,
        lineWidth: _activeStrokeWidth,
        toolType: _activeStrokeToolType,
        timestamp: _activeStrokeTimestamp,
        audioOffsetMs: _activeStrokeAudioOffsetMs,
        audioRecordingId: _activeStrokeAudioRecordingId,
        opacity: _activeStrokeOpacity,
        isFilled: _activeStrokeIsFilled,
      );
      _activePoints.clear();
      _isDrawingLiveStroke = false;
    }

    if (finalizedStroke != null) {
      var stroke = finalizedStroke;
      if (widget.beautifyHandwriting &&
          !widget.autoConvertToFont &&
          (widget.toolMode == CanvasToolMode.pen ||
              widget.toolMode == CanvasToolMode.pencil)) {
        stroke = StrokeSmoother.beautifyStroke(stroke);
      }
      _pushDeltaUndo(_CanvasHistoryEntry.delta(addedStroke: stroke));
      widget.page.strokes.add(stroke);
      _spatialIndex.insert(stroke);
      _markDirty(stroke.bounds);
      _currentStroke = null;
      _activeVertices = null;
      _frameState.activeFilledPath = null;
      _frameState.activeFilledColor = null;
      _frameState.notifyFrame();
      widget.onHistoryChanged();

      if (widget.autoConvertToFont &&
          (widget.toolMode == CanvasToolMode.pen ||
              widget.toolMode == CanvasToolMode.pencil ||
              widget.toolMode == CanvasToolMode.highlighter)) {
        final isTinyTap =
            stroke.points.length <= 2 && stroke.bounds.longestSide < 8.0;
        // Highlighter strokes are annotations, not handwritten text.
        if ((!isTinyTap ||
                _pendingAutoConvertIds.isNotEmpty ||
                _isAutoConverting) &&
            widget.toolMode != CanvasToolMode.highlighter) {
          _pendingAutoConvertIds.add(stroke.id);
          if (_pendingAutoConvertIds.length > _maxLivePendingStrokes) {
            _pendingAutoConvertIds.removeRange(
              0,
              _pendingAutoConvertIds.length - _maxLivePendingStrokes,
            );
          }
          final isStylus = event.kind == PointerDeviceKind.stylus ||
              event.kind == PointerDeviceKind.invertedStylus;
          final int delayMs = isStylus ? 700 : 800;
          _lastAutoConvertDebounceMs = delayMs.toDouble();
          _autoConvertTimer?.cancel();
          if (_liveModelReady) {
            _autoConvertTimer = Timer(
              Duration(milliseconds: delayMs),
              _runAutoConvert,
            );
          }
        }
      }
    }
  }

  void _onPointerCancel(PointerCancelEvent event) {
    _touchFilter.registerPointerUpOrCancel(event);
    _activeTouchPointers.remove(event.pointer);
    if (_activeTouchPointers.isEmpty) {
      _maxTouchPointersInGesture = 0;
      _touchGestureStart = null;
    }
    if (_interactionPointer != event.pointer) return;
    _cancelInteraction();
  }

  void _cancelInteraction() {
    _cancelLiveMeshFrame();
    _interactionPointer = null;
    _interactionKind = null;
    _panDragging = false;
    _lastPanScreen = null;
    _lastPanTime = null;
    _holdStillTimer?.cancel();
    _holdAnchorWorld = null;
    _snappedDuringHold = false;
    _draggingRuler = false;
    _rotatingRuler = false;
    _draggingSelection = false;
    _draggingTextBlock = null;
    _draggingSticker = null;
    _draggingStickyNote = null;
    _draggingImage = null;
    _shapeStartWorld = null;
    _isDrawingLiveStroke = false;
    _activePoints.clear();
    _lassoPoints.clear();
    _lassoPath = null;
    _currentStroke = null;
    _activeVertices = null;
    _frameState.activeFilledPath = null;
    _frameState.activeFilledColor = null;
    _eraserCursorWorld = null;
    _frameState.notifyFrame();
    _scheduleTileRefresh();
    if (mounted &&
        widget.autoConvertToFont &&
        _liveModelReady &&
        _pendingAutoConvertIds.isNotEmpty &&
        !_isAutoConverting) {
      _autoConvertTimer?.cancel();
      _autoConvertTimer =
          Timer(const Duration(milliseconds: 700), _runAutoConvert);
    }
  }

  Offset _snapToRulerIfClose(Offset worldPos) {
    if (!widget.showRuler) return worldPos;
    final screenPos = worldPos * _zoom + _cameraOffset;
    final center = _rulerCenter == Offset.zero
        ? Offset(_screenSize.width * 0.5, _screenSize.height * 0.55)
        : _rulerCenter;
    final rel = screenPos - center;
    final cosA = math.cos(-_rulerAngleRad);
    final sinA = math.sin(-_rulerAngleRad);
    final lx = rel.dx * cosA - rel.dy * sinA;
    final ly = rel.dx * sinA + rel.dy * cosA;
    if (lx.abs() <= 220 && (ly.abs() - 27).abs() <= 18) {
      final snappedLy = ly >= 0 ? 27.0 : -27.0;
      final cosB = math.cos(_rulerAngleRad);
      final sinB = math.sin(_rulerAngleRad);
      final snappedScreen = center +
          Offset(lx * cosB - snappedLy * sinB, lx * sinB + snappedLy * cosB);
      return _screenToWorld(snappedScreen);
    }
    return worldPos;
  }

  Stroke _buildShapeStroke(Offset start, Offset end) {
    final pts = <Offset>[];
    switch (widget.shapeType) {
      case CanvasShapeType.line:
        for (int i = 0; i <= 20; i++) {
          pts.add(Offset.lerp(start, end, i / 20)!);
        }
        break;
      case CanvasShapeType.curve:
        final mid = Offset.lerp(start, end, 0.5)!;
        final span = (end - start).distance;
        final perp = span > 1
            ? Offset(-(end.dy - start.dy) / span, (end.dx - start.dx) / span)
            : const Offset(0, -1);
        final ctrl = mid + perp * (span * 0.35);
        for (int i = 0; i <= 28; i++) {
          final t = i / 28;
          final omt = 1.0 - t;
          pts.add(
            Offset(
              omt * omt * start.dx + 2 * omt * t * ctrl.dx + t * t * end.dx,
              omt * omt * start.dy + 2 * omt * t * ctrl.dy + t * t * end.dy,
            ),
          );
        }
        break;
      case CanvasShapeType.rectangle:
        final r = Rect.fromPoints(start, end);
        final corners = [
          r.topLeft,
          r.topRight,
          r.bottomRight,
          r.bottomLeft,
          r.topLeft,
        ];
        for (int c = 0; c < 4; c++) {
          for (int i = 0; i <= 10; i++) {
            pts.add(Offset.lerp(corners[c], corners[c + 1], i / 10)!);
          }
        }
        break;
      case CanvasShapeType.circle:
        final r = Rect.fromPoints(start, end);
        final center = r.center;
        final rx = math.max(r.width / 2, 2.0);
        final ry = math.max(r.height / 2, 2.0);
        for (int i = 0; i <= 48; i++) {
          final a = (i / 48) * 2 * math.pi;
          pts.add(
            Offset(center.dx + math.cos(a) * rx, center.dy + math.sin(a) * ry),
          );
        }
        break;
      case CanvasShapeType.triangle:
        final r = Rect.fromPoints(start, end);
        final verts = [
          Offset(r.center.dx, r.top),
          r.bottomRight,
          r.bottomLeft,
          Offset(r.center.dx, r.top),
        ];
        for (int c = 0; c < 3; c++) {
          for (int i = 0; i <= 12; i++) {
            pts.add(Offset.lerp(verts[c], verts[c + 1], i / 12)!);
          }
        }
        break;
      case CanvasShapeType.arrow:
        for (int i = 0; i <= 16; i++) {
          pts.add(Offset.lerp(start, end, i / 16)!);
        }
        final dir = end - start;
        final len = dir.distance;
        if (len > 4) {
          final headLen = math.min(len * 0.3, 24.0);
          final angle = dir.direction;
          final leftWing = end - Offset.fromDirection(angle - 0.5, headLen);
          final rightWing = end - Offset.fromDirection(angle + 0.5, headLen);
          pts.addAll([leftWing, end, rightWing]);
        }
        break;
      case CanvasShapeType.star:
        final r = Rect.fromPoints(start, end);
        final center = r.center;
        final outerR = math.max(math.min(r.width, r.height) * 0.5, 6.0);
        final innerR = outerR * 0.42;
        final verts = <Offset>[];
        for (int i = 0; i <= 10; i++) {
          final rad = (i % 2 == 0) ? outerR : innerR;
          final a = -math.pi / 2 + (i / 10) * 2 * math.pi;
          verts.add(
            Offset(
              center.dx + math.cos(a) * rad,
              center.dy + math.sin(a) * rad,
            ),
          );
        }
        for (int s = 0; s < verts.length - 1; s++) {
          for (int k = 0; k <= 5; k++) {
            pts.add(Offset.lerp(verts[s], verts[s + 1], k / 5)!);
          }
        }
        break;
      case CanvasShapeType.speechBubble:
        final r = Rect.fromPoints(start, end);
        final bubbleBottom = r.top + r.height * 0.78;
        final verts = [
          r.topLeft,
          r.topRight,
          Offset(r.right, bubbleBottom),
          Offset(r.left + r.width * 0.42, bubbleBottom),
          Offset(r.left + r.width * 0.22, r.bottom),
          Offset(r.left + r.width * 0.25, bubbleBottom),
          Offset(r.left, bubbleBottom),
          r.topLeft,
        ];
        for (int s = 0; s < verts.length - 1; s++) {
          for (int k = 0; k <= 8; k++) {
            pts.add(Offset.lerp(verts[s], verts[s + 1], k / 8)!);
          }
        }
        break;
      case CanvasShapeType.graphAxes:
        final r = Rect.fromPoints(start, end);
        final ox = r.left + 16.0;
        final oy = r.bottom - 16.0;
        // Y axis
        for (int i = 0; i <= 14; i++) {
          pts.add(Offset.lerp(Offset(ox, r.top), Offset(ox, oy), i / 14)!);
        }
        // X axis
        for (int i = 0; i <= 14; i++) {
          pts.add(Offset.lerp(Offset(ox, oy), Offset(r.right, oy), i / 14)!);
        }
        break;
    }

    final closedFillable = widget.shapeFilled &&
        (widget.shapeType == CanvasShapeType.rectangle ||
            widget.shapeType == CanvasShapeType.circle ||
            widget.shapeType == CanvasShapeType.triangle ||
            widget.shapeType == CanvasShapeType.star ||
            widget.shapeType == CanvasShapeType.speechBubble);

    final nowSec = DateTime.now().microsecondsSinceEpoch / 1e6;
    return Stroke(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      points: pts
          .map(
            (o) =>
                StrokePoint(x: o.dx, y: o.dy, pressure: 1.0, timestamp: nowSec),
          )
          .toList(),
      colorHex: widget.selectedColorHex,
      lineWidth: widget.lineWidth,
      toolType: 'pen',
      timestamp: nowSec,
      opacity: widget.strokeOpacity,
      isFilled: closedFillable,
    );
  }

  TextNoteBlock? _hitTestTextBlock(Offset worldPos) {
    for (final b in widget.page.textBlocks.reversed) {
      if (_approxTextBounds(b).inflate(12 / _zoom).contains(worldPos)) {
        return b;
      }
    }
    return null;
  }

  StickerItem? _hitTestSticker(Offset worldPos) {
    for (final s in widget.page.stickers.reversed) {
      final r = Rect.fromLTWH(
        s.x,
        s.y,
        s.size * 1.2,
        s.size * 1.2,
      ).inflate(10 / _zoom);
      if (r.contains(worldPos)) return s;
    }
    return null;
  }

  StickyNoteItem? _hitTestStickyNote(Offset worldPos) {
    for (final n in widget.page.stickyNotes.reversed) {
      final r = Rect.fromLTWH(n.x, n.y, n.width, n.height).inflate(8 / _zoom);
      if (r.contains(worldPos)) return n;
    }
    return null;
  }

  CanvasImageItem? _hitTestCanvasImage(Offset worldPos) {
    for (final img in widget.page.images.reversed) {
      final r = Rect.fromLTWH(
        img.x,
        img.y,
        img.width,
        img.height,
      ).inflate(6 / _zoom);
      if (r.contains(worldPos)) return img;
    }
    return null;
  }

  Rect _approxTextBounds(TextNoteBlock b) {
    final lines = b.text.split('\n');
    final maxCols = lines.fold<int>(1, (m, l) => math.max(m, l.length));
    return Rect.fromLTWH(
      b.x,
      b.y,
      maxCols * b.fontSize * 0.62,
      lines.length * b.fontSize * 1.35,
    );
  }

  void _selectInsideLasso(List<Offset> poly) {
    final sIds = <String>{};
    for (final s in widget.page.strokes) {
      if (s.points.any((pt) => _pointInPolygon(pt.offset, poly))) {
        sIds.add(s.id);
      }
    }
    final tIds = <String>{};
    for (final b in widget.page.textBlocks) {
      if (_pointInPolygon(_approxTextBounds(b).center, poly)) {
        tIds.add(b.id);
      }
    }
    final stIds = <String>{};
    for (final st in widget.page.stickers) {
      final c = Offset(st.x + st.size / 2, st.y + st.size / 2);
      if (_pointInPolygon(c, poly)) {
        stIds.add(st.id);
      }
    }

    _selectedStrokeIds = sIds;
    _selectedTextIds = tIds;
    _selectedStickerIds = stIds;
    _recomputeSelectionBounds();
    widget.onSelectionChanged?.call(hasSelection);
  }

  void _recomputeSelectionBounds() {
    Rect? bounds;
    for (final s in widget.page.strokes) {
      if (_selectedStrokeIds.contains(s.id)) {
        bounds = bounds == null ? s.bounds : bounds.expandToInclude(s.bounds);
      }
    }
    for (final b in widget.page.textBlocks) {
      if (_selectedTextIds.contains(b.id)) {
        final tb = _approxTextBounds(b);
        bounds = bounds == null ? tb : bounds.expandToInclude(tb);
      }
    }
    for (final st in widget.page.stickers) {
      if (_selectedStickerIds.contains(st.id)) {
        final sb = Rect.fromLTWH(st.x, st.y, st.size * 1.1, st.size * 1.1);
        bounds = bounds == null ? sb : bounds.expandToInclude(sb);
      }
    }
    _selectionBounds = bounds?.inflate(8.0);
  }

  void _translateSelection(Offset delta) {
    for (int i = 0; i < widget.page.strokes.length; i++) {
      final s = widget.page.strokes[i];
      if (_selectedStrokeIds.contains(s.id)) {
        _markDirty(s.bounds);
        final moved = s.translated(delta);
        widget.page.strokes[i] = moved;
        _spatialIndex.insert(moved);
        _markDirty(moved.bounds);
      }
    }
    for (final b in widget.page.textBlocks) {
      if (_selectedTextIds.contains(b.id)) {
        b.x += delta.dx;
        b.y += delta.dy;
      }
    }
    for (final st in widget.page.stickers) {
      if (_selectedStickerIds.contains(st.id)) {
        st.x += delta.dx;
        st.y += delta.dy;
      }
    }
    _selectionBounds = _selectionBounds?.shift(delta);
    _overlayRevision++;
    _frameState.notifyFrame();
  }

  bool _pointInPolygon(Offset point, List<Offset> polygon) {
    bool inside = false;
    for (int i = 0, j = polygon.length - 1; i < polygon.length; j = i++) {
      final pi = polygon[i];
      final pj = polygon[j];
      if (((pi.dy > point.dy) != (pj.dy > point.dy)) &&
          (point.dx <
              (pj.dx - pi.dx) * (point.dy - pi.dy) / (pj.dy - pi.dy) + pi.dx)) {
        inside = !inside;
      }
    }
    return inside;
  }

  Future<void> _runAutoConvert() async {
    if (!widget.autoConvertToFont ||
        !_liveModelReady ||
        _isAutoConverting ||
        _isDrawingLiveStroke ||
        _currentStroke != null) return;
    if (_pendingAutoConvertIds.isEmpty) return;

    final startPageId = widget.page.id;
    final token = OcrRequestToken(
      pageId: startPageId,
      revision: ++_ocrRevision,
    );
    final pendingIds = Set<String>.from(_pendingAutoConvertIds);
    final pendingStrokes =
        widget.page.strokes.where((s) => pendingIds.contains(s.id)).toList();
    _pendingAutoConvertIds.clear();
    if (pendingStrokes.isEmpty) return;

    _isAutoConverting = true;
    _liveOcrWorking.value = true;
    try {
      final preContext = widget.page.textBlocks.isNotEmpty
          ? widget.page.textBlocks.last.text
          : null;
      final adapter = widget.liveOcrRecognizer;
      final result = adapter != null
          ? await adapter(
              token,
              pendingStrokes,
              _lastAutoConvertDebounceMs,
              preContext,
            )
          : await HandwritingOcrService.instance
              .recognizeIncrementalProvisional(
              token: token,
              strokesSnapshot: pendingStrokes,
              debounceMs: _lastAutoConvertDebounceMs,
              preContext: preContext,
            );
      if (!mounted ||
          !widget.autoConvertToFont ||
          widget.page.id != startPageId ||
          _ocrRevision != token.revision) return;
      final live = {for (final s in widget.page.strokes) s.id: s};
      if (!pendingStrokes.every((s) => identical(live[s.id], s))) return;

      // If writing continued during inference, recognize the whole group after
      // the next pause, even when this partial inference returned no result.
      if (_isDrawingLiveStroke ||
          _currentStroke != null ||
          _pendingAutoConvertIds.isNotEmpty) {
        final queued = _pendingAutoConvertIds.toSet();
        _pendingAutoConvertIds
          ..clear()
          ..addAll(pendingStrokes.map((s) => s.id))
          ..addAll(queued);
        return;
      }
      if (result == null || result.fullText.trim().isEmpty) {
        _failedAutoStrokes = List.unmodifiable(pendingStrokes);
        _liveOcrFailure.value = true;
        return;
      }
      _failedAutoStrokes = const [];
      _liveOcrFailure.value = false;
      final draft = LiveOcrDraft(
        pageId: startPageId,
        snapshot: pendingStrokes,
        result: result,
      );
      if (widget.autoApplyRecognizedText && _applyAutomaticOcr(draft)) return;
      final drafts = [
        ..._liveOcrDrafts.value.where((d) => d.isCurrent(widget.page)),
        draft,
      ];
      // Old proposals may be discarded, but their original ink is never lost.
      _liveOcrDrafts.value = List.unmodifiable(
        drafts.skip(math.max(0, drafts.length - _maxLiveDrafts)),
      );
    } catch (error) {
      debugPrint('Live handwriting recognition failed: $error');
      if (mounted &&
          widget.autoConvertToFont &&
          widget.page.id == startPageId &&
          _ocrRevision == token.revision) {
        _failedAutoStrokes = List.unmodifiable(pendingStrokes);
        _liveOcrFailure.value = true;
      }
    } finally {
      _isAutoConverting = false;
      if (mounted) {
        _liveOcrWorking.value = false;
        if (_liveModelReady &&
            widget.autoConvertToFont &&
            _pendingAutoConvertIds.isNotEmpty &&
            !_isDrawingLiveStroke &&
            _currentStroke == null) {
          _autoConvertTimer?.cancel();
          _lastAutoConvertDebounceMs = 700;
          _autoConvertTimer = Timer(
            const Duration(milliseconds: 700),
            _runAutoConvert,
          );
        }
      }
    }
  }

  /// Apply only fully attributed digital-ink blocks. Unrecognized strokes
  /// remain on the page. The snapshot restores the original ink on Undo.
  bool _applyAutomaticOcr(LiveOcrDraft draft) {
    final ids = draft.replacementIds(widget.page);
    final blocks = draft.result.blocks;
    if (!draft.result.usedDigitalInk ||
        ids.isEmpty ||
        blocks.isEmpty ||
        blocks.any((b) =>
            b.text.trim().isEmpty ||
            b.worldRect.isEmpty ||
            !b.worldRect.isFinite)) {
      return false;
    }
    final seen = <String>{};
    for (final block in blocks) {
      for (final id in block.sourceStrokeIds) {
        if (!seen.add(id)) return false;
      }
    }
    // A snapshot is required because automatic conversion is one undo step.
    _pushUndoSnapshot();
    final sources = {for (final s in draft.snapshot) s.id: s};
    final idPrefix = DateTime.now().microsecondsSinceEpoch;
    for (var i = 0; i < blocks.length; i++) {
      final block = blocks[i];
      final source = sources[block.sourceStrokeIds.first]!;
      widget.page.textBlocks.add(TextNoteBlock(
        id: 'auto_ocr_${idPrefix}_$i',
        text: block.text.trim(),
        x: block.worldRect.left,
        y: block.worldRect.top,
        fontFamily: widget.activeFontFamily,
        fontSize: (block.worldRect.height * 0.78).clamp(18.0, 34.0),
        colorHex: source.colorHex,
      ));
    }
    widget.page.strokes.removeWhere((stroke) => ids.contains(stroke.id));
    _rebuildIndex();
    _overlayRevision++;
    _frameState.notifyFrame();
    widget.onHistoryChanged();
    setState(() {});
    return true;
  }

  void _dismissLiveDraft(LiveOcrDraft draft) {
    _liveOcrDrafts.value = List.unmodifiable(
      _liveOcrDrafts.value.where((d) => !identical(d, draft)),
    );
  }

  Future<void> _reviewLiveDraft(LiveOcrDraft draft) async {
    final current = _liveOcrDrafts.value
        .where((d) => d.isCurrent(widget.page))
        .toList(growable: false);
    _liveOcrDrafts.value = List.unmodifiable(current);
    if (current.isEmpty || !mounted || _isDrawingLiveStroke) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      constraints: const BoxConstraints(maxWidth: 680),
      builder: (_) => HandwritingReviewSheet(
        drafts: current,
        defaultFont: widget.activeFontFamily,
        paperHex: widget.page.paperConfig.backgroundColorHex,
        replacementIds: (d) => d.replacementIds(widget.page),
        onDecision: _applyReviewDecision,
      ),
    );
  }

  void _applyReviewDecision(
      LiveOcrDraft draft, HandwritingReviewDecision decision) {
    if (!mounted ||
        !widget.autoConvertToFont ||
        !_liveOcrDrafts.value.contains(draft)) return;
    if (decision.action == HandwritingReviewAction.keep) {
      _dismissLiveDraft(draft);
      return;
    }
    final ids = draft.replacementIds(widget.page);
    final refine = decision.action == HandwritingReviewAction.refine;
    if (!draft.isCurrent(widget.page) ||
        (decision.replace && ids.isEmpty) ||
        (refine &&
            (decision.refined.isEmpty ||
                !decision.refined.keys.every(ids.contains)))) {
      _dismissLiveDraft(draft);
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(
        content: Text('Source ink changed. Nothing was replaced.'),
      ));
      return;
    }
    if (!refine && decision.text.trim().isEmpty) return;
    _pushUndoSnapshot();
    if (refine) {
      for (var i = 0; i < widget.page.strokes.length; i++) {
        final original = widget.page.strokes[i];
        final updated = decision.refined[original.id];
        if (updated == null) continue;
        widget.page.strokes[i] = updated;
        _spatialIndex.reinsert(updated);
        _markDirty(original.bounds.expandToInclude(updated.bounds));
      }
      if (hasSelection) _recomputeSelectionBounds();
    } else {
      if (decision.replace) {
        widget.page.strokes.removeWhere((stroke) => ids.contains(stroke.id));
        _rebuildIndex();
      }
      final bounds = draft.result.strokesBounds;
      widget.page.textBlocks.add(TextNoteBlock(
        id: 'live_ocr_' + DateTime.now().microsecondsSinceEpoch.toString(),
        text: decision.text.trim(),
        x: bounds.left,
        y: decision.replace ? bounds.top : bounds.bottom + 12,
        fontFamily: decision.fontFamily,
        fontSize: decision.fontSize,
        colorHex: draft.snapshot.first.colorHex,
      ));
    }
    _overlayRevision++;
    _dismissLiveDraft(draft);
    widget.onHistoryChanged();
    setState(() {});
  }

  Widget _buildLiveOcrReview() {
    return ValueListenableBuilder<List<LiveOcrDraft>>(
      valueListenable: _liveOcrDrafts,
      builder: (context, drafts, _) => ValueListenableBuilder<bool>(
        valueListenable: _liveOcrFailure,
        builder: (context, failed, _) => ValueListenableBuilder<bool>(
          valueListenable: _liveOcrWorking,
          builder: (context, working, _) {
            if (drafts.isEmpty) {
              if (!working) {
                if (_liveOcrFailure.value) {
                  return Material(
                    elevation: 2,
                    borderRadius: BorderRadius.circular(12),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 4),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        const Flexible(
                            child:
                                Text('Could not recognize ink. Ink is kept.')),
                        TextButton(
                            onPressed: _retryFailedAutoOcr,
                            child: const Text('Retry')),
                      ]),
                    ),
                  );
                }
                if (widget.liveOcrRecognizer != null)
                  return const SizedBox.shrink();
                final service = HandwritingOcrService.instance;
                return ValueListenableBuilder<OcrModelState>(
                  valueListenable: service.modelState,
                  builder: (context, state, _) {
                    if (state == OcrModelState.ready)
                      return const SizedBox.shrink();
                    final retry = state == OcrModelState.error ||
                        state == OcrModelState.unavailable;
                    return Material(
                      elevation: 2,
                      borderRadius: BorderRadius.circular(12),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 4),
                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                          Flexible(
                              child: Text(retry
                                  ? 'Handwriting model unavailable. Ink is kept.'
                                  : 'Preparing handwriting model. Ink will convert when ready.')),
                          if (retry)
                            TextButton(
                                onPressed: () async {
                                  await service.retryModelDownload();
                                },
                                child: const Text('Retry')),
                        ]),
                      ),
                    );
                  },
                );
              }
              return const Material(
                elevation: 2,
                borderRadius: BorderRadius.all(Radius.circular(12)),
                child: Padding(
                  padding: EdgeInsets.all(10),
                  child: Text('Converting handwriting...'),
                ),
              );
            }
            final draft = drafts.first;
            return Material(
              elevation: 3,
              borderRadius: BorderRadius.circular(12),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 4, 4, 4),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: Text(
                          draft.result.fullText,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      TextButton(
                        onPressed: () => _reviewLiveDraft(draft),
                        child: Text(
                          drafts.length > 1
                              ? 'Review (${drafts.length})'
                              : 'Review',
                        ),
                      ),
                      IconButton(
                        tooltip: 'Dismiss recognition',
                        onPressed: () => _dismissLiveDraft(draft),
                        icon: const Icon(Icons.close, size: 18),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  void _applyEraser(Offset worldPos) {
    final radius = widget.eraserSize / _zoom;
    final hitBox = Rect.fromCircle(center: worldPos, radius: radius);

    if (widget.toolMode == CanvasToolMode.strokeEraser) {
      final rawHits = _spatialIndex.hitTestCircle(worldPos, radius);
      final hitIds = widget.eraseHighlighterOnly
          ? rawHits.where((id) {
              final s = _spatialIndex.stroke(id);
              return s?.toolType.toLowerCase().contains('highlighter') ?? false;
            }).toList()
          : rawHits;
      final hitText = !widget.eraseHighlighterOnly &&
          widget.page.textBlocks.any(
            (b) => _approxTextBounds(b).inflate(radius).contains(worldPos),
          );
      final hitSticker = !widget.eraseHighlighterOnly &&
          widget.page.stickers.any(
            (s) => Rect.fromLTWH(
              s.x,
              s.y,
              s.size * 1.2,
              s.size * 1.2,
            ).inflate(radius).contains(worldPos),
          );

      if (hitIds.isEmpty && !hitText && !hitSticker) return;

      if (hitIds.length == 1 && !hitText && !hitSticker) {
        final target = _spatialIndex.stroke(hitIds.first) ??
            widget.page.strokes.firstWhere((p) => p.id == hitIds.first);
        _pushDeltaUndo(_CanvasHistoryEntry.delta(removedStroke: target));
      } else {
        _pushUndoSnapshot();
      }
      if (hitIds.isNotEmpty) {
        for (final id in hitIds) {
          final s = _spatialIndex.stroke(id);
          _spatialIndex.remove(id);
          if (s != null) _markDirty(s.bounds);
        }
        widget.page.strokes.removeWhere((s) => hitIds.contains(s.id));
      }
      if (hitText) {
        widget.page.textBlocks.removeWhere(
          (b) => _approxTextBounds(b).inflate(radius).contains(worldPos),
        );
        _overlayRevision++;
      }
      if (hitSticker) {
        widget.page.stickers.removeWhere(
          (s) => Rect.fromLTWH(
            s.x,
            s.y,
            s.size * 1.2,
            s.size * 1.2,
          ).inflate(radius).contains(worldPos),
        );
        _overlayRevision++;
      }
      _frameState.notifyFrame();
      widget.onHistoryChanged();
      return;
    }

    final candidateIds = _spatialIndex.queryRect(hitBox);
    if (candidateIds.isEmpty) return;

    final updated = <Stroke>[];
    final changed = <Stroke>[];
    final fragments = <Stroke>[];
    for (final stroke in widget.page.strokes) {
      if (!candidateIds.contains(stroke.id) ||
          (widget.eraseHighlighterOnly &&
              !stroke.toolType.toLowerCase().contains('highlighter'))) {
        updated.add(stroke);
        continue;
      }
      final segments = <List<StrokePoint>>[];
      var currentSeg = <StrokePoint>[];
      var hit = false;
      for (final pt in stroke.points) {
        if ((pt.offset - worldPos).distance <= radius) {
          hit = true;
          if (currentSeg.isNotEmpty) {
            segments.add(currentSeg);
            currentSeg = [];
          }
        } else {
          currentSeg.add(pt);
        }
      }
      if (!hit) {
        updated.add(stroke);
        continue;
      }
      if (currentSeg.isNotEmpty) segments.add(currentSeg);
      changed.add(stroke);
      for (int i = 0; i < segments.length; i++) {
        final fragment = Stroke(
          id: segments.length == 1 ? stroke.id : '${stroke.id}_seg_$i',
          points: segments[i],
          colorHex: stroke.colorHex,
          lineWidth: stroke.lineWidth,
          toolType: stroke.toolType,
          timestamp: stroke.timestamp,
          audioOffsetMs: stroke.audioOffsetMs,
          audioRecordingId: stroke.audioRecordingId,
          opacity: stroke.opacity,
          isFilled: false,
        );
        updated.add(fragment);
        fragments.add(fragment);
      }
    }

    if (changed.isEmpty) return;
    _pushUndoSnapshot();
    Rect dirty = changed.first.bounds;
    for (final stroke in changed) {
      _spatialIndex.remove(stroke.id);
      dirty = dirty.expandToInclude(stroke.bounds);
    }
    for (final stroke in fragments) {
      _spatialIndex.insert(stroke);
      dirty = dirty.expandToInclude(stroke.bounds);
    }
    widget.page.strokes = updated;
    _markDirty(
      dirty.inflate(
        changed.fold<double>(
          0,
          (width, stroke) => math.max(width, stroke.lineWidth * 2),
        ),
      ),
    );
    _frameState.notifyFrame();
    widget.onHistoryChanged();
  }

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

    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.save();
    canvas.clipRect(
        Rect.fromLTWH(0, 0, imageSize.toDouble(), imageSize.toDouble()));
    canvas.scale(scale);
    canvas.translate(-worldRect.left, -worldRect.top);
    _paintCommittedTile(canvas, worldRect,
        shaderOffset: Offset(-worldRect.left * scale, -worldRect.top * scale),
        scale: scale,
        dpr: 1.0);
    canvas.restore();

    final picture = recorder.endRecording();
    try {
      return await picture.toImage(imageSize, imageSize);
    } finally {
      picture.dispose();
    }
  }

  void _paintCommittedTile(
    Canvas canvas,
    Rect worldRect, {
    required Offset shaderOffset,
    required double scale,
    required double dpr,
  }) {
    final ids = _spatialIndex.queryRect(worldRect);
    final strokes = <Stroke>[];
    for (final id in ids) {
      final stroke = _spatialIndex.stroke(id);
      if (stroke != null && stroke.bounds.overlaps(worldRect))
        strokes.add(stroke);
    }
    final solidPaint = Paint()..isAntiAlias = true;
    Paint? grainPaint;
    final shader = _grainShader;
    if (shader != null) {
      shader
        ..setFloat(0, shaderOffset.dx)
        ..setFloat(1, shaderOffset.dy)
        ..setFloat(2, scale)
        ..setFloat(3, dpr)
        ..setFloat(4, 0.85);
      grainPaint = Paint()
        ..isAntiAlias = true
        ..shader = shader;
    }

    for (final stroke in strokes) {
      if (stroke.isFilled) {
        final filled = StrokeTessellator.buildFilledPath(stroke);
        if (filled != null) {
          final fillColor = StrokeTessellator.parseStrokeColor(stroke);
          canvas.drawPath(
            filled,
            Paint()
              ..color = fillColor.withValues(
                alpha: (fillColor.a * 0.28).clamp(0.08, 0.9),
              )
              ..style = PaintingStyle.fill,
          );
          canvas.drawPath(
            filled,
            Paint()
              ..color = fillColor
              ..style = PaintingStyle.stroke
              ..strokeWidth = stroke.lineWidth
              ..strokeJoin = StrokeJoin.round,
          );
        }
        continue;
      }
      final vertices = _committedMesh(stroke);
      if (vertices == null) continue;

      if (stroke.hasTiltShading && grainPaint != null) {
        canvas.drawVertices(vertices, BlendMode.modulate, grainPaint);
      } else {
        final paint = solidPaint
          ..color = StrokeTessellator.parseStrokeColor(stroke);
        canvas.drawVertices(vertices, BlendMode.srcOver, paint);
      }
    }
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, constraints) =>
            _buildCanvas(context, constraints.biggest),
      );

  Widget _buildCanvas(BuildContext context, Size viewportSize) {
    _screenSize = viewportSize;
    final cappedDpr = math.min(MediaQuery.devicePixelRatioOf(context), 2.0);
    _ensureTiles(_visibleWorld());

    final isEraserMode = widget.toolMode == CanvasToolMode.precisionEraser ||
        widget.toolMode == CanvasToolMode.strokeEraser;
    final isHighlighterMode = widget.toolMode == CanvasToolMode.highlighter;
    final activeHoverRadius = isEraserMode
        ? widget.eraserSize / _zoom
        : (isHighlighterMode
            ? math.max(widget.lineWidth * 1.6, 8.0)
            : widget.lineWidth * 0.5);
    _frameState.hoverBrushRadius = activeHoverRadius;

    final drawingSurface = MouseRegion(
      cursor: widget.toolMode == CanvasToolMode.pan
          ? SystemMouseCursors.grab
          : SystemMouseCursors.precise,
      onExit: (_) {
        if (_hoverWorld != null) {
          _hoverWorld = null;
          _frameState.notifyLiveOnly();
        }
      },
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerHover: (hoverEvent) {
          final next = _screenToWorld(hoverEvent.localPosition);
          final prev = _hoverWorld;
          if (prev != null &&
              (next - prev).distanceSquared * (_zoom * _zoom) < 1.0) {
            return;
          }
          _hoverWorld = next;
          _frameState.notifyLiveOnly();
        },
        onPointerDown: _onPointerDown,
        onPointerMove: _onPointerMove,
        onPointerUp: _onPointerUp,
        onPointerCancel: _onPointerCancel,
        onPointerSignal: (signal) {
          if (signal is PointerScrollEvent && _interactionPointer == null) {
            final scaleFactor = signal.scrollDelta.dy > 0 ? 0.92 : 1.08;
            final newZoom = (_zoom * scaleFactor).clamp(0.25, 5.0);
            final focal = signal.localPosition;
            _cameraOffset = focal - ((focal - _cameraOffset) / _zoom) * newZoom;
            _zoom = newZoom;
            _frameState.notifyFrame();
            widget.onZoomChanged?.call(newZoom);
            _scheduleDebouncedZoomTiles();
          }
        },
        child: GestureDetector(
          onDoubleTap: widget.toolMode == CanvasToolMode.pan ? resetZoom : null,
          onScaleStart: (details) {
            if (_stylusInteraction ||
                _interactionPointer != null ||
                _activeTouchPointers.length < 2 ||
                details.pointerCount < 2) {
              _isScalingOrPanning = false;
              return;
            }
            _isScalingOrPanning = true;
            _panInertiaCtrl.stop();
            _focalStart = details.localFocalPoint;
            _offsetStart = _cameraOffset;
            _zoomStart = _zoom;
          },
          onScaleUpdate: (details) {
            if (!_isScalingOrPanning ||
                _stylusInteraction ||
                _interactionPointer != null ||
                details.pointerCount < 2) {
              return;
            }
            final newZoom = (_zoomStart * details.scale).clamp(0.25, 5.0);
            final anchoredWorld = (_focalStart - _offsetStart) / _zoomStart;
            _zoom = newZoom;
            _cameraOffset = details.localFocalPoint - anchoredWorld * newZoom;
            _frameState.notifyFrame();
            widget.onZoomChanged?.call(newZoom);
          },
          onScaleEnd: (details) {
            if (!_isScalingOrPanning) return;
            _isScalingOrPanning = false;
            _scheduleDebouncedZoomTiles();
            if (details.pointerCount == 0 &&
                details.velocity.pixelsPerSecond.distance > 120) {
              _startPanInertia(details.velocity.pixelsPerSecond);
            }
          },
          child: Stack(
            fit: StackFit.expand,
            children: [
              RepaintBoundary(
                child: CustomPaint(
                  isComplex: true,
                  painter: CanvasRenderer(
                    paperConfig: widget.page.paperConfig,
                    frameState: _frameState,
                    devicePixelRatio: cappedDpr,
                    backgroundImage: _bgPageImage,
                    tileCache: _tileCache,
                    pageId: widget.page.id,
                    cacheRevision: _tileCache.rasterizeCount,
                    drawVectorTile: (canvas, rect) => _paintCommittedTile(
                      canvas,
                      rect,
                      shaderOffset: _cameraOffset,
                      scale: _zoom,
                      dpr: cappedDpr,
                    ),
                    textBlocks: widget.page.textBlocks,
                    stickers: widget.page.stickers,
                    stickyNotes: widget.page.stickyNotes,
                    images: widget.page.images,
                    decodedImages: _decodedImages,
                    grainShader: _grainShader,
                    showRuler: false,
                    includeLiveOverlay: false,
                    customRepaint: _frameState.committedRevision,
                  ),
                  size: Size.infinite,
                ),
              ),
              RepaintBoundary(
                child: CustomPaint(
                  willChange: true,
                  painter: CanvasLiveOverlayRenderer(
                    frameState: _frameState,
                    devicePixelRatio: cappedDpr,
                    grainShader: _grainShader,
                    showRuler: widget.showRuler,
                  ),
                  size: Size.infinite,
                ),
              ),
            ],
          ),
        ),
      ),
    );
    return Stack(
      fit: StackFit.expand,
      children: [
        drawingSurface,
        if (widget.autoConvertToFont)
          Positioned(
            left: 16,
            right: 16,
            bottom: widget.reviewBottomInset,
            child: Align(
              alignment: Alignment.bottomRight,
              child: _buildLiveOcrReview(),
            ),
          ),
      ],
    );
  }
}
