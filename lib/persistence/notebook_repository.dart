import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../models/notebook_models.dart';

/// Persists [Notebook], [NoteFolder], [FlashcardItem], [AudioRecordingMeta],
/// [StickerItem], and [AppSettings] to SQLite so all workspace state survives
/// restarts.
class NotebookRepository {
  NotebookRepository._();
  static final NotebookRepository instance = NotebookRepository._();

  Database? _db;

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
            cover_color_hex TEXT DEFAULT '#2563EB'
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
        await _ensureColumn(db, 'notebooks', 'cover_color_hex', "TEXT DEFAULT '#2563EB'");
        await _ensureColumn(db, 'pages', 'background_image_path', 'TEXT');
        await _ensureColumn(db, 'strokes', 'audio_offset_ms', 'INTEGER');
        await _ensureIndexes(db);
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
             (SELECT COUNT(*) FROM pages p WHERE p.notebook_id = n.id) AS page_count
      FROM notebooks n
      ${includeTrashed ? '' : 'WHERE COALESCE(n.is_trashed, 0) = 0'}
      ORDER BY n.modification_date DESC
    ''');
    return rows;
  }

  Future<void> setNotebookFavorite(String notebookId, bool isFavorite) async {
    final db = await _database;
    await db.update(
      'notebooks',
      {'is_favorite': isFavorite ? 1 : 0},
      where: 'id = ?',
      whereArgs: [notebookId],
    );
  }

  Future<void> moveNotebookToFolder(String notebookId, String? folderId) async {
    final db = await _database;
    await db.update(
      'notebooks',
      {'folder_id': folderId},
      where: 'id = ?',
      whereArgs: [notebookId],
    );
  }

  Future<void> setNotebookTrashed(String notebookId, bool trashed) async {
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
    final db = await _database;
    await db.update(
      'notebooks',
      {'passcode': (passcode != null && passcode.isNotEmpty) ? passcode : null},
      where: 'id = ?',
      whereArgs: [notebookId],
    );
  }

  /// Save [notebook] (insert or replace) with all its pages, strokes, points,
  /// text blocks, stickers, audio metadata, and flashcards in one transaction.
  Future<void> saveNotebook(Notebook notebook) async {
    final db = await _database;
    final pagesSnapshot = List<NotePage>.from(notebook.pages);
    final audioSnapshot = List<AudioRecordingMeta>.from(notebook.audioRecordings);
    final cardsSnapshot = List<FlashcardItem>.from(notebook.flashcards);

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
        });
      }
    });
  }

  /// Load [Notebook] by id, or `null` if not found.
  Future<Notebook?> loadNotebook(String id) async {
    final db = await _database;
    final rows = await db.query(
      'notebooks',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    final row = rows[0];
    final pages = await _loadPages(db, id);
    final audioRows = await db.query(
      'audio_recordings',
      where: 'notebook_id = ?',
      whereArgs: [id],
      orderBy: 'created_at DESC',
    );
    final cardRows = await db.query(
      'flashcards',
      where: 'notebook_id = ?',
      whereArgs: [id],
    );

    return Notebook(
      id: row['id'] as String,
      title: row['title'] as String,
      creationDate: DateTime.parse(row['creation_date'] as String),
      modificationDate: DateTime.parse(row['modification_date'] as String),
      folderId: row['folder_id'] as String?,
      isTrashed: (row['is_trashed'] as int? ?? 0) == 1,
      isFavorite: (row['is_favorite'] as int? ?? 0) == 1,
      trashedAt: DateTime.tryParse(row['trashed_at'] as String? ?? ''),
      passcode: row['passcode'] as String?,
      coverColorHex: row['cover_color_hex'] as String? ?? '#2563EB',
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
              ))
          .toList(),
    );
  }

  /// Permanently delete [notebookId] and all its child records.
  Future<void> deleteNotebook(String notebookId) async {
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
  }

  // ---- App Settings ----

  Future<AppSettings> loadSettings() async {
    final db = await _database;
    final rows = await db.query('app_settings');
    final map = <String, String>{
      for (final r in rows) r['key'] as String: r['value'] as String,
    };
    return AppSettings(
      darkMode: map['dark_mode'] == '1',
      accentColorHex: map['accent_color'] ?? '#2563EB',
      languageCode: map['language_code'] ?? 'en',
      quickNotePaperStyle: PaperStyle.values.firstWhere(
        (s) => s.name == map['quick_paper_style'],
        orElse: () => PaperStyle.grid,
      ),
      quickNoteBgHex: map['quick_paper_bg'] ?? '#FFFDF9',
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
    final pages = <NotePage>[];
    for (final row in pageRows) {
      final pageId = row['id'] as String;
      final strokes = await _loadStrokes(db, pageId);
      final textBlocks = await _loadTextBlocks(db, pageId);
      final stickers = await _loadStickers(db, pageId);
      final stickyNotes = await _loadStickyNotes(db, pageId);
      final images = await _loadImages(db, pageId);
      pages.add(NotePage(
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
        strokes: strokes,
        textBlocks: textBlocks,
        stickers: stickers,
        stickyNotes: stickyNotes,
        images: images,
        backgroundImagePath: row['background_image_path'] as String?,
        searchableText: row['searchable_text'] as String? ?? '',
      ));
    }
    return pages;
  }

  Future<List<Stroke>> _loadStrokes(Database db, String pageId) async {
    final strokeRows = await db.query('strokes', where: 'page_id = ?', whereArgs: [pageId]);
    final strokes = <Stroke>[];
    for (final row in strokeRows) {
      final strokeId = row['id'] as String;
      final pointRows = await db.query(
        'stroke_points',
        where: 'stroke_id = ?',
        whereArgs: [strokeId],
        orderBy: 'seq ASC',
      );
      final points = pointRows
          .map((r) => StrokePoint(
                x: (r['x'] as num).toDouble(),
                y: (r['y'] as num).toDouble(),
                pressure: (r['pressure'] as num).toDouble(),
                altitude: (r['altitude'] as num).toDouble(),
                azimuth: (r['azimuth'] as num).toDouble(),
                timestamp: (r['timestamp'] as num).toDouble(),
              ))
          .toList();
      strokes.add(Stroke(
        id: strokeId,
        points: points,
        colorHex: row['color_hex'] as String,
        lineWidth: (row['line_width'] as num).toDouble(),
        toolType: row['tool_type'] as String,
        timestamp: (row['timestamp'] as num).toDouble(),
        audioOffsetMs: (row['audio_offset_ms'] as num?)?.toInt(),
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
            ))
        .toList();
  }
}
