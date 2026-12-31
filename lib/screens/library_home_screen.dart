import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../l10n/app_strings.dart';
import '../models/notebook_models.dart';
import '../motion/inkwell_motion.dart';
import '../persistence/notebook_repository.dart';
import '../services/cnote_package_service.dart';
import '../services/native_media_service.dart';
import '../services/notebook_search_service.dart';
import '../theme/inkwell_theme.dart';
import '../widgets/inkwell_cover_art.dart';
import '../widgets/inkwell_paper_picker.dart';
import 'flashcards_screen.dart';
import 'workspace_screen.dart';

enum _LibraryNavSection {
  allNotes,
  recent,
  favorites,
  studyDecks,
  trash,
  folder,
}

class LibraryHomeScreen extends StatefulWidget {
  final AppSettings settings;
  final ValueChanged<AppSettings> onSettingsChanged;

  const LibraryHomeScreen({
    super.key,
    required this.settings,
    required this.onSettingsChanged,
  });

  @override
  State<LibraryHomeScreen> createState() => _LibraryHomeScreenState();
}

class _LibraryHomeScreenState extends State<LibraryHomeScreen> {
  final NotebookRepository _repo = NotebookRepository.instance;
  final TextEditingController _searchCtrl = TextEditingController();

  _LibraryNavSection _section = _LibraryNavSection.allNotes;
  String? _selectedFolderId;
  bool _sidebarCollapsed = false;
  bool _foldersExpanded = true;
  bool _isGridView = true;
  bool _isLoading = true;
  bool _hasCompletedInitialMount = false;
  bool _multiSelectMode = false;
  final Set<String> _selectedNotebookIds = {};

  List<Map<String, dynamic>> _notebooks = [];
  List<NoteFolder> _folders = [];
  List<Map<String, dynamic>> _studyDecks = [];
  Map<String, int> _storageStats = {};
  String _searchQuery = '';
  String _sortMode = 'edited'; // 'edited', 'created', 'name', 'manual'

  AppStrings get _s => AppStrings(widget.settings.languageCode);

  @override
  void initState() {
    super.initState();
    _refreshLibrary();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _refreshLibrary() async {
    final results = await Future.wait([
      _repo.listNotebooks(includeTrashed: true),
      _repo.listFolders(),
      _repo.listFlashcardDecks(),
      _repo.estimateStorageStats(),
    ]);
    if (!mounted) return;
    final all = (results[0] as List<Map<String, dynamic>>)
        .map((m) => Map<String, dynamic>.from(m))
        .toList();
    setState(() {
      _notebooks = all;
      _folders = results[1] as List<NoteFolder>;
      _studyDecks = results[2] as List<Map<String, dynamic>>;
      _storageStats = results[3] as Map<String, int>;
      _isLoading = false;
    });
    if (!_hasCompletedInitialMount) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _hasCompletedInitialMount = true;
      });
    }
  }

  Future<void> _optimisticFavoriteToggle(String id) async {
    final idx = _notebooks.indexWhere((e) => e['id'] == id);
    if (idx == -1) return;
    final prev = (_notebooks[idx]['is_favorite'] as int? ?? 0) == 1;
    setState(() => _notebooks[idx]['is_favorite'] = prev ? 0 : 1);
    try {
      await _repo.setNotebookFavorite(id, !prev);
    } catch (e) {
      if (mounted) {
        final current = _notebooks.indexWhere((row) => row['id'] == id);
        if (current != -1) {
          setState(() => _notebooks[current]['is_favorite'] = prev ? 1 : 0);
        }
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to update favorite: $e')),
        );
      }
    }
  }

  Future<void> _optimisticTrashToggle(String id, bool trashed) async {
    final idx = _notebooks.indexWhere((e) => e['id'] == id);
    if (idx == -1) return;
    final prevVal = _notebooks[idx]['is_trashed'];
    setState(() => _notebooks[idx]['is_trashed'] = trashed ? 1 : 0);
    try {
      await _repo.setNotebookTrashed(id, trashed);
    } catch (e) {
      if (mounted) {
        final current = _notebooks.indexWhere((row) => row['id'] == id);
        if (current != -1) {
          setState(() => _notebooks[current]['is_trashed'] = prevVal);
        }
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to update trash state: $e')),
        );
      }
    }
  }

  List<Map<String, dynamic>> get _visibleNotebooks {
    Iterable<Map<String, dynamic>> list = _notebooks;
    if (_section == _LibraryNavSection.trash) {
      list = list.where((n) => (n['is_trashed'] as int? ?? 0) == 1);
    } else {
      list = list.where((n) => (n['is_trashed'] as int? ?? 0) == 0);
      if (_section == _LibraryNavSection.favorites) {
        list = list.where((n) => (n['is_favorite'] as int? ?? 0) == 1);
      } else if (_section == _LibraryNavSection.folder &&
          _selectedFolderId != null) {
        list = list.where((n) => n['folder_id'] == _selectedFolderId);
      }
    }

    if (_searchQuery.trim().isNotEmpty) {
      final q = _searchQuery.trim().toLowerCase();
      list = list.where(
        (n) => (n['title'] as String? ?? '').toLowerCase().contains(q),
      );
    }

    final result = list.toList();
    if (_section == _LibraryNavSection.recent || _sortMode == 'edited') {
      result.sort(
        (a, b) => (b['modification_date'] as String? ?? '').compareTo(
          a['modification_date'] as String? ?? '',
        ),
      );
    } else if (_sortMode == 'created') {
      result.sort(
        (a, b) => (b['creation_date'] as String? ?? '').compareTo(
          a['creation_date'] as String? ?? '',
        ),
      );
    } else if (_sortMode == 'name') {
      result.sort(
        (a, b) => (a['title'] as String? ?? '').toLowerCase().compareTo(
          (b['title'] as String? ?? '').toLowerCase(),
        ),
      );
    } else if (_sortMode == 'manual') {
      result.sort(
        (a, b) => ((a['sort_order'] as num?)?.toInt() ?? 0).compareTo(
          (b['sort_order'] as num?)?.toInt() ?? 0,
        ),
      );
    }
    return result;
  }

  String get _sectionTitle {
    switch (_section) {
      case _LibraryNavSection.allNotes:
        return 'All Notes';
      case _LibraryNavSection.recent:
        return 'Recent';
      case _LibraryNavSection.favorites:
        return 'Favorites';
      case _LibraryNavSection.studyDecks:
        return 'Study Decks';
      case _LibraryNavSection.trash:
        return _s.trash;
      case _LibraryNavSection.folder:
        final folder = _folders.cast<NoteFolder?>().firstWhere(
          (f) => f?.id == _selectedFolderId,
          orElse: () => null,
        );
        return folder?.name ?? _s.folders;
    }
  }

  NotebookCoverPattern _parsePattern(String? raw) {
    return NotebookCoverPattern.values.firstWhere(
      (e) => e.name == raw,
      orElse: () => NotebookCoverPattern.gradient,
    );
  }

  String _relativeMeta(Map<String, dynamic> row) {
    final pages = (row['page_count'] as num?)?.toInt() ?? 1;
    final locked = (row['passcode'] as String?)?.isNotEmpty == true;
    final mod = DateTime.tryParse(row['modification_date'] as String? ?? '');
    String timeLabel = 'Just now';
    if (mod != null) {
      final diff = DateTime.now().difference(mod);
      if (diff.inMinutes < 1) {
        timeLabel = 'Just now';
      } else if (diff.inMinutes < 60) {
        timeLabel = '${diff.inMinutes}m ago';
      } else if (diff.inHours < 24) {
        timeLabel = '${diff.inHours}h ago';
      } else {
        timeLabel = '${diff.inDays}d ago';
      }
    }
    return '$pages page${pages == 1 ? '' : 's'} · $timeLabel${locked ? ' · Locked' : ''}';
  }

  Future<void> _pushWorkspace(Notebook nb) async {
    final prefs = InkwellMotionPrefs.of(context);
    await Navigator.push(
      context,
      PageRouteBuilder(
        transitionDuration: prefs.duration(InkwellDurations.slow),
        reverseTransitionDuration: prefs.duration(
          InkwellDurations.slowExit,
          isExit: true,
        ),
        pageBuilder: (_, __, ___) => NotebookWorkspaceScreen(
          notebook: nb,
          settings: widget.settings,
          onNotebookUpdated: _refreshLibrary,
          onSettingsChanged: widget.onSettingsChanged,
        ),
        transitionsBuilder: (_, animation, __, child) {
          final curved = CurvedAnimation(
            parent: animation,
            curve: prefs.curve(InkwellCurves.emphasized),
            reverseCurve: prefs.curve(InkwellCurves.accelerate),
          );
          return FadeTransition(opacity: curved, child: child);
        },
      ),
    );
    await _refreshLibrary();
  }

  Future<void> _openNotebookRow(Map<String, dynamic> row) async {
    final id = row['id'] as String;
    if (_multiSelectMode) {
      setState(() {
        if (_selectedNotebookIds.contains(id)) {
          _selectedNotebookIds.remove(id);
        } else {
          _selectedNotebookIds.add(id);
        }
      });
      return;
    }

    if ((row['is_trashed'] as int? ?? 0) == 1) {
      await _repo.setNotebookTrashed(id, false);
      await _refreshLibrary();
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(
          SnackBar(
            duration: const Duration(seconds: 2),
            content: Text('Restored "${row['title']}"'),
          ),
        );
      return;
    }

    final passcode = row['passcode'] as String?;
    if (passcode != null && passcode.isNotEmpty) {
      final ok = await _promptPasscodeCheck(passcode);
      if (!ok) return;
    }

    final loaded = await _repo.loadNotebook(id);
    if (loaded == null || !mounted) return;
    ScaffoldMessenger.of(context).clearSnackBars();
    await _pushWorkspace(loaded);
  }

  Future<bool> _promptPasscodeCheck(String expected) async {
    final ctrl = TextEditingController();
    final entered = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Locked Notebook'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          obscureText: true,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(
            labelText: 'Enter Passcode',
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
            child: const Text('Unlock'),
          ),
        ],
      ),
    );
    if (entered == null) return false;
    if (entered != expected) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('Incorrect passcode')));
      }
      return false;
    }
    return true;
  }

  Future<void> _createQuickNote({
    String? title,
    PaperStyle? style,
    String? bgHex,
    String? coverColor,
    NotebookCoverPattern coverPattern = NotebookCoverPattern.gradient,
    String pageSize = 'A4',
    bool isLandscape = false,
    List<CanvasImageItem>? starterImages,
  }) async {
    final now = DateTime.now();
    final nb = Notebook(
      id: 'nb_${now.microsecondsSinceEpoch}',
      title:
          title ??
          'Quick Note ${now.hour}:${now.minute.toString().padLeft(2, '0')}',
      creationDate: now,
      modificationDate: now,
      folderId: _section == _LibraryNavSection.folder
          ? _selectedFolderId
          : null,
      coverColorHex: coverColor ?? widget.settings.accentColorHex,
      coverPattern: coverPattern.name,
      pageSize: pageSize,
      isLandscape: isLandscape,
      pages: [
        NotePage(
          id: 'page_${now.microsecondsSinceEpoch}',
          pageIndex: 0,
          paperConfig: PaperConfig(
            style: style ?? widget.settings.quickNotePaperStyle,
            spacing: 28.0,
            lineColorHex: '#D7CFC2',
            backgroundColorHex: bgHex ?? widget.settings.quickNoteBgHex,
          ),
          strokes: [],
          images: starterImages,
        ),
      ],
    );
    await _repo.saveNotebook(nb);
    await _refreshLibrary();
    if (!mounted) return;
    await _pushWorkspace(nb);
  }

  /// 2-Step Inkwell New Notebook Modal:
  /// Step 1: Cover (12 covers with pattern + title input + color chips)
  /// Step 2: Paper (16 templates with live preview, tone, page size, orientation)
  Future<void> _newNotebookDialog() async {
    final ctrl = TextEditingController(text: 'Study Notebook');
    int step = 0;
    InkwellCoverOption chosenCover = inkwellCoverPresets.first;
    PaperStyle style = widget.settings.quickNotePaperStyle;
    String bgHex = widget.settings.quickNoteBgHex;
    String pageSize = 'A4';
    bool isLandscape = false;

    final created = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialog) {
          final tokens = InkwellColors.of(ctx);
          return AlertDialog(
            title: Row(
              children: [
                Text(
                  step == 0 ? 'New Notebook · Cover' : 'New Notebook · Paper',
                  style: const TextStyle(
                    fontFamily: 'PlayfairDisplay',
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const Spacer(),
                Text(
                  'Step ${step + 1} of 2',
                  style: TextStyle(fontSize: 12, color: tokens.textMuted),
                ),
              ],
            ),
            content: SizedBox(
              width: 520,
              child: SingleChildScrollView(
                child: step == 0
                    ? Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          TextField(
                            controller: ctrl,
                            autofocus: true,
                            decoration: const InputDecoration(
                              labelText: 'Notebook Title',
                              border: OutlineInputBorder(),
                            ),
                            onChanged: (_) => setDialog(() {}),
                          ),
                          const SizedBox(height: 16),
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              SizedBox(
                                width: 112,
                                height: 150,
                                child: InkwellCoverThumbnail(
                                  title: ctrl.text.trim().isEmpty
                                      ? 'Study Notebook'
                                      : ctrl.text.trim(),
                                  coverColor: colorFromHex(chosenCover.hex),
                                  pattern: chosenCover.pattern,
                                  elevated: true,
                                ),
                              ),
                              const SizedBox(width: 16),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      '12 Inkwell Covers',
                                      style: TextStyle(
                                        fontWeight: FontWeight.w600,
                                        fontSize: 13,
                                        color: tokens.textPrimary,
                                      ),
                                    ),
                                    const SizedBox(height: 8),
                                    Wrap(
                                      spacing: 8,
                                      runSpacing: 8,
                                      children: [
                                        for (final preset
                                            in inkwellCoverPresets)
                                          Tooltip(
                                            message:
                                                '${preset.label} (${preset.pattern.label})',
                                            child: GestureDetector(
                                              onTap: () => setDialog(
                                                () => chosenCover = preset,
                                              ),
                                              child: Container(
                                                width: 44,
                                                height: 54,
                                                decoration: BoxDecoration(
                                                  color: colorFromHex(
                                                    preset.hex,
                                                  ),
                                                  borderRadius:
                                                      BorderRadius.circular(8),
                                                  border: Border.all(
                                                    color: chosenCover == preset
                                                        ? tokens.accent
                                                        : tokens.border,
                                                    width: chosenCover == preset
                                                        ? 2.5
                                                        : 1,
                                                  ),
                                                ),
                                                child: Icon(
                                                  preset.pattern ==
                                                          NotebookCoverPattern
                                                              .waves
                                                      ? Icons.waves_rounded
                                                      : preset.pattern ==
                                                            NotebookCoverPattern
                                                                .dots
                                                      ? Icons.blur_on_rounded
                                                      : preset.pattern ==
                                                            NotebookCoverPattern
                                                                .grain
                                                      ? Icons.grain_rounded
                                                      : Icons.book_outlined,
                                                  size: 16,
                                                  color: Colors.white
                                                      .withValues(alpha: 0.9),
                                                ),
                                              ),
                                            ),
                                          ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ],
                      )
                    : Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          InkwellPaperPicker(
                            selectedStyle: style,
                            selectedBgHex: bgHex,
                            compact: true,
                            onStyleChanged: (s) => setDialog(() => style = s),
                            onToneChanged: (t) =>
                                setDialog(() => bgHex = t.backgroundHex),
                          ),
                          const SizedBox(height: 14),
                          Text(
                            'Page Size & Orientation',
                            style: TextStyle(
                              fontWeight: FontWeight.w600,
                              fontSize: 13,
                              color: tokens.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              for (final sz in [
                                'A4',
                                'Letter',
                                'A5',
                                'Square',
                                'Infinite',
                              ])
                                ChoiceChip(
                                  label: Text(sz),
                                  selected: pageSize == sz,
                                  onSelected: (_) =>
                                      setDialog(() => pageSize = sz),
                                ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            title: const Text('Landscape Orientation'),
                            value: isLandscape,
                            onChanged: (v) => setDialog(() => isLandscape = v),
                          ),
                        ],
                      ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () {
                  if (step == 1) {
                    setDialog(() => step = 0);
                  } else {
                    Navigator.pop(ctx, false);
                  }
                },
                child: Text(step == 1 ? 'Back' : 'Cancel'),
              ),
              FilledButton(
                onPressed: () {
                  if (step == 0) {
                    setDialog(() => step = 1);
                  } else {
                    Navigator.pop(ctx, true);
                  }
                },
                child: Text(step == 0 ? 'Next: Paper →' : 'Create Notebook'),
              ),
            ],
          );
        },
      ),
    );

    if (created == true) {
      await _createQuickNote(
        title: ctrl.text.trim().isEmpty
            ? 'Untitled Notebook'
            : ctrl.text.trim(),
        style: style,
        bgHex: bgHex,
        coverColor: chosenCover.hex,
        coverPattern: chosenCover.pattern,
        pageSize: pageSize,
        isLandscape: isLandscape,
      );
    }
  }

  Future<void> _importPdfOrCnote() async {
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['pdf', 'cnote', 'zip'],
      );
      if (result == null || result.files.single.path == null) return;
      final filePath = result.files.single.path!;

      if (filePath.toLowerCase().endsWith('.pdf')) {
        if (!Platform.isAndroid) return;
        final now = DateTime.now();
        final nbId = 'nb_${now.microsecondsSinceEpoch}';
        final images = await NativeMediaService.instance.renderPdfToImages(
          filePath,
          nbId,
        );
        if (images.isEmpty) return;
        final name = filePath.split(Platform.pathSeparator).last;
        final nb = Notebook(
          id: nbId,
          title: name.replaceAll(RegExp(r'\.pdf$', caseSensitive: false), ''),
          creationDate: now,
          modificationDate: now,
          folderId: _section == _LibraryNavSection.folder
              ? _selectedFolderId
              : null,
          coverColorHex: '#3D5AFE',
          coverPattern: 'solid',
          pages: [
            for (int i = 0; i < images.length; i++)
              NotePage(
                id: 'pdf_${now.microsecondsSinceEpoch}_$i',
                pageIndex: i,
                paperConfig: const PaperConfig(
                  style: PaperStyle.blank,
                  backgroundColorHex: '#F1F3F5',
                ),
                strokes: [],
                backgroundImagePath: images[i],
              ),
          ],
        );
        await _repo.saveNotebook(nb);
        await _refreshLibrary();
        if (!mounted) return;
        await _pushWorkspace(nb);
      } else {
        final imported = await CnotePackageService.instance.importFromFile(
          File(filePath),
        );
        await _repo.saveNotebook(imported);
        await NotebookSearchService.instance.indexNotebook(imported);
        await _refreshLibrary();
        if (!mounted) return;
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Imported "${imported.title}"')));
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Import error: $e')));
    }
  }

  Future<void> _importImageNotebook() async {
    try {
      final result = await FilePicker.platform.pickFiles(type: FileType.image);
      if (result == null || result.files.single.path == null) return;
      final path = result.files.single.path!;
      final name = path.split(Platform.pathSeparator).last;
      final item = CanvasImageItem(
        id: 'img_${DateTime.now().microsecondsSinceEpoch}',
        filePath: path,
        x: 60,
        y: 80,
        width: 340,
        height: 260,
      );
      await _createQuickNote(
        title: name.replaceAll(RegExp(r'\.[^.]+$'), ''),
        style: PaperStyle.blank,
        bgHex: '#FFFFFF',
        starterImages: [item],
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Image import error: $e')));
    }
  }

  Future<void> _createFolderDialog({List<String>? assignNotebookIds}) async {
    final ctrl = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          assignNotebookIds == null ? 'New Folder' : 'Group in Folder',
        ),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: 'Folder name',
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
            child: const Text('Create'),
          ),
        ],
      ),
    );
    if (name != null && name.isNotEmpty) {
      final folder = NoteFolder(
        id: 'fld_${DateTime.now().microsecondsSinceEpoch}',
        name: name,
        colorHex: widget.settings.accentColorHex,
        createdAt: DateTime.now(),
      );
      await _repo.saveFolder(folder);
      if (assignNotebookIds != null) {
        for (final nbId in assignNotebookIds) {
          await _repo.moveNotebookToFolder(nbId, folder.id);
        }
      }
      await _refreshLibrary();
    }
  }

  Future<void> _renameFolderDialog(NoteFolder folder) async {
    final ctrl = TextEditingController(text: folder.name);
    final next = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Rename Folder'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(border: OutlineInputBorder()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (next != null && next.isNotEmpty && next != folder.name) {
      folder.name = next;
      await _repo.saveFolder(folder);
      await _refreshLibrary();
    }
  }

  Future<void> _moveToFolderDialog(List<String> notebookIds) async {
    final choice = await showDialog<String?>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Move to Folder'),
        content: SizedBox(
          width: 320,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.folder_off_outlined),
                title: const Text('No Folder (Root)'),
                onTap: () => Navigator.pop(ctx, '__ROOT__'),
              ),
              for (final f in _folders)
                ListTile(
                  leading: Icon(
                    Icons.folder_rounded,
                    color: colorFromHex(f.colorHex),
                  ),
                  title: Text(f.name),
                  onTap: () => Navigator.pop(ctx, f.id),
                ),
              const Divider(),
              ListTile(
                leading: const Icon(Icons.create_new_folder_outlined),
                title: const Text('Create New Folder…'),
                onTap: () => Navigator.pop(ctx, '__NEW__'),
              ),
            ],
          ),
        ),
      ),
    );
    if (choice == null) return;
    if (choice == '__NEW__') {
      await _createFolderDialog(assignNotebookIds: notebookIds);
      return;
    }
    final targetFolder = choice == '__ROOT__' ? null : choice;
    for (final id in notebookIds) {
      await _repo.moveNotebookToFolder(id, targetFolder);
    }
    setState(() {
      _multiSelectMode = false;
      _selectedNotebookIds.clear();
    });
    await _refreshLibrary();
  }

  Future<void> _handleCardAction(String id, String action) async {
    if (action == 'open') {
      final row = _notebooks.firstWhere((e) => e['id'] == id);
      await _openNotebookRow(row);
    } else if (action == 'rename') {
      final nb = await _repo.loadNotebook(id);
      if (nb == null || !mounted) return;
      final ctrl = TextEditingController(text: nb.title);
      final name = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Rename Notebook'),
          content: TextField(
            controller: ctrl,
            autofocus: true,
            decoration: const InputDecoration(border: OutlineInputBorder()),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
              child: const Text('Rename'),
            ),
          ],
        ),
      );
      if (name != null && name.isNotEmpty) {
        nb.title = name;
        nb.modificationDate = DateTime.now();
        await _repo.saveNotebook(nb);
        await _refreshLibrary();
      }
    } else if (action == 'duplicate') {
      final orig = await _repo.loadNotebook(id);
      if (orig == null) return;
      final now = DateTime.now();
      final dup = Notebook(
        id: 'nb_${now.microsecondsSinceEpoch}',
        title: '${orig.title} (Copy)',
        creationDate: now,
        modificationDate: now,
        folderId: orig.folderId,
        coverColorHex: orig.coverColorHex,
        coverPattern: orig.coverPattern,
        pageSize: orig.pageSize,
        isLandscape: orig.isLandscape,
        pages: [
          for (int i = 0; i < orig.pages.length; i++)
            NotePage(
              id: 'page_${now.microsecondsSinceEpoch}_$i',
              pageIndex: i,
              paperConfig: orig.pages[i].paperConfig,
              strokes: orig.pages[i].strokes
                  .map((s) => s.cloneWithNewId('${s.id}_dup_$i'))
                  .toList(),
              textBlocks: orig.pages[i].textBlocks
                  .map((b) => b.cloneWithNewId('${b.id}_dup_$i'))
                  .toList(),
              stickers: orig.pages[i].stickers
                  .map((st) => st.cloneWithNewId('${st.id}_dup_$i'))
                  .toList(),
              stickyNotes: orig.pages[i].stickyNotes
                  .map((n) => n.cloneWithNewId('${n.id}_dup_$i'))
                  .toList(),
              images: orig.pages[i].images
                  .map((im) => im.cloneWithNewId('${im.id}_dup_$i'))
                  .toList(),
              backgroundImagePath: orig.pages[i].backgroundImagePath,
              searchableText: orig.pages[i].searchableText,
            ),
        ],
      );
      await _repo.saveNotebook(dup);
      await _refreshLibrary();
    } else if (action == 'move') {
      await _moveToFolderDialog([id]);
    } else if (action == 'favorite') {
      await _optimisticFavoriteToggle(id);
    } else if (action == 'export') {
      final nb = await _repo.loadNotebook(id);
      if (nb == null || !mounted) return;
      await CnotePackageService.instance.exportAndShare(nb);
    } else if (action == 'trash') {
      await _optimisticTrashToggle(id, true);
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(
          SnackBar(
            duration: const Duration(seconds: 3),
            content: const Text('Moved notebook to Trash'),
            action: SnackBarAction(
              label: 'UNDO',
              onPressed: () => _optimisticTrashToggle(id, false),
            ),
          ),
        );
    } else if (action == 'restore') {
      await _optimisticTrashToggle(id, false);
    } else if (action == 'delete') {
      await _repo.deleteNotebook(id);
      await _refreshLibrary();
    }
  }

  void _openSettingsSheet() {
    final local = AppSettings(
      darkMode: widget.settings.darkMode,
      accentColorHex: widget.settings.accentColorHex,
      languageCode: widget.settings.languageCode,
      quickNotePaperStyle: widget.settings.quickNotePaperStyle,
      quickNoteBgHex: widget.settings.quickNoteBgHex,
      pencilOnlyMode: widget.settings.pencilOnlyMode,
      doubleTapEraser: widget.settings.doubleTapEraser,
      stabilizerStrength: widget.settings.stabilizerStrength,
      leftHanded: widget.settings.leftHanded,
      palmRejectionLevel: widget.settings.palmRejectionLevel,
      horizontalPaging: widget.settings.horizontalPaging,
      writingSoundEnabled: widget.settings.writingSoundEnabled,
      writingSoundVolume: widget.settings.writingSoundVolume,
      favoritePenIds: List<String>.from(widget.settings.favoritePenIds),
      recentColorHexes: List<String>.from(widget.settings.recentColorHexes),
      studyStreakDays: widget.settings.studyStreakDays,
      lastStudyDateIso: widget.settings.lastStudyDateIso,
    );

    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) {
          final tokens = InkwellColors.of(ctx);
          final dbKb = ((_storageStats['dbBytes'] ?? 0) / 1024.0)
              .toStringAsFixed(1);
          return DraggableScrollableSheet(
            expand: false,
            initialChildSize: 0.78,
            maxChildSize: 0.94,
            builder: (_, scrollCtrl) => ListView(
              controller: scrollCtrl,
              padding: const EdgeInsets.fromLTRB(22, 6, 22, 32),
              children: [
                Text(
                  'Inkwell Settings',
                  style: TextStyle(
                    fontFamily: 'PlayfairDisplay',
                    fontSize: 22,
                    fontWeight: FontWeight.w600,
                    color: tokens.textPrimary,
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  'APPEARANCE',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.8,
                    color: tokens.textMuted,
                  ),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Dark Mode'),
                  secondary: const Icon(Icons.dark_mode_outlined),
                  value: local.darkMode,
                  onChanged: (v) {
                    setSheet(() => local.darkMode = v);
                    widget.onSettingsChanged(local);
                  },
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  children: [
                    for (final preset in inkwellInkPresets)
                      GestureDetector(
                        onTap: () {
                          setSheet(() => local.accentColorHex = preset.hex);
                          widget.onSettingsChanged(local);
                        },
                        child: Container(
                          width: 30,
                          height: 30,
                          decoration: BoxDecoration(
                            color: preset.color,
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: local.accentColorHex == preset.hex
                                  ? tokens.textPrimary
                                  : Colors.transparent,
                              width: 2.5,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 18),
                Text(
                  'WRITING & STYLUS',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.8,
                    color: tokens.textMuted,
                  ),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Pencil Only Drawing'),
                  subtitle: const Text(
                    'Ignore finger ink; use touch to scroll & zoom',
                  ),
                  value: local.pencilOnlyMode,
                  onChanged: (v) {
                    setSheet(() => local.pencilOnlyMode = v);
                    widget.onSettingsChanged(local);
                  },
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Stylus Double-Tap Eraser'),
                  value: local.doubleTapEraser,
                  onChanged: (v) {
                    setSheet(() => local.doubleTapEraser = v);
                    widget.onSettingsChanged(local);
                  },
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Left-Handed Toolbar Alignment'),
                  value: local.leftHanded,
                  onChanged: (v) {
                    setSheet(() => local.leftHanded = v);
                    widget.onSettingsChanged(local);
                  },
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    children: [
                      const Text('Default Stabilizer'),
                      Expanded(
                        child: Slider(
                          value: local.stabilizerStrength,
                          min: 0.0,
                          max: 1.0,
                          onChanged: (v) {
                            setSheet(() => local.stabilizerStrength = v);
                            widget.onSettingsChanged(local);
                          },
                        ),
                      ),
                      Text('${(local.stabilizerStrength * 100).round()}%'),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                Text(
                  'PAGES & SOUNDS',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.8,
                    color: tokens.textMuted,
                  ),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Horizontal Page Flipping'),
                  value: local.horizontalPaging,
                  onChanged: (v) {
                    setSheet(() => local.horizontalPaging = v);
                    widget.onSettingsChanged(local);
                  },
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Paper & Pen Audio Feedback'),
                  value: local.writingSoundEnabled,
                  onChanged: (v) {
                    setSheet(() => local.writingSoundEnabled = v);
                    widget.onSettingsChanged(local);
                  },
                ),
                const SizedBox(height: 10),
                InkwellPaperPicker(
                  selectedStyle: local.quickNotePaperStyle,
                  selectedBgHex: local.quickNoteBgHex,
                  compact: true,
                  onStyleChanged: (s) {
                    setSheet(() => local.quickNotePaperStyle = s);
                    widget.onSettingsChanged(local);
                  },
                  onToneChanged: (t) {
                    setSheet(() => local.quickNoteBgHex = t.backgroundHex);
                    widget.onSettingsChanged(local);
                  },
                ),
                const SizedBox(height: 18),
                Text(
                  'STORAGE & ABOUT',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.8,
                    color: tokens.textMuted,
                  ),
                ),
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: tokens.bgSunken,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: tokens.border),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Local Workspace · $dbKb KB SQLite + Vector Cache',
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '${_storageStats['notebooks'] ?? 0} notebooks · ${_storageStats['pages'] ?? 0} pages · ${_storageStats['strokes'] ?? 0} ink strokes',
                        style: TextStyle(fontSize: 12, color: tokens.textMuted),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Inkwell Study Studio · .cnote & OCR Offline Engine',
                        style: TextStyle(fontSize: 12, color: tokens.textMuted),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildSidebar(InkwellColors tokens) {
    final width = _sidebarCollapsed ? 72.0 : 260.0;
    final dbBytes = _storageStats['dbBytes'] ?? 0;
    final usedRatio = (dbBytes / (64 * 1024 * 1024)).clamp(0.03, 1.0);
    final usedMb = (dbBytes / (1024 * 1024)).toStringAsFixed(2);

    Widget navItem({
      required IconData icon,
      required String label,
      required bool selected,
      required VoidCallback onTap,
      Color? tint,
    }) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
        child: Tooltip(
          message: _sidebarCollapsed ? label : '',
          child: Material(
            color: selected ? tokens.accentSoft : Colors.transparent,
            borderRadius: BorderRadius.circular(12),
            child: InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: onTap,
              child: SizedBox(
                height: 44,
                child: Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: _sidebarCollapsed ? 0 : 12,
                  ),
                  child: Row(
                    mainAxisAlignment: _sidebarCollapsed
                        ? MainAxisAlignment.center
                        : MainAxisAlignment.start,
                    children: [
                      Icon(
                        icon,
                        size: 20,
                        color: selected
                            ? tokens.accent
                            : (tint ?? tokens.textMuted),
                      ),
                      if (!_sidebarCollapsed) ...[
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: selected
                                  ? FontWeight.w600
                                  : FontWeight.w500,
                              color: selected
                                  ? tokens.accent
                                  : tokens.textPrimary,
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
        ),
      );
    }

    return RepaintBoundary(
      child: Container(
        width: width,
        decoration: BoxDecoration(
          color: tokens.bgSurface,
          border: Border(right: BorderSide(color: tokens.border)),
        ),
        child: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Brand + Collapse button
              Padding(
                padding: EdgeInsets.fromLTRB(
                  _sidebarCollapsed ? 8 : 16,
                  14,
                  8,
                  10,
                ),
                child: Row(
                  children: [
                    if (!_sidebarCollapsed)
                      Container(
                        width: 34,
                        height: 34,
                        decoration: BoxDecoration(
                          color: tokens.accentSoft,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Icon(
                          Icons.draw_rounded,
                          size: 20,
                          color: tokens.accent,
                        ),
                      ),
                    if (!_sidebarCollapsed) ...[
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'Inkwell',
                          style: TextStyle(
                            fontFamily: 'PlayfairDisplay',
                            fontWeight: FontWeight.w600,
                            fontSize: 20,
                            color: tokens.textPrimary,
                          ),
                        ),
                      ),
                    ],
                    IconButton(
                      tooltip: _sidebarCollapsed
                          ? 'Expand sidebar'
                          : 'Collapse sidebar',
                      onPressed: () => setState(
                        () => _sidebarCollapsed = !_sidebarCollapsed,
                      ),
                      icon: Icon(
                        _sidebarCollapsed
                            ? Icons.chevron_right_rounded
                            : Icons.chevron_left_rounded,
                        size: 20,
                        color: tokens.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
              if (!_sidebarCollapsed) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
                  child: TextField(
                    controller: _searchCtrl,
                    onChanged: (v) => setState(() => _searchQuery = v),
                    style: const TextStyle(fontSize: 13.5),
                    decoration: InputDecoration(
                      hintText: 'Search notebooks…',
                      prefixIcon: const Icon(Icons.search_rounded, size: 18),
                      filled: true,
                      fillColor: tokens.bgSunken,
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(vertical: 10),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: BorderSide(color: tokens.border),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: BorderSide(color: tokens.border),
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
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
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.auto_fix_high_rounded,
                          size: 13,
                          color: tokens.textMuted,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            'On-device OCR ready',
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11,
                              color: tokens.textMuted,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
              navItem(
                icon: Icons.library_books_outlined,
                label: 'All Notes',
                selected: _section == _LibraryNavSection.allNotes,
                onTap: () =>
                    setState(() => _section = _LibraryNavSection.allNotes),
              ),
              navItem(
                icon: Icons.schedule_rounded,
                label: 'Recent',
                selected: _section == _LibraryNavSection.recent,
                onTap: () =>
                    setState(() => _section = _LibraryNavSection.recent),
              ),
              navItem(
                icon: Icons.star_outline_rounded,
                label: 'Favorites',
                selected: _section == _LibraryNavSection.favorites,
                onTap: () =>
                    setState(() => _section = _LibraryNavSection.favorites),
              ),
              navItem(
                icon: Icons.style_outlined,
                label: 'Study Decks',
                selected: _section == _LibraryNavSection.studyDecks,
                onTap: () =>
                    setState(() => _section = _LibraryNavSection.studyDecks),
              ),
              navItem(
                icon: Icons.delete_outline_rounded,
                label: _s.trash,
                selected: _section == _LibraryNavSection.trash,
                onTap: () =>
                    setState(() => _section = _LibraryNavSection.trash),
              ),
              if (!_sidebarCollapsed) ...[
                const SizedBox(height: 10),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: InkWell(
                    onTap: () =>
                        setState(() => _foldersExpanded = !_foldersExpanded),
                    child: Row(
                      children: [
                        Text(
                          'FOLDERS',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.7,
                            color: tokens.textMuted,
                          ),
                        ),
                        const Spacer(),
                        Icon(
                          _foldersExpanded
                              ? Icons.expand_less_rounded
                              : Icons.expand_more_rounded,
                          size: 16,
                          color: tokens.textMuted,
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 4),
              ],
              Expanded(
                child: _foldersExpanded
                    ? ListView(
                        padding: EdgeInsets.zero,
                        children: [
                          for (final f in _folders)
                            DragTarget<String>(
                              onWillAcceptWithDetails: (_) => true,
                              onAcceptWithDetails: (d) async {
                                await _repo.moveNotebookToFolder(d.data, f.id);
                                await _refreshLibrary();
                              },
                              builder: (ctx, cand, _) {
                                final sel =
                                    _section == _LibraryNavSection.folder &&
                                    _selectedFolderId == f.id;
                                final dropHighlight = cand.isNotEmpty;
                                return Container(
                                  margin: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 2,
                                  ),
                                  decoration: BoxDecoration(
                                    color: dropHighlight
                                        ? tokens.accentSoft
                                        : (sel
                                              ? tokens.accentSoft
                                              : Colors.transparent),
                                    borderRadius: BorderRadius.circular(10),
                                    border: dropHighlight
                                        ? Border.all(color: tokens.accent)
                                        : null,
                                  ),
                                  child: InkWell(
                                    borderRadius: BorderRadius.circular(10),
                                    onTap: () => setState(() {
                                      _section = _LibraryNavSection.folder;
                                      _selectedFolderId = f.id;
                                    }),
                                    onLongPress: _sidebarCollapsed
                                        ? null
                                        : () => _renameFolderDialog(f),
                                    child: SizedBox(
                                      height: 42,
                                      child: Padding(
                                        padding: EdgeInsets.symmetric(
                                          horizontal: _sidebarCollapsed
                                              ? 0
                                              : 12,
                                        ),
                                        child: Row(
                                          mainAxisAlignment: _sidebarCollapsed
                                              ? MainAxisAlignment.center
                                              : MainAxisAlignment.start,
                                          children: [
                                            Icon(
                                              Icons.folder_rounded,
                                              size: 18,
                                              color: colorFromHex(f.colorHex),
                                            ),
                                            if (!_sidebarCollapsed) ...[
                                              const SizedBox(width: 10),
                                              Expanded(
                                                child: Text(
                                                  f.name,
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: TextStyle(
                                                    fontSize: 13.5,
                                                    fontWeight: sel
                                                        ? FontWeight.w600
                                                        : FontWeight.w400,
                                                    color: tokens.textPrimary,
                                                  ),
                                                ),
                                              ),
                                              IconButton(
                                                tooltip: 'Rename folder',
                                                iconSize: 15,
                                                padding: EdgeInsets.zero,
                                                constraints:
                                                    const BoxConstraints(
                                                      minWidth: 28,
                                                      minHeight: 28,
                                                    ),
                                                onPressed: () =>
                                                    _renameFolderDialog(f),
                                                icon: Icon(
                                                  Icons.edit_outlined,
                                                  color: tokens.textMuted,
                                                ),
                                              ),
                                            ],
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                );
                              },
                            ),
                          if (!_sidebarCollapsed)
                            Padding(
                              padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
                              child: TextButton.icon(
                                onPressed: () => _createFolderDialog(),
                                style: TextButton.styleFrom(
                                  alignment: Alignment.centerLeft,
                                  minimumSize: const Size.fromHeight(40),
                                ),
                                icon: const Icon(Icons.add_rounded, size: 18),
                                label: const Text('New folder'),
                              ),
                            ),
                        ],
                      )
                    : const SizedBox.shrink(),
              ),
              if (!_sidebarCollapsed)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 6, 16, 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            'Storage',
                            style: TextStyle(
                              fontSize: 11.5,
                              color: tokens.textMuted,
                            ),
                          ),
                          Text(
                            '$usedMb MB local',
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                              color: tokens.textPrimary,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(999),
                        child: LinearProgressIndicator(
                          value: usedRatio,
                          minHeight: 6,
                          backgroundColor: tokens.bgSunken,
                          valueColor: AlwaysStoppedAnimation(tokens.accent),
                        ),
                      ),
                    ],
                  ),
                ),
              Divider(height: 1, color: tokens.border),
              navItem(
                icon: Icons.settings_outlined,
                label: _s.settings,
                selected: false,
                onTap: _openSettingsSheet,
              ),
              const SizedBox(height: 6),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(InkwellColors tokens, bool isCompactPhone) {
    return Container(
      height: 64,
      padding: const EdgeInsets.symmetric(horizontal: 20),
      decoration: BoxDecoration(
        color: tokens.bgApp,
        border: Border(bottom: BorderSide(color: tokens.border)),
      ),
      child: Row(
        children: [
          if (isCompactPhone)
            Builder(
              builder: (ctx) => IconButton(
                tooltip: 'Open sidebar',
                onPressed: () => Scaffold.of(ctx).openDrawer(),
                icon: const Icon(Icons.menu_rounded),
              ),
            ),
          Expanded(
            child: Text(
              _multiSelectMode
                  ? '${_selectedNotebookIds.length} selected'
                  : _sectionTitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontFamily: 'PlayfairDisplay',
                fontWeight: FontWeight.w600,
                fontSize: 22,
                color: tokens.textPrimary,
              ),
            ),
          ),
          if (_multiSelectMode) ...[
            TextButton(
              onPressed: () => setState(() {
                _multiSelectMode = false;
                _selectedNotebookIds.clear();
              }),
              child: const Text('Cancel'),
            ),
          ] else if (_section != _LibraryNavSection.studyDecks) ...[
            if (!isCompactPhone)
              SegmentedButton<bool>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(
                    value: true,
                    icon: Icon(Icons.grid_view_rounded, size: 18),
                    tooltip: 'Grid view',
                  ),
                  ButtonSegment(
                    value: false,
                    icon: Icon(Icons.view_list_rounded, size: 18),
                    tooltip: 'List view',
                  ),
                ],
                selected: {_isGridView},
                onSelectionChanged: (v) =>
                    setState(() => _isGridView = v.first),
              ),
            const SizedBox(width: 10),
            PopupMenuButton<String>(
              tooltip: 'Sort notebooks',
              onSelected: (v) => setState(() => _sortMode = v),
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'edited', child: Text('Sort: Edited')),
                PopupMenuItem(value: 'created', child: Text('Sort: Created')),
                PopupMenuItem(value: 'name', child: Text('Sort: Name A–Z')),
                PopupMenuItem(value: 'manual', child: Text('Sort: Manual')),
              ],
              child: Container(
                height: 40,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                decoration: BoxDecoration(
                  color: tokens.bgSurface,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: tokens.border),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.sort_rounded, size: 16, color: tokens.textMuted),
                    if (!isCompactPhone) const SizedBox(width: 6),
                    if (!isCompactPhone)
                      Text(
                        _sortMode[0].toUpperCase() + _sortMode.substring(1),
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                          color: tokens.textPrimary,
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 10),
            PopupMenuButton<String>(
              onSelected: (v) {
                switch (v) {
                  case 'notebook':
                    _newNotebookDialog();
                    break;
                  case 'quick':
                    _createQuickNote();
                    break;
                  case 'pdf':
                    _importPdfOrCnote();
                    break;
                  case 'image':
                    _importImageNotebook();
                    break;
                  case 'folder':
                    _createFolderDialog();
                    break;
                }
              },
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'notebook', child: Text('New notebook…')),
                PopupMenuItem(value: 'quick', child: Text('Quick note')),
                PopupMenuItem(value: 'pdf', child: Text('Import PDF / .cnote')),
                PopupMenuItem(value: 'image', child: Text('Import image')),
                PopupMenuItem(value: 'folder', child: Text('New folder')),
              ],
              child: Container(
                height: 44,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                decoration: BoxDecoration(
                  color: tokens.accent,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.add_rounded, color: Colors.white, size: 18),
                    SizedBox(width: 6),
                    Text(
                      'New',
                      style: TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w600,
                        fontSize: 14,
                      ),
                    ),
                    SizedBox(width: 4),
                    Icon(
                      Icons.arrow_drop_down_rounded,
                      color: Colors.white,
                      size: 18,
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildStudyDecksView(InkwellColors tokens) {
    if (_studyDecks.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              EmptyDeskIllustration(
                accentColor: tokens.accent,
                borderColor: tokens.border,
                surfaceColor: tokens.bgSurface,
              ),
              const SizedBox(height: 16),
              Text(
                'No study decks yet',
                style: TextStyle(
                  fontFamily: 'PlayfairDisplay',
                  fontSize: 20,
                  fontWeight: FontWeight.w600,
                  color: tokens.textPrimary,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                'Lasso handwritten notes inside any notebook and tap "Make Flashcard".',
                textAlign: TextAlign.center,
                style: TextStyle(color: tokens.textMuted),
              ),
            ],
          ),
        ),
      );
    }

    return GridView.builder(
      padding: const EdgeInsets.all(24),
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 310,
        childAspectRatio: 1.55,
        crossAxisSpacing: 20,
        mainAxisSpacing: 20,
      ),
      itemCount: _studyDecks.length,
      itemBuilder: (_, idx) {
        final deck = _studyDecks[idx];
        final nbId = deck['notebook_id'] as String;
        final title = deck['title'] as String? ?? 'Deck';
        final count = (deck['card_count'] as num?)?.toInt() ?? 0;
        final due = (deck['due_count'] as num?)?.toInt() ?? 0;
        final masteredRatio = count > 0
            ? ((count - due) / count).clamp(0.0, 1.0)
            : 0.0;

        return Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: tokens.bgSurface,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: tokens.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  SizedBox(
                    width: 42,
                    height: 42,
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        CircularProgressIndicator(
                          value: masteredRatio,
                          strokeWidth: 4.5,
                          backgroundColor: tokens.bgSunken,
                          valueColor: AlwaysStoppedAnimation(tokens.success),
                        ),
                        Text(
                          '${(masteredRatio * 100).round()}%',
                          style: const TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontFamily: 'PlayfairDisplay',
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                            color: tokens.textPrimary,
                          ),
                        ),
                        Text(
                          '$count cards · $due due today',
                          style: TextStyle(
                            fontSize: 12.5,
                            color: tokens.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const Spacer(),
              FilledButton.icon(
                onPressed: () async {
                  final nb = await _repo.loadNotebook(nbId);
                  if (nb == null || !mounted) return;
                  await Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => FlashcardsScreen(
                        notebook: nb,
                        settings: widget.settings,
                        onSettingsChanged: widget.onSettingsChanged,
                        onSave: () async {
                          await _repo.saveFlashcards(nb.id, nb.flashcards);
                          await _refreshLibrary();
                        },
                      ),
                    ),
                  );
                  await _refreshLibrary();
                },
                style: FilledButton.styleFrom(
                  backgroundColor: tokens.accent,
                  minimumSize: const Size.fromHeight(42),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                icon: const Icon(Icons.play_arrow_rounded, size: 18),
                label: Text(due > 0 ? 'Study Now ($due)' : 'Review All'),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildContentBody(InkwellColors tokens) {
    if (_isLoading) {
      return GridView.builder(
        padding: const EdgeInsets.all(24),
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 205,
          childAspectRatio: 0.65,
          crossAxisSpacing: 24,
          mainAxisSpacing: 24,
        ),
        itemCount: 6,
        itemBuilder: (_, __) => Container(
          decoration: BoxDecoration(
            color: tokens.bgSunken,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: tokens.border),
          ),
        ),
      );
    }

    if (_section == _LibraryNavSection.studyDecks) {
      return _buildStudyDecksView(tokens);
    }

    final items = _visibleNotebooks;
    if (items.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              EmptyDeskIllustration(
                accentColor: tokens.accent,
                borderColor: tokens.border,
                surfaceColor: tokens.bgSurface,
              ),
              const SizedBox(height: 16),
              Text(
                _section == _LibraryNavSection.trash
                    ? 'Trash is clear'
                    : 'Your desk is clear',
                style: TextStyle(
                  fontFamily: 'PlayfairDisplay',
                  fontSize: 22,
                  fontWeight: FontWeight.w600,
                  color: tokens.textPrimary,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                _section == _LibraryNavSection.trash
                    ? 'Deleted notebooks rest here for recovery.'
                    : 'Start a fresh notebook or annotate a PDF document.',
                style: TextStyle(color: tokens.textMuted),
              ),
              if (_section != _LibraryNavSection.trash) ...[
                const SizedBox(height: 18),
                Wrap(
                  spacing: 12,
                  children: [
                    FilledButton.icon(
                      onPressed: _newNotebookDialog,
                      style: FilledButton.styleFrom(
                        backgroundColor: tokens.accent,
                        minimumSize: const Size(150, 44),
                      ),
                      icon: const Icon(Icons.add_rounded, size: 18),
                      label: const Text('New notebook'),
                    ),
                    OutlinedButton.icon(
                      onPressed: _importPdfOrCnote,
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(140, 44),
                      ),
                      icon: const Icon(Icons.picture_as_pdf_outlined, size: 18),
                      label: const Text('Import PDF'),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      );
    }

    return Column(
      children: [
        if (_section == _LibraryNavSection.trash)
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 10, 24, 0),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Tap any notebook to restore it',
                  style: TextStyle(fontSize: 12.5, color: tokens.textMuted),
                ),
                TextButton.icon(
                  onPressed: () async {
                    for (final n in items) {
                      await _repo.deleteNotebook(n['id'] as String);
                    }
                    await _refreshLibrary();
                  },
                  icon: Icon(
                    Icons.delete_forever_outlined,
                    color: tokens.danger,
                  ),
                  label: Text(
                    'Empty Trash',
                    style: TextStyle(color: tokens.danger),
                  ),
                ),
              ],
            ),
          ),
        Expanded(
          child: _isGridView
              ? GridView.builder(
                  padding: const EdgeInsets.fromLTRB(24, 20, 24, 100),
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 205,
                    childAspectRatio: 0.64,
                    crossAxisSpacing: 24,
                    mainAxisSpacing: 24,
                  ),
                  itemCount: items.length,
                  itemBuilder: (_, idx) {
                    final row = items[idx];
                    final id = row['id'] as String;
                    final title = row['title'] as String? ?? 'Untitled';
                    final locked =
                        (row['passcode'] as String?)?.isNotEmpty == true;
                    final isFav = (row['is_favorite'] as int? ?? 0) == 1;
                    final coverColor = colorFromHex(
                      row['cover_color_hex'] as String? ?? '#3D5AFE',
                    );
                    final pattern = _parsePattern(
                      row['cover_pattern'] as String?,
                    );
                    final isTrashed = _section == _LibraryNavSection.trash;

                    final card = InkwellStaggerEntrance(
                      index: idx,
                      animate: !_hasCompletedInitialMount,
                      child: InkwellCoverCard(
                        title: title,
                        coverColor: coverColor,
                        pattern: pattern,
                        locked: locked,
                        isFavorite: isFav,
                        isSelected: _selectedNotebookIds.contains(id),
                        selectionMode: _multiSelectMode,
                        isTrashed: isTrashed,
                        heroTag: 'nb_cover_$id',
                        metaText: _relativeMeta(row),
                        onPrefetchIntent: () => _repo.prefetchNotebook(id),
                        onTap: () => _openNotebookRow(row),
                        onLongPress: () {
                          setState(() {
                            _multiSelectMode = true;
                            _selectedNotebookIds.add(id);
                          });
                        },
                        onToggleFavorite: () => _optimisticFavoriteToggle(id),
                        onMenuAction: (action) => _handleCardAction(id, action),
                      ),
                    );

                    if (isTrashed || _multiSelectMode) return card;

                    return DragTarget<String>(
                      onWillAcceptWithDetails: (d) => d.data != id,
                      onAcceptWithDetails: (d) async {
                        await _createFolderDialog(
                          assignNotebookIds: [d.data, id],
                        );
                      },
                      builder: (ctx, cand, _) {
                        return AnimatedScale(
                          duration: InkwellDurations.micro,
                          curve: InkwellCurves.standard,
                          scale: cand.isNotEmpty ? 1.04 : 1.0,
                          child: LongPressDraggable<String>(
                            data: id,
                            feedback: Material(
                              color: Colors.transparent,
                              child: SizedBox(
                                width: 132,
                                height: 176,
                                child: Opacity(
                                  opacity: 0.85,
                                  child: InkwellCoverThumbnail(
                                    title: title,
                                    coverColor: coverColor,
                                    pattern: pattern,
                                    elevated: true,
                                  ),
                                ),
                              ),
                            ),
                            child: card,
                          ),
                        );
                      },
                    );
                  },
                )
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(20, 14, 20, 100),
                  itemCount: items.length,
                  separatorBuilder: (_, __) => Divider(color: tokens.border),
                  itemBuilder: (_, idx) {
                    final row = items[idx];
                    final id = row['id'] as String;
                    final title = row['title'] as String? ?? 'Untitled';
                    final isFav = (row['is_favorite'] as int? ?? 0) == 1;
                    final coverColor = colorFromHex(
                      row['cover_color_hex'] as String? ?? '#3D5AFE',
                    );
                    return ListTile(
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      leading: Container(
                        width: 42,
                        height: 54,
                        decoration: BoxDecoration(
                          color: coverColor,
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                      title: Text(
                        title,
                        style: TextStyle(
                          fontFamily: 'PlayfairDisplay',
                          fontWeight: FontWeight.w600,
                          color: tokens.textPrimary,
                        ),
                      ),
                      subtitle: Text(_relativeMeta(row)),
                      trailing: _section == _LibraryNavSection.trash
                          ? Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  tooltip: 'Restore notebook',
                                  onPressed: () =>
                                      _handleCardAction(id, 'restore'),
                                  icon: Icon(
                                    Icons.restore_from_trash_rounded,
                                    color: tokens.accent,
                                  ),
                                ),
                                IconButton(
                                  tooltip: 'Delete forever',
                                  onPressed: () =>
                                      _handleCardAction(id, 'delete'),
                                  icon: Icon(
                                    Icons.delete_forever_rounded,
                                    color: tokens.danger,
                                  ),
                                ),
                              ],
                            )
                          : Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  tooltip: isFav
                                      ? 'Remove favorite'
                                      : 'Add favorite',
                                  onPressed: () async {
                                    await _repo.setNotebookFavorite(id, !isFav);
                                    await _refreshLibrary();
                                  },
                                  icon: Icon(
                                    isFav
                                        ? Icons.star_rounded
                                        : Icons.star_border_rounded,
                                    color: isFav
                                        ? const Color(0xFFF5B83D)
                                        : tokens.textMuted,
                                  ),
                                ),
                                IconButton(
                                  tooltip: 'Move to Trash',
                                  onPressed: () =>
                                      _handleCardAction(id, 'trash'),
                                  icon: Icon(
                                    Icons.delete_outline_rounded,
                                    color: tokens.textMuted,
                                  ),
                                ),
                              ],
                            ),
                      onTap: () => _openNotebookRow(row),
                    );
                  },
                ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = InkwellColors.of(context);
    final screenWidth = MediaQuery.sizeOf(context).width;
    final isWide = screenWidth >= 720;

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyN, control: true):
            _newNotebookDialog,
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          backgroundColor: tokens.bgApp,
          drawer: isWide ? null : Drawer(child: _buildSidebar(tokens)),
          body: Row(
            children: [
              if (isWide) _buildSidebar(tokens),
              Expanded(
                child: SafeArea(
                  child: Column(
                    children: [
                      _buildHeader(tokens, !isWide),
                      Expanded(child: _buildContentBody(tokens)),
                    ],
                  ),
                ),
              ),
            ],
          ),
          bottomSheet: _multiSelectMode && _selectedNotebookIds.isNotEmpty
              ? Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 20,
                    vertical: 12,
                  ),
                  decoration: BoxDecoration(
                    color: tokens.bgSurface,
                    border: Border(top: BorderSide(color: tokens.border)),
                    boxShadow: const [
                      BoxShadow(
                        color: Color(0x16000000),
                        blurRadius: 20,
                        offset: Offset(0, -4),
                      ),
                    ],
                  ),
                  child: SafeArea(
                    child: Row(
                      children: [
                        Text(
                          '${_selectedNotebookIds.length} selected',
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        const Spacer(),
                        OutlinedButton.icon(
                          onPressed: () => _moveToFolderDialog(
                            _selectedNotebookIds.toList(),
                          ),
                          icon: const Icon(
                            Icons.drive_file_move_outlined,
                            size: 18,
                          ),
                          label: const Text('Move'),
                        ),
                        const SizedBox(width: 8),
                        OutlinedButton.icon(
                          onPressed: () async {
                            final id = _selectedNotebookIds.first;
                            await _handleCardAction(id, 'export');
                          },
                          icon: const Icon(Icons.ios_share_rounded, size: 18),
                          label: const Text('Export'),
                        ),
                        const SizedBox(width: 8),
                        FilledButton.icon(
                          style: FilledButton.styleFrom(
                            backgroundColor: tokens.danger,
                          ),
                          onPressed: () async {
                            for (final id in _selectedNotebookIds) {
                              await _repo.setNotebookTrashed(id, true);
                            }
                            setState(() {
                              _multiSelectMode = false;
                              _selectedNotebookIds.clear();
                            });
                            await _refreshLibrary();
                          },
                          icon: const Icon(Icons.delete_outline, size: 18),
                          label: const Text('Delete'),
                        ),
                      ],
                    ),
                  ),
                )
              : null,
        ),
      ),
    );
  }
}
