#if canImport(UIKit)
import CoreGraphics
import UIKit

/// Read-only iOS `UIView` rendering TB-LR traditional Mongolian text via Rust `mgl_ffi`.
open class MglLabel: UIView {
    public var text: String {
        didSet {
            if oldValue != text {
                accessibilityLabel = text
                invalidateLayout()
            }
        }
    }

    public var style: MglTextStyle {
        didSet {
            if oldValue != style {
                invalidateLayout()
            }
        }
    }

    public private(set) var session: MglLayoutSession?
    private var lastMaxHeight: CGFloat = -1

    public init(text: String = "", style: MglTextStyle = MglTextStyle()) {
        self.text = text
        self.style = style
        super.init(frame: .zero)
        backgroundColor = .clear
        isAccessibilityElement = true
        accessibilityTraits = .staticText
        accessibilityLabel = text
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func invalidateLayout() {
        session = nil
        lastMaxHeight = -1
        invalidateIntrinsicContentSize()
        setNeedsDisplay()
    }

    @discardableResult
    public func ensureSession() -> MglLayoutSession {
        let maxH = bounds.height > 1 ? bounds.height : CGFloat.infinity
        if let existing = session, abs(lastMaxHeight - maxH) < 0.5 {
            return existing
        }
        let created = MglLayoutCoordinator.createSession(text: text, style: style, maxHeight: maxH)
        session = created
        lastMaxHeight = maxH
        return created
    }

    open override var intrinsicContentSize: CGSize {
        let s = ensureSession()
        return CGSize(
            width: max(s.result.width, style.fontSize * style.lineHeightFactor),
            height: s.result.height
        )
    }

    open override func layoutSubviews() {
        super.layoutSubviews()
        if abs(lastMaxHeight - bounds.height) >= 0.5 {
            session = nil
            setNeedsDisplay()
        }
    }

    open override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        let s = ensureSession()
        MglCoreGraphicsRenderer.draw(
            session: s,
            in: ctx,
            dirtyRect: rect,
            defaultStyle: style
        )
    }
}

/// Editable / selectable iOS `UIView` supporting keyboard input (`UIKeyInput`),
/// tap caret placement, double-tap NNBSP-preserving word selection, and long-press Paste/Copy menu.
open class MglTextView: UIView, UIKeyInput {
    public var text: String {
        didSet {
            if oldValue != text {
                let len = (text as NSString).length
                selectedUtf16Range = NSRange(
                    location: min(selectedUtf16Range.location, len),
                    length: min(selectedUtf16Range.length, max(0, len - min(selectedUtf16Range.location, len)))
                )
                invalidateLayout()
                onTextChanged?(text)
            }
        }
    }

    public var style: MglTextStyle {
        didSet {
            if oldValue != style {
                invalidateLayout()
            }
        }
    }

    public var isEditable: Bool = true
    public var onTextChanged: ((String) -> Void)?

    public private(set) var session: MglLayoutSession?
    public var selectedUtf16Range: NSRange = NSRange(location: 0, length: 0) {
        didSet { setNeedsDisplay() }
    }

    private var lastMaxHeight: CGFloat = -1

    public init(text: String = "", style: MglTextStyle = MglTextStyle(), isEditable: Bool = true) {
        self.text = text
        self.style = style
        self.isEditable = isEditable
        super.init(frame: .zero)
        backgroundColor = .clear
        setupGestures()
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    open override var canBecomeFirstResponder: Bool { true }

    public var hasText: Bool { !text.isEmpty }

    public func insertText(_ inserted: String) {
        guard isEditable else { return }
        replaceRange(selectedUtf16Range, with: inserted)
    }

    public func deleteBackward() {
        guard isEditable else { return }
        if selectedUtf16Range.length > 0 {
            replaceRange(selectedUtf16Range, with: "")
        } else if selectedUtf16Range.location > 0 {
            let s = ensureSession()
            let prev = s.mapper.previousCodePointOffset(selectedUtf16Range.location)
            replaceRange(NSRange(location: prev, length: selectedUtf16Range.location - prev), with: "")
        }
    }

    private func replaceRange(_ range: NSRange, with replacement: String) {
        let ns = text as NSString
        let loc = max(0, min(range.location, ns.length))
        let len = max(0, min(range.length, ns.length - loc))
        let updated = ns.replacingCharacters(in: NSRange(location: loc, length: len), with: replacement)
        selectedUtf16Range = NSRange(location: loc + (replacement as NSString).length, length: 0)
        text = updated
    }

    private func setupGestures() {
        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(handleDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        tap.require(toFail: doubleTap)
        let longPress = UILongPressGestureRecognizer(target: self, action: #selector(handleLongPress(_:)))
        addGestureRecognizer(tap)
        addGestureRecognizer(doubleTap)
        addGestureRecognizer(longPress)
    }

    private func isInTextContent(_ pt: CGPoint, session s: MglLayoutSession) -> Bool {
        guard !text.isEmpty else { return false }
        for line in s.result.lines {
            if pt.x >= line.x && pt.x <= line.x + line.width {
                return !line.runs.isEmpty && pt.y >= 0 && pt.y <= line.height
            }
        }
        return false
    }

    @objc private func handleTap(_ gesture: UITapGestureRecognizer) {
        becomeFirstResponder()
        let pt = gesture.location(in: self)
        let s = ensureSession()
        let offset = isInTextContent(pt, session: s)
            ? s.hitTest(point: pt).utf16Offset
            : (text as NSString).length
        selectedUtf16Range = NSRange(location: offset, length: 0)
    }

    @objc private func handleDoubleTap(_ gesture: UITapGestureRecognizer) {
        becomeFirstResponder()
        let pt = gesture.location(in: self)
        let s = ensureSession()
        guard isInTextContent(pt, session: s) else { return }
        let pos = s.hitTest(point: pt).utf16Offset
        selectedUtf16Range = s.wordBoundary(at: pos)
    }

    @objc private func handleLongPress(_ gesture: UILongPressGestureRecognizer) {
        guard gesture.state == .began else { return }
        becomeFirstResponder()
        let pt = gesture.location(in: self)
        let s = ensureSession()
        if isInTextContent(pt, session: s) {
            let pos = s.hitTest(point: pt).utf16Offset
            selectedUtf16Range = s.wordBoundary(at: pos)
        } else {
            selectedUtf16Range = NSRange(location: (text as NSString).length, length: 0)
        }
    }

    private func invalidateLayout() {
        session = nil
        lastMaxHeight = -1
        invalidateIntrinsicContentSize()
        setNeedsDisplay()
    }

    @discardableResult
    public func ensureSession() -> MglLayoutSession {
        let maxH = bounds.height > 1 ? bounds.height : CGFloat.infinity
        if let existing = session, abs(lastMaxHeight - maxH) < 0.5 {
            return existing
        }
        let created = MglLayoutCoordinator.createSession(text: text, style: style, maxHeight: maxH)
        session = created
        lastMaxHeight = maxH
        return created
    }

    open override var intrinsicContentSize: CGSize {
        let s = ensureSession()
        return CGSize(
            width: max(s.result.width, style.fontSize * style.lineHeightFactor),
            height: s.result.height
        )
    }

    open override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        let s = ensureSession()
        MglCoreGraphicsRenderer.draw(
            session: s,
            in: ctx,
            dirtyRect: rect,
            defaultStyle: style,
            state: MglCoreGraphicsRenderer.PaintState(
                selectionRange: selectedUtf16Range,
                showCaret: isEditable && isFirstResponder
            )
        )
    }
}
#endif
