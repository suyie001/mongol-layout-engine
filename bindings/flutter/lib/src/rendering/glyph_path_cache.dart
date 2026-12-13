import 'dart:collection';
import 'dart:ffi';
import 'dart:ui' as ui;

import '../ffi/native_loader.dart';

typedef _GlyphCacheKey = (int fontId, int glyphId, int weight);

/// LRU cache mapping `(fontId, glyphId)` pairs to normalized 1-em [ui.Path] outlines
/// extracted on demand from Rust via `skrifa`.
///
/// Coordinates are normalized so `1.0` equals `1 em`, with Y flipped from OpenType
/// Y-up into Flutter's Y-down coordinate space.
final class GlyphPathCache {
  GlyphPathCache({this.maxEntries = 4096}) : assert(maxEntries > 0);

  /// Shared default glyph outline cache used by [RenderVerticalParagraph].
  static final GlyphPathCache shared = GlyphPathCache();

  /// Maximum number of `(fontId, glyphId)` entries kept in memory.
  final int maxEntries;

  final LinkedHashMap<_GlyphCacheKey, _CachedOutline> _entries =
      LinkedHashMap<_GlyphCacheKey, _CachedOutline>();

  /// Number of entries currently stored in the cache (including empty-glyph sentinels).
  int get length => _entries.length;

  /// Returns the cached normalized 1-em [ui.Path] for `(fontId, glyphId, weight)`, or loads
  /// it from Rust on cache miss. Returns `null` for valid empty glyphs (e.g., space).
  ui.Path? getOrLoad(int fontId, int glyphId, {int weight = 400}) {
    final key = (fontId, glyphId, weight);
    final existing = _entries.remove(key);
    if (existing != null) {
      // Re-insert to mark as most recently used.
      _entries[key] = existing;
      return existing.path;
    }

    final loaded = _loadFromRust(fontId, glyphId, weight);
    if (loaded == null) {
      return null;
    }
    if (_entries.length >= maxEntries) {
      _entries.remove(_entries.keys.first);
    }
    _entries[key] = loaded;
    return loaded.path;
  }

  _CachedOutline? _loadFromRust(int fontId, int glyphId, int weight) {
    final bindings = MglNativeLoader.bindings;
    final handle = weight == 400
        ? bindings.mgl_extract_outline(fontId, glyphId)
        : bindings.mgl_extract_outline_with_weight(fontId, glyphId, weight);
    if (handle == nullptr) {
      return null;
    }
    try {
      final view = bindings.mgl_outline_view(handle);
      if (!view.ok) {
        return null;
      }
      if (view.verbs_len == 0 || view.verbs == nullptr) {
        return const _CachedOutline(null);
      }

      final verbs = view.verbs.asTypedList(view.verbs_len);
      final coords = view.coords != nullptr && view.coords_len > 0
          ? view.coords.asTypedList(view.coords_len)
          : const <double>[];

      final path = ui.Path();
      var ci = 0;
      for (var vi = 0; vi < verbs.length; vi++) {
        switch (verbs[vi]) {
          case 0: // MoveTo
            path.moveTo(coords[ci], -coords[ci + 1]);
            ci += 2;
            break;
          case 1: // LineTo
            path.lineTo(coords[ci], -coords[ci + 1]);
            ci += 2;
            break;
          case 2: // QuadTo
            path.quadraticBezierTo(
              coords[ci],
              -coords[ci + 1],
              coords[ci + 2],
              -coords[ci + 3],
            );
            ci += 4;
            break;
          case 3: // CurveTo
            path.cubicTo(
              coords[ci],
              -coords[ci + 1],
              coords[ci + 2],
              -coords[ci + 3],
              coords[ci + 4],
              -coords[ci + 5],
            );
            ci += 6;
            break;
          case 4: // Close
            path.close();
            break;
        }
      }
      return _CachedOutline(path);
    } finally {
      bindings.mgl_outline_free(handle);
    }
  }

  /// Removes all cached glyph paths belonging to [fontId].
  void evictFont(int fontId) {
    final keysToRemove = _entries.keys
        .where((key) => key.$1 == fontId)
        .toList(growable: false);
    for (final key in keysToRemove) {
      _entries.remove(key);
    }
  }

  /// Clears all cached glyph outlines.
  void clear() {
    _entries.clear();
  }
}

final class _CachedOutline {
  const _CachedOutline(this.path);

  final ui.Path? path;
}
