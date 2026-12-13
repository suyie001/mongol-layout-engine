package dev.mongollayout.engine.core

import android.graphics.Color
import android.graphics.RectF
import android.graphics.Typeface
import android.text.Layout
import android.text.StaticLayout
import android.text.TextPaint
import java.io.Closeable

enum class MglRunOrientation { ROTATED, UPRIGHT, TATE_CHU_YOKO }
enum class MglRunKind { GLYPHS, FALLBACK, INLINE_OBJECT, ELLIPSIS }

data class MglPageSlice(
    val pageIndex: Int,
    val byteStart: Int,
    val byteEnd: Int,
    val lineCount: Int,
    val width: Float,
    val height: Float,
)

data class MglTextStyle(
    val fontFamily: String? = null,
    val fontSizePx: Float = 48f,
    val weight: Int = 400,
    val italic: Boolean = false,
    val lineHeightFactor: Float = 1.2f,
    val color: Int = Color.parseColor("#111827"),
)

data class MglLayoutGlyph(
    val glyphId: Int,
    val clusterStart: Int,
    val clusterEnd: Int,
    val x: Float,
    val y: Float,
    val advance: Float,
    val xOffset: Float,
    val yOffset: Float,
)

data class MglLayoutRun(
    val byteStart: Int,
    val byteEnd: Int,
    val spanIndex: Int,
    val x: Float,
    val y: Float,
    val width: Float,
    val height: Float,
    val kind: MglRunKind,
    val orientation: MglRunOrientation,
    val refId: Int,
    val fontSize: Float,
    val centralSpineEm: Float = 0.40f,
    val glyphs: List<MglLayoutGlyph>,
    val fallbackLayout: StaticLayout? = null,
)

data class MglLayoutLine(
    val lineIndex: Int,
    val byteStart: Int,
    val byteEnd: Int,
    val rangeWithBreakEnd: Int,
    val x: Float,
    val width: Float,
    val height: Float,
    val centerBaselineX: Float,
    val runs: List<MglLayoutRun>,
)

data class MglLayoutResult(
    val width: Float,
    val height: Float,
    val lines: List<MglLayoutLine>,
    val didExceedMaxLines: Boolean = false,
    val consumedByteEnd: Int = 0,
)

data class MglHitTestPosition(
    val utf16Offset: Int,
    val lineIndex: Int,
    val isUpstream: Boolean,
)

class MglLayoutSession internal constructor(
    val result: MglLayoutResult,
    val mapper: Utf8Utf16Mapper,
    private var handle: Long,
) : Closeable {
    fun hitTest(x: Float, y: Float): MglHitTestPosition {
        check(handle != 0L) { "MglLayoutSession already closed." }
        val res = MglNativeBridge.nativeHitTest(handle, x, y)
        return MglHitTestPosition(
            utf16Offset = mapper.utf8ToUtf16(res[0]),
            lineIndex = res[1],
            isUpstream = res[2] == 0,
        )
    }

    fun caretRect(utf16Offset: Int): RectF {
        check(handle != 0L) { "MglLayoutSession already closed." }
        val r = MglNativeBridge.nativeCaretRect(handle, mapper.utf16ToUtf8(utf16Offset))
        return RectF(r[0], r[1], r[0] + r[2], r[1] + r[3])
    }

    fun selectionBoxes(startUtf16: Int, endUtf16: Int): List<RectF> {
        check(handle != 0L) { "MglLayoutSession already closed." }
        val lo = mapper.utf16ToUtf8(minOf(startUtf16, endUtf16))
        val hi = mapper.utf16ToUtf8(maxOf(startUtf16, endUtf16))
        if (lo == hi) return emptyList()
        val raw = MglNativeBridge.nativeSelectionBoxes(handle, lo, hi)
        val out = ArrayList<RectF>(raw.size / 4)
        var i = 0
        while (i + 3 < raw.size) {
            out.add(RectF(raw[i], raw[i + 1], raw[i] + raw[i + 2], raw[i + 1] + raw[i + 3]))
            i += 4
        }
        return out
    }

    fun wordBoundary(utf16Offset: Int): IntRange {
        check(handle != 0L) { "MglLayoutSession already closed." }
        val raw = MglNativeBridge.nativeWordBoundary(handle, mapper.utf16ToUtf8(utf16Offset))
        return mapper.utf8ToUtf16(raw[0])..mapper.utf8ToUtf16(raw[1])
    }

    override fun close() {
        if (handle != 0L) {
            MglNativeBridge.nativeFreeLayout(handle)
            handle = 0L
        }
    }
}

/** Two-phase TB-LR layout coordinator bridging `libmgl_jni.so` and Android [StaticLayout]. */
object VerticalLayoutCoordinator {
    fun createSession(
        text: String,
        style: MglTextStyle,
        maxHeight: Float,
        caretThickness: Float = 4f,
    ): MglLayoutSession {
        MglNativeBridge.ensureLoaded()
        val mapper = Utf8Utf16Mapper(text)
        val utf8Bytes = text.toByteArray(Charsets.UTF_8)

        val shapedHandle = MglNativeBridge.nativeItemizeAndShape(
            text,
            style.fontFamily,
            style.weight,
            style.italic,
            style.fontSizePx,
            style.lineHeightFactor,
        )
        check(shapedHandle != 0L) { "Rust nativeItemizeAndShape failed." }

        try {
            val rawFallbacks = MglNativeBridge.nativeFallbackRuns(shapedHandle)
            val fbCount = rawFallbacks.size / 7
            val extMetrics = FloatArray(fbCount * 3)
            val fallbackLayouts = HashMap<Int, StaticLayout>(fbCount)

            for (i in 0 until fbCount) {
                val base = i * 7
                val fbId = rawFallbacks[base].toInt()
                val byteStart = rawFallbacks[base + 1].toInt()
                val byteEnd = rawFallbacks[base + 2].toInt()
                val fbFontSize = rawFallbacks[base + 4]
                val isUpright = rawFallbacks[base + 6].toInt() == 1

                val slice = String(utf8Bytes, byteStart, byteEnd - byteStart, Charsets.UTF_8)
                val paint = TextPaint(TextPaint.ANTI_ALIAS_FLAG).apply {
                    textSize = fbFontSize
                    color = style.color
                    // Never pass Rust-registered Mongolian families to system fallback StaticLayout.
                    typeface = Typeface.DEFAULT
                }
                val measuredW = paint.measureText(slice).coerceAtLeast(1f)
                val staticLayout = StaticLayout.Builder
                    .obtain(slice, 0, slice.length, paint, kotlin.math.ceil(measuredW).toInt().coerceAtLeast(1))
                    .setAlignment(Layout.Alignment.ALIGN_NORMAL)
                    .setIncludePad(false)
                    .build()
                fallbackLayouts[fbId] = staticLayout

                val mBase = i * 3
                extMetrics[mBase] = fbId.toFloat()
                if (isUpright) {
                    extMetrics[mBase + 1] = measuredW
                    extMetrics[mBase + 2] = staticLayout.height.toFloat()
                } else {
                    extMetrics[mBase + 1] = staticLayout.height.toFloat()
                    extMetrics[mBase + 2] = measuredW
                }
            }

            val layoutHandle = MglNativeBridge.nativeLayoutLines(
                shapedHandle,
                extMetrics,
                if (maxHeight.isFinite()) maxHeight else Float.POSITIVE_INFINITY,
                style.fontSizePx,
                style.lineHeightFactor,
                caretThickness,
            )
            check(layoutHandle != 0L) { "Rust nativeLayoutLines failed." }

            val snapshot = MglNativeBridge.nativeLayoutSnapshot(layoutHandle)
            val result = unpackSnapshot(snapshot, fallbackLayouts)
            return MglLayoutSession(result, mapper, layoutHandle)
        } finally {
            MglNativeBridge.nativeFreeShaped(shapedHandle)
        }
    }

    fun paginate(
        text: String,
        style: MglTextStyle,
        pageWidth: Float,
        pageHeight: Float,
        columnSpacing: Float = 0f,
        paragraphSpacing: Float = 0f,
    ): List<MglPageSlice> {
        MglNativeBridge.ensureLoaded()
        val utf8Bytes = text.toByteArray(Charsets.UTF_8)
        val shapedHandle = MglNativeBridge.nativeItemizeAndShape(
            text,
            style.fontFamily,
            style.weight,
            style.italic,
            style.fontSizePx,
            style.lineHeightFactor,
        )
        if (shapedHandle == 0L) return emptyList()
        try {
            val rawFallbacks = MglNativeBridge.nativeFallbackRuns(shapedHandle)
            val fbCount = rawFallbacks.size / 7
            val extMetrics = FloatArray(fbCount * 3)
            for (i in 0 until fbCount) {
                val base = i * 7
                val fbId = rawFallbacks[base].toInt()
                val byteStart = rawFallbacks[base + 1].toInt()
                val byteEnd = rawFallbacks[base + 2].toInt()
                val fbFontSize = rawFallbacks[base + 4]
                val isUpright = rawFallbacks[base + 6].toInt() == 1
                val slice = String(utf8Bytes, byteStart, byteEnd - byteStart, Charsets.UTF_8)
                val paint = TextPaint(TextPaint.ANTI_ALIAS_FLAG).apply {
                    textSize = fbFontSize
                    color = style.color
                    typeface = Typeface.DEFAULT
                }
                val measuredW = paint.measureText(slice).coerceAtLeast(1f)
                val staticLayout = StaticLayout.Builder
                    .obtain(slice, 0, slice.length, paint, kotlin.math.ceil(measuredW).toInt().coerceAtLeast(1))
                    .setAlignment(Layout.Alignment.ALIGN_NORMAL)
                    .setIncludePad(false)
                    .build()
                val mBase = i * 3
                extMetrics[mBase] = fbId.toFloat()
                if (isUpright) {
                    extMetrics[mBase + 1] = measuredW
                    extMetrics[mBase + 2] = staticLayout.height.toFloat()
                } else {
                    extMetrics[mBase + 1] = staticLayout.height.toFloat()
                    extMetrics[mBase + 2] = measuredW
                }
            }
            val rawPages = MglNativeBridge.nativePaginate(
                shapedHandle,
                extMetrics,
                pageWidth,
                pageHeight,
                style.fontSizePx,
                style.lineHeightFactor,
                columnSpacing,
                paragraphSpacing,
            )
            val count = rawPages.size / 6
            val out = ArrayList<MglPageSlice>(count)
            for (pi in 0 until count) {
                val o = pi * 6
                out.add(
                    MglPageSlice(
                        pageIndex = rawPages[o].toInt(),
                        byteStart = rawPages[o + 1].toInt(),
                        byteEnd = rawPages[o + 2].toInt(),
                        lineCount = rawPages[o + 3].toInt(),
                        width = rawPages[o + 4],
                        height = rawPages[o + 5],
                    ),
                )
            }
            return out
        } finally {
            MglNativeBridge.nativeFreeShaped(shapedHandle)
        }
    }

    private fun unpackSnapshot(
        raw: FloatArray,
        fallbackLayouts: Map<Int, StaticLayout>,
    ): MglLayoutResult {
        if (raw.size < 7) return MglLayoutResult(0f, 0f, emptyList())
        val width = raw[0]
        val height = raw[1]
        val lineCount = raw[2].toInt()
        val runCount = raw[3].toInt()
        val glyphCount = raw[4].toInt()
        val didExceedMaxLines = raw[5] > 0.5f
        val consumedByteEnd = raw[6].toInt()

        val linesOffset = 7
        val runsOffset = linesOffset + lineCount * 10
        val glyphsOffset = runsOffset + runCount * 14

        val allGlyphs = ArrayList<MglLayoutGlyph>(glyphCount)
        for (gi in 0 until glyphCount) {
            val o = glyphsOffset + gi * 8
            allGlyphs.add(
                MglLayoutGlyph(
                    glyphId = raw[o].toInt(),
                    clusterStart = raw[o + 1].toInt(),
                    clusterEnd = raw[o + 2].toInt(),
                    x = raw[o + 3],
                    y = raw[o + 4],
                    advance = raw[o + 5],
                    xOffset = raw[o + 6],
                    yOffset = raw[o + 7],
                ),
            )
        }

        val allRuns = ArrayList<MglLayoutRun>(runCount)
        for (ri in 0 until runCount) {
            val o = runsOffset + ri * 14
            val kind = when (raw[o + 7].toInt()) {
                0 -> MglRunKind.GLYPHS
                1 -> MglRunKind.FALLBACK
                2 -> MglRunKind.INLINE_OBJECT
                else -> MglRunKind.ELLIPSIS
            }
            val ori = when (raw[o + 8].toInt()) {
                1 -> MglRunOrientation.UPRIGHT
                2 -> MglRunOrientation.TATE_CHU_YOKO
                else -> MglRunOrientation.ROTATED
            }
            val refId = raw[o + 9].toInt()
            val centralSpineEm = raw[o + 11]
            val gStart = raw[o + 12].toInt()
            val gCount = raw[o + 13].toInt()
            val runGlyphs = if (kind == MglRunKind.GLYPHS && gCount > 0) {
                allGlyphs.subList(gStart, gStart + gCount)
            } else {
                emptyList()
            }
            allRuns.add(
                MglLayoutRun(
                    byteStart = raw[o].toInt(),
                    byteEnd = raw[o + 1].toInt(),
                    spanIndex = raw[o + 2].toInt(),
                    x = raw[o + 3],
                    y = raw[o + 4],
                    width = raw[o + 5],
                    height = raw[o + 6],
                    kind = kind,
                    orientation = ori,
                    refId = refId,
                    fontSize = raw[o + 10],
                    centralSpineEm = centralSpineEm,
                    glyphs = runGlyphs,
                    fallbackLayout = if (kind == MglRunKind.FALLBACK) fallbackLayouts[refId] else null,
                ),
            )
        }

        val lines = ArrayList<MglLayoutLine>(lineCount)
        for (li in 0 until lineCount) {
            val o = linesOffset + li * 10
            val rStart = raw[o + 8].toInt()
            val rCount = raw[o + 9].toInt()
            lines.add(
                MglLayoutLine(
                    lineIndex = raw[o].toInt(),
                    byteStart = raw[o + 1].toInt(),
                    byteEnd = raw[o + 2].toInt(),
                    rangeWithBreakEnd = raw[o + 3].toInt(),
                    x = raw[o + 4],
                    width = raw[o + 5],
                    height = raw[o + 6],
                    centerBaselineX = raw[o + 7],
                    runs = if (rCount > 0) allRuns.subList(rStart, rStart + rCount) else emptyList(),
                ),
            )
        }

        return MglLayoutResult(width, height, lines, didExceedMaxLines, consumedByteEnd)
    }
}
