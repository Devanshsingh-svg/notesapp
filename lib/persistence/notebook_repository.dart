import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../models/notebook_models.dart';

/// Persists [Notebook] models to SQLite so the app survives restarts.
///
/// Schema:
///   notebooks(id, title, creation_date, modification_date)
///   pages(id, notebook_id, page_index, style, spacing, line_color_hex,
///         background_color_hex, searchable_text)
///   strokes(id, page_id, color_hex, line_width, tool_type, timestamp)
///   stroke_points(stroke_id, seq, x, y, pressure, altitude, azimuth, timestamp)
///
/// All writes run on a single database connection so inserts/updates are
/// serialized and the in-memory model stays the source of truth between saves.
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
          CREATE TABLE notebooks (
            id TEXT PRIMARY KEY,
            title TEXT NOT NULL,
            creation_date TEXT NOT NULL,
            modification_date TEXT NOT NULL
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
        await db.execute('CREATE INDEX idx_pages_notebook ON pages(notebook_id);');
        await db.execute('CREATE INDEX idx_strokes_page ON strokes(page_id);');
        await db.execute('CREATE INDEX idx_points_stroke ON stroke_points(stroke_id);');
      },
    );
    return _db!;
  }

  /// List every notebook id + title currently stored.
  Future<List<Map<String, dynamic>>> listNotebooks() async {
    final db = await _database;
    return db.query('notebooks', columns: ['id', 'title', 'modification_date']);
  }

  /// Save [notebook] (insert or replace) with all its pages, strokes, and
  /// points in one transaction.
  Future<void> saveNotebook(Notebook notebook) async {
    final db = await _database;
    await db.transaction((txn) async {
      await txn.insert(
        'notebooks',
        {
          'id': notebook.id,
          'title': notebook.title,
          'creation_date': notebook.creationDate.toIso8601String(),
          'modification_date': notebook.modificationDate.toIso8601String(),
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      for (final page in notebook.pages) {
        await _savePageTxn(txn, notebook.id, page);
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
    final notebook = Notebook(
      id: rows[0]['id'] as String,
      title: rows[0]['title'] as String,
      creationDate: DateTime.parse(rows[0]['creation_date'] as String),
      modificationDate: DateTime.parse(rows[0]['modification_date'] as String),
      pages: [],
    );
    final pages = await _loadPages(db, id);
    notebook.pages = pages;
    return notebook;
  }

  /// Delete [notebookId] and all its pages, strokes, and points (cascade via
  /// application logic since SQLite foreign keys are not enforced by default).
  Future<void> deleteNotebook(String notebookId) async {
    final db = await _database;
    await db.transaction((txn) async {
      final pages = await txn.query('pages', where: 'notebook_id = ?', whereArgs: [notebookId]);
      for (final page in pages) {
        await txn.delete('stroke_points', where: 'stroke_id IN (SELECT id FROM strokes WHERE page_id = ?)', whereArgs: [page['id']]);
        await txn.delete('strokes', where: 'page_id = ?', whereArgs: [page['id']]);
        await txn.delete('pages', where: 'id = ?', whereArgs: [page['id']]);
      }
      await txn.delete('notebooks', where: 'id = ?', whereArgs: [notebookId]);
    });
  }

  /// Close the database connection.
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
        'searchable_text': page.searchableText,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    await txn.delete('stroke_points', where: 'stroke_id IN (SELECT id FROM strokes WHERE page_id = ?)', whereArgs: [page.id]);
    await txn.delete('strokes', where: 'page_id = ?', whereArgs: [page.id]);
    for (final stroke in page.strokes) {
      await txn.insert(
        'strokes',
        {
          'id': stroke.id,
          'page_id': page.id,
          'color_hex': stroke.colorHex,
          'line_width': stroke.lineWidth,
          'tool_type': stroke.toolType,
          'timestamp': stroke.timestamp,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      for (var i = 0; i < stroke.points.length; i++) {
        final pt = stroke.points[i];
        await txn.insert(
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
      ));
    }
    return strokes;
  }
}
