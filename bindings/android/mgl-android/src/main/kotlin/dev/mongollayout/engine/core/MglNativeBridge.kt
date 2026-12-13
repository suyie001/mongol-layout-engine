package dev.mongollayout.engine.core

/**
 * Lazy JNI gatekeeper for `libmgl_jni.so`.
 *
 * The native library is NOT loaded until [ensureLoaded] is invoked, keeping
 * [WritingMode.HORIZONTAL_TB] views zero-overhead.
 */
object MglNativeBridge {
    @Volatile
    var isLoaded: Boolean = false
        private set

    fun ensureLoaded() {
        if (!isLoaded) {
            synchronized(this) {
                if (!isLoaded) {
                    System.loadLibrary("mgl_jni")
                    isLoaded = true
                }
            }
        }
    }

    @JvmStatic external fun nativeVersion(): String

    @JvmStatic external fun nativeRegisterFont(
        family: String,
        weight: Int,
        italic: Boolean,
        fontIndex: Int,
        isDefault: Boolean,
        bytes: ByteArray,
    ): Int

    @JvmStatic external fun nativeUnregisterFont(fontId: Int): Boolean
    @JvmStatic external fun nativeUnregisterFamily(family: String): Int
    @JvmStatic external fun nativeFontCount(): Int
    @JvmStatic external fun nativeClearFonts()

    @JvmStatic external fun nativeItemizeAndShape(
        text: String,
        fontFamily: String?,
        weight: Int,
        italic: Boolean,
        fontSize: Float,
        lineHeightFactor: Float,
    ): Long

    @JvmStatic external fun nativeFallbackRuns(shapedHandle: Long): FloatArray

    @JvmStatic external fun nativeLayoutLines(
        shapedHandle: Long,
        externalMetrics: FloatArray,
        maxHeight: Float,
        defaultFontSize: Float,
        defaultLineHeightFactor: Float,
        caretThickness: Float,
    ): Long

    @JvmStatic external fun nativeLayoutSnapshot(layoutHandle: Long): FloatArray
    @JvmStatic external fun nativePaginate(
        shapedHandle: Long,
        externalMetrics: FloatArray,
        pageWidth: Float,
        pageHeight: Float,
        defaultFontSize: Float,
        defaultLineHeightFactor: Float,
        columnSpacing: Float,
        paragraphSpacing: Float,
    ): FloatArray
    @JvmStatic external fun nativeHitTest(layoutHandle: Long, x: Float, y: Float): IntArray
    @JvmStatic external fun nativeCaretRect(layoutHandle: Long, byteOffset: Int): FloatArray
    @JvmStatic external fun nativeSelectionBoxes(layoutHandle: Long, startByte: Int, endByte: Int): FloatArray
    @JvmStatic external fun nativeWordBoundary(layoutHandle: Long, byteOffset: Int): IntArray
    @JvmStatic external fun nativeExtractOutline(fontId: Int, glyphId: Int): FloatArray
    @JvmStatic external fun nativeExtractOutlineWithWeight(fontId: Int, glyphId: Int, weight: Int): FloatArray
    @JvmStatic external fun nativeShapeCacheClear()
    @JvmStatic external fun nativeShapeCacheSetCapacity(maxEntries: Int)
    @JvmStatic external fun nativeItemizeAndShapeV2(
        text: String,
        fontFamily: String?,
        weight: Int,
        italic: Boolean,
        fontSize: Float,
        lineHeightFactor: Float,
        language: String?,
        autoTateChuYokoDigits: Int,
    ): Long
    @JvmStatic external fun nativeLayoutLinesV2(
        shapedHandle: Long,
        externalMetrics: FloatArray,
        maxHeight: Float,
        maxWidth: Float,
        maxLines: Int,
        ellipsis: String?,
        textAlign: Int,
        columnSpacing: Float,
        paragraphSpacing: Float,
        firstLineIndent: Float,
        hangingIndent: Float,
        tabSize: Float,
        defaultFontSize: Float,
        defaultLineHeightFactor: Float,
        caretThickness: Float,
    ): Long
    @JvmStatic external fun nativeMeasureSize(
        shapedHandle: Long,
        externalMetrics: FloatArray,
        maxHeight: Float,
        maxWidth: Float,
        maxLines: Int,
        columnSpacing: Float,
        paragraphSpacing: Float,
        defaultFontSize: Float,
        defaultLineHeightFactor: Float,
    ): FloatArray
    @JvmStatic external fun nativeFreeShaped(shapedHandle: Long)
    @JvmStatic external fun nativeFreeLayout(layoutHandle: Long)
}
