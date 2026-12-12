package dev.mongollayout.engine.core

/**
 * Controls whether text routes to native horizontal Android/Compose text controls
 * (zero JNI library load) or to the Rust TB-LR Mongolian layout engine.
 */
enum class WritingMode {
    HORIZONTAL_TB,
    VERTICAL_LR,
    AUTO,
}

/** Resolves [WritingMode.AUTO] purely in Kotlin without loading `libmgl_jni.so`. */
fun resolveWritingMode(text: CharSequence, mode: WritingMode): WritingMode {
    if (mode != WritingMode.AUTO) return mode
    var i = 0
    while (i < text.length) {
        val cp = Character.codePointAt(text, i)
        i += Character.charCount(cp)
        if (isSkippableLeading(cp)) continue
        return if (isMongolianCodePoint(cp)) {
            WritingMode.VERTICAL_LR
        } else {
            WritingMode.HORIZONTAL_TB
        }
    }
    return WritingMode.HORIZONTAL_TB
}

private fun isMongolianCodePoint(cp: Int): Boolean =
    cp in 0x1800..0x18AF || cp in 0x11660..0x1167F

private fun isSkippableLeading(cp: Int): Boolean {
    if (cp <= 0x20 || cp == 0x00A0 || cp == 0x202F || cp in 0x2000..0x200F || cp == 0x3000) {
        return true
    }
    return cp in 0x21..0x2F || cp in 0x3A..0x40 || cp in 0x5B..0x60 || cp in 0x7B..0x7E
}
