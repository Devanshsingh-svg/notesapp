import 'dart:ui' as ui;

import '../models/notebook_models.dart';

/// A uniform spatial hash grid over page space.
///
/// Partitions the page into [cellSize] pt cells and indexes each committed
/// stroke by the cells its (line-width-expanded) AABB overlaps. This turns
/// viewport culling, eraser hit-testing, and lasso selection into O(1) cell
/// lookups instead of scanning every stroke on the page.
///
/// The index retains a copy of each indexed stroke so that
/// [hitTestCircle] can run an exact per-point distance test without the
/// caller re-fetching stroke bodies. Callers keep the authoritative page
/// store and call [insert]/[remove]/[reinsert] as strokes change.
class StrokeSpatialIndex {
  /// Width/height of one grid cell in logical points.
  static const double cellSize = 256.0;

  /// (cellX, cellY) -> set of stroke ids whose expanded AABB covers that cell.
  final Map<String, Set<String>> _cells = {};

  /// stroke id -> expanded AABB used at insertion time.
  final Map<String, ui.Rect> _expanded = {};

  /// stroke id -> full stroke body (for precision hit-testing).
  final Map<String, Stroke> _strokes = {};

  int _cellSpanX = 0;
  int _cellSpanY = 0;

  int _cellFor(double coord) => (coord / cellSize).floor();

  String _key(int cx, int cy) => '$cx,$cy';

  void _trackSpan(ui.Rect bounds) {
    final cx0 = _cellFor(bounds.left);
    final cy0 = _cellFor(bounds.top);
    final cx1 = _cellFor(bounds.right);
    final cy1 = _cellFor(bounds.bottom);
    if (cx1 - cx0 + 1 > _cellSpanX) _cellSpanX = cx1 - cx0 + 1;
    if (cy1 - cy0 + 1 > _cellSpanY) _cellSpanY = cy1 - cy0 + 1;
  }

  /// Register [stroke] in the grid, using its AABB expanded by
  /// `lineWidth * 2` so that near-miss queries (eraser, lasso) still catch it.
  void insert(Stroke stroke) {
    _strokes[stroke.id] = stroke;
    _expanded[stroke.id] = _expandBounds(stroke.bounds, stroke.lineWidth);
    _trackSpan(_expanded[stroke.id]!);
    final b = _expanded[stroke.id]!;
    final cx0 = _cellFor(b.left);
    final cy0 = _cellFor(b.top);
    final cx1 = _cellFor(b.right);
    final cy1 = _cellFor(b.bottom);
    for (var cy = cy0; cy <= cy1; cy++) {
      for (var cx = cx0; cx <= cx1; cx++) {
        _cells.putIfAbsent(_key(cx, cy), () => <String>{}).add(stroke.id);
      }
    }
  }

  /// Remove [strokeId] from every cell it occupies.
  void remove(String strokeId) {
    final bounds = _expanded.remove(strokeId);
    _strokes.remove(strokeId);
    if (bounds == null) return;
    final cx0 = _cellFor(bounds.left);
    final cy0 = _cellFor(bounds.top);
    final cx1 = _cellFor(bounds.right);
    final cy1 = _cellFor(bounds.bottom);
    for (var cy = cy0; cy <= cy1; cy++) {
      for (var cx = cx0; cx <= cx1; cx++) {
        final cell = _cells[_key(cx, cy)];
        if (cell != null) {
          cell.remove(strokeId);
          if (cell.isEmpty) _cells.remove(_key(cx, cy));
        }
      }
    }
  }

  /// Stroke body by id, or `null` if not indexed. Used by the tile rasterizer.
  Stroke? stroke(String id) => _strokes[id];

  /// Replace the stored stroke and its expanded bounds (e.g. after a stroke is
  /// transformed), re-inserting it into the affected cells.
  void reinsert(Stroke stroke) {
    remove(stroke.id);
    insert(stroke);
  }

  /// Return the ids of strokes whose expanded AABB overlaps [rect].
  Set<String> queryRect(ui.Rect rect) {
    final found = <String>{};
    final cx0 = _cellFor(rect.left);
    final cy0 = _cellFor(rect.top);
    final cx1 = _cellFor(rect.right);
    final cy1 = _cellFor(rect.bottom);
    for (var cy = cy0; cy <= cy1; cy++) {
      for (var cx = cx0; cx <= cx1; cx++) {
        final cell = _cells[_key(cx, cy)];
        if (cell != null) found.addAll(cell);
      }
    }
    return found;
  }

  /// Return the ids of strokes that contain any point within [radius] of
  /// [center]. Used for precision (point-proximity) erasing.
  ///
  /// First filters by expanded-AABB overlap of the circular query box, then
  /// performs an exact per-point distance test against [stroke.points].
  Set<String> hitTestCircle(ui.Offset center, double radius) {
    final queryBox = ui.Rect.fromLTWH(
      center.dx - radius,
      center.dy - radius,
      radius * 2,
      radius * 2,
    );
    final candidates = queryRect(queryBox);
    final hits = <String>{};
    final r2 = radius * radius;
    for (final id in candidates) {
      final stroke = _strokes[id];
      if (stroke == null) continue;
      for (final pt in stroke.points) {
        final dx = pt.x - center.dx;
        final dy = pt.y - center.dy;
        if (dx * dx + dy * dy <= r2) {
          hits.add(id);
          break;
        }
      }
    }
    return hits;
  }

  /// Number of distinct stroke ids currently indexed.
  int get strokeCount => _strokes.length;

  /// Number of occupied grid cells.
  int get occupiedCellCount => _cells.length;

  /// Clear the entire grid.
  void clear() {
    _cells.clear();
    _expanded.clear();
    _strokes.clear();
    _cellSpanX = 0;
    _cellSpanY = 0;
  }

  ui.Rect _expandBounds(ui.Rect bounds, double lineWidth) {
    final pad = lineWidth * 2.0;
    return ui.Rect.fromLTRB(
      bounds.left - pad,
      bounds.top - pad,
      bounds.right + pad,
      bounds.bottom + pad,
    );
  }
}
