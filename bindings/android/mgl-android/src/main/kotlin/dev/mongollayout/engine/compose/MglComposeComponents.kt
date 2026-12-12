package dev.mongollayout.engine.compose

import androidx.compose.foundation.text.BasicText
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import dev.mongollayout.engine.core.MglTextStyle
import dev.mongollayout.engine.core.WritingMode
import dev.mongollayout.engine.core.resolveWritingMode
import dev.mongollayout.engine.view.MglEditText
import dev.mongollayout.engine.view.MglTextView

/**
 * Dual-engine Jetpack Compose text component.
 *
 * When resolved to [WritingMode.HORIZONTAL_TB], delegates directly to Compose
 * [BasicText] without loading `libmgl_jni.so`.
 */
@Composable
fun MglText(
    text: String,
    modifier: Modifier = Modifier,
    writingMode: WritingMode = WritingMode.AUTO,
    style: MglTextStyle = MglTextStyle(),
) {
    if (resolveWritingMode(text, writingMode) == WritingMode.HORIZONTAL_TB) {
        BasicText(
            text = text,
            modifier = modifier,
            style = TextStyle(color = Color(style.color), fontSize = (style.fontSizePx / 2.5f).sp),
        )
    } else {
        AndroidView(
            modifier = modifier,
            factory = { ctx ->
                MglTextView(ctx).apply {
                    this.text = text
                    this.textStyle = style
                }
            },
            update = { view ->
                view.text = text
                view.textStyle = style
            },
        )
    }
}

/** Dual-engine Jetpack Compose selectable text component. */
@Composable
fun MglSelectableText(
    text: String,
    modifier: Modifier = Modifier,
    writingMode: WritingMode = WritingMode.AUTO,
    style: MglTextStyle = MglTextStyle(),
) {
    if (resolveWritingMode(text, writingMode) == WritingMode.HORIZONTAL_TB) {
        SelectionContainer(modifier = modifier) {
            BasicText(
                text = text,
                style = TextStyle(color = Color(style.color), fontSize = (style.fontSizePx / 2.5f).sp),
            )
        }
    } else {
        MglText(text = text, modifier = modifier, writingMode = WritingMode.VERTICAL_LR, style = style)
    }
}

/** Dual-engine Jetpack Compose editable text field. */
@Composable
fun MglTextField(
    value: String,
    onValueChange: (String) -> Unit,
    modifier: Modifier = Modifier,
    writingMode: WritingMode = WritingMode.AUTO,
    style: MglTextStyle = MglTextStyle(),
) {
    if (resolveWritingMode(value, writingMode) == WritingMode.HORIZONTAL_TB) {
        BasicTextField(
            value = value,
            onValueChange = onValueChange,
            modifier = modifier,
            textStyle = TextStyle(color = Color(style.color), fontSize = (style.fontSizePx / 2.5f).sp),
        )
    } else {
        AndroidView(
            modifier = modifier,
            factory = { ctx ->
                MglEditText(ctx).apply {
                    setEditorText(value)
                    this.textStyle = style
                    this.onTextChanged = onValueChange
                }
            },
            update = { view ->
                if (view.text != value) view.setEditorText(value)
                view.textStyle = style
                view.onTextChanged = onValueChange
            },
        )
    }
}
