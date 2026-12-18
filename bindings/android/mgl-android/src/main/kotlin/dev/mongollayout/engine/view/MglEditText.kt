package dev.mongollayout.engine.view

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.graphics.Canvas
import android.graphics.Matrix
import android.graphics.Rect
import android.text.Editable
import android.text.Selection
import android.util.AttributeSet
import android.view.ActionMode
import android.view.GestureDetector
import android.view.KeyEvent
import android.view.Menu
import android.view.MenuItem
import android.view.MotionEvent
import android.view.View
import android.view.accessibility.AccessibilityNodeInfo
import android.view.inputmethod.BaseInputConnection
import android.view.inputmethod.CursorAnchorInfo
import android.view.inputmethod.EditorInfo
import android.view.inputmethod.InputConnection
import android.view.inputmethod.InputMethodManager
import dev.mongollayout.engine.core.MglLayoutSession
import dev.mongollayout.engine.core.Utf8Utf16Mapper

/**
 * Pure-Kotlin UTF-16 editing state machine shared by [MglEditText] and JVM unit tests.
 * Preserves surrogate pairs (Emoji / CJK Ext-B) and Mongolian combining/control sequences.
 */
class MglEditorState(initialText: String = "") {
    var text: String = initialText
        private set
    var selectionStart: Int = initialText.length
        private set
    var selectionEnd: Int = initialText.length
        private set
    var composingStart: Int = -1
        private set
    var composingEnd: Int = -1
        private set

    fun setText(newText: String) {
        text = newText
        val len = text.length
        selectionStart = selectionStart.coerceIn(0, len)
        selectionEnd = selectionEnd.coerceIn(selectionStart, len)
        if (composingStart > len || composingEnd > len || composingStart < 0) {
            composingStart = -1
            composingEnd = -1
        }
    }

    fun setSelection(start: Int, end: Int) {
        val len = text.length
        val lo = minOf(start, end).coerceIn(0, len)
        val hi = maxOf(start, end).coerceIn(0, len)
        selectionStart = lo
        selectionEnd = hi
    }

    fun selectAll() {
        selectionStart = 0
        selectionEnd = text.length
    }

    fun selectedText(): String =
        if (selectionEnd > selectionStart) text.substring(selectionStart, selectionEnd) else ""

    fun replaceSelection(replacement: String) {
        val start = if (composingStart >= 0 && composingEnd >= composingStart) composingStart else selectionStart
        val end = if (composingStart >= 0 && composingEnd >= composingStart) composingEnd else selectionEnd
        text = text.substring(0, start) + replacement + text.substring(end)
        val caret = start + replacement.length
        composingStart = -1
        composingEnd = -1
        selectionStart = caret
        selectionEnd = caret
    }

    fun setComposingText(comp: String) {
        val start = if (composingStart >= 0) composingStart else selectionStart
        val end = if (composingEnd >= start) composingEnd else selectionEnd
        text = text.substring(0, start) + comp + text.substring(end)
        if (comp.isNotEmpty()) {
            composingStart = start
            composingEnd = start + comp.length
        } else {
            composingStart = -1
            composingEnd = -1
        }
        val caret = start + comp.length
        selectionStart = caret
        selectionEnd = caret
    }

    fun setComposingRegion(start: Int, end: Int) {
        val len = text.length
        val lo = minOf(start, end).coerceIn(0, len)
        val hi = maxOf(start, end).coerceIn(0, len)
        if (hi > lo) {
            composingStart = lo
            composingEnd = hi
        } else {
            composingStart = -1
            composingEnd = -1
        }
    }

    fun finishComposing() {
        composingStart = -1
        composingEnd = -1
    }

    fun deleteBackward(codePointCount: Int = 1) {
        if (selectionEnd > selectionStart) {
            replaceSelection("")
            return
        }
        if (selectionStart <= 0 || codePointCount <= 0) return
        val mapper = Utf8Utf16Mapper(text)
        var target = selectionStart
        repeat(codePointCount) {
            if (target > 0) target = mapper.previousCodePointOffset(target)
        }
        text = text.substring(0, target) + text.substring(selectionStart)
        if (composingStart >= 0) {
            if (target <= composingStart) {
                composingStart = -1
                composingEnd = -1
            } else {
                composingEnd = (composingEnd - (selectionStart - target)).coerceAtLeast(composingStart)
                if (composingEnd == composingStart) {
                    composingStart = -1
                    composingEnd = -1
                }
            }
        }
        selectionStart = target
        selectionEnd = target
    }

    fun deleteForward(codePointCount: Int = 1) {
        if (selectionEnd > selectionStart) {
            replaceSelection("")
            return
        }
        if (selectionEnd >= text.length || codePointCount <= 0) return
        val mapper = Utf8Utf16Mapper(text)
        var target = selectionEnd
        repeat(codePointCount) {
            if (target < text.length) target = mapper.nextCodePointOffset(target)
        }
        text = text.substring(0, selectionEnd) + text.substring(target)
        composingStart = -1
        composingEnd = -1
    }
}

/**
 * Editable Android `View` supporting TB-LR Mongolian IME (`BaseInputConnection` + `CursorAnchorInfo`),
 * floating ActionMode Copy/Cut/Paste/Select All menu, double-tap NNBSP word selection,
 * empty-space long-press Paste (without forcing selection), and full 4-way TB-LR hardware arrows.
 */
open class MglEditText @JvmOverloads constructor(
    context: Context,
    attrs: AttributeSet? = null,
    defStyleAttr: Int = 0,
) : MglTextView(context, attrs, defStyleAttr) {

    var onTextChanged: ((String) -> Unit)? = null
    var onSelectionChanged: ((Int, Int) -> Unit)? = null
    var diagnostics: List<MglDiagnosticRange> = emptyList()
        set(value) {
            field = value
            invalidate()
        }

    private val editorState = MglEditorState("")
    private val editable: Editable = Editable.Factory.getInstance().newEditable("")
    private var activeActionMode: ActionMode? = null
    private var cursorUpdateMonitorEnabled: Boolean = false

    val selectionStartIndex: Int get() = editorState.selectionStart
    val selectionEndIndex: Int get() = editorState.selectionEnd
    val composingStartIndex: Int get() = editorState.composingStart
    val composingEndIndex: Int get() = editorState.composingEnd

    override fun onInitializeAccessibilityNodeInfo(info: AccessibilityNodeInfo) {
        super.onInitializeAccessibilityNodeInfo(info)
        info.isEditable = true
        info.text = text
        info.setTextSelection(editorState.selectionStart, editorState.selectionEnd)
    }

    private val gestureDetector = GestureDetector(
        context,
        object : GestureDetector.SimpleOnGestureListener() {
            override fun onSingleTapUp(e: MotionEvent): Boolean {
                dismissActionMode()
                requestFocus()
                showSoftKeyboard()
                val s = session ?: return true
                val lx = e.x - paddingLeft
                val ly = e.y - paddingTop
                val offset = if (isInTextContent(s, lx, ly)) {
                    s.hitTest(lx, ly).utf16Offset
                } else {
                    text.length
                }
                setSelection(offset, offset)
                return true
            }

            override fun onDoubleTap(e: MotionEvent): Boolean {
                requestFocus()
                val s = session ?: return true
                val lx = e.x - paddingLeft
                val ly = e.y - paddingTop
                if (!isInTextContent(s, lx, ly)) return true
                val pos = s.hitTest(lx, ly).utf16Offset
                val word = s.wordBoundary(pos)
                setSelection(word.first, word.last)
                showFloatingEditMenu()
                return true
            }

            override fun onLongPress(e: MotionEvent) {
                requestFocus()
                val s = session ?: return
                val lx = e.x - paddingLeft
                val ly = e.y - paddingTop
                if (isInTextContent(s, lx, ly)) {
                    val pos = s.hitTest(lx, ly).utf16Offset
                    val word = s.wordBoundary(pos)
                    setSelection(word.first, word.last)
                } else {
                    // Blank-space long-press places caret at end without forcing a selection.
                    setSelection(text.length, text.length)
                }
                showFloatingEditMenu()
            }
        },
    )

    init {
        isFocusable = true
        isFocusableInTouchMode = true
    }

    fun setEditorText(newText: String) {
        if (text == newText) return
        editorState.setText(newText)
        syncEditableFromState()
        text = newText
        notifyImeSelectionAndCursor()
        invalidate()
    }

    fun setSelection(start: Int, end: Int) {
        editorState.setSelection(start, end)
        Selection.setSelection(editable, editorState.selectionStart, editorState.selectionEnd)
        notifyImeSelectionAndCursor()
        onSelectionChanged?.invoke(editorState.selectionStart, editorState.selectionEnd)
        invalidate()
    }

    fun copySelection(): Boolean {
        val selected = editorState.selectedText()
        if (selected.isEmpty()) return false
        val cm = context.getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager ?: return false
        cm.setPrimaryClip(ClipData.newPlainText("mongolian_text", selected))
        return true
    }

    fun cutSelection(): Boolean {
        if (!copySelection()) return false
        replaceSelection("")
        return true
    }

    fun selectAllText() {
        editorState.selectAll()
        Selection.setSelection(editable, editorState.selectionStart, editorState.selectionEnd)
        notifyImeSelectionAndCursor()
        onSelectionChanged?.invoke(editorState.selectionStart, editorState.selectionEnd)
        invalidate()
    }

    fun pasteFromClipboard(): Boolean {
        val cm = context.getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager ?: return false
        val clip = cm.primaryClip?.getItemAt(0)?.coerceToText(context)?.toString() ?: return false
        if (clip.isEmpty()) return false
        replaceSelection(clip)
        return true
    }

    private fun hasClipboardText(): Boolean {
        val cm = context.getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager ?: return false
        return cm.hasPrimaryClip() && (cm.primaryClip?.itemCount ?: 0) > 0
    }

    private fun replaceSelection(replacement: String) {
        editorState.replaceSelection(replacement)
        applyStateToView(notifyTextChanged = true)
    }

    private fun syncEditableFromState() {
        if (editable.toString() != editorState.text) {
            editable.replace(0, editable.length, editorState.text)
        }
        Selection.setSelection(editable, editorState.selectionStart, editorState.selectionEnd)
    }

    private fun applyStateToView(notifyTextChanged: Boolean) {
        syncEditableFromState()
        text = editorState.text
        notifyImeSelectionAndCursor()
        onSelectionChanged?.invoke(editorState.selectionStart, editorState.selectionEnd)
        if (notifyTextChanged) {
            onTextChanged?.invoke(text)
        }
        invalidate()
    }

    private fun notifyImeSelectionAndCursor() {
        val imm = context.getSystemService(Context.INPUT_METHOD_SERVICE) as? InputMethodManager ?: return
        imm.updateSelection(
            this,
            editorState.selectionStart,
            editorState.selectionEnd,
            editorState.composingStart,
            editorState.composingEnd,
        )
        if (cursorUpdateMonitorEnabled) {
            reportCursorAnchorInfo(imm)
        }
    }

    private fun reportCursorAnchorInfo(imm: InputMethodManager) {
        val s = session ?: return
        val caret = s.caretRect(editorState.selectionEnd)
        val loc = IntArray(2)
        getLocationOnScreen(loc)
        val matrix = Matrix().apply {
            setTranslate((loc[0] + paddingLeft).toFloat(), (loc[1] + paddingTop).toFloat())
        }
        val builder = CursorAnchorInfo.Builder()
            .setMatrix(matrix)
            .setSelectionRange(editorState.selectionStart, editorState.selectionEnd)
            .setInsertionMarkerLocation(
                caret.centerX(),
                caret.top,
                caret.centerY(),
                caret.bottom,
                CursorAnchorInfo.FLAG_HAS_VISIBLE_REGION,
            )
        if (editorState.composingStart >= 0 && editorState.composingEnd > editorState.composingStart) {
            builder.setComposingText(
                editorState.composingStart,
                editorState.text.substring(editorState.composingStart, editorState.composingEnd),
            )
        }
        imm.updateCursorAnchorInfo(this, builder.build())
    }

    private fun showFloatingEditMenu() {
        dismissActionMode()
        activeActionMode = startActionMode(
            object : ActionMode.Callback2() {
                override fun onCreateActionMode(mode: ActionMode, menu: Menu): Boolean {
                    val hasSelection = editorState.selectionEnd > editorState.selectionStart
                    if (hasSelection) {
                        menu.add(0, MENU_CUT, 0, android.R.string.cut)
                        menu.add(0, MENU_COPY, 1, android.R.string.copy)
                    }
                    if (hasClipboardText()) {
                        menu.add(0, MENU_PASTE, 2, android.R.string.paste)
                    }
                    if (text.isNotEmpty() && (editorState.selectionEnd - editorState.selectionStart) < text.length) {
                        menu.add(0, MENU_SELECT_ALL, 3, android.R.string.selectAll)
                    }
                    return menu.size() > 0
                }

                override fun onPrepareActionMode(mode: ActionMode, menu: Menu): Boolean = false

                override fun onActionItemClicked(mode: ActionMode, item: MenuItem): Boolean {
                    return when (item.itemId) {
                        MENU_CUT -> {
                            cutSelection()
                            mode.finish()
                            true
                        }
                        MENU_COPY -> {
                            copySelection()
                            mode.finish()
                            true
                        }
                        MENU_PASTE -> {
                            pasteFromClipboard()
                            mode.finish()
                            true
                        }
                        MENU_SELECT_ALL -> {
                            selectAllText()
                            mode.invalidate()
                            true
                        }
                        else -> false
                    }
                }

                override fun onDestroyActionMode(mode: ActionMode) {
                    if (activeActionMode === mode) {
                        activeActionMode = null
                    }
                }

                override fun onGetContentRect(mode: ActionMode, view: View, outRect: Rect) {
                    val s = session
                    if (s == null) {
                        outRect.set(paddingLeft, paddingTop, paddingLeft + 8, paddingTop + 8)
                        return
                    }
                    val targetRect = if (editorState.selectionEnd > editorState.selectionStart) {
                        s.selectionBoxes(editorState.selectionStart, editorState.selectionEnd).firstOrNull()
                            ?: s.caretRect(editorState.selectionEnd)
                    } else {
                        s.caretRect(editorState.selectionEnd)
                    }
                    outRect.set(
                        (paddingLeft + targetRect.left).toInt(),
                        (paddingTop + targetRect.top).toInt(),
                        (paddingLeft + targetRect.right).toInt().coerceAtLeast((paddingLeft + targetRect.left).toInt() + 4),
                        (paddingTop + targetRect.bottom).toInt().coerceAtLeast((paddingTop + targetRect.top).toInt() + 4),
                    )
                }
            },
            ActionMode.TYPE_FLOATING,
        )
    }

    private fun dismissActionMode() {
        activeActionMode?.finish()
        activeActionMode = null
    }

    private fun isInTextContent(s: MglLayoutSession, lx: Float, ly: Float): Boolean {
        if (text.isEmpty()) return false
        for (line in s.result.lines) {
            if (lx >= line.x && lx <= line.x + line.width) {
                return line.runs.isNotEmpty() && ly >= 0f && ly <= line.height
            }
        }
        return false
    }

    private fun showSoftKeyboard() {
        val imm = context.getSystemService(Context.INPUT_METHOD_SERVICE) as? InputMethodManager
        imm?.showSoftInput(this, InputMethodManager.SHOW_IMPLICIT)
    }

    override fun onCheckIsTextEditor(): Boolean = true

    override fun onCreateInputConnection(outAttrs: EditorInfo): InputConnection {
        outAttrs.inputType = EditorInfo.TYPE_CLASS_TEXT or EditorInfo.TYPE_TEXT_FLAG_MULTI_LINE
        outAttrs.imeOptions = EditorInfo.IME_FLAG_NO_EXTRACT_UI
        outAttrs.initialSelStart = editorState.selectionStart
        outAttrs.initialSelEnd = editorState.selectionEnd
        return object : BaseInputConnection(this, true) {
            override fun getEditable(): Editable = this@MglEditText.editable

            override fun commitText(committed: CharSequence?, newCursorPosition: Int): Boolean {
                editorState.replaceSelection(committed?.toString() ?: "")
                applyStateToView(notifyTextChanged = true)
                return true
            }

            override fun setComposingText(comp: CharSequence?, newCursorPosition: Int): Boolean {
                editorState.setComposingText(comp?.toString() ?: "")
                applyStateToView(notifyTextChanged = true)
                return true
            }

            override fun setComposingRegion(start: Int, end: Int): Boolean {
                editorState.setComposingRegion(start, end)
                notifyImeSelectionAndCursor()
                invalidate()
                return true
            }

            override fun finishComposingText(): Boolean {
                editorState.finishComposing()
                notifyImeSelectionAndCursor()
                invalidate()
                return true
            }

            override fun getSelectedText(flags: Int): CharSequence? {
                val sel = editorState.selectedText()
                return if (sel.isEmpty()) null else sel
            }

            override fun setSelection(start: Int, end: Int): Boolean {
                this@MglEditText.setSelection(start, end)
                return true
            }

            override fun deleteSurroundingText(beforeLength: Int, afterLength: Int): Boolean {
                if (editorState.selectionEnd > editorState.selectionStart) {
                    editorState.replaceSelection("")
                } else {
                    if (beforeLength > 0) editorState.deleteBackward(beforeLength)
                    if (afterLength > 0) editorState.deleteForward(afterLength)
                }
                applyStateToView(notifyTextChanged = true)
                return true
            }

            override fun requestCursorUpdates(cursorUpdateMode: Int): Boolean {
                cursorUpdateMonitorEnabled = (cursorUpdateMode and InputConnection.CURSOR_UPDATE_MONITOR) != 0
                if ((cursorUpdateMode and InputConnection.CURSOR_UPDATE_IMMEDIATE) != 0) {
                    val imm = context.getSystemService(Context.INPUT_METHOD_SERVICE) as? InputMethodManager
                    if (imm != null) reportCursorAnchorInfo(imm)
                }
                return true
            }
        }
    }

    override fun onTouchEvent(event: MotionEvent): Boolean {
        return gestureDetector.onTouchEvent(event) || super.onTouchEvent(event)
    }

    override fun onKeyDown(keyCode: Int, event: KeyEvent): Boolean {
        if (event.isCtrlPressed) {
            when (keyCode) {
                KeyEvent.KEYCODE_A -> {
                    selectAllText()
                    return true
                }
                KeyEvent.KEYCODE_C -> {
                    copySelection()
                    return true
                }
                KeyEvent.KEYCODE_X -> {
                    cutSelection()
                    return true
                }
                KeyEvent.KEYCODE_V -> {
                    pasteFromClipboard()
                    return true
                }
            }
        }
        val s = session ?: return super.onKeyDown(keyCode, event)
        val extend = event.isShiftPressed
        when (keyCode) {
            KeyEvent.KEYCODE_DPAD_DOWN -> {
                val next = s.mapper.nextCodePointOffset(editorState.selectionEnd)
                setSelection(if (extend) editorState.selectionStart else next, next)
                return true
            }
            KeyEvent.KEYCODE_DPAD_UP -> {
                val prev = s.mapper.previousCodePointOffset(editorState.selectionStart)
                setSelection(prev, if (extend) editorState.selectionEnd else prev)
                return true
            }
            KeyEvent.KEYCODE_DPAD_LEFT -> {
                val caret = s.caretRect(editorState.selectionStart)
                val step = maxOf(caret.width(), textStyle.fontSizePx * textStyle.lineHeightFactor)
                val next = s.hitTest((caret.centerX() - step).coerceAtLeast(0f), caret.centerY()).utf16Offset
                setSelection(next, if (extend) editorState.selectionEnd else next)
                return true
            }
            KeyEvent.KEYCODE_DPAD_RIGHT -> {
                val caret = s.caretRect(editorState.selectionEnd)
                val step = maxOf(caret.width(), textStyle.fontSizePx * textStyle.lineHeightFactor)
                val next = s.hitTest(caret.centerX() + step, caret.centerY()).utf16Offset
                setSelection(if (extend) editorState.selectionStart else next, next)
                return true
            }
            KeyEvent.KEYCODE_ENTER -> {
                replaceSelection("\n")
                return true
            }
            KeyEvent.KEYCODE_DEL -> {
                editorState.deleteBackward(1)
                applyStateToView(notifyTextChanged = true)
                return true
            }
            KeyEvent.KEYCODE_FORWARD_DEL -> {
                editorState.deleteForward(1)
                applyStateToView(notifyTextChanged = true)
                return true
            }
        }
        return super.onKeyDown(keyCode, event)
    }

    override fun onDraw(canvas: Canvas) {
        val maxH = (height - paddingTop - paddingBottom).coerceAtLeast(1).toFloat()
        val s = ensureSession(maxH)
        canvas.save()
        canvas.translate(paddingLeft.toFloat(), paddingTop.toFloat())
        MglCanvasRenderer.draw(
            s,
            canvas,
            textStyle,
            MglCanvasRenderer.PaintState(
                selectionStart = editorState.selectionStart,
                selectionEnd = editorState.selectionEnd,
                composingStart = editorState.composingStart,
                composingEnd = editorState.composingEnd,
                diagnostics = diagnostics,
                showCaret = isFocused,
            ),
        )
        canvas.restore()
    }

    companion object {
        private const val MENU_CUT = 1
        private const val MENU_COPY = 2
        private const val MENU_PASTE = 3
        private const val MENU_SELECT_ALL = 4
    }
}
