#if canImport(SwiftUI)
import SwiftUI

/// Dual-engine SwiftUI text view.
///
/// Routes `.horizontalTb` (and non-Mongolian `.auto`) directly to native SwiftUI `Text`
/// without invoking any Rust FFI symbol.
public struct MglText: View {
    private let text: String
    private let style: MglTextStyle
    private let writingMode: MglWritingMode

    public init(
        _ text: String,
        writingMode: MglWritingMode = .auto,
        style: MglTextStyle = MglTextStyle()
    ) {
        self.text = text
        self.writingMode = writingMode
        self.style = style
    }

    public var body: some View {
        let resolved = mglResolveWritingMode(text: text, mode: writingMode)
        if resolved == .horizontalTb {
            Text(text)
                .font(.system(size: style.fontSize))
        } else {
            _MglVerticalLabelRepresentable(text: text, style: style)
        }
    }
}

/// Dual-engine SwiftUI selectable text view.
public struct MglSelectableText: View {
    private let text: String
    private let style: MglTextStyle
    private let writingMode: MglWritingMode

    public init(
        _ text: String,
        writingMode: MglWritingMode = .auto,
        style: MglTextStyle = MglTextStyle()
    ) {
        self.text = text
        self.writingMode = writingMode
        self.style = style
    }

    public var body: some View {
        let resolved = mglResolveWritingMode(text: text, mode: writingMode)
        if resolved == .horizontalTb {
            Text(text)
                .font(.system(size: style.fontSize))
                .textSelection(.enabled)
        } else {
            _MglVerticalEditorRepresentable(
                text: .constant(text),
                style: style,
                isEditable: false
            )
        }
    }
}

/// Dual-engine SwiftUI editable text field.
public struct MglTextField: View {
    @Binding private var text: String
    private let placeholder: String
    private let style: MglTextStyle
    private let writingMode: MglWritingMode

    public init(
        _ placeholder: String = "",
        text: Binding<String>,
        writingMode: MglWritingMode = .auto,
        style: MglTextStyle = MglTextStyle()
    ) {
        self.placeholder = placeholder
        self._text = text
        self.writingMode = writingMode
        self.style = style
    }

    public var body: some View {
        let resolved = mglResolveWritingMode(text: text, mode: writingMode)
        if resolved == .horizontalTb {
            TextField(placeholder, text: $text)
                .font(.system(size: style.fontSize))
        } else {
            _MglVerticalEditorRepresentable(
                text: $text,
                style: style,
                isEditable: true
            )
        }
    }
}

#if canImport(AppKit)
private struct _MglVerticalLabelRepresentable: NSViewRepresentable {
    let text: String
    let style: MglTextStyle

    func makeNSView(context: Context) -> MglNSLabel {
        MglNSLabel(text: text, style: style)
    }

    func updateNSView(_ nsView: MglNSLabel, context: Context) {
        nsView.text = text
        nsView.style = style
    }
}

private struct _MglVerticalEditorRepresentable: NSViewRepresentable {
    @Binding var text: String
    let style: MglTextStyle
    let isEditable: Bool

    func makeNSView(context: Context) -> MglNSTextView {
        let view = MglNSTextView(text: text, style: style, isEditable: isEditable)
        view.onTextChanged = { updated in
            if text != updated {
                text = updated
            }
        }
        return view
    }

    func updateNSView(_ nsView: MglNSTextView, context: Context) {
        if nsView.text != text {
            nsView.text = text
        }
        nsView.style = style
        nsView.isEditable = isEditable
    }
}
#elseif canImport(UIKit)
private struct _MglVerticalLabelRepresentable: UIViewRepresentable {
    let text: String
    let style: MglTextStyle

    func makeUIView(context: Context) -> MglLabel {
        MglLabel(text: text, style: style)
    }

    func updateUIView(_ uiView: MglLabel, context: Context) {
        uiView.text = text
        uiView.style = style
    }
}

private struct _MglVerticalEditorRepresentable: UIViewRepresentable {
    @Binding var text: String
    let style: MglTextStyle
    let isEditable: Bool

    func makeUIView(context: Context) -> MglTextView {
        let view = MglTextView(text: text, style: style, isEditable: isEditable)
        view.onTextChanged = { updated in
            if text != updated {
                text = updated
            }
        }
        return view
    }

    func updateUIView(_ uiView: MglTextView, context: Context) {
        if uiView.text != text {
            uiView.text = text
        }
        uiView.style = style
        uiView.isEditable = isEditable
    }
}
#endif
#endif
