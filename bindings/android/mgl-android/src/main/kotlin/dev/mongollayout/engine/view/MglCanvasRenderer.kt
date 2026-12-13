package dev.mongollayout.engine.view

import android.graphics.Canvas
import android.graphics.Color
import android.graphics.DashPathEffect
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RectF
import dev.mongollayout.engine.core.MglGlyphPathCache
import dev.mongollayout.engine.core.MglLayoutSession
import dev.mongollayout.engine.core.MglRunKind
import dev.mongollayout.engine.core.MglRunOrientation
import dev.mongollayout.engine.core.MglTextStyle

enum class MglDiagnosticStyle { WAVY, DOTTED, SOLID_SIDE }

data class MglDiagnosticRange(
    val startUtf16: Int,
    val endUtf16: Int,
    val style: MglDiagnosticStyle,
    val color: Int,
    val strokeWidthPx: Float = 3f,
    val isLeftEdge: Boolean = false,
)

/**
 * Shared `android.graphics.Canvas` renderer for [MglTextView] and [MglEditText].
 */
object MglCanvasRenderer {
    private const val CENTRAL_SPINE_EM = 0.40f

    data class PaintState(
        val selectionStart: Int = 0,
        val selectionEnd: Int = 0,
        val composingStart: Int = -1,
        val composingEnd: Int = -1,
        val diagnostics: List<MglDiagnosticRange> = emptyList(),
        val showCaret: Boolean = false,
        val selectionColor: Int = Color.parseColor("#553B82F6"),
        val caretColor: Int = Color.parseColor("#1D4ED8"),
        val composingColor: Int = Color.parseColor("#2563EB"),
    )

    fun draw(
        session: MglLayoutSession,
        canvas: Canvas,
        style: MglTextStyle,
        state: PaintState = PaintState(),
        pathCache: MglGlyphPathCache = MglGlyphPathCache.shared,
    ) {
        val result = session.result

        // 1. Cross-column selection highlights.
        if (state.selectionEnd > state.selectionStart) {
            val selPaint = Paint().apply {
                color = state.selectionColor
                this.style = Paint.Style.FILL
            }
            for (rect in session.selectionBoxes(state.selectionStart, state.selectionEnd)) {
                canvas.drawRect(rect, selPaint)
            }
        }

        // 2. Visible columns with clip-bounds culling.
        val clip = canvas.clipBounds
        val fillPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = style.color
            this.style = Paint.Style.FILL
        }

        for (line in result.lines) {
            if (!clip.isEmpty && (line.x + line.width < clip.left || line.x > clip.right)) {
                continue
            }
            for (run in line.runs) {
                when (run.kind) {
                    MglRunKind.GLYPHS -> {
                        val fs = run.fontSize
                        val spineShift = run.centralSpineEm * fs
                        for (g in run.glyphs) {
                            val path = pathCache.getOrLoad(run.refId, g.glyphId) ?: continue
                            canvas.save()
                            canvas.translate(g.x, g.y + g.xOffset)
                            canvas.rotate(90f)
                            canvas.translate(0f, spineShift - g.yOffset)
                            canvas.scale(fs, fs)
                            canvas.drawPath(path, fillPaint)
                            canvas.restore()
                        }
                    }

                    MglRunKind.FALLBACK -> {
                        val sl = run.fallbackLayout ?: continue
                        canvas.save()
                        if (run.orientation == MglRunOrientation.UPRIGHT) {
                            canvas.translate(run.x, run.y)
                            sl.draw(canvas)
                        } else if (run.orientation == MglRunOrientation.TATE_CHU_YOKO) {
                            val naturalW = sl.width.toFloat().coerceAtLeast(1f)
                            val scaleX = if (naturalW > run.width) run.width / naturalW else 1f
                            val dx = line.centerBaselineX - (naturalW * scaleX) * 0.5f
                            canvas.translate(dx, run.y)
                            if (scaleX < 1f) canvas.scale(scaleX, 1f)
                            sl.draw(canvas)
                        } else {
                            canvas.translate(run.x + run.width, run.y)
                            canvas.rotate(90f)
                            sl.draw(canvas)
                        }
                        canvas.restore()
                    }

                    MglRunKind.INLINE_OBJECT, MglRunKind.ELLIPSIS -> Unit
                }
            }
        }

        // 3. Side vertical IME composing underline.
        if (state.composingStart >= 0 && state.composingEnd > state.composingStart) {
            val compPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                color = state.composingColor
                strokeWidth = 4f
                this.style = Paint.Style.STROKE
            }
            for (rect in session.selectionBoxes(state.composingStart, state.composingEnd)) {
                val x = rect.right - 2f
                canvas.drawLine(x, rect.top, x, rect.bottom, compPaint)
            }
        }

        // 3b. Vertical side-edge diagnostic decorations (wavy / dotted / solid).
        if (state.diagnostics.isNotEmpty()) {
            drawDiagnostics(session, state.diagnostics, canvas)
        }

        // 4. Horizontal short-bar caret.
        if (state.showCaret && state.selectionStart == state.selectionEnd) {
            val caret = session.caretRect(state.selectionStart)
            val caretPaint = Paint().apply {
                color = state.caretColor
                this.style = Paint.Style.FILL
            }
            canvas.drawRect(caret, caretPaint)
        }
    }

    private fun drawDiagnostics(
        session: MglLayoutSession,
        diagnostics: List<MglDiagnosticRange>,
        canvas: Canvas,
    ) {
        val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            style = Paint.Style.STROKE
            strokeCap = Paint.Cap.ROUND
            strokeJoin = Paint.Join.ROUND
        }
        val wavePath = Path()
        for (diag in diagnostics) {
            if (diag.endUtf16 <= diag.startUtf16) continue
            paint.color = diag.color
            paint.strokeWidth = diag.strokeWidthPx
            paint.pathEffect = if (diag.style == MglDiagnosticStyle.DOTTED) {
                DashPathEffect(floatArrayOf(5f, 6f), 0f)
            } else {
                null
            }
            for (rect in session.selectionBoxes(diag.startUtf16, diag.endUtf16)) {
                if (rect.height() <= 0.5f) continue
                val edgeOffset = maxOf(3f, diag.strokeWidthPx)
                val baseX = if (diag.isLeftEdge) rect.left + edgeOffset else rect.right - edgeOffset
                when (diag.style) {
                    MglDiagnosticStyle.SOLID_SIDE, MglDiagnosticStyle.DOTTED -> {
                        canvas.drawLine(baseX, rect.top, baseX, rect.bottom, paint)
                    }
                    MglDiagnosticStyle.WAVY -> {
                        wavePath.reset()
                        val amplitude = 3.5f
                        val halfWave = 5.0f
                        var y = rect.top
                        var dir = 1f
                        wavePath.moveTo(baseX, y)
                        while (y < rect.bottom) {
                            val nextY = minOf(y + halfWave, rect.bottom)
                            val midY = (y + nextY) * 0.5f
                            val amp = amplitude * ((nextY - y) / halfWave)
                            wavePath.quadTo(baseX + dir * amp, midY, baseX, nextY)
                            y = nextY
                            dir = -dir
                        }
                        canvas.drawPath(wavePath, paint)
                    }
                }
            }
        }
    }
}
