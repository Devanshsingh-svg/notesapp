import 'dart:ui' as ui;

import '../perf/inkwell_perf_monitor.dart';

/// Logical-pt tile dimensions.
const int kTileSize = 512;

/// Hard memory ceiling for cached tile textures (128 MB) & tile count cap (64).
const int kTileCacheCapBytes = 128 * 1024 * 1024;
const int kTileCacheMaxTiles = 64;

/// Identifies one cached render tile.
class TileKey {
  final String pageId;
  final int tileX;
  final int tileY;
  final int zoomBucket;

  const TileKey({
    required this.pageId,
    required this.tileX,
    required this.tileY,
    required this.zoomBucket,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is TileKey &&
          runtimeType == other.runtimeType &&
          pageId == other.pageId &&
          tileX == other.tileX &&
          tileY == other.tileY &&
          zoomBucket == other.zoomBucket;

  @override
  int get hashCode => Object.hash(pageId, tileX, tileY, zoomBucket);

  @override
  String toString() =>
      'TileKey(pageId:$pageId, t:$tileX,$tileY, z:$zoomBucket)';
}

/// One cached tile entry.
class _TileEntry {
  final TileKey key;
  ui.Image image;
  int bytes;
  int revision;
  bool dirty;
  int lastAccessSeq;

  _TileEntry({
    required this.key,
    required this.image,
    required this.bytes,
    this.revision = 0,
    this.dirty = false,
    this.lastAccessSeq = 0,
  });

  void dispose() {
    image.dispose();
  }
}

/// Caches page tiles as `ui.Image`s keyed by (pageId, tileX, tileY,
/// zoomBucket).
///
/// - Dirty-rect invalidation: [markDirty] flags only the tiles a committed or
///   erased stroke touches.
/// - Revision tokens: each successful rasterize bumps [TileEntry.revision];
///   callers compare the token they received against the current one to detect
///   stale tiles.
/// - LRU cap: [kTileCacheCapBytes] (128 MB); evicted tiles call
///   `ui.Image.dispose()` to release GPU textures promptly instead of waiting
///   on GC.
class StrokeTileCache {
  StrokeTileCache({
    this.capBytes = kTileCacheCapBytes,
    this.maxTiles = kTileCacheMaxTiles,
    required this.rasterize,
  });

  /// Max bytes of decoded tile textures resident at once.
  final int capBytes;

  /// Max number of tiles in the LRU cache (~64).
  final int maxTiles;

  /// Renders a dirty/missing tile into a `ui.Image`. Runs off the UI thread
  /// when the caller wraps it in an isolate/compute.
  final Future<ui.Image> Function(TileKey key) rasterize;

  final Map<TileKey, _TileEntry> _tiles = {};
  final Map<TileKey, Object> _inFlight = {};
  int _bytesUsed = 0;
  int _accessSeq = 0;
  int _revisionCounter = 0;

  /// Current resident tile texture bytes.
  int get bytesUsed => _bytesUsed;

  /// Number of resident tiles.
  int get tileCount => _tiles.length;

  /// Total number of tile (re)rasterizations performed.
  int get rasterizeCount => _revisionCounter;

  /// Convert a world-space point to tile coords.
  static int tileCoord(double world) => (world / kTileSize).floor();

  /// Convert a world-space rect to the inclusive range of tile coords it spans.
  void tileRangeForRect(
    ui.Rect rect, {
    required void Function(int tileX, int tileY) onTile,
  }) {
    final x0 = tileCoord(rect.left);
    final y0 = tileCoord(rect.top);
    final x1 = tileCoord(rect.right);
    final y1 = tileCoord(rect.bottom);
    for (var y = y0; y <= y1; y++) {
      for (var x = x0; x <= x1; x++) {
        onTile(x, y);
      }
    }
  }

  /// Mark every tile intersecting [worldRect] on [pageId] (across all zoom
  /// buckets) as dirty so the next [getTile] re-rasterizes it.
  void markDirty(String pageId, ui.Rect worldRect) {
    final x0 = tileCoord(worldRect.left);
    final y0 = tileCoord(worldRect.top);
    final x1 = tileCoord(worldRect.right);
    final y1 = tileCoord(worldRect.bottom);
    bool overlaps(TileKey key) =>
        key.pageId == pageId &&
        key.tileX >= x0 &&
        key.tileX <= x1 &&
        key.tileY >= y0 &&
        key.tileY <= y1;
    for (final entry in _tiles.values) {
      if (overlaps(entry.key)) entry.dirty = true;
    }
    _inFlight.removeWhere((key, _) => overlaps(key));
  }

  /// Mark every tile intersecting [worldRect] on [pageId] at [zoomBucket]
  /// dirty.
  void markDirtyAtZoom(String pageId, ui.Rect worldRect, int zoomBucket) {
    tileRangeForRect(worldRect, onTile: (tx, ty) {
      final key =
          TileKey(pageId: pageId, tileX: tx, tileY: ty, zoomBucket: zoomBucket);
      final entry = _tiles[key];
      if (entry != null) entry.dirty = true;
      _inFlight.remove(key);
    });
  }

  /// Return the tile for [key], rasterizing it via [rasterize] if it is
  /// missing or dirty. The returned image is owned by the cache and must not
  /// be disposed by the caller.
  ///
  /// [revision] is set to this tile's current revision token; callers can
  /// compare it later to detect invalidation.
  Future<ui.Image?> getTile(TileKey key, {int? revision}) async {
    _accessSeq++;
    final entry = _tiles[key];
    if (entry != null && !entry.dirty) {
      entry.lastAccessSeq = _accessSeq;
      revision ??= entry.revision;
      return entry.image;
    }

    final request = Object();
    _inFlight[key] = request;
    try {
      final image = await rasterize(key);
      if (!identical(_inFlight[key], request)) {
        image.dispose();
        return null;
      }
      _replaceOrInsert(key, image, _imageBytes(image));
      return _tiles[key]?.image;
    } finally {
      if (identical(_inFlight[key], request)) _inFlight.remove(key);
    }
  }

  /// Returns true if a tile entry (clean or dirty) exists for [key].
  bool hasEntry(TileKey key) => _tiles.containsKey(key);

  /// Synchronously return the resident tile image for [key], or `null` if it
  /// is not yet cached (or is dirty). Use this from `CustomPainter.paint`
  /// where async rasterization is not possible; pair with [getTile] to fetch
  /// missing tiles off the paint loop.
  ui.Image? resident(TileKey key) {
    final entry = _tiles[key];
    if (entry == null || entry.dirty) return null;
    entry.lastAccessSeq = ++_accessSeq;
    return entry.image;
  }

  /// Replace [key]'s entry (or insert) and enforce the LRU byte cap.
  void _replaceOrInsert(TileKey key, ui.Image image, int bytes) {
    final existing = _tiles.remove(key);
    if (existing != null) {
      _bytesUsed -= existing.bytes;
      existing.dispose();
    }

    final entry = _TileEntry(
      key: key,
      image: image,
      bytes: bytes,
      revision: _revisionCounter++,
      dirty: false,
      lastAccessSeq: ++_accessSeq,
    );
    _tiles[key] = entry;
    _bytesUsed += bytes;

    _enforceCap();
    InkwellPerfMonitor.instance
        .updateTileStats(count: _tiles.length, bytes: _bytesUsed);
  }

  /// Evict least-recently-used tiles until under [capBytes] and [maxTiles].
  void _enforceCap() {
    while ((_bytesUsed > capBytes || _tiles.length > maxTiles) &&
        _tiles.isNotEmpty) {
      _TileEntry? victim;
      for (final entry in _tiles.values) {
        if (victim == null || entry.lastAccessSeq < victim.lastAccessSeq) {
          victim = entry;
        }
      }
      if (victim == null) break;
      _tiles.remove(victim.key);
      _bytesUsed -= victim.bytes;
      victim.dispose();
    }
  }

  /// Drop a single tile from the cache and release its GPU texture.
  void disposeTile(TileKey key) {
    _inFlight.remove(key);
    final entry = _tiles.remove(key);
    if (entry != null) {
      _bytesUsed -= entry.bytes;
      entry.dispose();
      InkwellPerfMonitor.instance
          .updateTileStats(count: _tiles.length, bytes: _bytesUsed);
    }
  }

  /// Drop every tile belonging to [pageId] and release their textures.
  void disposePage(String pageId) {
    _inFlight.removeWhere((key, _) => key.pageId == pageId);
    final keys = _tiles.keys.where((k) => k.pageId == pageId).toList();
    for (final key in keys) {
      disposeTile(key);
    }
  }

  /// Drop every tile and release all GPU textures.
  void disposeAll() {
    _inFlight.clear();
    for (final entry in _tiles.values) {
      entry.dispose();
    }
    _tiles.clear();
    _bytesUsed = 0;
    InkwellPerfMonitor.instance.updateTileStats(count: 0, bytes: 0);
  }

  /// Notify the cache that a tile was externally re-rasterized at [revision],
  /// clearing its dirty flag so [getTile] serves it without re-rendering.
  void markClean(TileKey key, int revision) {
    final entry = _tiles[key];
    if (entry != null) {
      entry.dirty = false;
      entry.revision = revision;
      entry.lastAccessSeq = ++_accessSeq;
    }
  }

  int _imageBytes(ui.Image image) {
    // RGBA8888 = 4 bytes per logical pixel.
    return (image.width * image.height * 4).toInt();
  }
}
