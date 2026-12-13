package dev.mongollayout.engine.core

import android.content.Context
import java.io.File
import java.util.concurrent.ConcurrentHashMap

/**
 * Registry for dynamically loading standard Unicode OpenType Mongolian fonts
 * into Rust `mgl_jni` from Android `assets/`, memory bytes, or local files.
 */
object MglFontRegistry {
    private val familiesById = ConcurrentHashMap<Int, String>()

    fun isRegisteredFamily(family: String?): Boolean {
        if (family.isNullOrEmpty()) return false
        return familiesById.values.any { it.equals(family, ignoreCase = true) }
    }

    fun registerAsset(
        context: Context,
        family: String,
        assetPath: String,
        weight: Int = 400,
        italic: Boolean = false,
        fontIndex: Int = 0,
        isDefault: Boolean = false,
    ): Int {
        val bytes = context.assets.open(assetPath).use { it.readBytes() }
        return registerBytes(family, bytes, weight, italic, fontIndex, isDefault)
    }

    fun registerFile(
        family: String,
        file: File,
        weight: Int = 400,
        italic: Boolean = false,
        fontIndex: Int = 0,
        isDefault: Boolean = false,
    ): Int = registerBytes(family, file.readBytes(), weight, italic, fontIndex, isDefault)

    fun registerBytes(
        family: String,
        bytes: ByteArray,
        weight: Int = 400,
        italic: Boolean = false,
        fontIndex: Int = 0,
        isDefault: Boolean = false,
    ): Int {
        require(family.isNotBlank()) { "Font family must not be empty." }
        require(bytes.isNotEmpty()) { "Font bytes must not be empty." }
        MglNativeBridge.ensureLoaded()
        val fontId = MglNativeBridge.nativeRegisterFont(
            family,
            weight,
            italic,
            fontIndex,
            isDefault,
            bytes,
        )
        check(fontId > 0) { "Rust mgl_jni rejected font \"$family\"." }
        familiesById[fontId] = family
        return fontId
    }

    fun unregister(fontId: Int): Boolean {
        MglNativeBridge.ensureLoaded()
        val removed = MglNativeBridge.nativeUnregisterFont(fontId)
        if (removed) {
            familiesById.remove(fontId)
            MglGlyphPathCache.shared.evictFont(fontId)
        }
        return removed
    }

    fun unregisterFamily(family: String): Int {
        MglNativeBridge.ensureLoaded()
        val removed = MglNativeBridge.nativeUnregisterFamily(family)
        if (removed > 0) {
            val ids = familiesById.entries.filter { it.value == family }.map { it.key }
            ids.forEach {
                familiesById.remove(it)
                MglGlyphPathCache.shared.evictFont(it)
            }
        }
        return removed
    }

    fun clearAll() {
        if (!MglNativeBridge.isLoaded) return
        MglNativeBridge.nativeClearFonts()
        familiesById.clear()
        MglGlyphPathCache.shared.clear()
    }

    fun clearShapeCache() {
        if (!MglNativeBridge.isLoaded) return
        MglNativeBridge.nativeShapeCacheClear()
    }

    fun setShapeCacheCapacity(maxEntries: Int) {
        MglNativeBridge.ensureLoaded()
        MglNativeBridge.nativeShapeCacheSetCapacity(maxEntries.coerceAtLeast(0))
    }

    /** One-line memory pressure handler for Android IME (`onTrimMemory` / `onLowMemory`). */
    fun handleLowMemory(shapeCacheLimit: Int = 32, glyphCacheLimit: Int = 0) {
        if (!MglNativeBridge.isLoaded) return
        MglNativeBridge.nativeShapeCacheSetCapacity(shapeCacheLimit.coerceAtLeast(0))
        MglNativeBridge.nativeShapeCacheClear()
        MglGlyphPathCache.shared.trim(glyphCacheLimit)
    }
}
