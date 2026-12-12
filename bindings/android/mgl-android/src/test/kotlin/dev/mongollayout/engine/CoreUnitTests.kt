package dev.mongollayout.engine

import dev.mongollayout.engine.core.MglNativeBridge
import dev.mongollayout.engine.core.Utf8Utf16Mapper
import dev.mongollayout.engine.core.WritingMode
import dev.mongollayout.engine.core.resolveWritingMode
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Test

class CoreUnitTests {
    @Test
    fun writingModeResolvesWithoutLoadingJni() {
        assertFalse(MglNativeBridge.isLoaded)
        assertEquals(WritingMode.HORIZONTAL_TB, resolveWritingMode("Hello 中文", WritingMode.AUTO))
        assertEquals(WritingMode.VERTICAL_LR, resolveWritingMode("  \"ᠮᠣᠩᠭᠣᠯ 中文", WritingMode.AUTO))
        assertEquals(WritingMode.HORIZONTAL_TB, resolveWritingMode("ᠮᠣᠩᠭᠣᠯ", WritingMode.HORIZONTAL_TB))
        assertFalse(MglNativeBridge.isLoaded)
    }

    @Test
    fun utf8Utf16MapperHandlesMongolianAndSurrogates() {
        val sample = "ᠮᠣᠩ\u202Fᠤᠨ 𠮷𰻞 🎯"
        val mapper = Utf8Utf16Mapper(sample)
        val utf8Bytes = sample.toByteArray(Charsets.UTF_8)
        assertEquals(utf8Bytes.size, mapper.utf8Length)
        assertEquals(utf8Bytes.size, mapper.utf16ToUtf8(sample.length))
        assertEquals(sample.length, mapper.utf8ToUtf16(utf8Bytes.size))

        val emojiStart = sample.indexOf("🎯")
        assertEquals(emojiStart, mapper.clampUtf16Boundary(emojiStart + 1))
        assertEquals(emojiStart + 2, mapper.nextCodePointOffset(emojiStart))
        assertEquals(emojiStart, mapper.previousCodePointOffset(emojiStart + 2))
    }
}
