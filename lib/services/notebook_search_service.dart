import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../models/notebook_models.dart';

class SearchHit {
  final String notebookId;
  final String notebookTitle;
  final String pageId;
  final int pageIndex;
  final String snippet;

  const SearchHit({
    required this.notebookId,
    required this.notebookTitle,
    required this.pageId,
    required this.pageIndex,
    required this.snippet,
  });
}

class NotebookSearchService {
  NotebookSearchService._();
  static final NotebookSearchService instance = NotebookSearchService._();

  Database? _db;
  bool _ftsAvailable = true;

  Future<Database> get database async {
    if (_db != null) return _db!;
    final dbDir = await getDatabasesPath();
    final dbPath = p.join(dbDir, 'custom_note_search.db');

    _db = await openDatabase(
      dbPath,
      version: 1,
      onOpen: (db) async {
        final ftsRows = await db.rawQuery(
          "SELECT name FROM sqlite_master WHERE type='table' AND name='page_search_fts'",
        );
        if (ftsRows.isNotEmpty) {
          _ftsAvailable = true;
          return;
        }
        final fallbackRows = await db.rawQuery(
          "SELECT name FROM sqlite_master WHERE type='table' AND name='page_search_fallback'",
        );
        if (fallbackRows.isNotEmpty) {
          _ftsAvailable = false;
          return;
        }
        try {
          await db.execute('''
            CREATE VIRTUAL TABLE page_search_fts USING fts5(
              notebook_id UNINDEXED,
              page_id UNINDEXED,
              page_index UNINDEXED,
              notebook_title,
              content,
              tokenize='porter unicode61'
            );
          ''');
          _ftsAvailable = true;
        } catch (_) {
          _ftsAvailable = false;
          await db.execute('''
            CREATE TABLE IF NOT EXISTS page_search_fallback (
              notebook_id TEXT,
              page_id TEXT PRIMARY KEY,
              page_index INTEGER,
              notebook_title TEXT,
              content TEXT
            );
          ''');
        }
      },
    );
    return _db!;
  }

  Future<void> indexPage(Notebook notebook, NotePage page) async {
    final db = await database;
    final body = buildIndexedPageText(page);

    if (_ftsAvailable) {
      await db.delete(
        'page_search_fts',
        where: 'page_id = ?',
        whereArgs: [page.id],
      );
      if (body.isNotEmpty || notebook.title.isNotEmpty) {
        await db.insert('page_search_fts', {
          'notebook_id': notebook.id,
          'page_id': page.id,
          'page_index': page.pageIndex,
          'notebook_title': notebook.title,
          'content': body,
        });
      }
    } else {
      await db.insert('page_search_fallback', {
        'notebook_id': notebook.id,
        'page_id': page.id,
        'page_index': page.pageIndex,
        'notebook_title': notebook.title,
        'content': body,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    }
  }

  /// Remove a deleted page's index entry so deleted content cannot appear in search.
  Future<void> deletePage(String pageId) async {
    final db = await database;
    final table = _ftsAvailable ? 'page_search_fts' : 'page_search_fallback';
    await db.delete(table, where: 'page_id = ?', whereArgs: [pageId]);
  }

  /// Remove all search index entries belonging to [notebookId].
  Future<void> deleteNotebook(String notebookId) async {
    final db = await database;
    final table = _ftsAvailable ? 'page_search_fts' : 'page_search_fallback';
    await db.delete(table, where: 'notebook_id = ?', whereArgs: [notebookId]);
  }

  Future<void> indexNotebook(Notebook notebook) async {
    final db = await database;
    final table = _ftsAvailable ? 'page_search_fts' : 'page_search_fallback';
    final keepIds = notebook.pages.map((p) => p.id).toSet();
    final existing = await db.query(
      table,
      columns: ['page_id'],
      where: 'notebook_id = ?',
      whereArgs: [notebook.id],
    );
    for (final row in existing) {
      final pid = row['page_id'] as String?;
      if (pid != null && !keepIds.contains(pid)) {
        await db.delete(table, where: 'page_id = ?', whereArgs: [pid]);
      }
    }
    for (final page in notebook.pages) {
      await indexPage(notebook, page);
    }
  }

  Future<List<SearchHit>> search(String rawQuery) async {
    final trimmed = rawQuery.trim();
    if (trimmed.isEmpty) return [];

    final db = await database;
    if (_ftsAvailable) {
      final tokens = buildPrefixQuery(trimmed);
      if (tokens.isEmpty) return [];

      final rows = await db.rawQuery(
        '''
        SELECT
          notebook_id,
          notebook_title,
          page_id,
          page_index,
          snippet(page_search_fts, 4, '[', ']', '...', 12) AS snip
        FROM page_search_fts
        WHERE page_search_fts MATCH ?
        ORDER BY rank
        LIMIT 30
      ''',
        [tokens],
      );

      return rows
          .map(
            (r) => SearchHit(
              notebookId: r['notebook_id'] as String? ?? '',
              notebookTitle: r['notebook_title'] as String? ?? 'Notebook',
              pageId: r['page_id'] as String? ?? '',
              pageIndex: (r['page_index'] as num?)?.toInt() ?? 0,
              snippet: (r['snip'] as String? ?? '').trim(),
            ),
          )
          .toList();
    } else {
      final escaped = '%${escapeLikePattern(trimmed)}%';
      final rows = await db.rawQuery(
        '''
        SELECT notebook_id, notebook_title, page_id, page_index, content
        FROM page_search_fallback
        WHERE content LIKE ? ESCAPE '\\' OR notebook_title LIKE ? ESCAPE '\\'
        LIMIT 30
      ''',
        [escaped, escaped],
      );
      return rows
          .map(
            (r) => SearchHit(
              notebookId: r['notebook_id'] as String? ?? '',
              notebookTitle: r['notebook_title'] as String? ?? 'Notebook',
              pageId: r['page_id'] as String? ?? '',
              pageIndex: (r['page_index'] as num?)?.toInt() ?? 0,
              snippet: r['content'] as String? ?? '',
            ),
          )
          .toList();
    }
  }

  /// Combines OCR/searchable text, typed text blocks, and sticky-note text
  /// into a single searchable string for [page].
  static String buildIndexedPageText(NotePage page) {
    final parts = <String>[];
    final seen = <String>{};
    void addPart(String raw) {
      final t = raw.trim();
      if (t.isNotEmpty && seen.add(t)) {
        parts.add(t);
      }
    }

    addPart(page.searchableText);
    for (final b in page.textBlocks) {
      addPart(b.text);
    }
    for (final n in page.stickyNotes) {
      addPart(n.text);
    }
    return parts.join('\n');
  }

  /// Escape SQL LIKE wildcards so punctuation and literals match exactly.
  static String escapeLikePattern(String input) => input
      .replaceAll('\\', '\\\\')
      .replaceAll('%', '\\%')
      .replaceAll('_', '\\_');

  /// Treat user input as literal prefix terms, never as FTS operators.
  static String buildPrefixQuery(String input) => input
      .trim()
      .split(RegExp(r'\s+'))
      .where((term) => term.isNotEmpty)
      .map((term) => '"${term.replaceAll('"', '""')}"*')
      .join(' ');
}
