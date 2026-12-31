import 'dart:collection';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../models/notebook_models.dart';
import '../perf/inkwell_perf_monitor.dart';
import '../services/notebook_search_service.dart';

/// Persists [Notebook], [NoteFolder], [FlashcardItem], [AudioRecordingMeta],
/// [StickerItem], and [AppSettings] to SQLite so all workspace state survives
/// restarts. Includes a 5-entry in-memory LRU cache and single-page incremental saves.
class NotebookRepository {
  NotebookRepository._();
  static final NotebookRepository instance = NotebookRepository._();

  static const int maxCachedNotebooks = 5;
  final LinkedHashMap<String, Notebook> _lruCache = LinkedHashMap();
  final Map<String, Future<Notebook?>> _inFlightLoads = {};

  Database? _db;
  Future<void> _writeChain = Future.value();

  /// Serializes mutating SQLite writes so rapid autosaves, page deletes,
  /// and editor-exit flushes cannot interleave or race on transactions.
  Future<T> _serializedWrite<T>(Future<T> Function() operation) {
    final next = _writeChain.then((_) => operation());
    _writeChain = next.then((_) {}, onError: (_) {});
    return next;
  }

  void _touchLru(Notebook nb) {
    _lruCache.remove(nb.id);
    _lruCache[nb.id] = nb;
    while (_lruCache.length > maxCachedNotebooks) {
      _lruCache.remove(_lruCache.keys.first);
    }
  }

  void invalidateCache(String notebookId) => _lruCache.remove(notebookId);

  Future<Database> get _database async {
    if (_db != null) return _db!;
    final dbDir = await getDatabasesPath();
    final dbPath = p.join(dbDir, 'collanote.db');
    _db = await openDatabase(
      dbPath,
      version: 1,
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE folders (
            id TEXT PRIMARY KEY,
            name TEXT NOT NULL,
            color_hex TEXT NOT NULL,
            created_at TEXT NOT NULL
          );
        ''');
        await db.execute('''
          CREATE TABLE notebooks (
            id TEXT PRIMARY KEY,
            title TEXT NOT NULL,
            creation_date TEXT NOT NULL,
            modification_date TEXT NOT NULL,
            folder_id TEXT,
            is_trashed INTEGER DEFAULT 0,
            is_favorite INTEGER DEFAULT 0,
            trashed_at TEXT,
            passcode TEXT,
            cover_color_hex TEXT DEFAULT '#3D5AFE',
            cover_pattern TEXT DEFAULT 'gradient',
            page_size TEXT DEFAULT 'A4',
            is_landscape INTEGER DEFAULT 0,
            sort_order INTEGER DEFAULT 0
          );
        ''');
        await db.execute('''
          CREATE TABLE pages (
            id TEXT PRIMARY KEY,
            notebook_id TEXT NOT NULL,
            page_index INTEGER NOT NULL,
            style TEXT NOT NULL,
            spacing REAL NOT NULL,
            line_color_hex TEXT NOT NULL,
            background_color_hex TEXT NOT NULL,
            background_image_path TEXT,
            searchable_text TEXT DEFAULT '',
            FOREIGN KEY(notebook_id) REFERENCES notebooks(id)
          );
        ''');
        await db.execute('''
          CREATE TABLE strokes (
            id TEXT PRIMARY KEY,
            page_id TEXT NOT NULL,
            color_hex TEXT NOT NULL,
            line_width REAL NOT NULL,
            tool_type TEXT NOT NULL,
            timestamp REAL NOT NULL,
            audio_offset_ms INTEGER,
            audio_recording_id TEXT,
            opacity REAL DEFAULT 1.0,
            is_filled INTEGER DEFAULT 0,
            FOREIGN KEY(page_id) REFERENCES pages(id)
          );
        ''');
        await db.execute('''
          CREATE TABLE stroke_points (
            stroke_id TEXT NOT NULL,
            seq INTEGER NOT NULL,
            x REAL NOT NULL,
            y REAL NOT NULL,
            pressure REAL NOT NULL,
            altitude REAL NOT NULL,
            azimuth REAL NOT NULL,
            timestamp REAL NOT NULL,
            PRIMARY KEY(stroke_id, seq),
            FOREIGN KEY(stroke_id) REFERENCES strokes(id)
          );
        ''');
        await db.execute('''
          CREATE TABLE text_blocks (
            id TEXT PRIMARY KEY,
            page_id TEXT NOT NULL,
            text TEXT NOT NULL,
            x REAL NOT NULL,
            y REAL NOT NULL,
            font_family TEXT NOT NULL,
            font_size REAL NOT NULL,
            color_hex TEXT NOT NULL,
            text_align TEXT DEFAULT 'left',
            list_type TEXT DEFAULT 'none',
            FOREIGN KEY(page_id) REFERENCES pages(id)
          );
        ''');
        await db.execute('''
          CREATE TABLE stickers (
            id TEXT PRIMARY KEY,
            page_id TEXT NOT NULL,
            content TEXT NOT NULL,
            x REAL NOT NULL,
            y REAL NOT NULL,
            size REAL NOT NULL,
            FOREIGN KEY(page_id) REFERENCES pages(id)
          );
        ''');
        await db.execute('''
          CREATE TABLE sticky_notes (
            id TEXT PRIMARY KEY,
            page_id TEXT NOT NULL,
            text TEXT NOT NULL,
            x REAL NOT NULL,
            y REAL NOT NULL,
            width REAL NOT NULL,
            height REAL NOT NULL,
            color_hex TEXT NOT NULL,
            FOREIGN KEY(page_id) REFERENCES pages(id)
          );
        ''');
        await db.execute('''
          CREATE TABLE canvas_images (
            id TEXT PRIMARY KEY,
            page_id TEXT NOT NULL,
            file_path TEXT NOT NULL,
            x REAL NOT NULL,
            y REAL NOT NULL,
            width REAL NOT NULL,
            height REAL NOT NULL,
            rotation_rad REAL DEFAULT 0.0,
            opacity REAL DEFAULT 1.0,
            locked INTEGER DEFAULT 0,
            FOREIGN KEY(page_id) REFERENCES pages(id)
          );
        ''');
        await db.execute('''
          CREATE TABLE audio_recordings (
            id TEXT PRIMARY KEY,
            notebook_id TEXT NOT NULL,
            file_path TEXT NOT NULL,
            duration_ms INTEGER NOT NULL,
            created_at TEXT NOT NULL,
            FOREIGN KEY(notebook_id) REFERENCES notebooks(id)
          );
        ''');
        await db.execute('''
          CREATE TABLE flashcards (
            id TEXT PRIMARY KEY,
            notebook_id TEXT NOT NULL,
            front TEXT NOT NULL,
            back TEXT NOT NULL,
            box INTEGER DEFAULT 0,
            last_reviewed TEXT,
            ease_factor REAL DEFAULT 2.5,
            interval_days INTEGER DEFAULT 0,
            repetitions INTEGER DEFAULT 0,
            next_review TEXT,
            FOREIGN KEY(notebook_id) REFERENCES notebooks(id)
          );
        ''');
        await db.execute('''
          CREATE TABLE app_settings (
            key TEXT PRIMARY KEY,
            value TEXT NOT NULL
          );
        ''');
        await _ensureIndexes(db);
      },
      onOpen: (db) async {
        // Idempotent migration: add audio_recording_id to existing strokes table.
        final strokeCols = await db.rawQuery('PRAGMA table_info(strokes)');
        final hasRecordingId =
            strokeCols.any((c) => c['name'] == 'audio_recording_id');
        if (!hasRecordingId) {
          await db.execute(
            'ALTER TABLE strokes ADD COLUMN audio_recording_id TEXT',
          );
        }
        await db.execute('''
          CREATE TABLE IF NOT EXISTS folders (
            id TEXT PRIMARY KEY,
            name TEXT NOT NULL,
            color_hex TEXT NOT NULL,
            created_at TEXT NOT NULL
          );
        ''');
        await db.execute('''
          CREATE TABLE IF NOT EXISTS text_blocks (
            id TEXT PRIMARY KEY,
            page_id TEXT NOT NULL,
            text TEXT NOT NULL,
            x REAL NOT NULL,
            y REAL NOT NULL,
            font_family TEXT NOT NULL,
            font_size REAL NOT NULL,
            color_hex TEXT NOT NULL,
            FOREIGN KEY(page_id) REFERENCES pages(id)
          );
        ''');
        await db.execute('''
          CREATE TABLE IF NOT EXISTS stickers (
            id TEXT PRIMARY KEY,
            page_id TEXT NOT NULL,
            content TEXT NOT NULL,
            x REAL NOT NULL,
            y REAL NOT NULL,
            size REAL NOT NULL,
            FOREIGN KEY(page_id) REFERENCES pages(id)
          );
        ''');
        await db.execute('''
          CREATE TABLE IF NOT EXISTS audio_recordings (
            id TEXT PRIMARY KEY,
            notebook_id TEXT NOT NULL,
            file_path TEXT NOT NULL,
            duration_ms INTEGER NOT NULL,
            created_at TEXT NOT NULL,
            FOREIGN KEY(notebook_id) REFERENCES notebooks(id)
          );
        ''');
        await db.execute('''
          CREATE TABLE IF NOT EXISTS flashcards (
            id TEXT PRIMARY KEY,
            notebook_id TEXT NOT NULL,
            front TEXT NOT NULL,
            back TEXT NOT NULL,
            box INTEGER DEFAULT 0,
            last_reviewed TEXT,
            FOREIGN KEY(notebook_id) REFERENCES notebooks(id)
          );
        ''');
        await db.execute('''
          CREATE TABLE IF NOT EXISTS app_settings (
            key TEXT PRIMARY KEY,
            value TEXT NOT NULL
          );
        ''');
        await db.execute('''
          CREATE TABLE IF NOT EXISTS sticky_notes (
            id TEXT PRIMARY KEY,
            page_id TEXT NOT NULL,
            text TEXT NOT NULL,
            x REAL NOT NULL,
            y REAL NOT NULL,
            width REAL NOT NULL,
            height REAL NOT NULL,
            color_hex TEXT NOT NULL,
            FOREIGN KEY(page_id) REFERENCES pages(id)
          );
        ''');
        await db.execute('''
          CREATE TABLE IF NOT EXISTS canvas_images (
            id TEXT PRIMARY KEY,
            page_id TEXT NOT NULL,
            file_path TEXT NOT NULL,
            x REAL NOT NULL,
            y REAL NOT NULL,
            width REAL NOT NULL,
            height REAL NOT NULL,
            FOREIGN KEY(page_id) REFERENCES pages(id)
          );
        ''');
        await _ensureColumn(db, 'notebooks', 'folder_id', 'TEXT');
        await _ensureColumn(db, 'notebooks', 'is_trashed', 'INTEGER DEFAULT 0');
        await _ensureColumn(db, 'notebooks', 'is_favorite', 'INTEGER DEFAULT 0');
        await _ensureColumn(db, 'notebooks', 'trashed_at', 'TEXT');
        await _ensureColumn(db, 'notebooks', 'passcode', 'TEXT');
        await _ensureColumn(db, 'notebooks', 'cover_color_hex', "TEXT DEFAULT '#3D5AFE'");
        await _ensureColumn(db, 'notebooks', 'cover_pattern', "TEXT DEFAULT 'gradient'");
        await _ensureColumn(db, 'notebooks', 'page_size', "TEXT DEFAULT 'A4'");
        await _ensureColumn(db, 'notebooks', 'is_landscape', 'INTEGER DEFAULT 0');
        await _ensureColumn(db, 'notebooks', 'sort_order', 'INTEGER DEFAULT 0');
        await _ensureColumn(db, 'pages', 'background_image_path', 'TEXT');
        await _ensureColumn(db, 'strokes', 'audio_offset_ms', 'INTEGER');
        await _ensureColumn(db, 'strokes', 'opacity', 'REAL DEFAULT 1.0');
        await _ensureColumn(db, 'strokes', 'is_filled', 'INTEGER DEFAULT 0');
        await _ensureColumn(db, 'text_blocks', 'text_align', "TEXT DEFAULT 'left'");
        await _ensureColumn(db, 'text_blocks', 'list_type', "TEXT DEFAULT 'none'");
        await _ensureColumn(db, 'canvas_images', 'rotation_rad', 'REAL DEFAULT 0.0');
        await _ensureColumn(db, 'canvas_images', 'opacity', 'REAL DEFAULT 1.0');
        await _ensureColumn(db, 'canvas_images', 'locked', 'INTEGER DEFAULT 0');
        await _ensureColumn(db, 'flashcards', 'ease_factor', 'REAL DEFAULT 2.5');
        await _ensureColumn(db, 'flashcards', 'interval_days', 'INTEGER DEFAULT 0');
        await _ensureColumn(db, 'flashcards', 'repetitions', 'INTEGER DEFAULT 0');
        await _ensureColumn(db, 'flashcards', 'next_review', 'TEXT');
        await _ensureIndexes(db);
        try {
          await db.rawQuery('PRAGMA journal_mode = WAL;');
          await db.execute('PRAGMA synchronous = NORMAL;');
        } catch (_) {}
      },
    );
    return _db!;
  }

  Future<void> _ensureColumn(
    Database db,
    String table,
    String column,
    String definition,
  ) async {
    final cols = await db.rawQuery('PRAGMA table_info($table)');
    final exists = cols.any((c) => c['name'] == column);
    if (!exists) {
      await db.execute('ALTER TABLE $table ADD COLUMN $column $definition');
    }
  }

  Future<void> _ensureIndexes(Database db) async {
    await db.execute('CREATE INDEX IF NOT EXISTS idx_pages_notebook ON pages(notebook_id);');
    await db.execute('CREATE INDEX IF NOT EXISTS idx_strokes_page ON strokes(page_id);');
    await db.execute('CREATE INDEX IF NOT EXISTS idx_points_stroke ON stroke_points(stroke_id);');
    await db.execute('CREATE INDEX IF NOT EXISTS idx_text_blocks_page ON text_blocks(page_id);');
    await db.execute('CREATE INDEX IF NOT EXISTS idx_stickers_page ON stickers(page_id);');
    await db.execute('CREATE INDEX IF NOT EXISTS idx_sticky_notes_page ON sticky_notes(page_id);');
    await db.execute('CREATE INDEX IF NOT EXISTS idx_canvas_images_page ON canvas_images(page_id);');
    await db.execute('CREATE INDEX IF NOT EXISTS idx_audio_notebook ON audio_recordings(notebook_id);');
    await db.execute('CREATE INDEX IF NOT EXISTS idx_flashcards_notebook ON flashcards(notebook_id);');
  }

  // ---- Folders ----

  Future<List<NoteFolder>> listFolders() async {
    final db = await _database;
    final rows = await db.query('folders', orderBy: 'name COLLATE NOCASE ASC');
    return rows
        .map((r) => NoteFolder(
              id: r['id'] as String,
              name: r['name'] as String,
              colorHex: r['color_hex'] as String? ?? '#2563EB',
              createdAt: DateTime.tryParse(r['created_at'] as String? ?? '') ??
                  DateTime.now(),
            ))
        .toList();
  }

  Future<void> saveFolder(NoteFolder folder) async {
    final db = await _database;
    await db.insert(
      'folders',
      {
        'id': folder.id,
        'name': folder.name,
        'color_hex': folder.colorHex,
        'created_at': folder.createdAt.toIso8601String(),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> deleteFolder(String folderId) async {
    final db = await _database;
    await db.transaction((txn) async {
      await txn.update(
        'notebooks',
        {'folder_id': null},
        where: 'folder_id = ?',
        whereArgs: [folderId],
      );
      await txn.delete('folders', where: 'id = ?', whereArgs: [folderId]);
    });
  }

  // ---- Notebooks ----

  Future<List<Map<String, dynamic>>> listNotebooks({
    bool includeTrashed = false,
  }) async {
    final db = await _database;
    final rows = await db.rawQuery('''
      SELECT n.id, n.title, n.creation_date, n.modification_date,
             n.folder_id, n.is_trashed, COALESCE(n.is_favorite, 0) AS is_favorite,
             n.trashed_at, n.passcode, n.cover_color_hex,
             COALESCE(n.cover_pattern, 'gradient') AS cover_pattern,
             COALESCE(n.page_size, 'A4') AS page_size,
             COALESCE(n.is_landscape, 0) AS is_landscape,
             COALESCE(n.sort_order, 0) AS sort_order,
             (SELECT COUNT(*) FROM pages p WHERE p.notebook_id = n.id) AS page_count
      FROM notebooks n
      ${includeTrashed ? '' : 'WHERE COALESCE(n.is_trashed, 0) = 0'}
      ORDER BY n.modification_date DESC
    ''');
    return rows;
  }

  Future<void> setNotebookManualOrder(List<String> orderedIds) async {
    final db = await _database;
    final batch = db.batch();
    for (var i = 0; i < orderedIds.length; i++) {
      batch.update(
        'notebooks',
        {'sort_order': i},
        where: 'id = ?',
        whereArgs: [orderedIds[i]],
      );
    }
    await batch.commit(noResult: true);
  }

  Future<List<Map<String, dynamic>>> listFlashcardDecks() async {
    final db = await _database;
    final nowIso = DateTime.now().toIso8601String();
    final rows = await db.rawQuery('''
      SELECT n.id AS notebook_id, n.title, n.cover_color_hex,
             COALESCE(n.cover_pattern, 'gradient') AS cover_pattern,
             COUNT(f.id) AS card_count,
             SUM(CASE WHEN f.next_review IS NULL OR f.next_review <= ? THEN 1 ELSE 0 END) AS due_count
      FROM notebooks n
      LEFT JOIN flashcards f ON f.notebook_id = n.id
      WHERE COALESCE(n.is_trashed, 0) = 0
      GROUP BY n.id
      HAVING card_count > 0
      ORDER BY due_count DESC, n.modification_date DESC
    ''', [nowIso]);
    return rows;
  }

  Future<void> saveFlashcards(String notebookId, List<FlashcardItem> cards) async {
    final db = await _database;
    await db.transaction((txn) async {
      await txn.delete('flashcards', where: 'notebook_id = ?', whereArgs: [notebookId]);
      for (final card in cards) {
        await txn.insert('flashcards', {
          'id': card.id,
          'notebook_id': notebookId,
          'front': card.front,
          'back': card.back,
          'box': card.box,
          'last_reviewed': card.lastReviewed?.toIso8601String(),
          'ease_factor': card.easeFactor,
          'interval_days': card.intervalDays,
          'repetitions': card.repetitions,
          'next_review': card.nextReview?.toIso8601String(),
        });
      }
    });
  }

  Future<Map<String, int>> estimateStorageStats() async {
    final db = await _database;
    int dbBytes = 0;
    try {
      final f = File(db.path);
      if (await f.exists()) {
        dbBytes = await f.length();
      }
    } catch (_) {}
    final nbRows = await db.rawQuery('SELECT COUNT(*) AS c FROM notebooks');
    final pgRows = await db.rawQuery('SELECT COUNT(*) AS c FROM pages');
    final stRows = await db.rawQuery('SELECT COUNT(*) AS c FROM strokes');
    return {
      'dbBytes': dbBytes,
      'notebooks': (nbRows.first['c'] as num?)?.toInt() ?? 0,
      'pages': (pgRows.first['c'] as num?)?.toInt() ?? 0,
      'strokes': (stRows.first['c'] as num?)?.toInt() ?? 0,
    };
  }

  Future<void> setNotebookFavorite(String notebookId, bool isFavorite) async {
    _lruCache.remove(notebookId);
    final db = await _database;
    await db.update(
      'notebooks',
      {'is_favorite': isFavorite ? 1 : 0},
      where: 'id = ?',
      whereArgs: [notebookId],
    );
  }

  Future<void> moveNotebookToFolder(String notebookId, String? folderId) async {
    _lruCache.remove(notebookId);
    final db = await _database;
    await db.update(
      'notebooks',
      {'folder_id': folderId},
      where: 'id = ?',
      whereArgs: [notebookId],
    );
  }

  Future<void> setNotebookTrashed(String notebookId, bool trashed) async {
    _lruCache.remove(notebookId);
    final db = await _database;
    await db.update(
      'notebooks',
      {
        'is_trashed': trashed ? 1 : 0,
        'trashed_at': trashed ? DateTime.now().toIso8601String() : null,
      },
      where: 'id = ?',
      whereArgs: [notebookId],
    );
  }

  Future<void> setNotebookPasscode(String notebookId, String? passcode) async {
    _lruCache.remove(notebookId);
    final db = await _database;
    await db.update(
      'notebooks',
      {'passcode': (passcode != null && passcode.isNotEmpty) ? passcode : null},
      where: 'id = ?',
      whereArgs: [notebookId],
    );
  }

  /// Fast incremental save writing ONLY [page] and updating [notebook.modificationDate].
  /// Used during debounced autosaves so 50-page notebooks write O(1) page rows.
  Future<void> savePageOnly(Notebook notebook, NotePage page) =>
      _serializedWrite(() async {
        final sw = Stopwatch()..start();
        final db = await _database;
        await db.transaction((txn) async {
          await txn.update(
            'notebooks',
            {'modification_date': notebook.modificationDate.toIso8601String()},
            where: 'id = ?',
            whereArgs: [notebook.id],
          );
          await _savePageTxn(txn, notebook.id, page);
        });
        _touchLru(notebook);
        sw.stop();
        InkwellPerfMonitor.instance
            .recordMeasure('autosave', sw.elapsedMicroseconds / 1000.0);
      });

  Future<void> prefetchNotebook(String id) async {
    if (_lruCache.containsKey(id) || _inFlightLoads.containsKey(id)) return;
    await loadNotebook(id);
  }

  /// Save [notebook] (insert or replace) with all its pages, strokes, points,
  /// text blocks, stickers, audio metadata, and flashcards in one transaction.
  Future<void> saveNotebook(Notebook notebook) => _serializedWrite(() async {
    final sw = Stopwatch()..start();
    final db = await _database;
    final pagesSnapshot = List<NotePage>.from(notebook.pages);
    final audioSnapshot = List<AudioRecordingMeta>.from(notebook.audioRecordings);
    final cardsSnapshot = List<FlashcardItem>.from(notebook.flashcards);
    final deletedPageIds = <String>[];

    await db.transaction((txn) async {
      await txn.insert(
        'notebooks',
        {
          'id': notebook.id,
          'title': notebook.title,
          'creation_date': notebook.creationDate.toIso8601String(),
          'modification_date': notebook.modificationDate.toIso8601String(),
          'folder_id': notebook.folderId,
          'is_trashed': notebook.isTrashed ? 1 : 0,
          'is_favorite': notebook.isFavorite ? 1 : 0,
          'trashed_at': notebook.trashedAt?.toIso8601String(),
          'passcode': notebook.passcode,
          'cover_color_hex': notebook.coverColorHex,
          'cover_pattern': notebook.coverPattern,
          'page_size': notebook.pageSize,
          'is_landscape': notebook.isLandscape ? 1 : 0,
          'sort_order': notebook.sortOrder,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );

      // Remove deleted pages for this notebook so deletions persist too.
      final existingPageRows = await txn.query(
        'pages',
        columns: ['id'],
        where: 'notebook_id = ?',
        whereArgs: [notebook.id],
      );
      final currentPageIds = pagesSnapshot.map((p) => p.id).toSet();
      for (final row in existingPageRows) {
        final pid = row['id'] as String;
        if (!currentPageIds.contains(pid)) {
          deletedPageIds.add(pid);
          await txn.delete(
            'stroke_points',
            where: 'stroke_id IN (SELECT id FROM strokes WHERE page_id = ?)',
            whereArgs: [pid],
          );
          await txn.delete('strokes', where: 'page_id = ?', whereArgs: [pid]);
          await txn.delete('text_blocks', where: 'page_id = ?', whereArgs: [pid]);
          await txn.delete('stickers', where: 'page_id = ?', whereArgs: [pid]);
          await txn.delete('sticky_notes', where: 'page_id = ?', whereArgs: [pid]);
          await txn.delete('canvas_images', where: 'page_id = ?', whereArgs: [pid]);
          await txn.delete('pages', where: 'id = ?', whereArgs: [pid]);
        }
      }

      for (final page in pagesSnapshot) {
        await _savePageTxn(txn, notebook.id, page);
      }

      await txn.delete('audio_recordings', where: 'notebook_id = ?', whereArgs: [notebook.id]);
      for (final rec in audioSnapshot) {
        await txn.insert('audio_recordings', {
          'id': rec.id,
          'notebook_id': notebook.id,
          'file_path': rec.filePath,
          'duration_ms': rec.durationMs,
          'created_at': rec.createdAt.toIso8601String(),
        });
      }

      await txn.delete('flashcards', where: 'notebook_id = ?', whereArgs: [notebook.id]);
      for (final card in cardsSnapshot) {
        await txn.insert('flashcards', {
          'id': card.id,
          'notebook_id': notebook.id,
          'front': card.front,
          'back': card.back,
          'box': card.box,
          'last_reviewed': card.lastReviewed?.toIso8601String(),
          'ease_factor': card.easeFactor,
          'interval_days': card.intervalDays,
          'repetitions': card.repetitions,
          'next_review': card.nextReview?.toIso8601String(),
        });
      }
    });
    _touchLru(notebook);
    for (final pid in deletedPageIds) {
      await NotebookSearchService.instance.deletePage(pid);
    }
    sw.stop();
    InkwellPerfMonitor.instance
        .recordMeasure('save_full', sw.elapsedMicroseconds / 1000.0);
  });

  /// Load [Notebook] by id from the 5-entry LRU cache or SQLite (deduplicated).
  Future<Notebook?> loadNotebook(String id, {bool bypassCache = false}) {
    final sw = Stopwatch()..start();
    if (!bypassCache && _lruCache.containsKey(id)) {
      final cached = _lruCache[id]!;
      _touchLru(cached);
      sw.stop();
      InkwellPerfMonitor.instance
          .recordMeasure('notebook_open', sw.elapsedMicroseconds / 1000.0);
      return Future.value(cached);
    }

    if (!bypassCache && _inFlightLoads.containsKey(id)) {
      return _inFlightLoads[id]!;
    }

    final future = _loadNotebookFromDb(id, sw);
    _inFlightLoads[id] = future;
    return future.whenComplete(() => _inFlightLoads.remove(id));
  }

  Future<Notebook?> _loadNotebookFromDb(String id, Stopwatch sw) async {
    final db = await _database;
    final rows = await db.query(
      'notebooks',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    final row = rows[0];
    final extra = await Future.wait([
      _loadPages(db, id),
      db.query(
        'audio_recordings',
        where: 'notebook_id = ?',
        whereArgs: [id],
        orderBy: 'created_at DESC',
      ),
      db.query(
        'flashcards',
        where: 'notebook_id = ?',
        whereArgs: [id],
      ),
    ]);
    final pages = extra[0] as List<NotePage>;
    final audioRows = extra[1] as List<Map<String, Object?>>;
    final cardRows = extra[2] as List<Map<String, Object?>>;

    final loaded = Notebook(
      id: row['id'] as String,
      title: row['title'] as String,
      creationDate: DateTime.parse(row['creation_date'] as String),
      modificationDate: DateTime.parse(row['modification_date'] as String),
      folderId: row['folder_id'] as String?,
      isTrashed: (row['is_trashed'] as int? ?? 0) == 1,
      isFavorite: (row['is_favorite'] as int? ?? 0) == 1,
      trashedAt: DateTime.tryParse(row['trashed_at'] as String? ?? ''),
      passcode: row['passcode'] as String?,
      coverColorHex: row['cover_color_hex'] as String? ?? '#3D5AFE',
      coverPattern: row['cover_pattern'] as String? ?? 'gradient',
      pageSize: row['page_size'] as String? ?? 'A4',
      isLandscape: (row['is_landscape'] as int? ?? 0) == 1,
      sortOrder: (row['sort_order'] as num?)?.toInt() ?? 0,
      pages: pages,
      audioRecordings: audioRows
          .map((r) => AudioRecordingMeta(
                id: r['id'] as String,
                filePath: r['file_path'] as String,
                durationMs: (r['duration_ms'] as num).toInt(),
                createdAt: DateTime.tryParse(r['created_at'] as String? ?? '') ??
                    DateTime.now(),
              ))
          .toList(),
      flashcards: cardRows
          .map((r) => FlashcardItem(
                id: r['id'] as String,
                front: r['front'] as String,
                back: r['back'] as String,
                box: (r['box'] as num?)?.toInt() ?? 0,
                lastReviewed:
                    DateTime.tryParse(r['last_reviewed'] as String? ?? ''),
                easeFactor: (r['ease_factor'] as num?)?.toDouble() ?? 2.5,
                intervalDays: (r['interval_days'] as num?)?.toInt() ?? 0,
                repetitions: (r['repetitions'] as num?)?.toInt() ?? 0,
                nextReview:
                    DateTime.tryParse(r['next_review'] as String? ?? ''),
              ))
          .toList(),
    );
    _touchLru(loaded);
    sw.stop();
    InkwellPerfMonitor.instance
        .recordMeasure('notebook_open', sw.elapsedMicroseconds / 1000.0);
    return loaded;
  }

  /// Permanently delete [notebookId] and all its child records.
  Future<void> deleteNotebook(String notebookId) => _serializedWrite(() async {
    _lruCache.remove(notebookId);
    final db = await _database;
    await db.transaction((txn) async {
      final pages = await txn.query('pages', where: 'notebook_id = ?', whereArgs: [notebookId]);
      for (final page in pages) {
        await txn.delete('stroke_points', where: 'stroke_id IN (SELECT id FROM strokes WHERE page_id = ?)', whereArgs: [page['id']]);
        await txn.delete('strokes', where: 'page_id = ?', whereArgs: [page['id']]);
        await txn.delete('text_blocks', where: 'page_id = ?', whereArgs: [page['id']]);
        await txn.delete('stickers', where: 'page_id = ?', whereArgs: [page['id']]);
        await txn.delete('sticky_notes', where: 'page_id = ?', whereArgs: [page['id']]);
        await txn.delete('canvas_images', where: 'page_id = ?', whereArgs: [page['id']]);
        await txn.delete('pages', where: 'id = ?', whereArgs: [page['id']]);
      }
      await txn.delete('audio_recordings', where: 'notebook_id = ?', whereArgs: [notebookId]);
      await txn.delete('flashcards', where: 'notebook_id = ?', whereArgs: [notebookId]);
      await txn.delete('notebooks', where: 'id = ?', whereArgs: [notebookId]);
    });
    await NotebookSearchService.instance.deleteNotebook(notebookId);
  });

  // ---- App Settings ----

  Future<AppSettings> loadSettings() async {
    final db = await _database;
    final rows = await db.query('app_settings');
    final map = <String, String>{
      for (final r in rows) r['key'] as String: r['value'] as String,
    };
    final favRaw = map['favorite_pen_ids'];
    final recentRaw = map['recent_color_hexes'];
    return AppSettings(
      darkMode: map['dark_mode'] == '1',
      accentColorHex: map['accent_color'] ?? '#3D5AFE',
      languageCode: map['language_code'] ?? 'en',
      quickNotePaperStyle: PaperStyle.values.firstWhere(
        (s) => s.name == map['quick_paper_style'],
        orElse: () => PaperStyle.grid,
      ),
      quickNoteBgHex: map['quick_paper_bg'] ?? '#FBF7EF',
      pencilOnlyMode: map['pencil_only_mode'] == '1',
      doubleTapEraser: map['double_tap_eraser'] != '0',
      stabilizerStrength:
          double.tryParse(map['stabilizer_strength'] ?? '') ?? 0.35,
      leftHanded: map['left_handed'] == '1',
      palmRejectionLevel: int.tryParse(map['palm_rejection_level'] ?? '') ?? 1,
      horizontalPaging: map['horizontal_paging'] == '1',
      writingSoundEnabled: map['writing_sound_enabled'] == '1',
      writingSoundVolume:
          double.tryParse(map['writing_sound_volume'] ?? '') ?? 0.5,
      favoritePenIds: (favRaw != null && favRaw.isNotEmpty)
          ? favRaw.split(',').where((e) => e.isNotEmpty).toList()
          : null,
      recentColorHexes: (recentRaw != null && recentRaw.isNotEmpty)
          ? recentRaw.split(',').where((e) => e.isNotEmpty).toList()
          : null,
      studyStreakDays: int.tryParse(map['study_streak_days'] ?? '') ?? 0,
      lastStudyDateIso: map['last_study_date_iso'],
    );
  }

  Future<void> saveSettings(AppSettings settings) async {
    final db = await _database;
    final batch = db.batch();
    final pairs = {
      'dark_mode': settings.darkMode ? '1' : '0',
      'accent_color': settings.accentColorHex,
      'language_code': settings.languageCode,
      'quick_paper_style': settings.quickNotePaperStyle.name,
      'quick_paper_bg': settings.quickNoteBgHex,
      'pencil_only_mode': settings.pencilOnlyMode ? '1' : '0',
      'double_tap_eraser': settings.doubleTapEraser ? '1' : '0',
      'stabilizer_strength': settings.stabilizerStrength.toStringAsFixed(2),
      'left_handed': settings.leftHanded ? '1' : '0',
      'palm_rejection_level': settings.palmRejectionLevel.toString(),
      'horizontal_paging': settings.horizontalPaging ? '1' : '0',
      'writing_sound_enabled': settings.writingSoundEnabled ? '1' : '0',
      'writing_sound_volume': settings.writingSoundVolume.toStringAsFixed(2),
      'favorite_pen_ids': settings.favoritePenIds.join(','),
      'recent_color_hexes': settings.recentColorHexes.join(','),
      'study_streak_days': settings.studyStreakDays.toString(),
      'last_study_date_iso': settings.lastStudyDateIso ?? '',
    };
    for (final e in pairs.entries) {
      batch.insert(
        'app_settings',
        {'key': e.key, 'value': e.value},
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
    await batch.commit(noResult: true);
  }

  Future<void> close() async {
    final db = _db;
    if (db != null) {
      await db.close();
      _db = null;
    }
  }

  Future<void> _savePageTxn(Transaction txn, String notebookId, NotePage page) async {
    await txn.insert(
      'pages',
      {
        'id': page.id,
        'notebook_id': notebookId,
        'page_index': page.pageIndex,
        'style': page.paperConfig.style.name,
        'spacing': page.paperConfig.spacing,
        'line_color_hex': page.paperConfig.lineColorHex,
        'background_color_hex': page.paperConfig.backgroundColorHex,
        'background_image_path': page.backgroundImagePath,
        'searchable_text': page.searchableText,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    final strokesSnapshot = List<Stroke>.from(page.strokes);
    final textBlocksSnapshot = List<TextNoteBlock>.from(page.textBlocks);
    final stickersSnapshot = List<StickerItem>.from(page.stickers);
    final stickyNotesSnapshot = List<StickyNoteItem>.from(page.stickyNotes);
    final imagesSnapshot = List<CanvasImageItem>.from(page.images);

    final batch = txn.batch();
    batch.delete(
      'stroke_points',
      where: 'stroke_id IN (SELECT id FROM strokes WHERE page_id = ?)',
      whereArgs: [page.id],
    );
    batch.delete('strokes', where: 'page_id = ?', whereArgs: [page.id]);
    for (final stroke in strokesSnapshot) {
      batch.insert(
        'strokes',
        {
          'id': stroke.id,
          'page_id': page.id,
          'color_hex': stroke.colorHex,
          'line_width': stroke.lineWidth,
          'tool_type': stroke.toolType,
          'timestamp': stroke.timestamp,
          'audio_offset_ms': stroke.audioOffsetMs,
          'audio_recording_id': stroke.audioRecordingId,
          'opacity': stroke.opacity,
          'is_filled': stroke.isFilled ? 1 : 0,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      final pointsSnapshot = List<StrokePoint>.from(stroke.points);
      for (var i = 0; i < pointsSnapshot.length; i++) {
        final pt = pointsSnapshot[i];
        batch.insert(
          'stroke_points',
          {
            'stroke_id': stroke.id,
            'seq': i,
            'x': pt.x,
            'y': pt.y,
            'pressure': pt.pressure,
            'altitude': pt.altitude,
            'azimuth': pt.azimuth,
            'timestamp': pt.timestamp,
          },
        );
      }
    }
    batch.delete('text_blocks', where: 'page_id = ?', whereArgs: [page.id]);
    for (final block in textBlocksSnapshot) {
      batch.insert(
        'text_blocks',
        {
          'id': block.id,
          'page_id': page.id,
          'text': block.text,
          'x': block.x,
          'y': block.y,
          'font_family': block.fontFamily,
          'font_size': block.fontSize,
          'color_hex': block.colorHex,
          'text_align': block.textAlign,
          'list_type': block.listType,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
    batch.delete('stickers', where: 'page_id = ?', whereArgs: [page.id]);
    for (final sticker in stickersSnapshot) {
      batch.insert(
        'stickers',
        {
          'id': sticker.id,
          'page_id': page.id,
          'content': sticker.content,
          'x': sticker.x,
          'y': sticker.y,
          'size': sticker.size,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
    batch.delete('sticky_notes', where: 'page_id = ?', whereArgs: [page.id]);
    for (final note in stickyNotesSnapshot) {
      batch.insert(
        'sticky_notes',
        {
          'id': note.id,
          'page_id': page.id,
          'text': note.text,
          'x': note.x,
          'y': note.y,
          'width': note.width,
          'height': note.height,
          'color_hex': note.colorHex,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
    batch.delete('canvas_images', where: 'page_id = ?', whereArgs: [page.id]);
    for (final img in imagesSnapshot) {
      batch.insert(
        'canvas_images',
        {
          'id': img.id,
          'page_id': page.id,
          'file_path': img.filePath,
          'x': img.x,
          'y': img.y,
          'width': img.width,
          'height': img.height,
          'rotation_rad': img.rotationRad,
          'opacity': img.opacity,
          'locked': img.locked ? 1 : 0,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
    await batch.commit(noResult: true);
  }

  Future<List<NotePage>> _loadPages(Database db, String notebookId) async {
    final pageRows = await db.query(
      'pages',
      where: 'notebook_id = ?',
      whereArgs: [notebookId],
      orderBy: 'page_index ASC',
    );
    final pages = await Future.wait(pageRows.map((row) async {
      final pageId = row['id'] as String;
      final parts = await Future.wait([
        _loadStrokes(db, pageId),
        _loadTextBlocks(db, pageId),
        _loadStickers(db, pageId),
        _loadStickyNotes(db, pageId),
        _loadImages(db, pageId),
      ]);
      return NotePage(
        id: pageId,
        pageIndex: row['page_index'] as int,
        paperConfig: PaperConfig(
          style: PaperStyle.values.firstWhere(
            (e) => e.name == (row['style'] as String),
            orElse: () => PaperStyle.grid,
          ),
          spacing: (row['spacing'] as num).toDouble(),
          lineColorHex: row['line_color_hex'] as String,
          backgroundColorHex: row['background_color_hex'] as String,
        ),
        strokes: parts[0] as List<Stroke>,
        textBlocks: parts[1] as List<TextNoteBlock>,
        stickers: parts[2] as List<StickerItem>,
        stickyNotes: parts[3] as List<StickyNoteItem>,
        images: parts[4] as List<CanvasImageItem>,
        backgroundImagePath: row['background_image_path'] as String?,
        searchableText: row['searchable_text'] as String? ?? '',
      );
    }));
    return pages;
  }

  Future<List<Stroke>> _loadStrokes(Database db, String pageId) async {
    final results = await Future.wait([
      db.query('strokes', where: 'page_id = ?', whereArgs: [pageId]),
      db.rawQuery(
        'SELECT sp.stroke_id, sp.x, sp.y, sp.pressure, sp.altitude, sp.azimuth, sp.timestamp '
        'FROM stroke_points sp '
        'INNER JOIN strokes s ON sp.stroke_id = s.id '
        'WHERE s.page_id = ? '
        'ORDER BY sp.stroke_id ASC, sp.seq ASC',
        [pageId],
      ),
    ]);
    final strokeRows = results[0];
    final allPointRows = results[1];

    final pointsByStroke = <String, List<StrokePoint>>{};
    for (final r in allPointRows) {
      final sid = r['stroke_id'] as String;
      (pointsByStroke[sid] ??= []).add(StrokePoint(
        x: (r['x'] as num).toDouble(),
        y: (r['y'] as num).toDouble(),
        pressure: (r['pressure'] as num).toDouble(),
        altitude: (r['altitude'] as num).toDouble(),
        azimuth: (r['azimuth'] as num).toDouble(),
        timestamp: (r['timestamp'] as num).toDouble(),
      ));
    }

    final strokes = <Stroke>[];
    for (final row in strokeRows) {
      final strokeId = row['id'] as String;
      strokes.add(Stroke(
        id: strokeId,
        points: pointsByStroke[strokeId] ?? const [],
        colorHex: row['color_hex'] as String,
        lineWidth: (row['line_width'] as num).toDouble(),
        toolType: row['tool_type'] as String,
        timestamp: (row['timestamp'] as num).toDouble(),
        audioOffsetMs: (row['audio_offset_ms'] as num?)?.toInt(),
        audioRecordingId: row['audio_recording_id'] as String?,
        opacity: (row['opacity'] as num?)?.toDouble() ?? 1.0,
        isFilled: (row['is_filled'] as int? ?? 0) == 1,
      ));
    }
    return strokes;
  }

  Future<List<TextNoteBlock>> _loadTextBlocks(Database db, String pageId) async {
    final rows = await db.query('text_blocks', where: 'page_id = ?', whereArgs: [pageId]);
    return rows
        .map((r) => TextNoteBlock(
              id: r['id'] as String,
              text: r['text'] as String,
              x: (r['x'] as num).toDouble(),
              y: (r['y'] as num).toDouble(),
              fontFamily: r['font_family'] as String,
              fontSize: (r['font_size'] as num).toDouble(),
              colorHex: r['color_hex'] as String,
              textAlign: r['text_align'] as String? ?? 'left',
              listType: r['list_type'] as String? ?? 'none',
            ))
        .toList();
  }

  Future<List<StickerItem>> _loadStickers(Database db, String pageId) async {
    final rows = await db.query('stickers', where: 'page_id = ?', whereArgs: [pageId]);
    return rows
        .map((r) => StickerItem(
              id: r['id'] as String,
              content: r['content'] as String,
              x: (r['x'] as num).toDouble(),
              y: (r['y'] as num).toDouble(),
              size: (r['size'] as num).toDouble(),
            ))
        .toList();
  }

  Future<List<StickyNoteItem>> _loadStickyNotes(
      Database db, String pageId) async {
    final rows =
        await db.query('sticky_notes', where: 'page_id = ?', whereArgs: [pageId]);
    return rows
        .map((r) => StickyNoteItem(
              id: r['id'] as String,
              text: r['text'] as String,
              x: (r['x'] as num).toDouble(),
              y: (r['y'] as num).toDouble(),
              width: (r['width'] as num).toDouble(),
              height: (r['height'] as num).toDouble(),
              colorHex: r['color_hex'] as String,
            ))
        .toList();
  }

  Future<List<CanvasImageItem>> _loadImages(
      Database db, String pageId) async {
    final rows =
        await db.query('canvas_images', where: 'page_id = ?', whereArgs: [pageId]);
    return rows
        .map((r) => CanvasImageItem(
              id: r['id'] as String,
              filePath: r['file_path'] as String,
              x: (r['x'] as num).toDouble(),
              y: (r['y'] as num).toDouble(),
              width: (r['width'] as num).toDouble(),
              height: (r['height'] as num).toDouble(),
              rotationRad: (r['rotation_rad'] as num?)?.toDouble() ?? 0.0,
              opacity: (r['opacity'] as num?)?.toDouble() ?? 1.0,
              locked: (r['locked'] as int? ?? 0) == 1,
            ))
        .toList();
  }
}
