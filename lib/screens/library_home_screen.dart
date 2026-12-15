import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../l10n/app_strings.dart';
import '../models/notebook_models.dart';
import '../persistence/notebook_repository.dart';
import '../services/cnote_package_service.dart';
import '../services/native_media_service.dart';
import '../services/notebook_search_service.dart';
import 'workspace_screen.dart';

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

  int _navIndex = 0; // 0: Recent, 1: Folders, 2: Templates, 3: Trash
  String? _selectedFolderId;
  bool _isLoading = true;
  bool _multiSelectMode = false;
  final Set<String> _selectedNotebookIds = {};

  List<Map<String, dynamic>> _notebooks = [];
  List<NoteFolder> _folders = [];
  String _searchQuery = '';

  AppStrings get _s => AppStrings(widget.settings.languageCode);

  @override
  void initState() {
    super.initState();
    _refreshLibrary();
  }

  Future<void> _refreshLibrary() async {
    final all = await _repo.listNotebooks(includeTrashed: true);
    final folders = await _repo.listFolders();
    if (!mounted) return;
    setState(() {
      _notebooks = all;
      _folders = folders;
      _isLoading = false;
    });
  }

  List<Map<String, dynamic>> get _visibleNotebooks {
    Iterable<Map<String, dynamic>> list = _notebooks;
    if (_navIndex == 3) {
      list = list.where((n) => (n['is_trashed'] as int? ?? 0) == 1);
    } else {
      list = list.where((n) => (n['is_trashed'] as int? ?? 0) == 0);
      if (_navIndex == 1 && _selectedFolderId != null) {
        list = list.where((n) => n['folder_id'] == _selectedFolderId);
      }
    }
    if (_searchQuery.trim().isNotEmpty) {
      final q = _searchQuery.trim().toLowerCase();
      list = list.where(
          (n) => (n['title'] as String? ?? '').toLowerCase().contains(q));
    }
    return list.toList();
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
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Restored "${row['title']}"')),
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
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => NotebookWorkspaceScreen(
          notebook: loaded,
          settings: widget.settings,
          onNotebookUpdated: _refreshLibrary,
        ),
      ),
    );
    _refreshLibrary();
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
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Incorrect passcode')),
        );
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
    List<TextNoteBlock>? starterBlocks,
    List<FlashcardItem>? starterCards,
  }) async {
    final now = DateTime.now();
    final nb = Notebook(
      id: 'nb_${now.microsecondsSinceEpoch}',
      title: title ?? 'Quick Note ${now.hour}:${now.minute.toString().padLeft(2, '0')}',
      creationDate: now,
      modificationDate: now,
      folderId: _navIndex == 1 ? _selectedFolderId : null,
      coverColorHex: coverColor ?? widget.settings.accentColorHex,
      pages: [
        NotePage(
          id: 'page_${now.microsecondsSinceEpoch}',
          pageIndex: 0,
          paperConfig: PaperConfig(
            style: style ?? widget.settings.quickNotePaperStyle,
            spacing: 28.0,
            backgroundColorHex: bgHex ?? widget.settings.quickNoteBgHex,
          ),
          strokes: [],
          textBlocks: starterBlocks,
        ),
      ],
      flashcards: starterCards,
    );
    await _repo.saveNotebook(nb);
    await _refreshLibrary();
    if (!mounted) return;
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => NotebookWorkspaceScreen(
          notebook: nb,
          settings: widget.settings,
          onNotebookUpdated: _refreshLibrary,
        ),
      ),
    );
    _refreshLibrary();
  }

  Future<void> _newNotebookDialog() async {
    final ctrl = TextEditingController(text: 'Study Notebook');
    PaperStyle style = widget.settings.quickNotePaperStyle;
    String bgHex = widget.settings.quickNoteBgHex;
    String coverHex = widget.settings.accentColorHex;

    final created = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialog) => AlertDialog(
          title: Text(_s.newNotebook),
          content: SingleChildScrollView(
            child: Column(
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
                ),
                const SizedBox(height: 14),
                const Text('Paper Style',
                    style: TextStyle(fontWeight: FontWeight.w600)),
                const SizedBox(height: 6),
                SegmentedButton<PaperStyle>(
                  segments: PaperStyle.values
                      .map((s) => ButtonSegment(value: s, label: Text(s.label)))
                      .toList(),
                  selected: {style},
                  onSelectionChanged: (s) => setDialog(() => style = s.first),
                ),
                const SizedBox(height: 14),
                const Text('Cover Color',
                    style: TextStyle(fontWeight: FontWeight.w600)),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final hex in [
                      '#2563EB',
                      '#4F46E5',
                      '#059669',
                      '#E11D48',
                      '#D97706',
                      '#7C3AED',
                    ])
                      GestureDetector(
                        onTap: () => setDialog(() => coverHex = hex),
                        child: Container(
                          width: 28,
                          height: 28,
                          decoration: BoxDecoration(
                            color: _colorFromHex(hex),
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: coverHex == hex
                                  ? Colors.black
                                  : Colors.transparent,
                              width: 2.5,
                            ),
                          ),
                        ),
                      ),
                  ],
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
              child: const Text('Create'),
            ),
          ],
        ),
      ),
    );
    if (created == true) {
      await _createQuickNote(
        title: ctrl.text.trim().isEmpty ? 'Untitled Notebook' : ctrl.text.trim(),
        style: style,
        bgHex: bgHex,
        coverColor: coverHex,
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
        final images =
            await NativeMediaService.instance.renderPdfToImages(filePath, nbId);
        if (images.isEmpty) return;
        final name = filePath.split(Platform.pathSeparator).last;
        final nb = Notebook(
          id: nbId,
          title: name.replaceAll(RegExp(r'\.pdf$', caseSensitive: false), ''),
          creationDate: now,
          modificationDate: now,
          folderId: _navIndex == 1 ? _selectedFolderId : null,
          pages: [
            for (int i = 0; i < images.length; i++)
              NotePage(
                id: 'pdf_${now.microsecondsSinceEpoch}_$i',
                pageIndex: i,
                paperConfig: const PaperConfig(
                  style: PaperStyle.blank,
                  backgroundColorHex: '#F1F5F9',
                ),
                strokes: [],
                backgroundImagePath: images[i],
              ),
          ],
        );
        await _repo.saveNotebook(nb);
        await _refreshLibrary();
        if (!mounted) return;
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => NotebookWorkspaceScreen(
              notebook: nb,
              settings: widget.settings,
              onNotebookUpdated: _refreshLibrary,
            ),
          ),
        );
        _refreshLibrary();
      } else {
        final imported =
            await CnotePackageService.instance.importFromFile(File(filePath));
        await _repo.saveNotebook(imported);
        await NotebookSearchService.instance.indexNotebook(imported);
        await _refreshLibrary();
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Imported "${imported.title}"')),
        );
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Import error: $e')),
      );
    }
  }

  Future<void> _createFolderDialog() async {
    final ctrl = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('New Folder'),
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
      await _repo.saveFolder(NoteFolder(
        id: 'fld_${DateTime.now().microsecondsSinceEpoch}',
        name: name,
        colorHex: widget.settings.accentColorHex,
        createdAt: DateTime.now(),
      ));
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
                  leading: Icon(Icons.folder_rounded,
                      color: _colorFromHex(f.colorHex)),
                  title: Text(f.name),
                  onTap: () => Navigator.pop(ctx, f.id),
                ),
              const Divider(),
              ListTile(
                leading: const Icon(Icons.create_new_folder_outlined),
                title: const Text('Create New Folder...'),
                onTap: () => Navigator.pop(ctx, '__NEW__'),
              ),
            ],
          ),
        ),
      ),
    );
    if (choice == null) return;
    if (choice == '__NEW__') {
      await _createFolderDialog();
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

  void _openSettingsSheet() {
    var local = AppSettings(
      darkMode: widget.settings.darkMode,
      accentColorHex: widget.settings.accentColorHex,
      languageCode: widget.settings.languageCode,
      quickNotePaperStyle: widget.settings.quickNotePaperStyle,
      quickNoteBgHex: widget.settings.quickNoteBgHex,
    );
    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) => Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                _s.settings,
                style: const TextStyle(fontSize: 19, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 12),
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
              const SizedBox(height: 8),
              const Text('UI Theme Color',
                  style: TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(height: 8),
              Wrap(
                spacing: 10,
                children: [
                  for (final hex in [
                    '#2563EB',
                    '#4F46E5',
                    '#059669',
                    '#E11D48',
                    '#D97706',
                    '#7C3AED',
                  ])
                    GestureDetector(
                      onTap: () {
                        setSheet(() => local.accentColorHex = hex);
                        widget.onSettingsChanged(local);
                      },
                      child: Container(
                        width: 30,
                        height: 30,
                        decoration: BoxDecoration(
                          color: _colorFromHex(hex),
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: local.accentColorHex == hex
                                ? Colors.white
                                : Colors.transparent,
                            width: 2.5,
                          ),
                          boxShadow: local.accentColorHex == hex
                              ? [
                                  BoxShadow(
                                    color: _colorFromHex(hex),
                                    blurRadius: 6,
                                  )
                                ]
                              : null,
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 14),
              const Text('UI Language',
                  style: TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                children: [
                  for (final lang in AppStrings.supportedLanguages)
                    ChoiceChip(
                      label: Text(lang.$2),
                      selected: local.languageCode == lang.$1,
                      onSelected: (_) {
                        setSheet(() => local.languageCode = lang.$1);
                        widget.onSettingsChanged(local);
                      },
                    ),
                ],
              ),
              const SizedBox(height: 14),
              const Text('QuickNote Default Paper',
                  style: TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(height: 8),
              SegmentedButton<PaperStyle>(
                segments: PaperStyle.values
                    .map((s) => ButtonSegment(value: s, label: Text(s.label)))
                    .toList(),
                selected: {local.quickNotePaperStyle},
                onSelectionChanged: (s) {
                  setSheet(() => local.quickNotePaperStyle = s.first);
                  widget.onSettingsChanged(local);
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Color _colorFromHex(String hex) {
    final clean = hex.replaceAll('#', '').trim();
    return Color(int.parse('FF$clean', radix: 16));
  }

  Widget _buildTemplatesView() {
    final templates = [
      (
        'Daily Digital Planner',
        'Schedule, top 3 goals & notes',
        Icons.calendar_today_rounded,
        '#2563EB',
        PaperStyle.lined,
        '#FFFDF9',
        [
          TextNoteBlock(
            id: 'tpl_1',
            text: 'DAILY PLANNER\n\nTop 3 Priorities:\n1.\n2.\n3.\n\nSchedule & Notes:',
            x: 32,
            y: 80,
            fontFamily: 'PatrickHand',
            fontSize: 22,
            colorHex: '#1E293B',
          ),
        ],
        <FlashcardItem>[],
      ),
      (
        'Cornell Study Notes',
        'Structured lecture notes on Cornell yellow',
        Icons.school_outlined,
        '#D97706',
        PaperStyle.lined,
        '#FEF9C3',
        [
          TextNoteBlock(
            id: 'tpl_2',
            text: 'Topic: \nCue Questions  |  Lecture Notes',
            x: 32,
            y: 80,
            fontFamily: 'Inter',
            fontSize: 20,
            colorHex: '#111827',
          ),
        ],
        <FlashcardItem>[],
      ),
      (
        'Flashcards Study Deck',
        'Starter deck + spaced repetition cards',
        Icons.style_outlined,
        '#7C3AED',
        PaperStyle.dotted,
        '#FFFFFF',
        <TextNoteBlock>[],
        [
          FlashcardItem(
            id: 'fc_sample_1',
            front: 'What is Impeller?',
            back: 'Flutter’s modern precompiled GPU rendering runtime.',
          ),
        ],
      ),
      (
        'Math & Graph Grid',
        'Precision square grid pad',
        Icons.grid_on_rounded,
        '#059669',
        PaperStyle.grid,
        '#FFFFFF',
        <TextNoteBlock>[],
        <FlashcardItem>[],
      ),
      (
        'Freehand Sketchbook',
        'Clean blank cream canvas',
        Icons.palette_outlined,
        '#E11D48',
        PaperStyle.blank,
        '#FFFDF9',
        <TextNoteBlock>[],
        <FlashcardItem>[],
      ),
    ];

    return GridView.builder(
      padding: const EdgeInsets.all(16),
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 260,
        childAspectRatio: 1.15,
        crossAxisSpacing: 14,
        mainAxisSpacing: 14,
      ),
      itemCount: templates.length,
      itemBuilder: (_, idx) {
        final t = templates[idx];
        final accent = _colorFromHex(t.$4);
        return Card(
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
            side: BorderSide(color: accent.withValues(alpha: 0.3)),
          ),
          child: InkWell(
            borderRadius: BorderRadius.circular(18),
            onTap: () => _createQuickNote(
              title: t.$1,
              style: t.$5,
              bgHex: t.$6,
              coverColor: t.$4,
              starterBlocks: t.$7,
              starterCards: t.$8,
            ),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  CircleAvatar(
                    backgroundColor: accent.withValues(alpha: 0.14),
                    child: Icon(t.$3, color: accent),
                  ),
                  const Spacer(),
                  Text(t.$1,
                      style: const TextStyle(
                          fontWeight: FontWeight.w700, fontSize: 15)),
                  const SizedBox(height: 4),
                  Text(t.$2,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildNotebooksGrid() {
    final items = _visibleNotebooks;
    return Column(
      children: [
        if (_navIndex == 1)
          SizedBox(
            height: 52,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              children: [
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    label: const Text('All'),
                    selected: _selectedFolderId == null,
                    onSelected: (_) => setState(() => _selectedFolderId = null),
                  ),
                ),
                for (final f in _folders)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: InputChip(
                      avatar: Icon(Icons.folder_rounded,
                          size: 16, color: _colorFromHex(f.colorHex)),
                      label: Text(f.name),
                      selected: _selectedFolderId == f.id,
                      onSelected: (_) =>
                          setState(() => _selectedFolderId = f.id),
                      onDeleted: () async {
                        await _repo.deleteFolder(f.id);
                        if (_selectedFolderId == f.id) _selectedFolderId = null;
                        await _refreshLibrary();
                      },
                    ),
                  ),
                ActionChip(
                  avatar: const Icon(Icons.create_new_folder_outlined, size: 16),
                  label: const Text('New Folder'),
                  onPressed: _createFolderDialog,
                ),
              ],
            ),
          ),
        if (_navIndex == 3 && items.isNotEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text('Tap a note to restore it',
                    style: TextStyle(fontSize: 12.5)),
                TextButton.icon(
                  onPressed: () async {
                    for (final n in items) {
                      await _repo.deleteNotebook(n['id'] as String);
                    }
                    await _refreshLibrary();
                  },
                  icon: const Icon(Icons.delete_forever, color: Colors.red),
                  label: const Text('Empty Trash',
                      style: TextStyle(color: Colors.red)),
                ),
              ],
            ),
          ),
        Expanded(
          child: items.isEmpty
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        _navIndex == 3
                            ? Icons.delete_outline_rounded
                            : Icons.note_alt_outlined,
                        size: 56,
                        color: Theme.of(context).colorScheme.outline,
                      ),
                      const SizedBox(height: 12),
                      Text(
                        _navIndex == 3
                            ? 'Trash is empty'
                            : 'No notebooks here yet',
                        style: const TextStyle(
                            fontSize: 16, fontWeight: FontWeight.w600),
                      ),
                    ],
                  ),
                )
              : GridView.builder(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 92),
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 230,
                    childAspectRatio: 0.85,
                    crossAxisSpacing: 14,
                    mainAxisSpacing: 14,
                  ),
                  itemCount: items.length,
                  itemBuilder: (_, idx) {
                    final row = items[idx];
                    final id = row['id'] as String;
                    final title = row['title'] as String? ?? 'Untitled';
                    final pages = (row['page_count'] as num?)?.toInt() ?? 1;
                    final locked =
                        (row['passcode'] as String?)?.isNotEmpty == true;
                    final coverColor = _colorFromHex(
                        row['cover_color_hex'] as String? ?? '#2563EB');
                    final selected = _selectedNotebookIds.contains(id);

                    return Card(
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(18),
                        side: BorderSide(
                          color: selected
                              ? Theme.of(context).colorScheme.primary
                              : Theme.of(context).colorScheme.outlineVariant,
                          width: selected ? 2.4 : 1,
                        ),
                      ),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(18),
                        onTap: () => _openNotebookRow(row),
                        onLongPress: () {
                          setState(() {
                            _multiSelectMode = true;
                            _selectedNotebookIds.add(id);
                          });
                        },
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Expanded(
                              child: Container(
                                decoration: BoxDecoration(
                                  color: coverColor.withValues(alpha: 0.14),
                                  borderRadius: const BorderRadius.vertical(
                                    top: Radius.circular(17),
                                  ),
                                ),
                                child: Stack(
                                  children: [
                                    Positioned(
                                      left: 0,
                                      top: 0,
                                      bottom: 0,
                                      width: 14,
                                      child: Container(
                                        decoration: BoxDecoration(
                                          color: coverColor,
                                          borderRadius: const BorderRadius.only(
                                            topLeft: Radius.circular(17),
                                          ),
                                        ),
                                      ),
                                    ),
                                    Center(
                                      child: Icon(
                                        locked
                                            ? Icons.lock_rounded
                                            : Icons.menu_book_rounded,
                                        size: 38,
                                        color: coverColor,
                                      ),
                                    ),
                                    if (_multiSelectMode)
                                      Positioned(
                                        top: 8,
                                        right: 8,
                                        child: Icon(
                                          selected
                                              ? Icons.check_circle_rounded
                                              : Icons.radio_button_unchecked,
                                          color: coverColor,
                                        ),
                                      )
                                    else
                                      Positioned(
                                        top: 4,
                                        right: 4,
                                        child: PopupMenuButton<String>(
                                          iconSize: 18,
                                          onSelected: (v) async {
                                            if (v == 'move') {
                                              await _moveToFolderDialog([id]);
                                            } else if (v == 'trash') {
                                              await _repo.setNotebookTrashed(
                                                  id, true);
                                              await _refreshLibrary();
                                            } else if (v == 'delete') {
                                              await _repo.deleteNotebook(id);
                                              await _refreshLibrary();
                                            } else if (v == 'restore') {
                                              await _repo.setNotebookTrashed(
                                                  id, false);
                                              await _refreshLibrary();
                                            }
                                          },
                                          itemBuilder: (_) => _navIndex == 3
                                              ? const [
                                                  PopupMenuItem(
                                                    value: 'restore',
                                                    child: Text('Restore'),
                                                  ),
                                                  PopupMenuItem(
                                                    value: 'delete',
                                                    child: Text('Delete Forever',
                                                        style: TextStyle(
                                                            color: Colors.red)),
                                                  ),
                                                ]
                                              : const [
                                                  PopupMenuItem(
                                                    value: 'move',
                                                    child:
                                                        Text('Move to Folder'),
                                                  ),
                                                  PopupMenuItem(
                                                    value: 'trash',
                                                    child: Text('Move to Trash',
                                                        style: TextStyle(
                                                            color: Colors.red)),
                                                  ),
                                                ],
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                            Padding(
                              padding: const EdgeInsets.all(10),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                        fontWeight: FontWeight.w700,
                                        fontSize: 13.5),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    '$pages page${pages == 1 ? '' : 's'}${locked ? ' • Locked' : ''}',
                                    style:
                                        Theme.of(context).textTheme.bodySmall,
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final isWide = MediaQuery.sizeOf(context).width >= 720;

    return Scaffold(
      appBar: AppBar(
        title: _multiSelectMode
            ? Text('${_selectedNotebookIds.length} selected')
            : const Text('CollaNote Studio'),
        actions: [
          if (_multiSelectMode) ...[
            IconButton(
              tooltip: 'Move Selected to Folder',
              onPressed: _selectedNotebookIds.isEmpty
                  ? null
                  : () => _moveToFolderDialog(_selectedNotebookIds.toList()),
              icon: const Icon(Icons.drive_file_move_outlined),
            ),
            IconButton(
              tooltip: 'Move Selected to Trash',
              onPressed: _selectedNotebookIds.isEmpty
                  ? null
                  : () async {
                      for (final id in _selectedNotebookIds) {
                        await _repo.setNotebookTrashed(id, true);
                      }
                      setState(() {
                        _multiSelectMode = false;
                        _selectedNotebookIds.clear();
                      });
                      await _refreshLibrary();
                    },
              icon: const Icon(Icons.delete_outline, color: Colors.red),
            ),
            IconButton(
              tooltip: 'Done',
              onPressed: () => setState(() {
                _multiSelectMode = false;
                _selectedNotebookIds.clear();
              }),
              icon: const Icon(Icons.close),
            ),
          ] else ...[
            IconButton(
              tooltip: 'Select Notes',
              onPressed: () => setState(() => _multiSelectMode = true),
              icon: const Icon(Icons.checklist_rounded),
            ),
            IconButton(
              tooltip: _s.importFile,
              onPressed: _importPdfOrCnote,
              icon: const Icon(Icons.file_open_outlined),
            ),
            IconButton(
              tooltip: _s.newNotebook,
              onPressed: _newNotebookDialog,
              icon: const Icon(Icons.add_box_outlined),
            ),
            IconButton(
              tooltip: _s.settings,
              onPressed: _openSettingsSheet,
              icon: const Icon(Icons.settings_outlined),
            ),
          ],
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(52),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
            child: SearchBar(
              hintText: 'Filter notebooks...',
              leading: const Icon(Icons.search),
              elevation: const WidgetStatePropertyAll(0),
              constraints: const BoxConstraints(minHeight: 40, maxHeight: 40),
              onChanged: (v) => setState(() => _searchQuery = v),
            ),
          ),
        ),
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : Row(
              children: [
                if (isWide)
                  NavigationRail(
                    selectedIndex: _navIndex,
                    onDestinationSelected: (i) => setState(() => _navIndex = i),
                    labelType: NavigationRailLabelType.all,
                    destinations: [
                      NavigationRailDestination(
                        icon: const Icon(Icons.schedule_rounded),
                        label: Text(_s.recentNotes),
                      ),
                      NavigationRailDestination(
                        icon: const Icon(Icons.folder_outlined),
                        label: Text(_s.folders),
                      ),
                      NavigationRailDestination(
                        icon: const Icon(Icons.dashboard_customize_outlined),
                        label: Text(_s.templates),
                      ),
                      NavigationRailDestination(
                        icon: const Icon(Icons.delete_outline_rounded),
                        label: Text(_s.trash),
                      ),
                    ],
                  ),
                Expanded(
                  child: _navIndex == 2
                      ? _buildTemplatesView()
                      : _buildNotebooksGrid(),
                ),
              ],
            ),
      bottomNavigationBar: isWide
          ? null
          : NavigationBar(
              selectedIndex: _navIndex,
              onDestinationSelected: (i) => setState(() => _navIndex = i),
              destinations: [
                NavigationDestination(
                  icon: const Icon(Icons.schedule_rounded),
                  label: _s.recentNotes,
                ),
                NavigationDestination(
                  icon: const Icon(Icons.folder_outlined),
                  label: _s.folders,
                ),
                NavigationDestination(
                  icon: const Icon(Icons.dashboard_customize_outlined),
                  label: _s.templates,
                ),
                NavigationDestination(
                  icon: const Icon(Icons.delete_outline_rounded),
                  label: _s.trash,
                ),
              ],
            ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _createQuickNote(),
        icon: const Icon(Icons.bolt_rounded),
        label: Text(_s.quickNote),
      ),
    );
  }
}
