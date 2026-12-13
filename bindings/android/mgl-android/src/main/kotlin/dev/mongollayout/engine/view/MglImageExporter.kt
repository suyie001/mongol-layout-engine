package dev.mongollayout.engine.view

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RectF
import android.os.Build
import dev.mongollayout.engine.core.MglTextStyle
import dev.mongollayout.engine.core.VerticalLayoutCoordinator
import java.io.ByteArrayOutputStream
import kotlin.math.ceil

enum class MglImageFormat { PNG, JPEG, WEBP }

data class MglImageExportOptions(
    val maxColumnHeightPx: Float = 960f,
    val maxWidthPx: Float = 2400f,
    val paddingPx: Float = 48f,
    val backgroundColor: Int = Color.WHITE,
    val cornerRadiusPx: Float = 32f,
    val borderColor: Int? = null,
    val borderWidthPx: Float = 2f,
    val format: MglImageFormat = MglImageFormat.PNG,
    val quality: Int = 92,
)

/**
 * Native offscreen Android [Bitmap] exporter for vertical TB-LR Mongolian + mixed CJK/Emoji cards
 * (e.g., one-tap "send as image" in WeChat/IM without bundling any Rust rasterizer).
 */
object MglImageExporter {
    fun renderToBitmap(
        text: String,
        style: MglTextStyle = MglTextStyle(),
        options: MglImageExportOptions = MglImageExportOptions(),
        diagnostics: List<MglDiagnosticRange> = emptyList(),
    ): Bitmap {
        val session = VerticalLayoutCoordinator.createSession(
            text = text,
            style = style,
            maxHeight = options.maxColumnHeightPx.coerceAtLeast(1f),
        )
        try {
            val contentW = maxOf(session.result.width, style.fontSizePx * style.lineHeightFactor)
            val contentH = maxOf(session.result.height, style.fontSizePx)
            val totalW = minOf(options.maxWidthPx, ceil(contentW + options.paddingPx * 2f)).toInt().coerceAtLeast(1)
            val totalH = ceil(contentH + options.paddingPx * 2f).toInt().coerceAtLeast(1)

            val bitmap = Bitmap.createBitmap(totalW, totalH, Bitmap.Config.ARGB_8888)
            val canvas = Canvas(bitmap)
            val cardRect = RectF(0f, 0f, totalW.toFloat(), totalH.toFloat())
            val clipPath = Path().apply {
                addRoundRect(cardRect, options.cornerRadiusPx, options.cornerRadiusPx, Path.Direction.CW)
            }

            canvas.save()
            canvas.clipPath(clipPath)
            if (Color.alpha(options.backgroundColor) > 0) {
                canvas.drawColor(options.backgroundColor)
            }
            canvas.translate(options.paddingPx, options.paddingPx)
            MglCanvasRenderer.draw(
                session = session,
                canvas = canvas,
                style = style,
                state = MglCanvasRenderer.PaintState(diagnostics = diagnostics),
            )
            canvas.restore()

            if (options.borderColor != null && options.borderWidthPx > 0f) {
                val inset = options.borderWidthPx * 0.5f
                val borderPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                    color = options.borderColor
                    strokeWidth = options.borderWidthPx
                    this.style = Paint.Style.STROKE
                }
                val r = (options.cornerRadiusPx - inset).coerceAtLeast(0f)
                canvas.drawRoundRect(
                    RectF(inset, inset, totalW - inset, totalH - inset),
                    r,
                    r,
                    borderPaint,
                )
            }
            return bitmap
        } finally {
            session.close()
        }
    }

    fun renderToBytes(
        text: String,
        style: MglTextStyle = MglTextStyle(),
        options: MglImageExportOptions = MglImageExportOptions(),
        diagnostics: List<MglDiagnosticRange> = emptyList(),
    ): ByteArray {
        val bitmap = renderToBitmap(text, style, options, diagnostics)
        try {
            val out = ByteArrayOutputStream()
            val compressFormat = when (options.format) {
                MglImageFormat.PNG -> Bitmap.CompressFormat.PNG
                MglImageFormat.JPEG -> Bitmap.CompressFormat.JPEG
                MglImageFormat.WEBP -> if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                    Bitmap.CompressFormat.WEBP_LOSSY
                } else {
                    @Suppress("DEPRECATION")
                    Bitmap.CompressFormat.WEBP
                }
            }
            bitmap.compress(compressFormat, options.quality.coerceIn(0, 100), out)
            return out.toByteArray()
        } finally {
            bitmap.recycle()
        }
    }
}
