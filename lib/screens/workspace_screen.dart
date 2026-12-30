import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../engine/input_controller.dart';
import '../models/notebook_models.dart';
import '../motion/inkwell_motion.dart';
import '../perf/inkwell_perf_monitor.dart';
import '../persistence/notebook_repository.dart';
import '../services/handwriting_ocr_service.dart';
import '../services/native_media_service.dart';
import '../services/notebook_search_service.dart';
import '../theme/inkwell_theme.dart';
import '../widgets/infinite_note_canvas.dart';
import '../widgets/inkwell_paper_picker.dart';
import '../widgets/inkwell_workspace_popovers.dart';
import '../widgets/page_navigator_drawer.dart';
import 'flashcards_screen.dart';

enum _DockEdge { top, bottom, left, right }

enum _ActivePopover { none, pen, highlighter, eraser, shape, sticker }

class NotebookWorkspaceScreen extends StatefulWidget {
  final Notebook notebook;
  final AppSettings settings;
  final VoidCallback? onNotebookUpdated;
  final ValueChanged<AppSettings>? onSettingsChanged;

  const NotebookWorkspaceScreen({
    super.key,
    required this.notebook,
    required this.settings,
    this.onNotebookUpdated,
    this.onSettingsChanged,
  });

  @override
  State<NotebookWorkspaceScreen> createState() =>
      _NotebookWorkspaceScreenState();
}

class _NotebookWorkspaceScreenState extends State<NotebookWorkspaceScreen> {
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey();
  final GlobalKey<InfiniteNoteCanvasState> _canvasKey = GlobalKey();
  final NotebookRepository _repo = NotebookRepository.instance;

  late Notebook _notebook;
  int _activePageIndex = 0;

  CanvasToolMode _toolMode = CanvasToolMode.pen;
  CanvasToolMode _lastDrawMode = CanvasToolMode.pen;
  CanvasShapeType _shapeType = CanvasShapeType.rectangle;
  final PenBrushStyle _brushStyle = PenBrushStyle.standard;

  String _activePenId = 'gel';
  String _activeColorHex = '#222222';
  double _lineWidth = 3.0;
  double _strokeOpacity = 1.0;
  late double _stabilizerStrength;
  double _eraserSize = 18.0;
  bool _eraserPencilOnly = false;
  bool _flatHighlighter = false;
  bool _highlighterStraightLine = true;
  bool _snapFreehandToShape = true;
  bool _shapeFilled = false;

  late DrawingInputMode _inputMode;
  final double _simulatedTiltDegrees = 90.0;
  bool _isRunningOcr = false;

  static const List<(String, String)> _fontOptions = [
    ('Caveat', 'Caveat'),
    ('PatrickHand', 'Patrick Hand'),
    ('Inter', 'Inter Sans'),
    ('PlayfairDisplay', 'Playfair Serif'),
    ('JetBrainsMono', 'JetBrains Mono'),
    ('DancingScript', 'Dancing Script'),
  ];
  bool _autoConvertToFont = false;
  bool _beautifyHandwriting = false;
  bool _eraseHighlighterOnly = false;
  String _activeFontFamily = 'Caveat';

  static const List<String> _stickerOptions = [
    '⭐',
    '✅',
    '📌',
    '💡',
    '❤️',
    '🔥',
    '❓',
    '📅',
    '🎯',
    '📚',
    '➡',
    '🏷️',
  ];
  String _selectedSticker = '⭐';
  final List<String> _recentStickers = ['⭐', '✅', '📌'];

  bool _showRuler = false;
  bool _hasLassoSelection = false;
  bool _focusMode = false;
  bool _toolbarCollapsed = false;
  bool _rightPanelOpen = false;
  _DockEdge _dockEdge = _DockEdge.top;
  _ActivePopover _activePopover = _ActivePopover.none;

  // Audio recording & Karaoke playback
  bool _isRecordingAudio = false;
  DateTime? _recordingStartedAt;
  String? _recordingPath;
  String? _activeRecordingId;
  Timer? _audioTicker;
  int _recordingElapsedMs = 0;
  bool _showAudioBar = false;
  bool _isPlayingAudio = false;
  bool _karaokeSyncMode = false;
  int _audioPositionMs = 0;
  int _audioDurationMs = 0;

  bool _needsFullSave = false;
  bool _allowPop = false;
  bool _leavingWorkspace = false;
  bool _saveQueued = false;
  bool _dirtyActivePageOnly = false;
  Timer? _autosaveTimer;
  Future<void>? _pendingPageSave;
  Future<void>? _pendingNotebookSave;
  final ValueNotifier<double> _zoomNotifier = ValueNotifier(1.0);
  final ValueNotifier<bool> _savingNotifier = ValueNotifier(false);
  final ValueNotifier<String?> _saveErrorNotifier = ValueNotifier(null);
  final ValueNotifier<int> _historyRevisionNotifier = ValueNotifier(0);

  @override
  void initState() {
    super.initState();
    _notebook = widget.notebook;
    _stabilizerStrength = widget.settings.stabilizerStrength;
    _inputMode = widget.settings.pencilOnlyMode
        ? DrawingInputMode.activeStylusOnly
        : DrawingInputMode.universalStylus;
    _dockEdge = widget.settings.leftHanded ? _DockEdge.right : _DockEdge.top;

    if (_notebook.pages.isEmpty) {
      _notebook.pages.add(
        NotePage(
          id: 'page_${DateTime.now().microsecondsSinceEpoch}',
          pageIndex: 0,
          paperConfig: PaperConfig(
            style: widget.settings.quickNotePaperStyle,
            spacing: 28.0,
            lineColorHex: '#D7CFC2',
            backgroundColorHex: widget.settings.quickNoteBgHex,
          ),
          strokes: [],
        ),
      );
    }
    HandwritingOcrService.instance.ensureDigitalInkModel();
  }

  @override
  void dispose() {
    _autosaveTimer?.cancel();
    if (_needsFullSave || _saveQueued || _dirtyActivePageOnly) {
      _notebook.modificationDate = DateTime.now();
      final save = _needsFullSave || _saveQueued
          ? _repo.saveNotebook(_notebook)
          : _repo.savePageOnly(_notebook, _activePage);
      unawaited(save.catchError((Object error) {
        debugPrint('Final workspace save failed: $error');
      }));
    }
    _zoomNotifier.dispose();
    _savingNotifier.dispose();
    _saveErrorNotifier.dispose();
    _historyRevisionNotifier.dispose();
    _audioTicker?.cancel();
    if (_isRecordingAudio) {
      NativeMediaService.instance.stopAudioRecording();
    }
    NativeMediaService.instance.stopAudio();
    super.dispose();
  }

  NotePage get _activePage => _notebook.pages[_activePageIndex];

  Future<void> _leaveWorkspace() async {
    if (_leavingWorkspace) return;
    _leavingWorkspace = true;
    try {
      await _flushDirtyPageSave();
      if (!mounted) return;
      setState(() => _allowPop = true);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) Navigator.pop(context);
      });
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Could not save. Please retry before closing this notebook.',
            ),
          ),
        );
      }
    } finally {
      _leavingWorkspace = false;
    }
  }

  bool get _modalDialogOpen => ModalRoute.of(context)?.isCurrent == false;

  void _scheduleDirtyPageSave() {
    _dirtyActivePageOnly = true;
    _savingNotifier.value = true;
    _historyRevisionNotifier.value++;
    _autosaveTimer?.cancel();
    _autosaveTimer = Timer(const Duration(milliseconds: 800), () {
      if (mounted) {
        unawaited(
          _flushDirtyPageSave().catchError((Object error) {
            if (!mounted) return;
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text(
                  'Could not save. Your changes are still in memory; please retry.',
                ),
              ),
            );
          }),
        );
      }
    });
  }

  Future<void> _flushDirtyPageSave() async {
    _autosaveTimer?.cancel();
    // A second flush must wait for all in-flight writes before changing pages.
    final notebookSave = _pendingNotebookSave;
    if (notebookSave != null) await notebookSave;
    if (_needsFullSave) {
      await _saveNotebook();
      return;
    }
    final pending = _pendingPageSave;
    if (pending != null) await pending;
    if (!_dirtyActivePageOnly) return;
    final page = _activePage;
    _dirtyActivePageOnly = false;
    _notebook.modificationDate = DateTime.now();
    final save = _repo.savePageOnly(_notebook, page);
    _pendingPageSave = save;
    try {
      await save;
      if (mounted) _saveErrorNotifier.value = null;
    } catch (e) {
      _dirtyActivePageOnly = true;
      if (mounted) _saveErrorNotifier.value = 'Save failed — tap to retry';
      debugPrint('Autosave failed: $e');
      rethrow;
    } finally {
      if (identical(_pendingPageSave, save)) _pendingPageSave = null;
      if (mounted) _savingNotifier.value = _dirtyActivePageOnly;
    }
    // Search indexing is secondary to saving the user's ink.
    try {
      await NotebookSearchService.instance.indexPage(_notebook, page);
    } catch (error) {
      debugPrint('Unable to update notebook search index: $error');
    }
    if (mounted) widget.onNotebookUpdated?.call();
  }

  Future<void> _switchToPage(int nextIndex) async {
    if (nextIndex == _activePageIndex ||
        nextIndex < 0 ||
        nextIndex >= _notebook.pages.length) {
      return;
    }
    final sw = Stopwatch()..start();
    await _flushDirtyPageSave();
    if (!mounted) return;
    setState(() => _activePageIndex = nextIndex);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      sw.stop();
      InkwellPerfMonitor.instance.recordMeasure(
        'page_switch',
        sw.elapsedMicroseconds / 1000.0,
      );
    });
  }

  Future<void> _saveNotebook() {
    _autosaveTimer?.cancel();
    _needsFullSave = true;
    final running = _pendingNotebookSave;
    if (running != null) {
      _saveQueued = true;
      return running;
    }
    final save = _performNotebookSave();
    _pendingNotebookSave = save;
    return save.whenComplete(() {
      if (identical(_pendingNotebookSave, save)) _pendingNotebookSave = null;
    });
  }

  Future<void> _performNotebookSave() async {
    if (mounted) _savingNotifier.value = true;
    try {
      final pending = _pendingPageSave;
      if (pending != null) await pending;
      do {
        _saveQueued = false;
        _needsFullSave = false;
        _dirtyActivePageOnly = false;
        _notebook.modificationDate = DateTime.now();
        await _repo.saveNotebook(_notebook);
        if (mounted) _saveErrorNotifier.value = null;
        try {
          await NotebookSearchService.instance.indexNotebook(_notebook);
        } catch (error) {
          debugPrint('Unable to update notebook search index: $error');
        }
        if (mounted) widget.onNotebookUpdated?.call();
      } while (_saveQueued);
    } catch (e) {
      // Retrying a failed structural update must write the entire notebook,
      // not merely the active page (e.g. a failed reorder or audio save).
      _needsFullSave = true;
      if (mounted) _saveErrorNotifier.value = 'Save failed — tap to retry';
      debugPrint('Notebook save failed: $e');
      rethrow;
    } finally {
      if (mounted) {
        _savingNotifier.value = _dirtyActivePageOnly || _needsFullSave;
      }
    }
  }

  Future<void> _retrySave() async {
    try {
      await _flushDirtyPageSave();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
              content: Text('Save failed. Your edits are still in memory.')),
        );
      }
    }
  }

  void _updateColorSelection(String hex) {
    setState(() {
      _activeColorHex = hex;
      widget.settings.recentColorHexes.remove(hex);
      widget.settings.recentColorHexes.insert(0, hex);
      if (widget.settings.recentColorHexes.length > 8) {
        widget.settings.recentColorHexes.removeLast();
      }
    });
    widget.onSettingsChanged?.call(widget.settings);
  }

  void _selectPenPreset(PenPresetConfig preset) {
    setState(() {
      _activePenId = preset.id;
      _lineWidth = preset.baseWidth;
      _strokeOpacity = preset.opacity;
      _stabilizerStrength = preset.smoothing;
      _toolMode = preset.usesGraphiteEngine
          ? CanvasToolMode.pencil
          : CanvasToolMode.pen;
      _lastDrawMode = _toolMode;
    });
  }

  void _toggleFavoritePen(String penId) {
    setState(() {
      final favs = widget.settings.favoritePenIds;
      if (favs.contains(penId)) {
        favs.remove(penId);
      } else {
        favs.insert(0, penId);
        if (favs.length > 3) favs.removeLast();
      }
    });
    widget.onSettingsChanged?.call(widget.settings);
  }

  void _renameNotebookDialog() {
    final ctrl = TextEditingController(text: _notebook.title);
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Rename Notebook'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(
            border: OutlineInputBorder(),
            hintText: 'Notebook title',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () async {
              final next = ctrl.text.trim();
              if (next.isNotEmpty) {
                setState(() => _notebook.title = next);
                await _saveNotebook();
              }
              if (ctx.mounted) Navigator.pop(ctx);
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
  }

  Future<void> _jumpToPageDialog() async {
    final ctrl = TextEditingController(text: '${_activePageIndex + 1}');
    final target = await showDialog<int>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Jump to Page (1–${_notebook.pages.length})'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(
            labelText: 'Page number',
            border: OutlineInputBorder(),
          ),
          onSubmitted: (v) => Navigator.pop(ctx, int.tryParse(v.trim())),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, int.tryParse(ctrl.text.trim())),
            child: const Text('Go'),
          ),
        ],
      ),
    );
    if (target != null && target >= 1 && target <= _notebook.pages.length) {
      await _switchToPage(target - 1);
    }
  }

  Future<void> _addPage({int? insertAt}) async {
    await _flushDirtyPageSave();
    if (!mounted) return;
    final idx = insertAt ?? _notebook.pages.length;
    final page = NotePage(
      id: 'page_${DateTime.now().microsecondsSinceEpoch}',
      pageIndex: idx,
      paperConfig: _activePage.paperConfig.copyWith(),
      strokes: [],
    );
    setState(() {
      _notebook.pages.insert(idx, page);
      for (int i = 0; i < _notebook.pages.length; i++) {
        _notebook.pages[i].pageIndex = i;
      }
      _activePageIndex = idx;
    });
    await _saveNotebook();
  }

  Future<void> _reorderPages(int oldIndex, int newIndex) async {
    await _flushDirtyPageSave();
    if (!mounted) return;
    final activePageId = _activePage.id;
    setState(() {
      var target = newIndex;
      if (oldIndex < target) target -= 1;
      final moved = _notebook.pages.removeAt(oldIndex);
      _notebook.pages.insert(target, moved);
      for (int i = 0; i < _notebook.pages.length; i++) {
        _notebook.pages[i].pageIndex = i;
      }
      _activePageIndex = _notebook.pages.indexWhere(
        (p) => p.id == activePageId,
      );
    });
    await _saveNotebook();
  }

  Future<void> _duplicatePage(int index) async {
    await _flushDirtyPageSave();
    if (!mounted) return;
    final source = _notebook.pages[index];
    final copy = NotePage(
      id: 'page_${DateTime.now().microsecondsSinceEpoch}',
      pageIndex: index + 1,
      paperConfig: source.paperConfig.copyWith(),
      strokes: source.strokes
          .asMap()
          .entries
          .map((e) => e.value.cloneWithNewId('${e.value.id}_copy_${e.key}'))
          .toList(),
      textBlocks: source.textBlocks
          .asMap()
          .entries
          .map((e) => e.value.cloneWithNewId('${e.value.id}_copy_${e.key}'))
          .toList(),
      stickers: source.stickers
          .asMap()
          .entries
          .map((e) => e.value.cloneWithNewId('${e.value.id}_copy_${e.key}'))
          .toList(),
      stickyNotes: source.stickyNotes
          .asMap()
          .entries
          .map((e) => e.value.cloneWithNewId('${e.value.id}_copy_${e.key}'))
          .toList(),
      images: source.images
          .asMap()
          .entries
          .map((e) => e.value.cloneWithNewId('${e.value.id}_copy_${e.key}'))
          .toList(),
      backgroundImagePath: source.backgroundImagePath,
      searchableText: source.searchableText,
    );

    setState(() {
      _notebook.pages.insert(index + 1, copy);
      for (int i = 0; i < _notebook.pages.length; i++) {
        _notebook.pages[i].pageIndex = i;
      }
      _activePageIndex = index + 1;
    });
    NotebookSearchService.instance.indexPage(_notebook, copy);
    await _saveNotebook();
  }

  Future<void> _deletePage(int index) async {
    if (_notebook.pages.length <= 1) return;
    await _flushDirtyPageSave();
    if (!mounted) return;
    final activePageId = _activePage.id;
    setState(() {
      _notebook.pages.removeAt(index);
      for (int i = 0; i < _notebook.pages.length; i++) {
        _notebook.pages[i].pageIndex = i;
      }
      final retainedIndex = _notebook.pages.indexWhere(
        (p) => p.id == activePageId,
      );
      _activePageIndex = retainedIndex >= 0
          ? retainedIndex
          : index.clamp(0, _notebook.pages.length - 1);
    });
    await _saveNotebook();
  }

  Future<void> _importPdfIntoNotebook() async {
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['pdf'],
      );
      if (result == null || result.files.single.path == null) return;
      final pdfPath = result.files.single.path!;
      if (!Platform.isAndroid) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('PDF rendering uses Android PdfRenderer.'),
          ),
        );
        return;
      }

      final imagePaths = await NativeMediaService.instance.renderPdfToImages(
        pdfPath,
        _notebook.id,
      );
      if (imagePaths.isEmpty || !mounted) return;

      final startIndex = _notebook.pages.length;
      setState(() {
        for (int i = 0; i < imagePaths.length; i++) {
          _notebook.pages.add(
            NotePage(
              id: 'pdf_${DateTime.now().microsecondsSinceEpoch}_$i',
              pageIndex: startIndex + i,
              paperConfig: const PaperConfig(
                style: PaperStyle.blank,
                backgroundColorHex: '#F1F3F5',
              ),
              strokes: [],
              backgroundImagePath: imagePaths[i],
            ),
          );
        }
        _activePageIndex = startIndex;
      });
      await _saveNotebook();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Imported ${imagePaths.length} PDF page(s)')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('PDF import error: $e')));
    }
  }

  // ---- Audio Recording & Karaoke Playback ----

  Future<void> _toggleAudioRecording() async {
    if (_isRecordingAudio) {
      _audioTicker?.cancel();
      final duration = await NativeMediaService.instance.stopAudioRecording();
      if (_recordingPath != null) {
        _notebook.audioRecordings.insert(
          0,
          AudioRecordingMeta(
            id: _activeRecordingId ??
                'aud_${DateTime.now().millisecondsSinceEpoch}',
            filePath: _recordingPath!,
            durationMs: duration > 0 ? duration : _recordingElapsedMs,
            createdAt: DateTime.now(),
          ),
        );
        await _saveNotebook();
      }
      setState(() {
        _isRecordingAudio = false;
        _recordingStartedAt = null;
        _activeRecordingId = null;
        _recordingElapsedMs = 0;
        _showAudioBar = true;
      });
      return;
    }

    try {
      final path = await NativeMediaService.instance.startAudioRecording(
        _notebook.id,
      );
      _recordingStartedAt = DateTime.now();
      _recordingPath = path;
      _activeRecordingId = 'aud_${_recordingStartedAt!.millisecondsSinceEpoch}';
      _audioTicker?.cancel();
      _audioTicker = Timer.periodic(const Duration(milliseconds: 250), (_) {
        if (!mounted || _recordingStartedAt == null) return;
        setState(() {
          _recordingElapsedMs =
              DateTime.now().difference(_recordingStartedAt!).inMilliseconds;
        });
      });
      setState(() {
        _isRecordingAudio = true;
        _showAudioBar = true;
      });
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Audio recording unavailable: $e')),
      );
    }
  }

  int? _currentAudioOffsetMs() {
    if (!_isRecordingAudio || _recordingStartedAt == null) return null;
    return DateTime.now().difference(_recordingStartedAt!).inMilliseconds;
  }

  Future<void> _playRecording({String? recordingId, int seekMs = 0}) async {
    if (_notebook.audioRecordings.isEmpty) return;
    final rec = recordingId == null
        ? _notebook.audioRecordings.first
        : _notebook.audioRecordings.firstWhere(
            (r) => r.id == recordingId,
            orElse: () => _notebook.audioRecordings.first,
          );
    try {
      final dur = await NativeMediaService.instance.playAudio(
        rec.filePath,
        seekMs: seekMs,
      );
      _audioTicker?.cancel();
      _audioTicker = Timer.periodic(const Duration(milliseconds: 250), (
        _,
      ) async {
        final status = await NativeMediaService.instance.getAudioStatus();
        if (!mounted) return;
        setState(() {
          _isPlayingAudio = status.playing;
          _audioPositionMs = status.positionMs;
          if (status.durationMs > 0) _audioDurationMs = status.durationMs;
        });
        if (!status.playing) _audioTicker?.cancel();
      });
      setState(() {
        _isPlayingAudio = true;
        _audioPositionMs = seekMs;
        _audioDurationMs = dur > 0 ? dur : rec.durationMs;
        _showAudioBar = true;
      });
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Playback error: $e')));
    }
  }

  Future<void> _pausePlayback() async {
    await NativeMediaService.instance.pauseAudio();
    _audioTicker?.cancel();
    setState(() => _isPlayingAudio = false);
  }

  // ---- Text Box, Sticky Note & Image Edit Dialogs ----

  Future<void> _openTextBoxDialog(
    Offset worldPos,
    TextNoteBlock? existing,
  ) async {
    final ctrl = TextEditingController(text: existing?.text ?? '');
    String fontFamily = existing?.fontFamily ?? _activeFontFamily;
    double fontSize = existing?.fontSize ?? 22.0;
    String colorHex = existing?.colorHex ?? _activeColorHex;
    String textAlign = existing?.textAlign ?? 'left';
    String listType = existing?.listType ?? 'none';

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: Text(existing == null ? 'Insert Text Box' : 'Edit Text Box'),
          content: SingleChildScrollView(
            child: SizedBox(
              width: 420,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TextField(
                    controller: ctrl,
                    autofocus: true,
                    maxLines: 5,
                    style: TextStyle(
                      fontFamily: fontFamily,
                      fontSize: fontSize.clamp(14.0, 26.0),
                      color: colorFromHex(colorHex),
                    ),
                    decoration: const InputDecoration(
                      hintText: 'Type note text…',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      SegmentedButton<String>(
                        showSelectedIcon: false,
                        segments: const [
                          ButtonSegment(
                            value: 'left',
                            icon: Icon(
                              Icons.format_align_left_rounded,
                              size: 16,
                            ),
                          ),
                          ButtonSegment(
                            value: 'center',
                            icon: Icon(
                              Icons.format_align_center_rounded,
                              size: 16,
                            ),
                          ),
                          ButtonSegment(
                            value: 'right',
                            icon: Icon(
                              Icons.format_align_right_rounded,
                              size: 16,
                            ),
                          ),
                        ],
                        selected: {textAlign},
                        onSelectionChanged: (s) =>
                            setDialogState(() => textAlign = s.first),
                      ),
                      const SizedBox(width: 8),
                      SegmentedButton<String>(
                        showSelectedIcon: false,
                        segments: const [
                          ButtonSegment(value: 'none', label: Text('Text')),
                          ButtonSegment(
                            value: 'bullet',
                            icon: Icon(
                              Icons.format_list_bulleted_rounded,
                              size: 16,
                            ),
                          ),
                          ButtonSegment(
                            value: 'checkbox',
                            icon: Icon(Icons.check_box_outlined, size: 16),
                          ),
                        ],
                        selected: {listType},
                        onSelectionChanged: (s) =>
                            setDialogState(() => listType = s.first),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final opt in _fontOptions)
                        ChoiceChip(
                          visualDensity: VisualDensity.compact,
                          label: Text(
                            opt.$2,
                            style: TextStyle(fontFamily: opt.$1),
                          ),
                          selected: fontFamily == opt.$1,
                          onSelected: (_) =>
                              setDialogState(() => fontFamily = opt.$1),
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Text('Size: ${fontSize.round()}'),
                      Expanded(
                        child: Slider(
                          value: fontSize,
                          min: 14,
                          max: 44,
                          onChanged: (v) => setDialogState(() => fontSize = v),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          actions: [
            if (existing != null)
              TextButton(
                onPressed: () {
                  _canvasKey.currentState?.upsertTextBlock(
                    existing,
                    delete: true,
                  );
                  Navigator.pop(ctx);
                },
                child: const Text(
                  'Delete',
                  style: TextStyle(color: Colors.red),
                ),
              ),
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                final text = ctrl.text.trim();
                if (text.isNotEmpty) {
                  final block = TextNoteBlock(
                    id: existing?.id ??
                        'txt_${DateTime.now().microsecondsSinceEpoch}',
                    text: text,
                    x: existing?.x ?? worldPos.dx,
                    y: existing?.y ?? worldPos.dy,
                    fontFamily: fontFamily,
                    fontSize: fontSize,
                    colorHex: colorHex,
                    textAlign: textAlign,
                    listType: listType,
                  );
                  _canvasKey.currentState?.upsertTextBlock(block);
                }
                Navigator.pop(ctx);
              },
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _openStickyNoteDialog(
    Offset worldPos,
    StickyNoteItem? existing,
  ) async {
    final ctrl = TextEditingController(text: existing?.text ?? '');
    String colorHex = existing?.colorHex ?? '#FEF08A';
    const stickyColors = [
      '#FEF08A',
      '#FBCFE8',
      '#BBF7D0',
      '#BAE6FD',
      '#DDD6FE',
    ];

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          title: Text(
            existing == null ? 'New Sticky Note' : 'Edit Sticky Note',
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: ctrl,
                maxLines: 4,
                autofocus: true,
                decoration: InputDecoration(
                  filled: true,
                  fillColor: colorFromHex(colorHex),
                  hintText: 'Write a quick reminder…',
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  for (final hex in stickyColors)
                    GestureDetector(
                      onTap: () => setDlg(() => colorHex = hex),
                      child: Container(
                        margin: const EdgeInsets.only(right: 8),
                        width: 26,
                        height: 26,
                        decoration: BoxDecoration(
                          color: colorFromHex(hex),
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: colorHex == hex
                                ? InkwellColors.of(ctx).accent
                                : Colors.black26,
                            width: colorHex == hex ? 2.5 : 1,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
          actions: [
            if (existing != null)
              TextButton(
                onPressed: () {
                  _canvasKey.currentState?.upsertStickyNote(
                    existing,
                    delete: true,
                  );
                  Navigator.pop(ctx);
                },
                child: const Text(
                  'Delete',
                  style: TextStyle(color: Colors.red),
                ),
              ),
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                final txt = ctrl.text.trim();
                if (txt.isNotEmpty) {
                  final note = StickyNoteItem(
                    id: existing?.id ??
                        'stk_note_${DateTime.now().microsecondsSinceEpoch}',
                    text: txt,
                    x: existing?.x ?? worldPos.dx - 80,
                    y: existing?.y ?? worldPos.dy - 60,
                    width: existing?.width ?? 180,
                    height: existing?.height ?? 150,
                    colorHex: colorHex,
                  );
                  _canvasKey.currentState?.upsertStickyNote(note);
                }
                Navigator.pop(ctx);
              },
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _openImageEditDialog(CanvasImageItem image) async {
    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          title: const Text('Image Properties'),
          content: SizedBox(
            width: 320,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    const Text('Opacity'),
                    Expanded(
                      child: Slider(
                        value: image.opacity.clamp(0.15, 1.0),
                        min: 0.15,
                        max: 1.0,
                        onChanged: (v) {
                          setDlg(() => image.opacity = v);
                          _canvasKey.currentState?.updateCanvasImage(image);
                        },
                      ),
                    ),
                    Text('${(image.opacity * 100).round()}%'),
                  ],
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    OutlinedButton.icon(
                      onPressed: () {
                        setDlg(() => image.rotationRad -= 1.5708);
                        _canvasKey.currentState?.updateCanvasImage(image);
                      },
                      icon: const Icon(Icons.rotate_left_rounded, size: 18),
                      label: const Text('-90°'),
                    ),
                    OutlinedButton.icon(
                      onPressed: () {
                        setDlg(() => image.rotationRad += 1.5708);
                        _canvasKey.currentState?.updateCanvasImage(image);
                      },
                      icon: const Icon(Icons.rotate_right_rounded, size: 18),
                      label: const Text('+90°'),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Lock image position'),
                  value: image.locked,
                  onChanged: (v) {
                    setDlg(() => image.locked = v);
                    _canvasKey.currentState?.updateCanvasImage(image);
                  },
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () {
                _canvasKey.currentState?.deleteCanvasImage(image.id);
                Navigator.pop(ctx);
              },
              child: const Text('Delete', style: TextStyle(color: Colors.red)),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Done'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _insertImageFromDevice() async {
    final res = await FilePicker.platform.pickFiles(type: FileType.image);
    final path = res?.files.single.path;
    if (path == null || path.isEmpty) return;
    await _canvasKey.currentState?.addCanvasImage(path);
  }

  Future<void> _makeFlashcardFromSelection() async {
    final summary =
        await _canvasKey.currentState?.extractSelectionSummary() ?? '';
    if (!mounted) return;
    final frontCtrl = TextEditingController(
      text: summary.isNotEmpty ? summary : 'Key Concept',
    );
    final backCtrl = TextEditingController();
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Make Study Flashcard'),
        content: SizedBox(
          width: 380,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: frontCtrl,
                maxLines: 3,
                decoration: const InputDecoration(
                  labelText: 'Front (Question / Prompt)',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: backCtrl,
                autofocus: summary.isNotEmpty,
                maxLines: 3,
                decoration: const InputDecoration(
                  labelText: 'Back (Answer / Explanation)',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Add to Deck'),
          ),
        ],
      ),
    );
    if (saved == true &&
        frontCtrl.text.trim().isNotEmpty &&
        backCtrl.text.trim().isNotEmpty) {
      setState(() {
        _notebook.flashcards.add(
          FlashcardItem(
            id: 'fc_${DateTime.now().microsecondsSinceEpoch}',
            front: frontCtrl.text.trim(),
            back: backCtrl.text.trim(),
          ),
        );
      });
      await _saveNotebook();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Flashcard added (${_notebook.flashcards.length} in deck)',
            ),
          ),
        );
      }
    }
  }

  // ---- OCR Scan & Search ----

  Future<void> _runHandwritingOcr() async {
    if (_isRunningOcr) return;
    setState(() => _isRunningOcr = true);
    try {
      final page = _activePage;
      final snapshot = List<Stroke>.of(page.strokes);
      final result = await HandwritingOcrService.instance
          .recognizePageWithBlocks(_notebook, page);
      if (!mounted || !identical(_activePage, page)) return;
      await _saveNotebook();
      if (!mounted || !identical(_activePage, page)) return;
      if (result.fullText.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            behavior: SnackBarBehavior.floating,
            content: Text(
              _activePage.textBlocks.isNotEmpty
                  ? 'No raw handwriting strokes on Page ${_activePageIndex + 1}. Write with Pen/Pencil first.'
                  : 'No handwriting detected on Page ${_activePageIndex + 1}.',
            ),
          ),
        );
        return;
      }
      await _showOcrToFontDialog(result, page, snapshot);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('OCR error: $e')));
    } finally {
      if (mounted) setState(() => _isRunningOcr = false);
    }
  }

  Future<void> _showOcrToFontDialog(
    OcrPageResult result,
    NotePage page,
    List<Stroke> snapshot,
  ) async {
    final textCtrl = TextEditingController(text: result.fullText);
    String selectedFont = _activeFontFamily;
    double fontSize = 22.0;
    // Default to preserving handwriting, including diagrams and raster OCR.
    bool replaceStrokes = false;
    final attributedIds = result
        .matchingBlocks(snapshot, page.strokes)
        .expand((block) => block.sourceStrokeIds)
        .toSet();

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('Handwriting to Text'),
          content: SingleChildScrollView(
            child: SizedBox(
              width: 420,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TextField(
                    controller: textCtrl,
                    maxLines: 4,
                    style: TextStyle(
                      fontFamily: selectedFont,
                      fontSize: fontSize.clamp(14.0, 26.0),
                      color: colorFromHex(_activeColorHex),
                    ),
                    decoration: const InputDecoration(
                      labelText: 'Recognized text (editable)',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 14),
                  const Text(
                    'Font Style',
                    style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final opt in _fontOptions)
                        ChoiceChip(
                          label: Text(
                            opt.$2,
                            style: TextStyle(fontFamily: opt.$1),
                          ),
                          selected: selectedFont == opt.$1,
                          onSelected: (_) =>
                              setDialogState(() => selectedFont = opt.$1),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Text(
                        'Size: ${fontSize.round()}',
                        style: const TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: 13,
                        ),
                      ),
                      Expanded(
                        child: Slider(
                          value: fontSize,
                          min: 14,
                          max: 42,
                          onChanged: (v) => setDialogState(() => fontSize = v),
                        ),
                      ),
                    ],
                  ),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    value: replaceStrokes,
                    title: const Text('Replace recognized handwriting only'),
                    onChanged: attributedIds.isEmpty
                        ? null
                        : (v) =>
                            setDialogState(() => replaceStrokes = v ?? false),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Keep Indexed Only'),
            ),
            FilledButton(
              onPressed: () {
                final text = textCtrl.text.trim();
                if (text.isEmpty) {
                  Navigator.pop(ctx);
                  return;
                }
                final origin = result.blocks.isNotEmpty
                    ? result.blocks.first.worldRect.topLeft
                    : result.strokesBounds.topLeft;
                final block = TextNoteBlock(
                  id: 'txt_${DateTime.now().microsecondsSinceEpoch}',
                  text: text,
                  x: origin.dx,
                  y: origin.dy,
                  fontFamily: selectedFont,
                  fontSize: fontSize,
                  colorHex: _activeColorHex,
                );
                if (mounted && identical(_activePage, page)) {
                  // Revalidate after the user edits the text in the dialog.
                  final currentIds = result
                      .matchingBlocks(snapshot, page.strokes)
                      .expand((block) => block.sourceStrokeIds)
                      .toSet();
                  _canvasKey.currentState?.applyOcrTextBlocks([
                    block,
                  ], replaceStrokeIds: replaceStrokes ? currentIds : const {});
                }
                Navigator.pop(ctx);
              },
              child: const Text('Convert to Text'),
            ),
          ],
        ),
      ),
    );
    textCtrl.dispose();
  }

  Future<void> _openFtsSearchDialog() async {
    final controller = TextEditingController();
    List<SearchHit> hits = [];

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('Search Handwritten Notes'),
          content: SizedBox(
            width: 400,
            height: 290,
            child: Column(
              children: [
                TextField(
                  controller: controller,
                  autofocus: true,
                  decoration: const InputDecoration(
                    hintText: 'Type keyword…',
                    prefixIcon: Icon(Icons.search),
                    border: OutlineInputBorder(),
                  ),
                  onChanged: (val) async {
                    final res = await NotebookSearchService.instance.search(
                      val,
                    );
                    if (!ctx.mounted) return;
                    setDialogState(() => hits = res);
                  },
                ),
                const SizedBox(height: 12),
                Expanded(
                  child: hits.isEmpty
                      ? const Center(
                          child: Text(
                            'Scan or type notes first, then search across pages.',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: Colors.black54),
                          ),
                        )
                      : ListView.separated(
                          itemCount: hits.length,
                          separatorBuilder: (_, __) => const Divider(height: 1),
                          itemBuilder: (_, idx) {
                            final hit = hits[idx];
                            return ListTile(
                              leading: CircleAvatar(
                                child: Text('${hit.pageIndex + 1}'),
                              ),
                              title: Text('Page ${hit.pageIndex + 1}'),
                              subtitle: Text(
                                hit.snippet.isEmpty
                                    ? hit.notebookTitle
                                    : hit.snippet,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                              onTap: () {
                                Navigator.pop(ctx);
                                final target = _notebook.pages.indexWhere(
                                  (p) => p.id == hit.pageId,
                                );
                                if (target != -1) {
                                  setState(() => _activePageIndex = target);
                                }
                              },
                            );
                          },
                        ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Close'),
            ),
          ],
        ),
      ),
    );
  }

  void _openPaperSettingsSheet({int? targetPageIndex}) {
    final idx = targetPageIndex ?? _activePageIndex;
    final page = _notebook.pages[idx];
    PaperStyle selectedStyle = page.paperConfig.style;
    String selectedBgHex = page.paperConfig.backgroundColorHex;
    bool applyToAll = false;

    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          final tokens = InkwellColors.of(ctx);
          return DraggableScrollableSheet(
            expand: false,
            initialChildSize: 0.72,
            maxChildSize: 0.92,
            builder: (_, scrollCtrl) => ListView(
              controller: scrollCtrl,
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 28),
              children: [
                Text(
                  'Paper Template & Input Mode',
                  style: TextStyle(
                    fontFamily: 'PlayfairDisplay',
                    fontWeight: FontWeight.w600,
                    fontSize: 19,
                    color: tokens.textPrimary,
                  ),
                ),
                const SizedBox(height: 12),
                InkwellPaperPicker(
                  selectedStyle: selectedStyle,
                  selectedBgHex: selectedBgHex,
                  onStyleChanged: (s) {
                    setSheetState(() => selectedStyle = s);
                  },
                  onToneChanged: (t) {
                    setSheetState(() => selectedBgHex = t.backgroundHex);
                  },
                ),
                const SizedBox(height: 14),
                SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  title: Text('Apply to all ${_notebook.pages.length} pages'),
                  value: applyToAll,
                  onChanged: (v) => setSheetState(() => applyToAll = v),
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    const Text(
                      'Stylus Mode:',
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: SegmentedButton<DrawingInputMode>(
                        segments: const [
                          ButtonSegment(
                            value: DrawingInputMode.activeStylusOnly,
                            label: Text('Pencil Only'),
                          ),
                          ButtonSegment(
                            value: DrawingInputMode.universalStylus,
                            label: Text('Stylus + Touch'),
                          ),
                        ],
                        selected: {_inputMode},
                        onSelectionChanged: (set) {
                          setState(() => _inputMode = set.first);
                          setSheetState(() {});
                        },
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: tokens.accent,
                    minimumSize: const Size.fromHeight(44),
                  ),
                  onPressed: () {
                    setState(() {
                      if (applyToAll) {
                        for (final p in _notebook.pages) {
                          p.paperConfig = p.paperConfig.copyWith(
                            style: selectedStyle,
                            backgroundColorHex: selectedBgHex,
                          );
                        }
                      } else {
                        page.paperConfig = page.paperConfig.copyWith(
                          style: selectedStyle,
                          backgroundColorHex: selectedBgHex,
                        );
                      }
                    });
                    unawaited(_saveNotebook().catchError((Object error) {
                      if (mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                              content: Text(
                                  'Could not save paper settings. Please retry.')),
                        );
                      }
                    }));
                    Navigator.pop(ctx);
                  },
                  child: Text(
                    applyToAll ? 'Apply to All Pages' : 'Apply to This Page',
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Future<void> _toggleLockNotebook() async {
    if (_notebook.isLocked) {
      await _repo.setNotebookPasscode(_notebook.id, null);
      setState(() => _notebook.passcode = null);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Notebook unlocked (passcode removed)')),
      );
      return;
    }

    final ctrl = TextEditingController();
    final code = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Lock Notebook'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          obscureText: true,
          keyboardType: TextInputType.number,
          maxLength: 6,
          decoration: const InputDecoration(
            labelText: '4–6 digit passcode',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: const Text('Lock'),
          ),
        ],
      ),
    );
    if (code != null && code.length >= 4) {
      await _repo.setNotebookPasscode(_notebook.id, code);
      setState(() => _notebook.passcode = code);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Notebook locked with passcode')),
      );
    }
  }

  String _formatMs(int ms) {
    final secs = (ms / 1000).floor();
    final m = (secs ~/ 60).toString().padLeft(2, '0');
    final s = (secs % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  Widget _floatingSurface(
    InkwellColors tokens, {
    required Widget child,
    EdgeInsetsGeometry? padding,
  }) {
    return Container(
      padding:
          padding ?? const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: tokens.bgSurface.withValues(alpha: 0.94),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: tokens.border),
        boxShadow: const [
          BoxShadow(
            color: Color(0x1E000000),
            blurRadius: 24,
            offset: Offset(0, 8),
          ),
        ],
      ),
      child: child,
    );
  }

  void _cycleDockEdgeFromDrag(Offset delta) {
    if (delta.distance < 18) return;
    setState(() {
      if (delta.dy.abs() > delta.dx.abs()) {
        _dockEdge = delta.dy < 0 ? _DockEdge.top : _DockEdge.bottom;
      } else {
        _dockEdge = delta.dx < 0 ? _DockEdge.left : _DockEdge.right;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final tokens = InkwellColors.of(context);
    final page = _activePage;
    final canUndo = _canvasKey.currentState?.canUndo ?? false;
    final canRedo = _canvasKey.currentState?.canRedo ?? false;
    final isTablet = MediaQuery.sizeOf(context).width >= 720;
    final isPdfPage = page.backgroundImagePath != null &&
        page.backgroundImagePath!.isNotEmpty;

    return PopScope(
      canPop: _allowPop,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) unawaited(_leaveWorkspace());
      },
      child: Scaffold(
        key: _scaffoldKey,
        backgroundColor: tokens.bgSunken,
        drawer: PageNavigatorDrawer(
          notebook: _notebook,
          activePageIndex: _activePageIndex,
          onSelectPage: _switchToPage,
          onAddPage: _addPage,
          onInsertPage: (idx, {required after}) =>
              _addPage(insertAt: after ? idx + 1 : idx),
          onReorderPage: _reorderPages,
          onChangeTemplate: (idx) =>
              _openPaperSettingsSheet(targetPageIndex: idx),
          onDuplicatePage: _duplicatePage,
          onDeletePage: _deletePage,
        ),
        body: CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.keyZ, control: true): () =>
                _canvasKey.currentState?.undo(),
            const SingleActivator(
              LogicalKeyboardKey.keyZ,
              control: true,
              shift: true,
            ): () => _canvasKey.currentState?.redo(),
            const SingleActivator(LogicalKeyboardKey.keyY, control: true): () =>
                _canvasKey.currentState?.redo(),
            const SingleActivator(LogicalKeyboardKey.keyZ, meta: true): () =>
                _canvasKey.currentState?.undo(),
            const SingleActivator(LogicalKeyboardKey.keyP): () {
              if (!_modalDialogOpen)
                setState(() => _toolMode = CanvasToolMode.pen);
            },
            const SingleActivator(LogicalKeyboardKey.keyH): () {
              if (!_modalDialogOpen) {
                setState(() => _toolMode = CanvasToolMode.highlighter);
              }
            },
            const SingleActivator(LogicalKeyboardKey.keyE): () {
              if (!_modalDialogOpen) {
                setState(() => _toolMode = CanvasToolMode.strokeEraser);
              }
            },
            const SingleActivator(LogicalKeyboardKey.keyL): () {
              if (!_modalDialogOpen)
                setState(() => _toolMode = CanvasToolMode.lasso);
            },
            const SingleActivator(LogicalKeyboardKey.keyT): () {
              if (!_modalDialogOpen) {
                setState(() => _toolMode = CanvasToolMode.textBox);
              }
            },
            const SingleActivator(LogicalKeyboardKey.keyF): () {
              if (!_modalDialogOpen) setState(() => _focusMode = !_focusMode);
            },
            const SingleActivator(LogicalKeyboardKey.space): () {
              if (!_modalDialogOpen) {
                setState(() {
                  _toolMode = _toolMode == CanvasToolMode.pan
                      ? _lastDrawMode
                      : CanvasToolMode.pan;
                });
              }
            },
            const SingleActivator(LogicalKeyboardKey.bracketLeft): () {
              if (!_modalDialogOpen) {
                setState(
                  () => _lineWidth = (_lineWidth - 0.8).clamp(0.5, 24.0),
                );
              }
            },
            const SingleActivator(LogicalKeyboardKey.bracketRight): () {
              if (!_modalDialogOpen) {
                setState(
                  () => _lineWidth = (_lineWidth + 0.8).clamp(0.5, 24.0),
                );
              }
            },
          },
          child: Focus(
            autofocus: true,
            child: SafeArea(
              child: Stack(
                children: [
                  // Canvas + Optional Right Outline / Cards Panel
                  Positioned.fill(
                    child: Row(
                      children: [
                        Expanded(
                          child: Padding(
                            padding: _focusMode
                                ? EdgeInsets.zero
                                : EdgeInsets.fromLTRB(
                                    _dockEdge == _DockEdge.left &&
                                            !_toolbarCollapsed
                                        ? 64
                                        : 0,
                                    _dockEdge == _DockEdge.top &&
                                            !_toolbarCollapsed
                                        ? 126
                                        : 58,
                                    _dockEdge == _DockEdge.right &&
                                            !_toolbarCollapsed
                                        ? 64
                                        : 0,
                                    0,
                                  ),
                            child: RepaintBoundary(
                              child: Listener(
                                onPointerDown: (_) {
                                  if (_activePopover != _ActivePopover.none) {
                                    setState(
                                      () =>
                                          _activePopover = _ActivePopover.none,
                                    );
                                  }
                                },
                                child: InfiniteNoteCanvas(
                                  key: _canvasKey,
                                  page: page,
                                  toolMode: _toolMode,
                                  shapeType: _shapeType,
                                  brushStyle: _brushStyle,
                                  activePenId: _activePenId,
                                  selectedColorHex: _activeColorHex,
                                  lineWidth: _lineWidth,
                                  strokeOpacity: _strokeOpacity,
                                  stabilizerStrength: _stabilizerStrength,
                                  eraserSize: _eraserSize,
                                  eraserPencilOnly: _eraserPencilOnly,
                                  flatHighlighter: _flatHighlighter,
                                  highlighterStraightLine:
                                      _highlighterStraightLine,
                                  snapFreehandToShape: _snapFreehandToShape,
                                  shapeFilled: _shapeFilled,
                                  inputMode: _inputMode,
                                  simulatedTiltDegrees: _simulatedTiltDegrees,
                                  autoConvertToFont: _autoConvertToFont,
                                  beautifyHandwriting: _beautifyHandwriting,
                                  eraseHighlighterOnly: _eraseHighlighterOnly,
                                  activeFontFamily: _activeFontFamily,
                                  selectedSticker: _selectedSticker,
                                  showRuler: _showRuler,
                                  karaokeSyncMode: _karaokeSyncMode,
                                  activeAudioOffsetProvider:
                                      _currentAudioOffsetMs,
                                  activeAudioRecordingIdProvider: () =>
                                      _isRecordingAudio
                                          ? _activeRecordingId
                                          : null,
                                  onStrokeAudioSeek: (ms) =>
                                      _playRecording(seekMs: ms),
                                  onStrokeAudioSeekWithRecording: (recId, ms) =>
                                      _playRecording(
                                    recordingId: recId,
                                    seekMs: ms,
                                  ),
                                  onSelectionChanged: (hasSel) => setState(
                                    () => _hasLassoSelection = hasSel,
                                  ),
                                  onThreeFingerTap: () =>
                                      setState(() => _focusMode = !_focusMode),
                                  onImageTapped: _openImageEditDialog,
                                  onTextBoxRequested: _openTextBoxDialog,
                                  onStickyNoteRequested: _openStickyNoteDialog,
                                  onHistoryChanged: _scheduleDirtyPageSave,
                                  onZoomChanged: (z) => _zoomNotifier.value = z,
                                ),
                              ),
                            ),
                          ),
                        ),
                        if (_rightPanelOpen && isTablet && !_focusMode)
                          Container(
                            width: 280,
                            margin: const EdgeInsets.only(top: 56),
                            decoration: BoxDecoration(
                              color: tokens.bgSurface,
                              border: Border(
                                left: BorderSide(color: tokens.border),
                              ),
                            ),
                            child: _buildRightPanel(tokens),
                          ),
                      ],
                    ),
                  ),

                  // TOP BAR (56px translucent bar) OR FOCUS RESTORE PILL
                  if (_focusMode)
                    Positioned(
                      top: 10,
                      left: 0,
                      right: 0,
                      child: Center(
                        child: InkWell(
                          borderRadius: BorderRadius.circular(999),
                          onTap: () => setState(() => _focusMode = false),
                          child: _floatingSurface(
                            tokens,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 7,
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.visibility_rounded,
                                  size: 16,
                                  color: tokens.accent,
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  'Exit Focus Mode',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: tokens.textPrimary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    )
                  else ...[
                    Positioned(
                      top: 0,
                      left: 0,
                      right: 0,
                      child: Container(
                        height: 56,
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        decoration: BoxDecoration(
                          color: tokens.bgSurface.withValues(alpha: 0.92),
                          border: Border(
                            bottom: BorderSide(color: tokens.border),
                          ),
                        ),
                        child: Row(
                          children: [
                            Hero(
                              tag: 'nb_cover_${_notebook.id}',
                              child: Material(
                                color: Colors.transparent,
                                child: IconButton(
                                  tooltip: 'Back to Library',
                                  onPressed: () async {
                                    await _leaveWorkspace();
                                  },
                                  icon: const Icon(Icons.chevron_left_rounded),
                                ),
                              ),
                            ),
                            IconButton(
                              tooltip: 'Page Thumbnails',
                              onPressed: () =>
                                  _scaffoldKey.currentState?.openDrawer(),
                              icon: const Icon(
                                Icons.grid_view_rounded,
                                size: 20,
                              ),
                            ),
                            Flexible(
                              child: InkWell(
                                onTap: _renameNotebookDialog,
                                borderRadius: BorderRadius.circular(8),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                    vertical: 6,
                                  ),
                                  child: Text(
                                    _notebook.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontFamily: 'PlayfairDisplay',
                                      fontWeight: FontWeight.w600,
                                      fontSize: isTablet ? 17 : 15,
                                      color: tokens.textPrimary,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            InkWell(
                              borderRadius: BorderRadius.circular(999),
                              onTap: _jumpToPageDialog,
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 4,
                                ),
                                decoration: BoxDecoration(
                                  color: tokens.bgSunken,
                                  borderRadius: BorderRadius.circular(999),
                                  border: Border.all(color: tokens.border),
                                ),
                                child: Text(
                                  '${_activePageIndex + 1} / ${_notebook.pages.length}',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: tokens.textPrimary,
                                  ),
                                ),
                              ),
                            ),
                            if (isTablet) ...[
                              const SizedBox(width: 8),
                              RepaintBoundary(
                                child: ValueListenableBuilder<String?>(
                                  valueListenable: _saveErrorNotifier,
                                  builder: (_, saveErr, __) =>
                                      ValueListenableBuilder<bool>(
                                    valueListenable: _savingNotifier,
                                    builder: (_, syncing, __) {
                                      final failed = saveErr != null;
                                      final bg = failed
                                          ? tokens.danger
                                              .withValues(alpha: 0.14)
                                          : (syncing
                                              ? tokens.accentSoft
                                              : tokens.success.withValues(
                                                  alpha: 0.12,
                                                ));
                                      final fg = failed
                                          ? tokens.danger
                                          : (syncing
                                              ? tokens.accent
                                              : tokens.success);
                                      final label = failed
                                          ? 'Retry Save'
                                          : (syncing ? 'Saving' : 'Saved');
                                      final icon = failed
                                          ? Icons.error_outline_rounded
                                          : (syncing
                                              ? Icons.sync_rounded
                                              : Icons.check_circle_rounded);
                                      return InkWell(
                                        borderRadius:
                                            BorderRadius.circular(999),
                                        onTap: failed
                                            ? () => unawaited(_retrySave())
                                            : null,
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 8,
                                            vertical: 3,
                                          ),
                                          decoration: BoxDecoration(
                                            color: bg,
                                            borderRadius:
                                                BorderRadius.circular(999),
                                          ),
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Icon(icon, size: 13, color: fg),
                                              const SizedBox(width: 4),
                                              Text(
                                                label,
                                                style: TextStyle(
                                                  fontSize: 11,
                                                  fontWeight: FontWeight.w600,
                                                  color: fg,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      );
                                    },
                                  ),
                                ),
                              ),
                            ],
                            const Spacer(),
                            if (isPdfPage && isTablet) ...[
                              ActionChip(
                                visualDensity: VisualDensity.compact,
                                label: const Text('Fit Width'),
                                onPressed: () =>
                                    _canvasKey.currentState?.resetZoom(),
                              ),
                              const SizedBox(width: 4),
                            ],
                            if (isTablet)
                              IconButton(
                                tooltip: 'Search Notes',
                                onPressed: _openFtsSearchDialog,
                                icon:
                                    const Icon(Icons.search_rounded, size: 20),
                              ),
                            if (isTablet)
                              IconButton(
                                tooltip: _isRecordingAudio
                                    ? 'Stop Audio'
                                    : 'Audio Notes',
                                onPressed: () {
                                  if (_isRecordingAudio) {
                                    _toggleAudioRecording();
                                  } else {
                                    setState(
                                      () => _showAudioBar = !_showAudioBar,
                                    );
                                  }
                                },
                                icon: Icon(
                                  _isRecordingAudio
                                      ? Icons.stop_circle_rounded
                                      : Icons.mic_none_rounded,
                                  size: 20,
                                  color:
                                      _isRecordingAudio ? tokens.danger : null,
                                ),
                              ),
                            if (isTablet)
                              _isRunningOcr
                                  ? const Padding(
                                      padding: EdgeInsets.all(10),
                                      child: SizedBox(
                                        width: 16,
                                        height: 16,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                        ),
                                      ),
                                    )
                                  : IconButton(
                                      tooltip: 'Recognize Handwriting (OCR)',
                                      onPressed: _runHandwritingOcr,
                                      icon: const Icon(
                                        Icons.document_scanner_outlined,
                                        size: 20,
                                      ),
                                    ),
                            IconButton(
                              tooltip: 'Export / Share',
                              onPressed: () => showInkwellExportSheet(
                                context: context,
                                notebook: _notebook,
                                activePageIndex: _activePageIndex,
                              ),
                              icon: const Icon(
                                Icons.ios_share_rounded,
                                size: 20,
                              ),
                            ),
                            PopupMenuButton<String>(
                              tooltip: 'More Options',
                              icon: const Icon(Icons.more_horiz_rounded),
                              onSelected: (v) async {
                                switch (v) {
                                  case 'search':
                                    _openFtsSearchDialog();
                                    break;
                                  case 'audio':
                                    if (_isRecordingAudio) {
                                      _toggleAudioRecording();
                                    } else {
                                      setState(
                                          () => _showAudioBar = !_showAudioBar);
                                    }
                                    break;
                                  case 'ocr':
                                    _runHandwritingOcr();
                                    break;
                                  case 'paper':
                                    _openPaperSettingsSheet();
                                    break;
                                  case 'ruler':
                                    setState(() => _showRuler = !_showRuler);
                                    break;
                                  case 'focus':
                                    setState(() => _focusMode = true);
                                    break;
                                  case 'panel':
                                    setState(
                                      () => _rightPanelOpen = !_rightPanelOpen,
                                    );
                                    break;
                                  case 'flashcards':
                                    await Navigator.push(
                                      context,
                                      MaterialPageRoute(
                                        builder: (_) => FlashcardsScreen(
                                          notebook: _notebook,
                                          settings: widget.settings,
                                          onSettingsChanged:
                                              widget.onSettingsChanged,
                                          onSave: () => _repo.saveFlashcards(
                                            _notebook.id,
                                            _notebook.flashcards,
                                          ),
                                        ),
                                      ),
                                    );
                                    await _saveNotebook();
                                    break;
                                  case 'image':
                                    await _insertImageFromDevice();
                                    break;
                                  case 'import_pdf':
                                    await _importPdfIntoNotebook();
                                    break;
                                  case 'lock':
                                    await _toggleLockNotebook();
                                    break;
                                  case 'add_page':
                                    await _addPage();
                                    break;
                                  case 'perf_hud':
                                    InkwellPerfMonitor.instance.toggleOverlay();
                                    break;
                                }
                              },
                              itemBuilder: (_) => [
                                if (!isTablet) ...[
                                  const PopupMenuItem(
                                      value: 'search',
                                      child: Text('Search Notes')),
                                  PopupMenuItem(
                                      value: 'audio',
                                      child: Text(_isRecordingAudio
                                          ? 'Stop Audio'
                                          : 'Audio Notes')),
                                  PopupMenuItem(
                                      value: 'ocr',
                                      enabled: !_isRunningOcr,
                                      child: const Text(
                                          'Recognize Handwriting (OCR)')),
                                ],
                                const PopupMenuItem(
                                  value: 'paper',
                                  child: Text('Paper Template & Tone…'),
                                ),
                                PopupMenuItem(
                                  value: 'ruler',
                                  child: Text(
                                    _showRuler ? 'Hide Ruler' : 'Show Ruler',
                                  ),
                                ),
                                const PopupMenuItem(
                                  value: 'image',
                                  child: Text('Insert Image…'),
                                ),
                                const PopupMenuItem(
                                  value: 'import_pdf',
                                  child: Text('Append PDF Pages…'),
                                ),
                                const PopupMenuItem(
                                  value: 'flashcards',
                                  child: Text('Study Flashcards'),
                                ),
                                if (isTablet)
                                  PopupMenuItem(
                                    value: 'panel',
                                    child: Text(
                                      _rightPanelOpen
                                          ? 'Close Outline Panel'
                                          : 'Open Outline / Reference',
                                    ),
                                  ),
                                const PopupMenuItem(
                                  value: 'focus',
                                  child: Text('Focus Mode (F)'),
                                ),
                                PopupMenuItem(
                                  value: 'lock',
                                  child: Text(
                                    _notebook.isLocked
                                        ? 'Unlock Notebook'
                                        : 'Lock with Passcode',
                                  ),
                                ),
                                const PopupMenuItem(
                                  value: 'add_page',
                                  child: Text('Add New Page'),
                                ),
                                const PopupMenuItem(
                                  value: 'perf_hud',
                                  child: Text('Performance HUD (Ctrl+Shift+P)'),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),

                    // 2. FLOATING DOCKED TOOLBAR (Top / Bottom / Left / Right)
                    ValueListenableBuilder<int>(
                      valueListenable: _historyRevisionNotifier,
                      builder: (_, __, ___) => _buildFloatingDock(
                        tokens,
                        _canvasKey.currentState?.canUndo ?? canUndo,
                        _canvasKey.currentState?.canRedo ?? canRedo,
                      ),
                    ),

                    // Quick actions remain beside the paper, below the tool strip.
                    Positioned(
                      top: _dockEdge == _DockEdge.top && !_toolbarCollapsed
                          ? 136
                          : 76,
                      left: _dockEdge == _DockEdge.left && !_toolbarCollapsed
                          ? 74
                          : 12,
                      child: _floatingSurface(
                        tokens,
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: ValueListenableBuilder<int>(
                          valueListenable: _historyRevisionNotifier,
                          builder: (_, __, ___) => Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                tooltip: 'Undo (Ctrl+Z)',
                                onPressed:
                                    (_canvasKey.currentState?.canUndo ?? false)
                                        ? () => _canvasKey.currentState?.undo()
                                        : null,
                                icon: const Icon(Icons.undo_rounded, size: 20),
                              ),
                              IconButton(
                                tooltip: 'Redo (Ctrl+Shift+Z)',
                                onPressed:
                                    (_canvasKey.currentState?.canRedo ?? false)
                                        ? () => _canvasKey.currentState?.redo()
                                        : null,
                                icon: const Icon(Icons.redo_rounded, size: 20),
                              ),
                              IconButton(
                                tooltip: _inputMode ==
                                        DrawingInputMode.activeStylusOnly
                                    ? 'Allow finger drawing'
                                    : 'Use stylus only',
                                color: _inputMode ==
                                        DrawingInputMode.activeStylusOnly
                                    ? tokens.accent
                                    : tokens.textMuted,
                                onPressed: () {
                                  setState(() {
                                    widget.settings.pencilOnlyMode =
                                        !widget.settings.pencilOnlyMode;
                                    _inputMode = widget.settings.pencilOnlyMode
                                        ? DrawingInputMode.activeStylusOnly
                                        : DrawingInputMode.universalStylus;
                                  });
                                  widget.onSettingsChanged?.call(
                                    widget.settings,
                                  );
                                },
                                icon: const Icon(
                                  Icons.touch_app_outlined,
                                  size: 20,
                                ),
                              ),
                              IconButton(
                                tooltip: 'Focus mode',
                                onPressed: () =>
                                    setState(() => _focusMode = true),
                                icon: const Icon(
                                  Icons.fullscreen_rounded,
                                  size: 20,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),

                    // 3. ANCHORED POPOVERS (GPU scale+fade from dock origin)
                    if (_activePopover != _ActivePopover.none)
                      Positioned(
                        bottom: _dockEdge == _DockEdge.top ? null : 82,
                        top: _dockEdge == _DockEdge.top ? 132 : null,
                        left: 16,
                        right: 16,
                        child: Center(
                          child: RepaintBoundary(
                            child: InkwellPopoverMotion(
                              key: ValueKey(_activePopover),
                              originAlignment: _dockEdge == _DockEdge.top
                                  ? Alignment.topCenter
                                  : Alignment.bottomCenter,
                              child: _floatingSurface(
                                tokens,
                                padding: EdgeInsets.zero,
                                child: _buildActivePopover(tokens),
                              ),
                            ),
                          ),
                        ),
                      ),

                    // 4. LASSO CONTEXTUAL ACTION BAR
                    if (_hasLassoSelection)
                      Positioned(
                        top: _dockEdge == _DockEdge.top && !_toolbarCollapsed
                            ? 132
                            : 66,
                        left: 68,
                        right: 16,
                        child: Center(child: _buildLassoBar(tokens)),
                      ),

                    // 5. AUDIO BAR
                    if (_showAudioBar)
                      Positioned(
                        top: (_dockEdge == _DockEdge.top && !_toolbarCollapsed
                                ? 132
                                : 66) +
                            (_hasLassoSelection ? 56 : 0),
                        left: 16,
                        right: 16,
                        child: Center(child: _buildAudioBar(tokens)),
                      ),

                    // 6. BOTTOM-RIGHT ZOOM PILL (Isolated ValueListenableBuilder)
                    Positioned(
                      bottom: 14,
                      right: 14,
                      child: RepaintBoundary(
                        child: InkwellPressable(
                          onTap: () => _canvasKey.currentState?.resetZoom(),
                          child: _floatingSurface(
                            tokens,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 6,
                            ),
                            child: ValueListenableBuilder<double>(
                              valueListenable: _zoomNotifier,
                              builder: (_, z, __) => Text(
                                '${(z * 100).round()}%',
                                style: TextStyle(
                                  fontWeight: FontWeight.w600,
                                  fontSize: 12.5,
                                  color: tokens.textPrimary,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildFloatingDock(InkwellColors tokens, bool canUndo, bool canRedo) {
    final isVertical =
        _dockEdge == _DockEdge.left || _dockEdge == _DockEdge.right;

    if (_toolbarCollapsed) {
      return Positioned(
        top: _dockEdge == _DockEdge.top ? 66 : null,
        bottom: _dockEdge == _DockEdge.bottom ? 16 : null,
        left: _dockEdge == _DockEdge.left ? 12 : null,
        right: _dockEdge == _DockEdge.right ? 12 : null,
        child: FloatingActionButton(
          mini: true,
          heroTag: null,
          backgroundColor: tokens.bgSurface,
          foregroundColor: tokens.accent,
          onPressed: () => setState(() => _toolbarCollapsed = false),
          child: const Icon(Icons.edit_rounded),
        ),
      );
    }

    final favPens = widget.settings.favoritePenIds.take(3).toList();
    final items = <Widget>[
      GestureDetector(
        onPanEnd: (d) => _cycleDockEdgeFromDrag(d.velocity.pixelsPerSecond),
        child: Tooltip(
          message: 'Drag toward an edge to dock Top/Bottom/Left/Right',
          child: Padding(
            padding: const EdgeInsets.all(6),
            child: Icon(
              Icons.drag_indicator_rounded,
              size: 18,
              color: tokens.textMuted,
            ),
          ),
        ),
      ),
      for (final favId in favPens) _favPenButton(tokens, favId),
      _toolButton(
        tokens: tokens,
        mode: CanvasToolMode.pen,
        popover: _ActivePopover.pen,
        icon: Icons.edit_rounded,
        tooltip: 'Pen (${PenPresetConfig.byId(_activePenId).name}) [P]',
      ),
      _toolButton(
        tokens: tokens,
        mode: CanvasToolMode.highlighter,
        popover: _ActivePopover.highlighter,
        icon: Icons.border_color_rounded,
        tooltip: 'Highlighter [H]',
      ),
      _toolButton(
        tokens: tokens,
        mode: CanvasToolMode.strokeEraser,
        popover: _ActivePopover.eraser,
        icon: Icons.cleaning_services_rounded,
        tooltip: 'Eraser [E]',
      ),
      _toolButton(
        tokens: tokens,
        mode: CanvasToolMode.lasso,
        icon: Icons.gesture_rounded,
        tooltip: 'Lasso Select [L]',
      ),
      _toolButton(
        tokens: tokens,
        mode: CanvasToolMode.shape,
        popover: _ActivePopover.shape,
        icon: Icons.category_outlined,
        tooltip: 'Shapes',
      ),
      _toolButton(
        tokens: tokens,
        mode: CanvasToolMode.textBox,
        icon: Icons.title_rounded,
        tooltip: 'Text Box [T]',
      ),
      _toolButton(
        tokens: tokens,
        mode: CanvasToolMode.stickyNote,
        icon: Icons.sticky_note_2_outlined,
        tooltip: 'Sticky Note',
      ),
      _dockActionIcon(
        tokens: tokens,
        icon: Icons.image_outlined,
        tooltip: 'Insert Image',
        onTap: _insertImageFromDevice,
      ),
      _toolButton(
        tokens: tokens,
        mode: CanvasToolMode.sticker,
        popover: _ActivePopover.sticker,
        icon: Icons.emoji_emotions_outlined,
        tooltip: 'Stickers',
      ),
      _toolButton(
        tokens: tokens,
        mode: CanvasToolMode.laser,
        icon: Icons.flare_rounded,
        tooltip: 'Laser Pointer',
      ),
      Tooltip(
        message: 'Live Font Mode ($_activeFontFamily)',
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () {
            setState(() {
              if (!_autoConvertToFont) {
                _autoConvertToFont = true;
                _activePopover = _ActivePopover.pen;
              } else {
                _autoConvertToFont = false;
              }
            });
            if (_autoConvertToFont) {
              HandwritingOcrService.instance.warmupDigitalInk();
            }
          },
          child: Container(
            width: 38,
            height: 38,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color:
                  _autoConvertToFont ? tokens.accentSoft : Colors.transparent,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(
              Icons.text_fields_rounded,
              size: 19,
              color: _autoConvertToFont ? tokens.accent : tokens.textPrimary,
            ),
          ),
        ),
      ),
      GestureDetector(
        onTap: () async {
          final picked = await showInkwellColorPickerDialog(
            context,
            _activeColorHex,
          );
          if (picked != null && mounted) _updateColorSelection(picked);
        },
        child: Tooltip(
          message: 'Ink Color',
          child: Container(
            width: 26,
            height: 26,
            margin: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
            decoration: BoxDecoration(
              color: colorFromHex(_activeColorHex),
              shape: BoxShape.circle,
              border: Border.all(color: tokens.border, width: 2),
            ),
          ),
        ),
      ),
      _toolButton(
        tokens: tokens,
        mode: CanvasToolMode.pan,
        icon: Icons.pan_tool_outlined,
        tooltip: 'Hand / Pan [Space]',
      ),
      PopupMenuButton<_DockEdge>(
        tooltip: 'Dock Position & Collapse',
        icon: Icon(
          Icons.unfold_less_rounded,
          size: 18,
          color: tokens.textMuted,
        ),
        onSelected: (edge) => setState(() => _dockEdge = edge),
        itemBuilder: (_) => [
          const PopupMenuItem(value: _DockEdge.top, child: Text('Dock Top')),
          const PopupMenuItem(
            value: _DockEdge.bottom,
            child: Text('Dock Bottom'),
          ),
          const PopupMenuItem(value: _DockEdge.left, child: Text('Dock Left')),
          const PopupMenuItem(
            value: _DockEdge.right,
            child: Text('Dock Right'),
          ),
        ],
      ),
      _dockActionIcon(
        tokens: tokens,
        icon: Icons.minimize_rounded,
        tooltip: 'Collapse toolbar',
        onTap: () => setState(() => _toolbarCollapsed = true),
      ),
    ];

    final dockChild = _floatingSurface(
      tokens,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      child: SingleChildScrollView(
        scrollDirection: isVertical ? Axis.vertical : Axis.horizontal,
        child: isVertical
            ? Column(mainAxisSize: MainAxisSize.min, children: items)
            : Row(mainAxisSize: MainAxisSize.min, children: items),
      ),
    );

    if (_dockEdge == _DockEdge.top) {
      return Positioned(
        top: 66,
        left: 14,
        right: 14,
        child: Center(child: dockChild),
      );
    } else if (_dockEdge == _DockEdge.bottom) {
      return Positioned(
        bottom: 14,
        left: 14,
        right: 76,
        child: Center(child: dockChild),
      );
    } else if (_dockEdge == _DockEdge.left) {
      return Positioned(
        left: 10,
        top: 70,
        bottom: 70,
        child: Center(child: dockChild),
      );
    } else {
      return Positioned(
        right: 10,
        top: 70,
        bottom: 70,
        child: Center(child: dockChild),
      );
    }
  }

  Widget _favPenButton(InkwellColors tokens, String penId) {
    final preset = PenPresetConfig.byId(penId);
    final isCurrent = _activePenId == penId &&
        (_toolMode == CanvasToolMode.pen || _toolMode == CanvasToolMode.pencil);
    return Tooltip(
      message: 'Favorite: ${preset.name}',
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: () {
          _selectPenPreset(preset);
          setState(() => _activePopover = _ActivePopover.none);
        },
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 6),
          margin: const EdgeInsets.symmetric(horizontal: 2),
          decoration: BoxDecoration(
            color: isCurrent ? tokens.accentSoft : tokens.bgSunken,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: isCurrent ? tokens.accent : tokens.border,
            ),
          ),
          child: Text(
            preset.name.substring(
              0,
              preset.name.length > 3 ? 3 : preset.name.length,
            ),
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w700,
              color: isCurrent ? tokens.accent : tokens.textMuted,
            ),
          ),
        ),
      ),
    );
  }

  Widget _toolButton({
    required InkwellColors tokens,
    required CanvasToolMode mode,
    _ActivePopover? popover,
    required IconData icon,
    required String tooltip,
  }) {
    final isEraserGroup = mode == CanvasToolMode.strokeEraser &&
        (_toolMode == CanvasToolMode.strokeEraser ||
            _toolMode == CanvasToolMode.precisionEraser);
    final isPenGroup = mode == CanvasToolMode.pen &&
        (_toolMode == CanvasToolMode.pen || _toolMode == CanvasToolMode.pencil);
    final isSelected = _toolMode == mode || isEraserGroup || isPenGroup;

    return Tooltip(
      message: tooltip,
      child: InkwellPressable(
        onTap: () {
          final sw = Stopwatch()..start();
          setState(() {
            if (isSelected && popover != null) {
              _activePopover =
                  _activePopover == popover ? _ActivePopover.none : popover;
            } else {
              _toolMode = mode;
              if (mode == CanvasToolMode.pen ||
                  mode == CanvasToolMode.pencil ||
                  mode == CanvasToolMode.highlighter) {
                _lastDrawMode = mode;
              }
              _activePopover = _ActivePopover.none;
            }
          });
          if (_activePopover != _ActivePopover.none) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              sw.stop();
              InkwellPerfMonitor.instance.recordMeasure(
                'popover_open',
                sw.elapsedMicroseconds / 1000.0,
              );
            });
          }
        },
        onLongPress: popover == null
            ? null
            : () => setState(() {
                  _toolMode = mode;
                  _activePopover = popover;
                }),
        child: Container(
          width: 40,
          height: 40,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: isSelected ? tokens.accentSoft : Colors.transparent,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Icon(
            icon,
            size: 20,
            color: isSelected ? tokens.accent : tokens.textPrimary,
          ),
        ),
      ),
    );
  }

  Widget _dockActionIcon({
    required InkwellColors tokens,
    required IconData icon,
    required String tooltip,
    required VoidCallback onTap,
  }) {
    return Tooltip(
      message: tooltip,
      child: InkwellPressable(
        onTap: onTap,
        child: SizedBox(
          width: 40,
          height: 40,
          child: Icon(icon, size: 20, color: tokens.textPrimary),
        ),
      ),
    );
  }

  Widget _buildActivePopover(InkwellColors tokens) {
    switch (_activePopover) {
      case _ActivePopover.pen:
        return InkwellPenPopover(
          activePenId: _activePenId,
          activeColorHex: _activeColorHex,
          lineWidth: _lineWidth,
          opacity: _strokeOpacity,
          stabilizer: _stabilizerStrength,
          recentColors: widget.settings.recentColorHexes,
          favoritePenIds: widget.settings.favoritePenIds,
          autoConvertToFont: _autoConvertToFont,
          beautifyHandwriting: _beautifyHandwriting,
          digitalInkReady: HandwritingOcrService.instance.digitalInkReady.value,
          activeFontFamily: _activeFontFamily,
          onSelectPreset: _selectPenPreset,
          onSelectColor: _updateColorSelection,
          onOpenCustomColor: () async {
            final hex = await showInkwellColorPickerDialog(
              context,
              _activeColorHex,
            );
            if (hex != null) _updateColorSelection(hex);
          },
          onWidthChanged: (v) => setState(() => _lineWidth = v),
          onOpacityChanged: (v) => setState(() => _strokeOpacity = v),
          onStabilizerChanged: (v) => setState(() => _stabilizerStrength = v),
          onToggleFavoritePen: () => _toggleFavoritePen(_activePenId),
          onAutoConvertChanged: (v) {
            setState(() => _autoConvertToFont = v);
            if (v) HandwritingOcrService.instance.warmupDigitalInk();
          },
          onBeautifyChanged: (v) => setState(() => _beautifyHandwriting = v),
          onBeautifyPage: () {
            final c = _canvasKey.currentState?.beautifyStrokes() ?? 0;
            ScaffoldMessenger.of(
              context,
            ).showSnackBar(SnackBar(content: Text('Beautified $c stroke(s)')));
          },
          onFontFamilyChanged: (f) => setState(() => _activeFontFamily = f),
          onClose: () => setState(() => _activePopover = _ActivePopover.none),
        );

      case _ActivePopover.highlighter:
        return InkwellHighlighterPopover(
          flatTip: _flatHighlighter,
          straightLineHold: _highlighterStraightLine,
          lineWidth: _lineWidth,
          activeColorHex: _activeColorHex,
          onTipChanged: (v) => setState(() => _flatHighlighter = v),
          onStraightLineChanged: (v) =>
              setState(() => _highlighterStraightLine = v),
          onWidthChanged: (v) => setState(() => _lineWidth = v),
          onColorSelected: _updateColorSelection,
          onClose: () => setState(() => _activePopover = _ActivePopover.none),
        );

      case _ActivePopover.eraser:
        return InkwellEraserPopover(
          toolMode: _toolMode,
          eraseHighlighterOnly: _eraseHighlighterOnly,
          eraserPencilOnly: _eraserPencilOnly,
          eraserSize: _eraserSize,
          onModeChanged: (m) => setState(() => _toolMode = m),
          onHighlightOnlyChanged: (v) =>
              setState(() => _eraseHighlighterOnly = v),
          onPencilOnlyChanged: (v) => setState(() => _eraserPencilOnly = v),
          onSizeChanged: (v) => setState(() => _eraserSize = v),
          onClearPage: () => _canvasKey.currentState?.clearPage(),
          onClose: () => setState(() => _activePopover = _ActivePopover.none),
        );

      case _ActivePopover.shape:
        return InkwellShapePopover(
          shapeType: _shapeType,
          filled: _shapeFilled,
          snapFreehand: _snapFreehandToShape,
          onShapeSelected: (s) => setState(() => _shapeType = s),
          onFilledChanged: (v) => setState(() => _shapeFilled = v),
          onSnapFreehandChanged: (v) =>
              setState(() => _snapFreehandToShape = v),
          onClose: () => setState(() => _activePopover = _ActivePopover.none),
        );

      case _ActivePopover.sticker:
        return Padding(
          padding: const EdgeInsets.all(14),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 340),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Recent Stickers',
                  style: TextStyle(fontSize: 11.5, color: tokens.textMuted),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  children: [
                    for (final s in _recentStickers) _stickerChip(tokens, s),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  'All Stickers',
                  style: TextStyle(fontSize: 11.5, color: tokens.textMuted),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final s in _stickerOptions) _stickerChip(tokens, s),
                  ],
                ),
              ],
            ),
          ),
        );

      case _ActivePopover.none:
        return const SizedBox.shrink();
    }
  }

  Widget _stickerChip(InkwellColors tokens, String emoji) {
    final sel = _selectedSticker == emoji;
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: () {
        setState(() {
          _selectedSticker = emoji;
          _recentStickers.remove(emoji);
          _recentStickers.insert(0, emoji);
          if (_recentStickers.length > 5) _recentStickers.removeLast();
        });
      },
      child: Container(
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: sel ? tokens.accentSoft : tokens.bgApp,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: sel ? tokens.accent : tokens.border),
        ),
        child: Text(emoji, style: const TextStyle(fontSize: 22)),
      ),
    );
  }

  Widget _buildLassoBar(InkwellColors tokens) {
    final canPaste = _canvasKey.currentState?.canPaste ?? false;
    return _floatingSurface(
      tokens,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _lassoChip(
              Icons.content_cut_rounded,
              'Cut',
              () => _canvasKey.currentState?.cutSelection(),
            ),
            _lassoChip(
              Icons.content_copy_rounded,
              'Copy',
              () => _canvasKey.currentState?.copySelection(),
            ),
            if (canPaste)
              _lassoChip(
                Icons.content_paste_rounded,
                'Paste',
                () => _canvasKey.currentState?.pasteSelection(),
              ),
            _lassoChip(
              Icons.copy_all_rounded,
              'Dup',
              () => _canvasKey.currentState?.duplicateSelection(),
            ),
            _lassoChip(
              Icons.palette_outlined,
              'Color',
              () => _canvasKey.currentState?.recolorSelection(_activeColorHex),
            ),
            _lassoChip(
              Icons.zoom_in_rounded,
              '+Size',
              () => _canvasKey.currentState?.scaleSelection(1.15),
            ),
            _lassoChip(
              Icons.zoom_out_rounded,
              '-Size',
              () => _canvasKey.currentState?.scaleSelection(0.87),
            ),
            _lassoChip(
              Icons.rotate_right_rounded,
              'Rotate',
              () => _canvasKey.currentState?.rotateSelection(0.26),
            ),
            _lassoChip(
              Icons.flip_to_front_rounded,
              'Front',
              () => _canvasKey.currentState?.bringSelectionToFront(),
            ),
            _lassoChip(
              Icons.flip_to_back_rounded,
              'Back',
              () => _canvasKey.currentState?.sendSelectionToBack(),
            ),
            _lassoChip(Icons.text_fields_rounded, 'To Font', () async {
              await _canvasKey.currentState?.convertSelectionToFont(
                _activeFontFamily,
              );
            }),
            _lassoChip(
              Icons.style_outlined,
              'Make Card',
              _makeFlashcardFromSelection,
            ),
            ActionChip(
              visualDensity: VisualDensity.compact,
              label: Text('Delete', style: TextStyle(color: tokens.danger)),
              onPressed: () => _canvasKey.currentState?.deleteSelection(),
            ),
          ],
        ),
      ),
    );
  }

  Widget _lassoChip(IconData icon, String label, VoidCallback onTap) {
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: ActionChip(
        visualDensity: VisualDensity.compact,
        avatar: Icon(icon, size: 15),
        label: Text(label, style: const TextStyle(fontSize: 12)),
        onPressed: onTap,
      ),
    );
  }

  Widget _buildAudioBar(InkwellColors tokens) {
    return _floatingSurface(
      tokens,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor:
                    _isRecordingAudio ? tokens.danger : tokens.accent,
                visualDensity: VisualDensity.compact,
              ),
              onPressed: _toggleAudioRecording,
              icon: Icon(
                _isRecordingAudio
                    ? Icons.stop_rounded
                    : Icons.fiber_manual_record_rounded,
                size: 16,
              ),
              label: Text(
                _isRecordingAudio
                    ? 'Stop (${_formatMs(_recordingElapsedMs)})'
                    : 'Record Lecture',
              ),
            ),
            if (_notebook.audioRecordings.isNotEmpty) ...[
              const SizedBox(width: 8),
              IconButton(
                visualDensity: VisualDensity.compact,
                onPressed:
                    _isPlayingAudio ? _pausePlayback : () => _playRecording(),
                icon: Icon(
                  _isPlayingAudio
                      ? Icons.pause_circle_filled_rounded
                      : Icons.play_circle_filled_rounded,
                ),
              ),
              Text(
                '${_formatMs(_audioPositionMs)} / ${_formatMs(_audioDurationMs > 0 ? _audioDurationMs : _notebook.audioRecordings.first.durationMs)}',
                style: const TextStyle(fontSize: 12),
              ),
              const SizedBox(width: 6),
              FilterChip(
                visualDensity: VisualDensity.compact,
                label: const Text('Karaoke Tap'),
                selected: _karaokeSyncMode,
                onSelected: (v) => setState(() => _karaokeSyncMode = v),
              ),
            ],
            IconButton(
              visualDensity: VisualDensity.compact,
              onPressed: () => setState(() => _showAudioBar = false),
              icon: const Icon(Icons.close_rounded, size: 16),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildRightPanel(InkwellColors tokens) {
    final prevPage =
        _activePageIndex > 0 ? _notebook.pages[_activePageIndex - 1] : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 8, 8),
          child: Row(
            children: [
              Text(
                'Outline & Study Cards',
                style: TextStyle(
                  fontWeight: FontWeight.w700,
                  color: tokens.textPrimary,
                ),
              ),
              const Spacer(),
              IconButton(
                onPressed: () => setState(() => _rightPanelOpen = false),
                icon: const Icon(Icons.close_rounded, size: 18),
              ),
            ],
          ),
        ),
        Divider(height: 1, color: tokens.border),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.all(14),
            children: [
              Text(
                'STUDY CARDS (${_notebook.flashcards.length})',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: tokens.textMuted,
                ),
              ),
              const SizedBox(height: 8),
              for (final c in _notebook.flashcards.take(5))
                Container(
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: tokens.bgApp,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: tokens.border),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        c.front,
                        style: const TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: 13,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        c.back,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12, color: tokens.textMuted),
                      ),
                    ],
                  ),
                ),
              if (prevPage != null) ...[
                const SizedBox(height: 12),
                Text(
                  'PREVIOUS PAGE REFERENCE',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: tokens.textMuted,
                  ),
                ),
                const SizedBox(height: 8),
                for (final block in prevPage.textBlocks)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(
                      block.text,
                      style: TextStyle(
                        fontFamily: block.fontFamily,
                        fontSize: 13.5,
                      ),
                    ),
                  ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}
