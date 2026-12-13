#if canImport(AppKit)
import AppKit
import CoreGraphics

/// Read-only macOS `NSView` rendering TB-LR traditional Mongolian text via Rust `mgl_ffi`.
open class MglNSLabel: NSView {
    public var text: String {
        didSet {
            if oldValue != text {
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

    public var layoutConfig: MglLayoutConfig {
        didSet {
            if oldValue != layoutConfig {
                invalidateLayout()
            }
        }
    }

    public var diagnostics: [MglDiagnosticRange] = [] {
        didSet { needsDisplay = true }
    }

    public var markedUtf16Range: NSRange? {
        didSet { needsDisplay = true }
    }

    /// Invoked when the user clicks the label (e.g., selecting a candidate in a non-activating `NSPanel`).
    public var onTap: (() -> Void)?

    /// Invoked when the user clicks a diagnostic underline range (for QuickFix popovers).
    public var onDiagnosticTap: ((MglDiagnosticRange) -> Void)?

    public private(set) var session: MglLayoutSession?
    private var lastMaxHeight: CGFloat = -1

    public init(
        text: String = "",
        style: MglTextStyle = MglTextStyle(),
        layoutConfig: MglLayoutConfig = MglLayoutConfig()
    ) {
        self.text = text
        self.style = style
        self.layoutConfig = layoutConfig
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    open override var isFlipped: Bool { true }
    /// Transparent background for `NSPanel` + `NSVisualEffectView` (frosted glass & Dark Mode).
    open override var isOpaque: Bool { false }
    /// Never steals `firstResponder` when hosted inside a macOS IMK `nonactivatingPanel`.
    open override var acceptsFirstResponder: Bool { false }

    open override func isAccessibilityElement() -> Bool { true }
    open override func accessibilityRole() -> NSAccessibility.Role? { .staticText }
    open override func accessibilityLabel() -> String? { text }
    open override func accessibilityValue() -> Any? { text }

    private func invalidateLayout() {
        session = nil
        lastMaxHeight = -1
        invalidateIntrinsicContentSize()
        needsDisplay = true
    }

    private func ensureSession() -> MglLayoutSession {
        let maxH = bounds.height > 1 ? bounds.height : CGFloat.infinity
        if let existing = session, abs(lastMaxHeight - maxH) < 0.5 {
            return existing
        }
        let created = MglLayoutCoordinator.createSession(
            text: text,
            style: style,
            maxHeight: maxH,
            config: layoutConfig
        )
        session = created
        lastMaxHeight = maxH
        return created
    }

    open override var intrinsicContentSize: NSSize {
        let s = ensureSession()
        return NSSize(width: max(s.result.width, style.fontSize * style.lineHeightFactor), height: s.result.height)
    }

    open override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        if abs(lastMaxHeight - newSize.height) >= 0.5 {
            session = nil
            needsDisplay = true
        }
    }

    open override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        if !diagnostics.isEmpty,
           let s = session ?? Optional(ensureSession()),
           let hit = s.diagnosticHitTest(point: pt, in: diagnostics) {
            onDiagnosticTap?(hit)
            return
        }
        if let onTap {
            onTap()
            return
        }
        super.mouseDown(with: event)
    }

    open override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let s = ensureSession()
        MglCoreGraphicsRenderer.draw(
            session: s,
            in: ctx,
            dirtyRect: dirtyRect,
            defaultStyle: style,
            state: MglCoreGraphicsRenderer.PaintState(
                markedRange: markedUtf16Range,
                diagnostics: diagnostics
            )
        )
    }
}

/// Editable / selectable macOS `NSView` implementing `NSTextInputClient` for real
/// Mongolian/CJK/English IME composition, vertical arrow-key navigation, NNBSP-preserving
/// double-click word selection, and right-click context menu.
open class MglNSTextView: NSView, NSTextInputClient {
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
        didSet { needsDisplay = true }
    }
    public var markedUtf16Range: NSRange? {
        didSet { needsDisplay = true }
    }
    public var diagnostics: [MglDiagnosticRange] = [] {
        didSet { needsDisplay = true }
    }

    private var lastMaxHeight: CGFloat = -1
    private var caretVisible: Bool = true
    private var blinkTimer: Timer?
    private var dragAnchorOffset: Int?

    public init(text: String = "", style: MglTextStyle = MglTextStyle(), isEditable: Bool = true) {
        self.text = text
        self.style = style
        self.isEditable = isEditable
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        blinkTimer?.invalidate()
    }

    open override var isFlipped: Bool { true }
    open override var acceptsFirstResponder: Bool { true }

    open override func isAccessibilityElement() -> Bool { true }
    open override func accessibilityRole() -> NSAccessibility.Role? { .textArea }
    open override func accessibilityValue() -> Any? { text }
    open override func accessibilitySelectedTextRange() -> NSRange { selectedUtf16Range }
    open override func setAccessibilitySelectedTextRange(_ accessibilitySelectedTextRange: NSRange) {
        selectedUtf16Range = accessibilitySelectedTextRange
    }

    open override func becomeFirstResponder() -> Bool {
        startBlink()
        needsDisplay = true
        return true
    }

    open override func resignFirstResponder() -> Bool {
        stopBlink()
        needsDisplay = true
        return true
    }

    private func startBlink() {
        blinkTimer?.invalidate()
        caretVisible = true
        guard isEditable else { return }
        blinkTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.caretVisible.toggle()
            self.needsDisplay = true
        }
    }

    private func stopBlink() {
        blinkTimer?.invalidate()
        blinkTimer = nil
        caretVisible = false
    }

    private func invalidateLayout() {
        session = nil
        lastMaxHeight = -1
        invalidateIntrinsicContentSize()
        needsDisplay = true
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

    open override var intrinsicContentSize: NSSize {
        let s = ensureSession()
        return NSSize(
            width: max(s.result.width, style.fontSize * style.lineHeightFactor),
            height: s.result.height
        )
    }

    open override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        if abs(lastMaxHeight - newSize.height) >= 0.5 {
            session = nil
            needsDisplay = true
        }
    }

    open override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let s = ensureSession()
        let focused = window?.firstResponder === self
        MglCoreGraphicsRenderer.draw(
            session: s,
            in: ctx,
            dirtyRect: dirtyRect,
            defaultStyle: style,
            state: MglCoreGraphicsRenderer.PaintState(
                selectionRange: selectedUtf16Range,
                markedRange: markedUtf16Range,
                diagnostics: diagnostics,
                showCaret: isEditable && focused && caretVisible
            )
        )
    }

    private func isInTextContent(_ point: CGPoint, session s: MglLayoutSession) -> Bool {
        guard !text.isEmpty else { return false }
        for line in s.result.lines {
            if point.x >= line.x && point.x <= line.x + line.width {
                return !line.runs.isEmpty && point.y >= 0 && point.y <= line.height
            }
        }
        return false
    }

    // MARK: - Mouse & Context Menu

    open override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let pt = convert(event.locationInWindow, from: nil)
        let s = ensureSession()

        if event.clickCount == 2 && isInTextContent(pt, session: s) {
            let pos = s.hitTest(point: pt).utf16Offset
            selectedUtf16Range = s.wordBoundary(at: pos)
            dragAnchorOffset = nil
            return
        }

        let offset = isInTextContent(pt, session: s)
            ? s.hitTest(point: pt).utf16Offset
            : (text as NSString).length
        dragAnchorOffset = offset
        selectedUtf16Range = NSRange(location: offset, length: 0)
        caretVisible = true
    }

    open override func mouseDragged(with event: NSEvent) {
        guard let anchor = dragAnchorOffset else { return }
        let pt = convert(event.locationInWindow, from: nil)
        let s = ensureSession()
        let pos = s.hitTest(point: pt).utf16Offset
        let lo = min(anchor, pos)
        let hi = max(anchor, pos)
        selectedUtf16Range = NSRange(location: lo, length: hi - lo)
    }

    open override func menu(for event: NSEvent) -> NSMenu? {
        window?.makeFirstResponder(self)
        let pt = convert(event.locationInWindow, from: nil)
        let s = ensureSession()
        if selectedUtf16Range.length == 0 {
            let offset = isInTextContent(pt, session: s)
                ? s.hitTest(point: pt).utf16Offset
                : (text as NSString).length
            selectedUtf16Range = NSRange(location: offset, length: 0)
        }
        let menu = NSMenu()
        if isEditable && selectedUtf16Range.length > 0 {
            menu.addItem(withTitle: "Cut", action: #selector(cut(_:)), keyEquivalent: "x")
        }
        if selectedUtf16Range.length > 0 {
            menu.addItem(withTitle: "Copy", action: #selector(copy(_:)), keyEquivalent: "c")
        }
        if isEditable {
            menu.addItem(withTitle: "Paste", action: #selector(paste(_:)), keyEquivalent: "v")
        }
        if !text.isEmpty {
            menu.addItem(withTitle: "Select All", action: #selector(selectAll(_:)), keyEquivalent: "a")
        }
        return menu.items.isEmpty ? nil : menu
    }

    // MARK: - Keyboard & Clipboard

    open override func keyDown(with event: NSEvent) {
        let s = ensureSession()
        let shift = event.modifierFlags.contains(.shift)
        let cmd = event.modifierFlags.contains(.command)

        if cmd, let chars = event.charactersIgnoringModifiers?.lowercased() {
            switch chars {
            case "a": selectAll(nil); return
            case "c": copy(nil); return
            case "x": if isEditable { cut(nil) }; return
            case "v": if isEditable { paste(nil) }; return
            default: break
            }
        }

        switch event.keyCode {
        case 125: // Down arrow -> +1 cluster along column
            moveSelection(to: s.moveCaretVertically(utf16Offset: selectedUtf16Range.location + selectedUtf16Range.length, delta: 1), extend: shift)
            return
        case 126: // Up arrow -> -1 cluster along column
            moveSelection(to: s.moveCaretVertically(utf16Offset: selectedUtf16Range.location, delta: -1), extend: shift)
            return
        case 124: // Right arrow -> next column right
            moveSelection(to: s.moveCaretHorizontally(utf16Offset: selectedUtf16Range.location + selectedUtf16Range.length, columnDelta: 1), extend: shift)
            return
        case 123: // Left arrow -> previous column left
            moveSelection(to: s.moveCaretHorizontally(utf16Offset: selectedUtf16Range.location, columnDelta: -1), extend: shift)
            return
        case 36, 76: // Return / Enter
            if isEditable {
                insertText("\n", replacementRange: NSRange(location: NSNotFound, length: 0))
            }
            return
        case 51: // Backspace
            if isEditable { deleteBackward(nil) }
            return
        default:
            break
        }

        if isEditable {
            interpretKeyEvents([event])
        }
    }

    private func moveSelection(to target: Int, extend: Bool) {
        if extend {
            let anchor = selectedUtf16Range.location
            let lo = min(anchor, target)
            let hi = max(anchor, target)
            selectedUtf16Range = NSRange(location: lo, length: hi - lo)
        } else {
            selectedUtf16Range = NSRange(location: target, length: 0)
        }
        caretVisible = true
    }

    @objc open func copy(_ sender: Any?) {
        guard selectedUtf16Range.length > 0 else { return }
        let selected = (text as NSString).substring(with: selectedUtf16Range)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(selected, forType: .string)
    }

    @objc open func cut(_ sender: Any?) {
        guard isEditable, selectedUtf16Range.length > 0 else { return }
        copy(sender)
        replaceRange(selectedUtf16Range, with: "")
    }

    @objc open func paste(_ sender: Any?) {
        guard isEditable, let str = NSPasteboard.general.string(forType: .string), !str.isEmpty else { return }
        replaceRange(selectedUtf16Range, with: str)
    }

    @objc open override func selectAll(_ sender: Any?) {
        selectedUtf16Range = NSRange(location: 0, length: (text as NSString).length)
    }

    open override func deleteBackward(_ sender: Any?) {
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
        let clampedLoc = max(0, min(range.location, ns.length))
        let clampedLen = max(0, min(range.length, ns.length - clampedLoc))
        let updated = ns.replacingCharacters(in: NSRange(location: clampedLoc, length: clampedLen), with: replacement)
        markedUtf16Range = nil
        selectedUtf16Range = NSRange(location: clampedLoc + (replacement as NSString).length, length: 0)
        text = updated
    }

    // MARK: - NSTextInputClient

    public func insertText(_ string: Any, replacementRange: NSRange) {
        guard isEditable else { return }
        let inserted = (string as? NSAttributedString)?.string ?? (string as? String) ?? ""
        let target: NSRange
        if replacementRange.location != NSNotFound {
            target = replacementRange
        } else if let marked = markedUtf16Range {
            target = marked
        } else {
            target = selectedUtf16Range
        }
        replaceRange(target, with: inserted)
    }

    public func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        guard isEditable else { return }
        let str = (string as? NSAttributedString)?.string ?? (string as? String) ?? ""
        let target: NSRange
        if replacementRange.location != NSNotFound {
            target = replacementRange
        } else if let marked = markedUtf16Range {
            target = marked
        } else {
            target = selectedUtf16Range
        }
        let ns = text as NSString
        let loc = max(0, min(target.location, ns.length))
        let len = max(0, min(target.length, ns.length - loc))
        let strLen = (str as NSString).length
        let updated = ns.replacingCharacters(in: NSRange(location: loc, length: len), with: str)
        markedUtf16Range = strLen > 0 ? NSRange(location: loc, length: strLen) : nil
        selectedUtf16Range = NSRange(location: loc + selectedRange.location, length: selectedRange.length)
        text = updated
    }

    public func unmarkText() {
        markedUtf16Range = nil
    }

    public func selectedRange() -> NSRange { selectedUtf16Range }
    public func markedRange() -> NSRange { markedUtf16Range ?? NSRange(location: NSNotFound, length: 0) }
    public func hasMarkedText() -> Bool { markedUtf16Range != nil }

    public func attributedSubstring(forProposedRange range: NSRange, actualRange: NSRangePointer?) -> NSAttributedString? {
        let ns = text as NSString
        guard range.location >= 0, range.location < ns.length else { return nil }
        let len = min(range.length, ns.length - range.location)
        let actual = NSRange(location: range.location, length: len)
        actualRange?.pointee = actual
        return NSAttributedString(string: ns.substring(with: actual))
    }

    public func validAttributesForMarkedText() -> [NSAttributedString.Key] { [] }

    public func firstRect(forCharacterRange range: NSRange, actualRange: NSRangePointer?) -> NSRect {
        actualRange?.pointee = range
        let s = ensureSession()
        let localRect = range.length > 0
            ? (s.selectionBoxes(utf16Range: range).first ?? s.caretRect(utf16Offset: range.location))
            : s.caretRect(utf16Offset: range.location)
        let windowRect = convert(localRect, to: nil)
        return window?.convertToScreen(windowRect) ?? windowRect
    }

    public func characterIndex(for point: NSPoint) -> Int {
        guard let window else { return 0 }
        let winPt = window.convertPoint(fromScreen: point)
        let localPt = convert(winPt, from: nil)
        return ensureSession().hitTest(point: localPt).utf16Offset
    }
}
#endif
