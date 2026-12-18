package dev.mongollayout.engine

import dev.mongollayout.engine.core.MglNativeBridge
import dev.mongollayout.engine.core.Utf8Utf16Mapper
import dev.mongollayout.engine.core.WritingMode
import dev.mongollayout.engine.core.resolveWritingMode
import dev.mongollayout.engine.view.MglEditorState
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

    @Test
    fun editorStateHandlesComposingCommitSelectionAndSurrogateDeletes() {
        val state = MglEditorState("ᠮᠣᠩᠭᠣᠯ🎯")
        assertEquals("ᠮᠣᠩᠭᠣᠯ🎯".length, state.selectionEnd)

        // Backspace over 2-code-unit surrogate emoji must delete whole emoji cleanly
        state.deleteBackward(1)
        assertEquals("ᠮᠣᠩᠭᠣᠯ", state.text)

        // Composing + commit replaces only the composing range
        state.setComposingText("\u202Fᠤ")
        assertEquals("ᠮᠣᠩᠭᠣᠯ\u202Fᠤ", state.text)
        assertEquals(6, state.composingStart)
        assertEquals(8, state.composingEnd)

        state.replaceSelection("\u202Fᠤᠨ")
        assertEquals("ᠮᠣᠩᠭᠣᠯ\u202Fᠤᠨ", state.text)
        assertEquals(-1, state.composingStart)

        // Select all + forward delete / replacement
        state.selectAll()
        assertEquals("ᠮᠣᠩᠭᠣᠯ\u202Fᠤᠨ", state.selectedText())
        state.replaceSelection("ᠪᠢᠴᠢᠭ")
        assertEquals("ᠪᠢᠴᠢᠭ", state.text)
        state.setSelection(0, 0)
        state.deleteForward(1)
        assertEquals("ᠢᠴᠢᠭ", state.text)
    }
}
