package dev.mongollayout.engine.core

import android.graphics.Path
import android.util.LruCache

/**
 * Thread-safe LRU cache mapping `(fontId, glyphId)` to normalized 1-em [Path]
 * outlines extracted on demand from Rust via `skrifa`.
 */
class MglGlyphPathCache(maxEntries: Int = 4096) {
    private data class Key(val fontId: Int, val glyphId: Int, val weight: Int)
    private sealed interface Entry {
        data class Outline(val path: Path) : Entry
        data object Empty : Entry
    }

    private val cache = LruCache<Key, Entry>(maxEntries.coerceAtLeast(1))

    fun getOrLoad(fontId: Int, glyphId: Int, weight: Int = 400): Path? {
        val key = Key(fontId, glyphId, weight)
        val existing = cache.get(key)
        if (existing != null) {
            return (existing as? Entry.Outline)?.path
        }

        MglNativeBridge.ensureLoaded()
        val raw = if (weight == 400) {
            MglNativeBridge.nativeExtractOutline(fontId, glyphId)
        } else {
            MglNativeBridge.nativeExtractOutlineWithWeight(fontId, glyphId, weight)
        }
        if (raw.size < 3 || raw[0] == 0f) return null
        val verbCount = raw[2].toInt()
        if (verbCount == 0) {
            cache.put(key, Entry.Empty)
            return null
        }

        val path = Path()
        var ci = 3 + verbCount
        for (vi in 0 until verbCount) {
            when (raw[3 + vi].toInt()) {
                0 -> { // MoveTo
                    path.moveTo(raw[ci], -raw[ci + 1])
                    ci += 2
                }
                1 -> { // LineTo
                    path.lineTo(raw[ci], -raw[ci + 1])
                    ci += 2
                }
                2 -> { // QuadTo
                    path.quadTo(raw[ci], -raw[ci + 1], raw[ci + 2], -raw[ci + 3])
                    ci += 4
                }
                3 -> { // CurveTo
                    path.cubicTo(
                        raw[ci], -raw[ci + 1],
                        raw[ci + 2], -raw[ci + 3],
                        raw[ci + 4], -raw[ci + 5],
                    )
                    ci += 6
                }
                4 -> path.close()
            }
        }
        cache.put(key, Entry.Outline(path))
        return path
    }

    fun evictFont(fontId: Int) {
        val snap = cache.snapshot()
        snap.keys.filter { it.fontId == fontId }.forEach { cache.remove(it) }
    }

    fun trim(maxEntries: Int) {
        if (maxEntries <= 0) {
            cache.evictAll()
        } else {
            cache.trimToSize(maxEntries)
        }
    }

    fun clear() = cache.evictAll()

    companion object {
        val shared = MglGlyphPathCache()
    }
}
