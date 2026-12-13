package dev.mongollayout.engine.view

import android.content.ClipboardManager
import android.content.Context
import android.graphics.Canvas
import android.text.Editable
import android.text.Selection
import android.util.AttributeSet
import android.view.GestureDetector
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.accessibility.AccessibilityNodeInfo
import android.view.inputmethod.BaseInputConnection
import android.view.inputmethod.EditorInfo
import android.view.inputmethod.InputConnection
import android.view.inputmethod.InputMethodManager
import dev.mongollayout.engine.core.MglLayoutSession

/**
 * Editable Android `View` supporting TB-LR Mongolian IME (`BaseInputConnection`),
 * double-tap NNBSP word selection, empty-space long-press Paste, and hardware arrow keys.
 */
open class MglEditText @JvmOverloads constructor(
    context: Context,
    attrs: AttributeSet? = null,
    defStyleAttr: Int = 0,
) : MglTextView(context, attrs, defStyleAttr) {

    var onTextChanged: ((String) -> Unit)? = null
    var diagnostics: List<MglDiagnosticRange> = emptyList()
        set(value) {
            field = value
            invalidate()
        }

    override fun onInitializeAccessibilityNodeInfo(info: AccessibilityNodeInfo) {
        super.onInitializeAccessibilityNodeInfo(info)
        info.isEditable = true
        info.text = text
        info.setTextSelection(selectionStartIdx, selectionEndIdx)
    }
    private val editable: Editable = Editable.Factory.getInstance().newEditable("")
    private var selectionStartIdx: Int = 0
    private var selectionEndIdx: Int = 0
    private var composingStartIdx: Int = -1
    private var composingEndIdx: Int = -1

    private val gestureDetector = GestureDetector(
        context,
        object : GestureDetector.SimpleOnGestureListener() {
            override fun onSingleTapUp(e: MotionEvent): Boolean {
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
                    setSelection(text.length, text.length)
                }
            }
        },
    )

    init {
        isFocusable = true
        isFocusableInTouchMode = true
    }

    fun setEditorText(newText: String) {
        if (text == newText) return
        editable.replace(0, editable.length, newText)
        text = newText
        val len = newText.length
        setSelection(selectionStartIdx.coerceAtMost(len), selectionEndIdx.coerceAtMost(len))
    }

    fun setSelection(start: Int, end: Int) {
        val len = text.length
        selectionStartIdx = minOf(start, end).coerceIn(0, len)
        selectionEndIdx = maxOf(start, end).coerceIn(0, len)
        Selection.setSelection(editable, selectionStartIdx, selectionEndIdx)
        invalidate()
    }

    fun pasteFromClipboard() {
        val cm = context.getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager ?: return
        val clip = cm.primaryClip?.getItemAt(0)?.coerceToText(context)?.toString() ?: return
        if (clip.isEmpty()) return
        replaceSelection(clip)
    }

    private fun replaceSelection(replacement: String) {
        editable.replace(selectionStartIdx, selectionEndIdx, replacement)
        val nextOffset = selectionStartIdx + replacement.length
        composingStartIdx = -1
        composingEndIdx = -1
        text = editable.toString()
        setSelection(nextOffset, nextOffset)
        onTextChanged?.invoke(text)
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
        return object : BaseInputConnection(this, true) {
            override fun getEditable(): Editable = this@MglEditText.editable

            override fun commitText(committed: CharSequence?, newCursorPosition: Int): Boolean {
                val str = committed?.toString() ?: ""
                if (composingStartIdx >= 0 && composingEndIdx >= composingStartIdx) {
                    editable.replace(composingStartIdx, composingEndIdx, str)
                    val next = composingStartIdx + str.length
                    composingStartIdx = -1
                    composingEndIdx = -1
                    text = editable.toString()
                    setSelection(next, next)
                } else {
                    replaceSelection(str)
                }
                onTextChanged?.invoke(text)
                return true
            }

            override fun setComposingText(comp: CharSequence?, newCursorPosition: Int): Boolean {
                val str = comp?.toString() ?: ""
                val start = if (composingStartIdx >= 0) composingStartIdx else selectionStartIdx
                val end = if (composingEndIdx >= start) composingEndIdx else selectionEndIdx
                editable.replace(start, end, str)
                composingStartIdx = if (str.isNotEmpty()) start else -1
                composingEndIdx = if (str.isNotEmpty()) start + str.length else -1
                text = editable.toString()
                setSelection(start + str.length, start + str.length)
                onTextChanged?.invoke(text)
                return true
            }

            override fun finishComposingText(): Boolean {
                composingStartIdx = -1
                composingEndIdx = -1
                invalidate()
                return true
            }

            override fun deleteSurroundingText(beforeLength: Int, afterLength: Int): Boolean {
                val s = session ?: return false
                if (selectionEndIdx > selectionStartIdx) {
                    replaceSelection("")
                    return true
                }
                if (beforeLength > 0 && selectionStartIdx > 0) {
                    val prev = s.mapper.previousCodePointOffset(selectionStartIdx)
                    editable.delete(prev, selectionStartIdx)
                    text = editable.toString()
                    setSelection(prev, prev)
                    onTextChanged?.invoke(text)
                }
                return true
            }
        }
    }

    override fun onTouchEvent(event: MotionEvent): Boolean {
        return gestureDetector.onTouchEvent(event) || super.onTouchEvent(event)
    }

    override fun onKeyDown(keyCode: Int, event: KeyEvent): Boolean {
        val s = session ?: return super.onKeyDown(keyCode, event)
        when (keyCode) {
            KeyEvent.KEYCODE_DPAD_DOWN -> {
                val next = s.mapper.nextCodePointOffset(selectionEndIdx)
                setSelection(next, next)
                return true
            }
            KeyEvent.KEYCODE_DPAD_UP -> {
                val prev = s.mapper.previousCodePointOffset(selectionStartIdx)
                setSelection(prev, prev)
                return true
            }
            KeyEvent.KEYCODE_ENTER -> {
                replaceSelection("\n")
                return true
            }
            KeyEvent.KEYCODE_DEL -> {
                if (selectionEndIdx > selectionStartIdx) {
                    replaceSelection("")
                } else if (selectionStartIdx > 0) {
                    val prev = s.mapper.previousCodePointOffset(selectionStartIdx)
                    editable.delete(prev, selectionStartIdx)
                    text = editable.toString()
                    setSelection(prev, prev)
                    onTextChanged?.invoke(text)
                }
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
                selectionStart = selectionStartIdx,
                selectionEnd = selectionEndIdx,
                composingStart = composingStartIdx,
                composingEnd = composingEndIdx,
                showCaret = isFocused,
            ),
        )
        canvas.restore()
    }
}
