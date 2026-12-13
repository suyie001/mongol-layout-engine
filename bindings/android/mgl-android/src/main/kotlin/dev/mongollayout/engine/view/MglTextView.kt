package dev.mongollayout.engine.view

import android.content.Context
import android.graphics.Canvas
import android.util.AttributeSet
import android.view.View
import android.view.accessibility.AccessibilityNodeInfo
import dev.mongollayout.engine.core.MglLayoutSession
import dev.mongollayout.engine.core.MglTextStyle
import dev.mongollayout.engine.core.VerticalLayoutCoordinator
import kotlin.math.ceil

/** Read-only Android `View` rendering TB-LR traditional Mongolian text via Rust `mgl_jni`. */
open class MglTextView @JvmOverloads constructor(
    context: Context,
    attrs: AttributeSet? = null,
    defStyleAttr: Int = 0,
) : View(context, attrs, defStyleAttr) {

    var text: String = ""
        set(value) {
            if (field != value) {
                field = value
                contentDescription = value
                invalidateLayout()
            }
        }

    override fun onInitializeAccessibilityNodeInfo(info: AccessibilityNodeInfo) {
        super.onInitializeAccessibilityNodeInfo(info)
        info.text = text
        info.contentDescription = text
    }

    var textStyle: MglTextStyle = MglTextStyle()
        set(value) {
            if (field != value) {
                field = value
                invalidateLayout()
            }
        }

    protected var session: MglLayoutSession? = null
    private var lastMaxHeight: Float = -1f

    protected fun invalidateLayout() {
        session?.close()
        session = null
        lastMaxHeight = -1f
        requestLayout()
        invalidate()
    }

    protected fun ensureSession(maxHeight: Float): MglLayoutSession {
        val existing = session
        if (existing != null && kotlin.math.abs(lastMaxHeight - maxHeight) < 0.5f) {
            return existing
        }
        existing?.close()
        val created = VerticalLayoutCoordinator.createSession(text, textStyle, maxHeight)
        session = created
        lastMaxHeight = maxHeight
        return created
    }

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        val hMode = MeasureSpec.getMode(heightMeasureSpec)
        val hSize = MeasureSpec.getSize(heightMeasureSpec)
        val maxH = if (hMode == MeasureSpec.UNSPECIFIED) {
            Float.POSITIVE_INFINITY
        } else {
            (hSize - paddingTop - paddingBottom).coerceAtLeast(1).toFloat()
        }

        val s = ensureSession(maxH)
        val desiredW = ceil(s.result.width).toInt() + paddingLeft + paddingRight
        val desiredH = ceil(s.result.height).toInt() + paddingTop + paddingBottom
        setMeasuredDimension(
            resolveSize(desiredW, widthMeasureSpec),
            resolveSize(desiredH, heightMeasureSpec),
        )
    }

    override fun onDraw(canvas: Canvas) {
        super.onDraw(canvas)
        val maxH = (height - paddingTop - paddingBottom).coerceAtLeast(1).toFloat()
        val s = ensureSession(maxH)
        canvas.save()
        canvas.translate(paddingLeft.toFloat(), paddingTop.toFloat())
        MglCanvasRenderer.draw(s, canvas, textStyle)
        canvas.restore()
    }

    override fun onDetachedFromWindow() {
        session?.close()
        session = null
        super.onDetachedFromWindow()
    }
}
