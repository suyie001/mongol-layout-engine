package dev.mongollayout.engine.core

/**
 * Bidirectional O(1) offset mapper between UTF-16 (`CharSequence`) indices and
 * Rust UTF-8 byte offsets, preserving supplementary-plane surrogate pairs.
 */
class Utf8Utf16Mapper(val text: String) {
    val utf16Length: Int = text.length
    val utf8Length: Int
    private val utf16ToUtf8Table: IntArray
    private val utf8ToUtf16Table: IntArray

    init {
        var totalUtf8 = 0
        var idx = 0
        while (idx < text.length) {
            val cp = Character.codePointAt(text, idx)
            totalUtf8 += utf8Len(cp)
            idx += Character.charCount(cp)
        }
        utf8Length = totalUtf8
        utf16ToUtf8Table = IntArray(text.length + 1)
        utf8ToUtf16Table = IntArray(totalUtf8 + 1)

        var u16 = 0
        var u8 = 0
        while (u16 < text.length) {
            val cp = Character.codePointAt(text, u16)
            val cpU16 = Character.charCount(cp)
            val cpU8 = utf8Len(cp)
            for (i in 0 until cpU16) utf16ToUtf8Table[u16 + i] = u8
            for (j in 0 until cpU8) utf8ToUtf16Table[u8 + j] = u16
            u16 += cpU16
            u8 += cpU8
        }
        utf16ToUtf8Table[u16] = u8
        utf8ToUtf16Table[u8] = u16
    }

    fun utf16ToUtf8(offset: Int): Int = when {
        offset <= 0 -> 0
        offset >= utf16Length -> utf8Length
        else -> utf16ToUtf8Table[offset]
    }

    fun utf8ToUtf16(offset: Int): Int = when {
        offset <= 0 -> 0
        offset >= utf8Length -> utf16Length
        else -> utf8ToUtf16Table[offset]
    }

    fun clampUtf16Boundary(offset: Int): Int = when {
        offset <= 0 -> 0
        offset >= utf16Length -> utf16Length
        else -> utf8ToUtf16Table[utf16ToUtf8Table[offset]]
    }

    fun previousCodePointOffset(offset: Int): Int {
        val cur = clampUtf16Boundary(offset)
        if (cur <= 0) return 0
        return cur - Character.charCount(Character.codePointBefore(text, cur))
    }

    fun nextCodePointOffset(offset: Int): Int {
        val cur = clampUtf16Boundary(offset)
        if (cur >= utf16Length) return utf16Length
        return cur + Character.charCount(Character.codePointAt(text, cur))
    }

    private companion object {
        fun utf8Len(cp: Int): Int = when {
            cp <= 0x7F -> 1
            cp <= 0x7FF -> 2
            cp <= 0xFFFF -> 3
            else -> 4
        }
    }
}
