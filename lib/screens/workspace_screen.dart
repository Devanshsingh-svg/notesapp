import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../engine/input_controller.dart';
import '../l10n/app_strings.dart';
import '../models/notebook_models.dart';
import '../persistence/notebook_repository.dart';
import '../services/cnote_package_service.dart';
import '../services/handwriting_ocr_service.dart';
import '../services/native_media_service.dart';
import '../services/notebook_search_service.dart';
import '../widgets/infinite_note_canvas.dart';
import '../widgets/page_navigator_drawer.dart';
import 'flashcards_screen.dart';

class NotebookWorkspaceScreen extends StatefulWidget {
  final Notebook notebook;
  final AppSettings settings;
  final VoidCallback? onNotebookUpdated;

  const NotebookWorkspaceScreen({
    super.key,
    required this.notebook,
    required this.settings,
    this.onNotebookUpdated,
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
  CanvasShapeType _shapeType = CanvasShapeType.rectangle;
  PenBrushStyle _brushStyle = PenBrushStyle.standard;

  final List<String> _quickColors = ['#111827', '#2563EB', '#DC2626'];
  final List<String> _extraColors = [
    '#16A34A',
    '#D97706',
    '#7C3AED',
    '#DB2777',
    '#0891B2',
    '#FACC15',
  ];
  int _selectedColorSlot = 0;

  final List<double> _strokePresets = [2.2, 4.0, 7.5];
  int _selectedWidthSlot = 1;

  DrawingInputMode _inputMode = DrawingInputMode.universalStylus;
  double _simulatedTiltDegrees = 90.0;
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
  bool _dockAtBottom = false;
  bool _dualPageSplit = false;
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
  ];
  String _selectedSticker = '⭐';

  bool _showRuler = false;
  bool _hasLassoSelection = false;

  // Audio recording & Karaoke playback
  bool _isRecordingAudio = false;
  DateTime? _recordingStartedAt;
  String? _recordingPath;
  Timer? _audioTicker;
  int _recordingElapsedMs = 0;
  bool _showAudioBar = false;
  bool _isPlayingAudio = false;
  bool _karaokeSyncMode = false;
  int _audioPositionMs = 0;
  int _audioDurationMs = 0;

  Offset _dockOffset = Offset.zero;
  bool _showToolInspector = false;

  bool _isSaving = false;
  bool _saveQueued = false;

  @override
  void initState() {
    super.initState();
    _notebook = widget.notebook;
    if (_notebook.pages.isEmpty) {
      _notebook.pages.add(NotePage(
        id: 'page_${DateTime.now().microsecondsSinceEpoch}',
        pageIndex: 0,
        paperConfig: PaperConfig(
          style: widget.settings.quickNotePaperStyle,
          spacing: 28.0,
          backgroundColorHex: widget.settings.quickNoteBgHex,
        ),
        strokes: [],
      ));
    }
    HandwritingOcrService.instance.ensureDigitalInkModel();
  }

  @override
  void dispose() {
    _audioTicker?.cancel();
    if (_isRecordingAudio) {
      NativeMediaService.instance.stopAudioRecording();
    }
    NativeMediaService.instance.stopAudio();
    super.dispose();
  }

  AppStrings get _s => AppStrings(widget.settings.languageCode);
  NotePage get _activePage => _notebook.pages[_activePageIndex];
  String get _activeColorHex => _quickColors[_selectedColorSlot];
  double get _activeLineWidth => _strokePresets[_selectedWidthSlot];

  Future<void> _saveNotebook() async {
    if (_isSaving) {
      _saveQueued = true;
      return;
    }
    _isSaving = true;
    try {
      do {
        _saveQueued = false;
        _notebook.modificationDate = DateTime.now();
        await _repo.saveNotebook(_notebook);
        await NotebookSearchService.instance.indexNotebook(_notebook);
        widget.onNotebookUpdated?.call();
      } while (_saveQueued && mounted);
    } finally {
      _isSaving = false;
    }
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

  Future<void> _addPage() async {
    final newIdx = _notebook.pages.length;
    setState(() {
      _notebook.pages.add(
        NotePage(
          id: 'page_${DateTime.now().microsecondsSinceEpoch}',
          pageIndex: newIdx,
          paperConfig: _activePage.paperConfig.copyWith(),
          strokes: [],
        ),
      );
      _activePageIndex = newIdx;
    });
    await _saveNotebook();
  }

  Future<void> _duplicatePage(int index) async {
    final source = _notebook.pages[index];
    final clonedStrokes = source.strokes
        .asMap()
        .entries
        .map((e) => e.value.cloneWithNewId('${e.value.id}_copy_${e.key}'))
        .toList();
    final clonedTextBlocks = source.textBlocks
        .asMap()
        .entries
        .map((e) => e.value.cloneWithNewId('${e.value.id}_copy_${e.key}'))
        .toList();
    final clonedStickers = source.stickers
        .asMap()
        .entries
        .map((e) => e.value.cloneWithNewId('${e.value.id}_copy_${e.key}'))
        .toList();

    final copy = NotePage(
      id: 'page_${DateTime.now().microsecondsSinceEpoch}',
      pageIndex: index + 1,
      paperConfig: source.paperConfig.copyWith(),
      strokes: clonedStrokes,
      textBlocks: clonedTextBlocks,
      stickers: clonedStickers,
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
    setState(() {
      _notebook.pages.removeAt(index);
      for (int i = 0; i < _notebook.pages.length; i++) {
        _notebook.pages[i].pageIndex = i;
      }
      if (_activePageIndex >= _notebook.pages.length) {
        _activePageIndex = _notebook.pages.length - 1;
      }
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
          const SnackBar(content: Text('PDF rendering uses Android native PdfRenderer.')),
        );
        return;
      }

      final imagePaths = await NativeMediaService.instance
          .renderPdfToImages(pdfPath, _notebook.id);
      if (imagePaths.isEmpty || !mounted) return;

      final startIndex = _notebook.pages.length;
      setState(() {
        for (int i = 0; i < imagePaths.length; i++) {
          _notebook.pages.add(NotePage(
            id: 'pdf_${DateTime.now().microsecondsSinceEpoch}_$i',
            pageIndex: startIndex + i,
            paperConfig: const PaperConfig(
              style: PaperStyle.blank,
              backgroundColorHex: '#F1F5F9',
            ),
            strokes: [],
            backgroundImagePath: imagePaths[i],
          ));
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
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('PDF import error: $e')),
      );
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
            id: 'aud_${DateTime.now().millisecondsSinceEpoch}',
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
        _recordingElapsedMs = 0;
        _showAudioBar = true;
      });
      return;
    }

    try {
      final path =
          await NativeMediaService.instance.startAudioRecording(_notebook.id);
      _recordingStartedAt = DateTime.now();
      _recordingPath = path;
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

  Future<void> _playRecording({int seekMs = 0}) async {
    if (_notebook.audioRecordings.isEmpty) return;
    final rec = _notebook.audioRecordings.first;
    try {
      final dur =
          await NativeMediaService.instance.playAudio(rec.filePath, seekMs: seekMs);
      _audioTicker?.cancel();
      _audioTicker = Timer.periodic(const Duration(milliseconds: 250), (_) async {
        final status = await NativeMediaService.instance.getAudioStatus();
        if (!mounted) return;
        setState(() {
          _isPlayingAudio = status.playing;
          _audioPositionMs = status.positionMs;
          if (status.durationMs > 0) _audioDurationMs = status.durationMs;
        });
        if (!status.playing) {
          _audioTicker?.cancel();
        }
      });
      setState(() {
        _isPlayingAudio = true;
        _audioPositionMs = seekMs;
        _audioDurationMs = dur > 0 ? dur : rec.durationMs;
        _showAudioBar = true;
      });
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Playback error: $e')),
      );
    }
  }

  Future<void> _pausePlayback() async {
    await NativeMediaService.instance.pauseAudio();
    _audioTicker?.cancel();
    setState(() => _isPlayingAudio = false);
  }

  // ---- Text Box Editor ----

  Future<void> _openTextBoxDialog(
    Offset worldPos,
    TextNoteBlock? existing,
  ) async {
    final ctrl = TextEditingController(text: existing?.text ?? '');
    String fontFamily = existing?.fontFamily ?? _activeFontFamily;
    double fontSize = existing?.fontSize ?? 22.0;
    String colorHex = existing?.colorHex ?? _activeColorHex;

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: Text(existing == null ? 'Insert Text Box' : 'Edit Text Box'),
          content: SingleChildScrollView(
            child: SizedBox(
              width: 400,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TextField(
                    controller: ctrl,
                    autofocus: true,
                    maxLines: 4,
                    style: TextStyle(
                      fontFamily: fontFamily,
                      fontSize: fontSize.clamp(14.0, 26.0),
                      color: _colorFromHex(colorHex),
                    ),
                    decoration: const InputDecoration(
                      hintText: 'Type note text...',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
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
                  _canvasKey.currentState
                      ?.upsertTextBlock(existing, delete: true);
                  Navigator.pop(ctx);
                },
                child: const Text('Delete', style: TextStyle(color: Colors.red)),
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
          title: Text(existing == null ? 'New Sticky Note' : 'Edit Sticky Note'),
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
                  fillColor: _colorFromHex(colorHex),
                  hintText: 'Write a quick reminder...',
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
                          color: _colorFromHex(hex),
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: colorHex == hex
                                ? const Color(0xFF2563EB)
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
                  _canvasKey.currentState
                      ?.upsertStickyNote(existing, delete: true);
                  Navigator.pop(ctx);
                },
                child:
                    const Text('Delete', style: TextStyle(color: Colors.red)),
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

  Future<void> _insertImageFromDevice() async {
    final res = await FilePicker.platform.pickFiles(type: FileType.image);
    final path = res?.files.single.path;
    if (path == null || path.isEmpty) return;
    await _canvasKey.currentState?.addCanvasImage(path);
  }

  // ---- OCR Scan & Search ----

  Future<void> _runHandwritingOcr() async {
    if (_isRunningOcr) return;
    setState(() => _isRunningOcr = true);
    try {
      final result = await HandwritingOcrService.instance
          .recognizePageWithBlocks(_notebook, _activePage);
      await _saveNotebook();
      if (!mounted) return;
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
      await _showOcrToFontDialog(result);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('OCR error: $e')),
      );
    } finally {
      if (mounted) setState(() => _isRunningOcr = false);
    }
  }

  Future<void> _showOcrToFontDialog(OcrPageResult result) async {
    final textCtrl = TextEditingController(text: result.fullText);
    String selectedFont = _activeFontFamily;
    double fontSize = 22.0;
    bool replaceStrokes = true;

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
                      color: _colorFromHex(_activeColorHex),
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
                            fontWeight: FontWeight.w600, fontSize: 13),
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
                    title: const Text('Replace handwritten strokes'),
                    onChanged: (v) =>
                        setDialogState(() => replaceStrokes = v ?? true),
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
                _canvasKey.currentState?.applyOcrTextBlocks(
                  [block],
                  replaceStrokes: replaceStrokes,
                );
                Navigator.pop(ctx);
              },
              child: const Text('Convert to Text'),
            ),
          ],
        ),
      ),
    );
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
                    hintText: 'Type keyword...',
                    prefixIcon: Icon(Icons.search),
                    border: OutlineInputBorder(),
                  ),
                  onChanged: (val) async {
                    final res =
                        await NotebookSearchService.instance.search(val);
                    setDialogState(() => hits = res);
                  },
                ),
                const SizedBox(height: 12),
                Expanded(
                  child: hits.isEmpty
                      ? const Center(
                          child: Text(
                            'Tap the OCR scan icon on a page first, then search here.',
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
                                final target = _notebook.pages
                                    .indexWhere((p) => p.id == hit.pageId);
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

  void _openPaperSettingsSheet() {
    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) => Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Page Template & Paper Tint',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
              ),
              const SizedBox(height: 12),
              SegmentedButton<PaperStyle>(
                segments: PaperStyle.values
                    .map((s) => ButtonSegment(value: s, label: Text(s.label)))
                    .toList(),
                selected: {_activePage.paperConfig.style},
                onSelectionChanged: (set) {
                  setState(() {
                    _activePage.paperConfig =
                        _activePage.paperConfig.copyWith(style: set.first);
                  });
                  _saveNotebook();
                  setSheetState(() {});
                },
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  const Text('Paper Tint:',
                      style: TextStyle(fontWeight: FontWeight.w600)),
                  const SizedBox(width: 12),
                  for (final tint in [
                    ('#FFFDF9', 'Warm Cream'),
                    ('#FFFFFF', 'Pure White'),
                    ('#FEF9C3', 'Cornell Yellow'),
                    ('#F1F5F9', 'Cool Gray'),
                  ])
                    Padding(
                      padding: const EdgeInsets.only(right: 10),
                      child: GestureDetector(
                        onTap: () {
                          setState(() {
                            _activePage.paperConfig = _activePage.paperConfig
                                .copyWith(backgroundColorHex: tint.$1);
                          });
                          _saveNotebook();
                          setSheetState(() {});
                        },
                        child: Container(
                          width: 32,
                          height: 32,
                          decoration: BoxDecoration(
                            color: _colorFromHex(tint.$1),
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: _activePage.paperConfig.backgroundColorHex ==
                                      tint.$1
                                  ? const Color(0xFF2563EB)
                                  : Colors.black26,
                              width: 2.2,
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  const Text('Input Mode:',
                      style: TextStyle(fontWeight: FontWeight.w600)),
                  const SizedBox(width: 12),
                  Flexible(
                    child: SegmentedButton<DrawingInputMode>(
                      segments: const [
                        ButtonSegment(
                          value: DrawingInputMode.activeStylusOnly,
                          label: Text('Stylus Only'),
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
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _exportCnote() async {
    try {
      await CnotePackageService.instance.exportAndShare(_notebook);
      await _saveNotebook();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Export error: $e')),
      );
    }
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

  Color _colorFromHex(String hex) {
    final clean = hex.replaceAll('#', '').trim();
    return Color(int.parse('FF$clean', radix: 16));
  }

  String _formatMs(int ms) {
    final secs = (ms / 1000).floor();
    final m = (secs ~/ 60).toString().padLeft(2, '0');
    final s = (secs % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  Widget _glassPill({required Widget child, EdgeInsetsGeometry? padding}) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      padding: padding ?? const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: isDark
              ? const [Color(0xEB1E2534), Color(0xE0141923)]
              : [
                  Colors.white.withValues(alpha: 0.96),
                  const Color(0xFFF8FAFC).withValues(alpha: 0.90),
                ],
        ),
        border: Border.all(
          color: isDark
              ? Colors.white.withValues(alpha: 0.14)
              : Colors.white.withValues(alpha: 0.90),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.30 : 0.08),
            blurRadius: 14,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: child,
    );
  }

  @override
  Widget build(BuildContext context) {
    final page = _activePage;
    final canUndo = _canvasKey.currentState?.canUndo ?? false;
    final canRedo = _canvasKey.currentState?.canRedo ?? false;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final fg = isDark ? Colors.white : const Color(0xFF0F172A);

    final isTablet = MediaQuery.sizeOf(context).width >= 720;

    return Scaffold(
      key: _scaffoldKey,
      backgroundColor: isDark ? const Color(0xFF0F172A) : const Color(0xFFF1F5F9),
      drawer: PageNavigatorDrawer(
        notebook: _notebook,
        activePageIndex: _activePageIndex,
        onSelectPage: (idx) => setState(() => _activePageIndex = idx),
        onAddPage: _addPage,
        onDuplicatePage: _duplicatePage,
        onDeletePage: _deletePage,
      ),
      body: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.keyZ, control: true): () =>
              _canvasKey.currentState?.undo(),
          const SingleActivator(LogicalKeyboardKey.keyY, control: true): () =>
              _canvasKey.currentState?.redo(),
          const SingleActivator(LogicalKeyboardKey.keyZ, meta: true): () =>
              _canvasKey.currentState?.undo(),
        },
        child: Focus(
          autofocus: true,
          child: SafeArea(
        child: Stack(
          children: [
            // Full-bleed infinite vector canvas (+ optional tablet Dual-Page reference pane)
            Positioned.fill(
              child: Row(
                children: [
                  Expanded(
                    child: RepaintBoundary(
                      child: Listener(
                        onPointerDown: (_) {
                          if (_showToolInspector) {
                            setState(() => _showToolInspector = false);
                          }
                        },
                        child: InfiniteNoteCanvas(
                          key: _canvasKey,
                          page: page,
                          toolMode: _toolMode,
                          shapeType: _shapeType,
                          brushStyle: _brushStyle,
                          selectedColorHex: _activeColorHex,
                          lineWidth: _activeLineWidth,
                          inputMode: _inputMode,
                          simulatedTiltDegrees: _simulatedTiltDegrees,
                          autoConvertToFont: _autoConvertToFont,
                          beautifyHandwriting: _beautifyHandwriting,
                          eraseHighlighterOnly: _eraseHighlighterOnly,
                          activeFontFamily: _activeFontFamily,
                          selectedSticker: _selectedSticker,
                          showRuler: _showRuler,
                          karaokeSyncMode: _karaokeSyncMode,
                          activeAudioOffsetProvider: _currentAudioOffsetMs,
                          onStrokeAudioSeek: (ms) => _playRecording(seekMs: ms),
                          onSelectionChanged: (hasSel) =>
                              setState(() => _hasLassoSelection = hasSel),
                          onTextBoxRequested: _openTextBoxDialog,
                          onStickyNoteRequested: _openStickyNoteDialog,
                          onHistoryChanged: () {
                            setState(() {});
                            _saveNotebook();
                          },
                          onZoomChanged: (z) => setState(() {}),
                        ),
                      ),
                    ),
                  ),
                  if (_dualPageSplit &&
                      isTablet &&
                      _notebook.pages.length > 1)
                    Container(
                      width: 320,
                      decoration: BoxDecoration(
                        color: isDark
                            ? const Color(0xFF161B26)
                            : const Color(0xFFF8FAFC),
                        border: Border(
                          left: BorderSide(
                            color: isDark
                                ? Colors.white12
                                : const Color(0xFFE2E8F0),
                          ),
                        ),
                      ),
                      child: _buildDualPageReferencePane(),
                    ),
                ],
              ),
            ),

            // 1 & 2. TOP BAR PILLS (Back + Pages + Title + Undo/Redo | Audio + OCR + Search + Paper + Menu)
            Positioned(
              top: 10,
              left: 10,
              right: 10,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Flexible(
                    child: _glassPill(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _topIconButton(
                              tooltip: 'Back to Library',
                              icon: Icons.chevron_left_rounded,
                              iconSize: 21,
                              onPressed: () async {
                                await _saveNotebook();
                                if (mounted) Navigator.pop(context);
                              },
                            ),
                            _topIconButton(
                              tooltip: 'Page Thumbnails',
                              icon: Icons.grid_view_rounded,
                              iconSize: 18,
                              onPressed: () =>
                                  _scaffoldKey.currentState?.openDrawer(),
                            ),
                            InkWell(
                              onTap: _renameNotebookDialog,
                              borderRadius: BorderRadius.circular(12),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 4, vertical: 4),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    if (_notebook.isLocked)
                                      const Padding(
                                        padding: EdgeInsets.only(right: 3),
                                        child: Icon(Icons.lock_rounded, size: 12),
                                      ),
                                    ConstrainedBox(
                                      constraints: BoxConstraints(
                                        maxWidth:
                                            MediaQuery.sizeOf(context).width >=
                                                    720
                                                ? 180
                                                : 64,
                                      ),
                                      child: Text(
                                        _notebook.title,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontWeight: FontWeight.w700,
                                          fontSize: 12.5,
                                          color: fg,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            _topIconButton(
                              tooltip: 'Undo',
                              icon: Icons.undo_rounded,
                              iconSize: 18,
                              onPressed: canUndo
                                  ? () => _canvasKey.currentState?.undo()
                                  : null,
                            ),
                            _topIconButton(
                              tooltip: 'Redo',
                              icon: Icons.redo_rounded,
                              iconSize: 18,
                              onPressed: canRedo
                                  ? () => _canvasKey.currentState?.redo()
                                  : null,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  _glassPill(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _topIconButton(
                          tooltip: _isRecordingAudio
                              ? 'Stop Recording'
                              : 'Audio Recording & Sync',
                          icon: _isRecordingAudio
                              ? Icons.stop_circle_rounded
                              : Icons.mic_none_rounded,
                          iconSize: 19,
                          color: _isRecordingAudio
                              ? const Color(0xFFDC2626)
                              : null,
                          onPressed: () {
                            if (_isRecordingAudio) {
                              _toggleAudioRecording();
                            } else {
                              setState(() => _showAudioBar = !_showAudioBar);
                            }
                          },
                        ),
                        _isRunningOcr
                            ? const Padding(
                                padding: EdgeInsets.all(8),
                                child: SizedBox(
                                  width: 15,
                                  height: 15,
                                  child: CircularProgressIndicator(strokeWidth: 2),
                                ),
                              )
                            : _topIconButton(
                                tooltip: 'Handwriting OCR Scan',
                                icon: Icons.document_scanner_outlined,
                                iconSize: 18,
                                onPressed: _runHandwritingOcr,
                              ),
                        _topIconButton(
                          tooltip: 'Search Notes',
                          icon: Icons.search_rounded,
                          iconSize: 18,
                          onPressed: _openFtsSearchDialog,
                        ),
                        _topIconButton(
                          tooltip: 'Paper Template & Stylus Mode',
                          icon: Icons.description_outlined,
                          iconSize: 18,
                          onPressed: _openPaperSettingsSheet,
                        ),
                        PopupMenuButton<String>(
                          padding: const EdgeInsets.all(4),
                          iconSize: 19,
                          tooltip: 'Notebook Options',
                          icon: const Icon(Icons.more_horiz_rounded, size: 20),
                          onSelected: (val) {
                            if (val == 'add_page') _addPage();
                            if (val == 'import_pdf') _importPdfIntoNotebook();
                            if (val == 'insert_image') _insertImageFromDevice();
                            if (val == 'dock_pos') {
                              setState(() {
                                _dockAtBottom = !_dockAtBottom;
                                _dockOffset = Offset.zero;
                              });
                            }
                            if (val == 'dual_page') {
                              setState(
                                  () => _dualPageSplit = !_dualPageSplit);
                            }
                            if (val == 'flashcards') {
                              Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => FlashcardsScreen(
                                    notebook: _notebook,
                                    onSave: _saveNotebook,
                                  ),
                                ),
                              );
                            }
                            if (val == 'lock') _toggleLockNotebook();
                            if (val == 'export') _exportCnote();
                            if (val == 'clear') {
                              _canvasKey.currentState?.clearPage();
                            }
                          },
                          itemBuilder: (_) => [
                            const PopupMenuItem(
                              value: 'insert_image',
                              child: ListTile(
                                dense: true,
                                leading: Icon(Icons.add_photo_alternate_outlined),
                                title: Text('Insert Image'),
                              ),
                            ),
                            PopupMenuItem(
                              value: 'dock_pos',
                              child: ListTile(
                                dense: true,
                                leading: Icon(_dockAtBottom
                                    ? Icons.vertical_align_top_rounded
                                    : Icons.vertical_align_bottom_rounded),
                                title: Text(_dockAtBottom
                                    ? 'Dock Toolbar at Top'
                                    : 'Dock Toolbar at Bottom'),
                              ),
                            ),
                            if (isTablet && _notebook.pages.length > 1)
                              PopupMenuItem(
                                value: 'dual_page',
                                child: ListTile(
                                  dense: true,
                                  leading: Icon(_dualPageSplit
                                      ? Icons.chrome_reader_mode_rounded
                                      : Icons.chrome_reader_mode_outlined),
                                  title: Text(_dualPageSplit
                                      ? 'Close Dual-Page View'
                                      : 'Dual-Page Split View'),
                                ),
                              ),
                            const PopupMenuItem(
                              value: 'add_page',
                              child: ListTile(
                                dense: true,
                                leading: Icon(Icons.note_add_outlined),
                                title: Text('New Page'),
                              ),
                            ),
                            const PopupMenuItem(
                              value: 'import_pdf',
                              child: ListTile(
                                dense: true,
                                leading: Icon(Icons.picture_as_pdf_outlined),
                                title: Text('Import PDF Pages'),
                              ),
                            ),
                            PopupMenuItem(
                              value: 'flashcards',
                              child: ListTile(
                                dense: true,
                                leading: const Icon(Icons.style_outlined),
                                title: Text(_s.flashcards),
                              ),
                            ),
                            PopupMenuItem(
                              value: 'lock',
                              child: ListTile(
                                dense: true,
                                leading: Icon(_notebook.isLocked
                                    ? Icons.lock_open_rounded
                                    : Icons.lock_outline_rounded),
                                title: Text(_notebook.isLocked
                                    ? 'Unlock Notebook'
                                    : 'Lock with Passcode'),
                              ),
                            ),
                            const PopupMenuItem(
                              value: 'export',
                              child: ListTile(
                                dense: true,
                                leading: Icon(Icons.ios_share),
                                title: Text('Export .cnote Bundle'),
                              ),
                            ),
                            const PopupMenuItem(
                              value: 'clear',
                              child: ListTile(
                                dense: true,
                                leading:
                                    Icon(Icons.delete_outline, color: Colors.red),
                                title: Text('Clear Current Page',
                                    style: TextStyle(color: Colors.red)),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),

            // 3. FLOATING COLLANOTE TOOL CAPSULE + CONTEXT POPOVERS
            Positioned(
              top: _dockAtBottom ? null : (64 + _dockOffset.dy),
              bottom: _dockAtBottom ? 66 : null,
              left: 0,
              right: 0,
              child: Center(
                child: Transform.translate(
                  offset: Offset(_dockOffset.dx, 0),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        child: Wrap(
                          alignment: WrapAlignment.center,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 10,
                          runSpacing: 6,
                          children: [
                      GestureDetector(
                        onPanUpdate: (details) {
                          setState(() => _dockOffset += details.delta);
                        },
                        child: _glassPill(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 5),
                          child: SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Padding(
                                  padding: EdgeInsets.only(right: 2),
                                  child: Icon(
                                    Icons.drag_indicator_rounded,
                                    size: 17,
                                    color: Color(0xFF94A3B8),
                                  ),
                                ),
                                _toolButton(
                                  mode: CanvasToolMode.pen,
                                  icon: Icons.edit_rounded,
                                  tooltip: 'Pen',
                                ),
                                _toolButton(
                                  mode: CanvasToolMode.pencil,
                                  icon: Icons.brush_rounded,
                                  tooltip: 'Graphite Pencil',
                                ),
                                _toolButton(
                                  mode: CanvasToolMode.highlighter,
                                  icon: Icons.border_color_rounded,
                                  tooltip: 'Highlighter',
                                ),
                                Tooltip(
                                  message: _autoConvertToFont
                                      ? 'Live Font Mode ON ($_activeFontFamily)'
                                      : 'Live Font Mode (Auto-convert handwriting)',
                                  child: InkWell(
                                    borderRadius: BorderRadius.circular(16),
                                    onTap: () {
                                      setState(() {
                                        if (!_autoConvertToFont) {
                                          _autoConvertToFont = true;
                                          _showToolInspector = true;
                                          if (_toolMode ==
                                                  CanvasToolMode
                                                      .precisionEraser ||
                                              _toolMode ==
                                                  CanvasToolMode.strokeEraser) {
                                            _toolMode = CanvasToolMode.pen;
                                          }
                                        } else {
                                          _showToolInspector =
                                              !_showToolInspector;
                                        }
                                      });
                                      if (_autoConvertToFont) {
                                        HandwritingOcrService.instance
                                            .warmupDigitalInk();
                                      }
                                    },
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 7, vertical: 6),
                                      decoration: BoxDecoration(
                                        gradient: _autoConvertToFont
                                            ? const LinearGradient(
                                                begin: Alignment.topLeft,
                                                end: Alignment.bottomRight,
                                                colors: [
                                                  Color(0xFF3B82F6),
                                                  Color(0xFF7C3AED),
                                                ],
                                              )
                                            : null,
                                        borderRadius: BorderRadius.circular(16),
                                        boxShadow: _autoConvertToFont
                                            ? [
                                                BoxShadow(
                                                  color: const Color(0xFF4F46E5)
                                                      .withValues(alpha: 0.30),
                                                  blurRadius: 6,
                                                  offset: const Offset(0, 2),
                                                ),
                                              ]
                                            : null,
                                      ),
                                      child: Icon(
                                        Icons.text_fields_rounded,
                                        size: 18,
                                        color: _autoConvertToFont
                                            ? Colors.white
                                            : (isDark
                                                ? Colors.white70
                                                : const Color(0xFF334155)),
                                      ),
                                    ),
                                  ),
                                ),
                                Container(
                                  width: 1,
                                  height: 18,
                                  margin:
                                      const EdgeInsets.symmetric(horizontal: 4),
                                  color: isDark
                                      ? Colors.white12
                                      : const Color(0xFFE2E8F0),
                                ),
                                _toolButton(
                                  mode: CanvasToolMode.precisionEraser,
                                  icon: Icons.auto_fix_normal_rounded,
                                  tooltip: 'Precision Eraser',
                                ),
                                _toolButton(
                                  mode: CanvasToolMode.strokeEraser,
                                  icon: Icons.delete_sweep_rounded,
                                  tooltip: 'Whole-Stroke Eraser',
                                ),
                                _toolButton(
                                  mode: CanvasToolMode.lasso,
                                  icon: Icons.gesture_rounded,
                                  tooltip: 'Lasso Select',
                                ),
                                _toolButton(
                                  mode: CanvasToolMode.shape,
                                  icon: Icons.category_rounded,
                                  tooltip: 'Geometric Shapes',
                                ),
                                _toolButton(
                                  mode: CanvasToolMode.textBox,
                                  icon: Icons.title_rounded,
                                  tooltip: 'Text Box',
                                ),
                                _toolButton(
                                  mode: CanvasToolMode.sticker,
                                  icon: Icons.emoji_emotions_outlined,
                                  tooltip: 'Stickers',
                                ),
                                _toolButton(
                                  mode: CanvasToolMode.stickyNote,
                                  icon: Icons.sticky_note_2_outlined,
                                  tooltip: 'Sticky Note',
                                ),
                                _toolButton(
                                  mode: CanvasToolMode.laser,
                                  icon: Icons.flare_rounded,
                                  tooltip: 'Laser Pointer',
                                ),
                                Tooltip(
                                  message: 'Insert Image',
                                  child: InkWell(
                                    borderRadius: BorderRadius.circular(16),
                                    onTap: _insertImageFromDevice,
                                    child: Container(
                                      padding: const EdgeInsets.all(7),
                                      child: Icon(
                                        Icons.add_photo_alternate_outlined,
                                        size: 18,
                                        color: isDark
                                            ? Colors.white70
                                            : const Color(0xFF334155),
                                      ),
                                    ),
                                  ),
                                ),
                                Tooltip(
                                  message: 'Ruler & Protractor',
                                  child: InkWell(
                                    borderRadius: BorderRadius.circular(16),
                                    onTap: () =>
                                        setState(() => _showRuler = !_showRuler),
                                    child: Container(
                                      padding: const EdgeInsets.all(7),
                                      decoration: BoxDecoration(
                                        color: _showRuler
                                            ? const Color(0xFF2563EB)
                                            : Colors.transparent,
                                        borderRadius: BorderRadius.circular(16),
                                      ),
                                      child: Icon(
                                        Icons.straighten_rounded,
                                        size: 18,
                                        color: _showRuler
                                            ? Colors.white
                                            : (isDark
                                                ? Colors.white70
                                                : const Color(0xFF334155)),
                                      ),
                                    ),
                                  ),
                                ),

                              ],
                            ),
                          ),
                        ),
                      ),
                      // Always-visible CollaNote Liquid Glass Color & Thickness Capsule
                      _glassPill(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 4),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            for (int i = 0; i < _quickColors.length; i++)
                              GestureDetector(
                                onTap: () => setState(() {
                                  _selectedColorSlot = i;
                                  if (_toolMode ==
                                          CanvasToolMode.precisionEraser ||
                                      _toolMode ==
                                          CanvasToolMode.strokeEraser) {
                                    _toolMode = CanvasToolMode.pen;
                                  }
                                }),
                                child: Container(
                                  margin: const EdgeInsets.symmetric(
                                      horizontal: 3),
                                  width: 21,
                                  height: 21,
                                  decoration: BoxDecoration(
                                    color: _colorFromHex(_quickColors[i]),
                                    shape: BoxShape.circle,
                                    border: Border.all(
                                      color: _selectedColorSlot == i
                                          ? Colors.white
                                          : Colors.black.withValues(alpha: 0.10),
                                      width: _selectedColorSlot == i ? 2.2 : 1,
                                    ),
                                    boxShadow: _selectedColorSlot == i
                                        ? [
                                            BoxShadow(
                                              color:
                                                  _colorFromHex(_quickColors[i])
                                                      .withValues(alpha: 0.65),
                                              blurRadius: 6,
                                            ),
                                          ]
                                        : null,
                                  ),
                                ),
                              ),
                            Container(
                              width: 1,
                              height: 16,
                              margin: const EdgeInsets.symmetric(horizontal: 6),
                              color: isDark
                                  ? Colors.white12
                                  : const Color(0xFFCBD5E1),
                            ),
                            for (int w = 0; w < _strokePresets.length; w++)
                              GestureDetector(
                                onTap: () =>
                                    setState(() => _selectedWidthSlot = w),
                                child: Container(
                                  margin: const EdgeInsets.symmetric(
                                      horizontal: 2),
                                  width: 22,
                                  height: 22,
                                  decoration: BoxDecoration(
                                    color: _selectedWidthSlot == w
                                        ? const Color(0xFF3B82F6)
                                            .withValues(alpha: 0.16)
                                        : Colors.transparent,
                                    shape: BoxShape.circle,
                                  ),
                                  child: Center(
                                    child: Container(
                                      width: 4.5 + (w * 3.2),
                                      height: 4.5 + (w * 3.2),
                                      decoration: BoxDecoration(
                                        color: fg,
                                        shape: BoxShape.circle,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            const SizedBox(width: 4),
                            InkWell(
                              borderRadius: BorderRadius.circular(12),
                              onTap: () => setState(() =>
                                  _showToolInspector = !_showToolInspector),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 6, vertical: 3),
                                decoration: BoxDecoration(
                                  color: _showToolInspector
                                      ? const Color(0xFF3B82F6)
                                          .withValues(alpha: 0.16)
                                      : Colors.transparent,
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Icon(
                                  _showToolInspector
                                      ? Icons.expand_less_rounded
                                      : Icons.tune_rounded,
                                  size: 16,
                                  color: _showToolInspector
                                      ? const Color(0xFF2563EB)
                                      : fg,
                                ),
                              ),
                            ),
                            if (_autoConvertToFont) ...[
                              const SizedBox(width: 4),
                              InkWell(
                                borderRadius: BorderRadius.circular(12),
                                onTap: () => setState(() =>
                                    _showToolInspector = !_showToolInspector),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 8, vertical: 3),
                                  decoration: BoxDecoration(
                                    gradient: const LinearGradient(
                                      colors: [
                                        Color(0xFF3B82F6),
                                        Color(0xFF7C3AED),
                                      ],
                                    ),
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  child: Text(
                                    _activeFontFamily,
                                    style: TextStyle(
                                      fontFamily: _activeFontFamily,
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w700,
                                      color: Colors.white,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                          ],
                        ),
                      ),

                      // Audio Recorder & Karaoke Playback Bar
                      if (_showAudioBar)
                        Padding(
                          padding: const EdgeInsets.only(top: 6, left: 12, right: 12),
                          child: _glassPill(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 12, vertical: 6),
                            child: SingleChildScrollView(
                              scrollDirection: Axis.horizontal,
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  FilledButton.icon(
                                    style: FilledButton.styleFrom(
                                      backgroundColor: _isRecordingAudio
                                          ? const Color(0xFFDC2626)
                                          : const Color(0xFF2563EB),
                                      visualDensity: VisualDensity.compact,
                                    ),
                                    onPressed: _toggleAudioRecording,
                                    icon: Icon(
                                      _isRecordingAudio
                                          ? Icons.stop_rounded
                                          : Icons.fiber_manual_record_rounded,
                                      size: 16,
                                    ),
                                    label: Text(_isRecordingAudio
                                        ? 'Stop (${_formatMs(_recordingElapsedMs)})'
                                        : 'Record Lecture'),
                                  ),
                                  if (_notebook.audioRecordings.isNotEmpty) ...[
                                    const SizedBox(width: 8),
                                    IconButton(
                                      visualDensity: VisualDensity.compact,
                                      tooltip:
                                          _isPlayingAudio ? 'Pause' : 'Play Latest',
                                      onPressed: _isPlayingAudio
                                          ? _pausePlayback
                                          : () => _playRecording(),
                                      icon: Icon(_isPlayingAudio
                                          ? Icons.pause_circle_filled_rounded
                                          : Icons.play_circle_filled_rounded),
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
                                      onSelected: (v) =>
                                          setState(() => _karaokeSyncMode = v),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ),
                        ),

                      // Shape Picker Bar
                      if (_toolMode == CanvasToolMode.shape)
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: _glassPill(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 10, vertical: 4),
                            child: SingleChildScrollView(
                              scrollDirection: Axis.horizontal,
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  for (final st in CanvasShapeType.values)
                                    Padding(
                                      padding: const EdgeInsets.only(right: 4),
                                      child: ChoiceChip(
                                        visualDensity: VisualDensity.compact,
                                        label: Text(st.label),
                                        selected: _shapeType == st,
                                        onSelected: (_) =>
                                            setState(() => _shapeType = st),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ),

                      // Sticker Picker Bar
                      if (_toolMode == CanvasToolMode.sticker)
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: _glassPill(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 10, vertical: 4),
                            child: SingleChildScrollView(
                              scrollDirection: Axis.horizontal,
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  for (final st in _stickerOptions)
                                    InkWell(
                                      borderRadius: BorderRadius.circular(12),
                                      onTap: () => setState(
                                          () => _selectedSticker = st),
                                      child: Container(
                                        margin: const EdgeInsets.symmetric(
                                            horizontal: 3),
                                        padding: const EdgeInsets.all(5),
                                        decoration: BoxDecoration(
                                          color: _selectedSticker == st
                                              ? const Color(0xFFDBEAFE)
                                              : Colors.transparent,
                                          borderRadius:
                                              BorderRadius.circular(10),
                                        ),
                                        child: Text(st,
                                            style:
                                                const TextStyle(fontSize: 20)),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ),

                      // Lasso Selection Action Bar
                      if (_hasLassoSelection)
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: _glassPill(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 10, vertical: 4),
                            child: SingleChildScrollView(
                              scrollDirection: Axis.horizontal,
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  ActionChip(
                                    visualDensity: VisualDensity.compact,
                                    avatar: const Icon(Icons.palette_outlined,
                                        size: 16),
                                    label: const Text('Recolor'),
                                    onPressed: () => _canvasKey.currentState
                                        ?.recolorSelection(_activeColorHex),
                                  ),
                                  const SizedBox(width: 6),
                                  ActionChip(
                                    visualDensity: VisualDensity.compact,
                                    avatar: const Icon(
                                        Icons.auto_fix_high_rounded,
                                        size: 16),
                                    label: const Text('Beautify'),
                                    onPressed: () {
                                      final count = _canvasKey.currentState
                                              ?.beautifyStrokes(
                                                  onlySelected: true) ??
                                          0;
                                      if (mounted) {
                                        ScaffoldMessenger.of(context)
                                            .showSnackBar(
                                          SnackBar(
                                            behavior: SnackBarBehavior.floating,
                                            content: Text(count > 0
                                                ? 'Beautified $count stroke${count == 1 ? '' : 's'}'
                                                : 'Select pen/pencil strokes to beautify'),
                                          ),
                                        );
                                      }
                                    },
                                  ),
                                  const SizedBox(width: 6),
                                  ActionChip(
                                    visualDensity: VisualDensity.compact,
                                    avatar: const Icon(Icons.text_fields,
                                        size: 16),
                                    label: const Text('OCR → Font'),
                                    onPressed: () async {
                                      final txt = await _canvasKey.currentState
                                          ?.convertSelectionToFont(
                                              _activeFontFamily);
                                      if (mounted &&
                                          (txt == null || txt.isEmpty)) {
                                        ScaffoldMessenger.of(context)
                                            .showSnackBar(
                                          const SnackBar(
                                              content: Text(
                                                  'No handwriting recognized in selection')),
                                        );
                                      }
                                    },
                                  ),
                                  const SizedBox(width: 6),
                                  ActionChip(
                                    visualDensity: VisualDensity.compact,
                                    avatar: const Icon(Icons.copy_rounded,
                                        size: 16),
                                    label: const Text('Duplicate'),
                                    onPressed: () => _canvasKey.currentState
                                        ?.duplicateSelection(),
                                  ),
                                  const SizedBox(width: 6),
                                  ActionChip(
                                    visualDensity: VisualDensity.compact,
                                    avatar: const Icon(Icons.delete_outline,
                                        size: 16, color: Colors.red),
                                    label: const Text('Delete',
                                        style: TextStyle(color: Colors.red)),
                                    onPressed: () => _canvasKey.currentState
                                        ?.deleteSelection(),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),

                      // Expandable Tool Inspector (Extra Colors + Brush + Tilt + Auto-Font)
                      AnimatedSwitcher(
                        duration: const Duration(milliseconds: 220),
                        switchInCurve: Curves.easeOutCubic,
                        switchOutCurve: Curves.easeInCubic,
                        transitionBuilder: (child, anim) => SizeTransition(
                          sizeFactor: anim,
                          axisAlignment: -1.0,
                          child: FadeTransition(opacity: anim, child: child),
                        ),
                        child: _showToolInspector
                            ? Padding(
                                key: const ValueKey('inspector_open'),
                                padding: const EdgeInsets.only(
                                    top: 6, left: 12, right: 12),
                                child: _glassPill(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 14, vertical: 10),
                                  child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    for (final hex in _extraColors)
                                      GestureDetector(
                                        onTap: () {
                                          setState(() {
                                            _quickColors[_selectedColorSlot] =
                                                hex;
                                          });
                                        },
                                        child: Container(
                                          margin: const EdgeInsets.symmetric(
                                              horizontal: 5),
                                          width: 24,
                                          height: 24,
                                          decoration: BoxDecoration(
                                            color: _colorFromHex(hex),
                                            shape: BoxShape.circle,
                                            border: Border.all(
                                                color: Colors.black12),
                                          ),
                                        ),
                                      ),
                                    const SizedBox(width: 6),
                                    IconButton(
                                      visualDensity: VisualDensity.compact,
                                      padding: EdgeInsets.zero,
                                      constraints: const BoxConstraints(
                                          minWidth: 26, minHeight: 26),
                                      tooltip: 'Close Inspector',
                                      onPressed: () => setState(
                                          () => _showToolInspector = false),
                                      icon: const Icon(Icons.close_rounded,
                                          size: 18),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 8),
                                SegmentedButton<PenBrushStyle>(
                                  segments: PenBrushStyle.values
                                      .map((b) => ButtonSegment(
                                            value: b,
                                            label: Text(b.label,
                                                style: const TextStyle(
                                                    fontSize: 11)),
                                          ))
                                      .toList(),
                                  selected: {_brushStyle},
                                  onSelectionChanged: (s) =>
                                      setState(() => _brushStyle = s.first),
                                ),
                                const SizedBox(height: 6),
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Icon(Icons.architecture_rounded,
                                        size: 16),
                                    const SizedBox(width: 6),
                                    Text(
                                      'Tilt: ${_simulatedTiltDegrees.round()}°',
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w600,
                                        fontSize: 12,
                                      ),
                                    ),
                                    SizedBox(
                                      width: 140,
                                      height: 28,
                                      child: Slider(
                                        value: _simulatedTiltDegrees,
                                        min: 15,
                                        max: 90,
                                        onChanged: (v) => setState(
                                            () => _simulatedTiltDegrees = v),
                                      ),
                                    ),
                                  ],
                                ),
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Icon(Icons.layers_clear_rounded,
                                        size: 15, color: Color(0xFF2563EB)),
                                    const SizedBox(width: 5),
                                    const Text(
                                      'Erase Highlighter Only:',
                                      style: TextStyle(
                                        fontWeight: FontWeight.w600,
                                        fontSize: 12,
                                      ),
                                    ),
                                    const SizedBox(width: 4),
                                    Switch.adaptive(
                                      value: _eraseHighlighterOnly,
                                      onChanged: (v) => setState(
                                          () => _eraseHighlighterOnly = v),
                                    ),
                                  ],
                                ),
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Icon(Icons.auto_fix_high_rounded,
                                        size: 16, color: Color(0xFF2563EB)),
                                    const SizedBox(width: 6),
                                    const Text(
                                      'Auto-Convert Font:',
                                      style: TextStyle(
                                        fontWeight: FontWeight.w600,
                                        fontSize: 12,
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    Switch.adaptive(
                                      value: _autoConvertToFont,
                                      onChanged: (v) {
                                        setState(() {
                                          _autoConvertToFont = v;
                                          if (v &&
                                              (_toolMode ==
                                                      CanvasToolMode
                                                          .precisionEraser ||
                                                  _toolMode ==
                                                      CanvasToolMode
                                                          .strokeEraser)) {
                                            _toolMode = CanvasToolMode.pen;
                                          }
                                        });
                                        if (v) {
                                          HandwritingOcrService.instance
                                              .warmupDigitalInk();
                                        }
                                      },
                                    ),
                                  ],
                                ),
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Icon(
                                      Icons.auto_fix_high_rounded,
                                      size: 15,
                                      color: Color(0xFF7C3AED),
                                    ),
                                    const SizedBox(width: 5),
                                    const Text(
                                      'Beautify Ink:',
                                      style: TextStyle(
                                        fontWeight: FontWeight.w600,
                                        fontSize: 12,
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    Switch.adaptive(
                                      value: _beautifyHandwriting,
                                      onChanged: (v) => setState(
                                          () => _beautifyHandwriting = v),
                                    ),
                                    const SizedBox(width: 6),
                                    OutlinedButton(
                                      style: OutlinedButton.styleFrom(
                                        visualDensity: VisualDensity.compact,
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 10, vertical: 4),
                                      ),
                                      onPressed: () {
                                        final count = _canvasKey.currentState
                                                ?.beautifyStrokes() ??
                                            0;
                                        if (mounted) {
                                          ScaffoldMessenger.of(context)
                                              .showSnackBar(
                                            SnackBar(
                                              behavior:
                                                  SnackBarBehavior.floating,
                                              content: Text(count > 0
                                                  ? 'Beautified $count stroke${count == 1 ? '' : 's'} on Page ${_activePageIndex + 1}'
                                                  : 'No pen/pencil strokes to beautify on this page'),
                                            ),
                                          );
                                        }
                                      },
                                      child: const Text(
                                        'Beautify Page',
                                        style: TextStyle(fontSize: 11.5),
                                      ),
                                    ),
                                  ],
                                ),
                                ValueListenableBuilder<bool>(
                                  valueListenable: HandwritingOcrService
                                      .instance.digitalInkReady,
                                  builder: (_, ready, __) => Padding(
                                    padding: const EdgeInsets.only(bottom: 6),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(
                                          ready
                                              ? Icons.check_circle_rounded
                                              : Icons.downloading_rounded,
                                          size: 13,
                                          color: ready
                                              ? const Color(0xFF16A34A)
                                              : const Color(0xFFD97706),
                                        ),
                                        const SizedBox(width: 5),
                                        Text(
                                          ready
                                              ? 'Digital Ink Engine Ready'
                                              : 'Downloading Handwriting Model...',
                                          style: TextStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.w500,
                                            color: ready
                                                ? const Color(0xFF15803D)
                                                : const Color(0xFFB45309),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                                SingleChildScrollView(
                                  scrollDirection: Axis.horizontal,
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      for (final opt in _fontOptions)
                                        Padding(
                                          padding:
                                              const EdgeInsets.only(right: 8),
                                          child: InkWell(
                                            borderRadius:
                                                BorderRadius.circular(14),
                                            onTap: () => setState(() {
                                              _activeFontFamily = opt.$1;
                                            }),
                                            child: AnimatedContainer(
                                              duration: const Duration(
                                                  milliseconds: 160),
                                              curve: Curves.easeOutCubic,
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                      horizontal: 11,
                                                      vertical: 6),
                                              decoration: BoxDecoration(
                                                borderRadius:
                                                    BorderRadius.circular(14),
                                                color: _activeFontFamily ==
                                                        opt.$1
                                                    ? const Color(0xFF3B82F6)
                                                        .withValues(
                                                            alpha: isDark
                                                                ? 0.24
                                                                : 0.12)
                                                    : (isDark
                                                        ? Colors.white
                                                            .withValues(
                                                                alpha: 0.06)
                                                        : Colors.black
                                                            .withValues(
                                                                alpha: 0.04)),
                                                border: Border.all(
                                                  color: _activeFontFamily ==
                                                          opt.$1
                                                      ? const Color(0xFF3B82F6)
                                                      : Colors.transparent,
                                                  width: 1.4,
                                                ),
                                              ),
                                              child: Column(
                                                mainAxisSize: MainAxisSize.min,
                                                children: [
                                                  Text(
                                                    'Aa',
                                                    style: TextStyle(
                                                      fontFamily: opt.$1,
                                                      fontSize: 16,
                                                      fontWeight:
                                                          FontWeight.w700,
                                                      color:
                                                          _activeFontFamily ==
                                                                  opt.$1
                                                              ? const Color(
                                                                  0xFF3B82F6)
                                                              : fg,
                                                    ),
                                                  ),
                                                  Text(
                                                    opt.$2,
                                                    style: TextStyle(
                                                      fontSize: 10.5,
                                                      fontWeight:
                                                          FontWeight.w600,
                                                      color: isDark
                                                          ? Colors.white70
                                                          : const Color(
                                                              0xFF475569),
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        )
                            : const SizedBox.shrink(
                                key: ValueKey('inspector_closed'),
                              ),
                      ),
                    ],
                  ),
                ),
              ),
            ),

            // 4. BOTTOM-LEFT PAGE PILL
            Positioned(
              bottom: 14,
              left: 14,
              child: _glassPill(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_notebook.pages.length > 1)
                      InkWell(
                        onTap: _activePageIndex > 0
                            ? () => setState(() => _activePageIndex--)
                            : null,
                        borderRadius: BorderRadius.circular(12),
                        child: Padding(
                          padding: const EdgeInsets.all(2),
                          child: Icon(
                            Icons.chevron_left_rounded,
                            size: 18,
                            color: _activePageIndex > 0
                                ? fg
                                : fg.withValues(alpha: 0.3),
                          ),
                        ),
                      ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: Text(
                        'Page ${_activePageIndex + 1} / ${_notebook.pages.length}',
                        style: TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: 12.5,
                          color: fg,
                        ),
                      ),
                    ),
                    if (_notebook.pages.length > 1)
                      InkWell(
                        onTap: _activePageIndex < _notebook.pages.length - 1
                            ? () => setState(() => _activePageIndex++)
                            : null,
                        borderRadius: BorderRadius.circular(12),
                        child: Padding(
                          padding: const EdgeInsets.all(2),
                          child: Icon(
                            Icons.chevron_right_rounded,
                            size: 18,
                            color: _activePageIndex < _notebook.pages.length - 1
                                ? fg
                                : fg.withValues(alpha: 0.3),
                          ),
                        ),
                      ),
                    const SizedBox(width: 4),
                    InkWell(
                      onTap: _addPage,
                      borderRadius: BorderRadius.circular(12),
                      child: const Padding(
                        padding: EdgeInsets.all(2),
                        child: Icon(Icons.add_circle_outline_rounded,
                            size: 18, color: Color(0xFF2563EB)),
                      ),
                    ),
                  ],
                ),
              ),
            ),

            // 5. BOTTOM-RIGHT ZOOM PILL
            Positioned(
              bottom: 14,
              right: 14,
              child: GestureDetector(
                onTap: () => _canvasKey.currentState?.resetZoom(),
                child: _glassPill(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  child: Text(
                    '${((_canvasKey.currentState?.zoom ?? 1.0) * 100).round()}%',
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      fontSize: 12.5,
                      color: fg,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
        ),
      ),
    );
  }

  Widget _buildDualPageReferencePane() {
    final refIndex = _activePageIndex > 0 ? _activePageIndex - 1 : 1;
    final refPage = _notebook.pages[refIndex];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 8, 6),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Reference: Page ${refIndex + 1}',
                style: const TextStyle(
                  fontWeight: FontWeight.w700,
                  fontSize: 13,
                ),
              ),
              IconButton(
                visualDensity: VisualDensity.compact,
                tooltip: 'Close Dual-Page View',
                onPressed: () => setState(() => _dualPageSplit = false),
                icon: const Icon(Icons.close_rounded, size: 18),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.all(12),
            children: [
              if (refPage.textBlocks.isEmpty &&
                  refPage.stickyNotes.isEmpty &&
                  refPage.strokes.isEmpty)
                const Padding(
                  padding: EdgeInsets.only(top: 32),
                  child: Center(
                    child: Text(
                      'Reference page is blank',
                      style: TextStyle(color: Colors.grey),
                    ),
                  ),
                ),
              for (final block in refPage.textBlocks)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Text(
                    block.text,
                    style: TextStyle(
                      fontFamily: block.fontFamily,
                      fontSize: 15,
                    ),
                  ),
                ),
              for (final sticky in refPage.stickyNotes)
                Container(
                  margin: const EdgeInsets.only(bottom: 10),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: _colorFromHex(sticky.colorHex),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    sticky.text,
                    style: const TextStyle(
                      fontFamily: 'PatrickHand',
                      fontSize: 15,
                      color: Color(0xFF1E293B),
                    ),
                  ),
                ),
              if (refPage.strokes.isNotEmpty)
                Text(
                  '${refPage.strokes.length} handwritten stroke${refPage.strokes.length == 1 ? '' : 's'} on Page ${refIndex + 1}',
                  style: const TextStyle(fontSize: 12, color: Colors.grey),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _topIconButton({
    required String tooltip,
    required IconData icon,
    required double iconSize,
    required VoidCallback? onPressed,
    Color? color,
  }) {
    return IconButton(
      style: IconButton.styleFrom(
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        minimumSize: const Size(30, 32),
        padding: const EdgeInsets.all(4),
      ),
      tooltip: tooltip,
      onPressed: onPressed,
      icon: Icon(icon, size: iconSize, color: color),
    );
  }

  Widget _toolButton({
    required CanvasToolMode mode,
    required IconData icon,
    required String tooltip,
  }) {
    final isSelected = _toolMode == mode;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Tooltip(
      message: tooltip,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => setState(() {
          if (isSelected &&
              (mode == CanvasToolMode.pen ||
                  mode == CanvasToolMode.pencil ||
                  mode == CanvasToolMode.highlighter ||
                  mode == CanvasToolMode.shape)) {
            _showToolInspector = !_showToolInspector;
          } else {
            _toolMode = mode;
            if (mode != CanvasToolMode.pen &&
                mode != CanvasToolMode.pencil &&
                mode != CanvasToolMode.highlighter &&
                mode != CanvasToolMode.shape) {
              _showToolInspector = false;
            }
          }
        }),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          padding: const EdgeInsets.all(7),
          decoration: BoxDecoration(
            gradient: isSelected
                ? const LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [Color(0xFF3B82F6), Color(0xFF7C3AED)],
                  )
                : null,
            borderRadius: BorderRadius.circular(16),
            boxShadow: isSelected
                ? [
                    BoxShadow(
                      color: const Color(0xFF4F46E5).withValues(alpha: 0.30),
                      blurRadius: 6,
                      offset: const Offset(0, 2),
                    ),
                  ]
                : null,
          ),
          child: Icon(
            icon,
            size: 18,
            color: isSelected
                ? Colors.white
                : (isDark ? Colors.white70 : const Color(0xFF334155)),
          ),
        ),
      ),
    );
  }
}
