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

    public var diagnostics: [MglDiagnosticRange] = [] {
        didSet { setNeedsDisplay() }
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
            defaultStyle: style,
            state: MglCoreGraphicsRenderer.PaintState(
                diagnostics: diagnostics
            )
        )
    }
}

// MARK: - UITextInput Position / Range / SelectionRect Types

public final class MglTextPosition: UITextPosition {
    public let offset: Int

    public init(offset: Int) {
        self.offset = offset
        super.init()
    }
}

public final class MglTextRange: UITextRange {
    public let nsRange: NSRange

    public init(nsRange: NSRange) {
        self.nsRange = nsRange
        super.init()
    }

    public override var start: UITextPosition {
        MglTextPosition(offset: nsRange.location)
    }

    public override var end: UITextPosition {
        MglTextPosition(offset: nsRange.location + nsRange.length)
    }

    public override var isEmpty: Bool {
        nsRange.length == 0
    }
}

public final class MglSelectionRect: UITextSelectionRect {
    private let _rect: CGRect
    private let _containsStart: Bool
    private let _containsEnd: Bool

    public init(rect: CGRect, containsStart: Bool, containsEnd: Bool) {
        self._rect = rect
        self._containsStart = containsStart
        self._containsEnd = containsEnd
        super.init()
    }

    public override var rect: CGRect { _rect }
    public override var writingDirection: NSWritingDirection { .leftToRight }
    public override var containsStart: Bool { _containsStart }
    public override var containsEnd: Bool { _containsEnd }
    public override var isVertical: Bool { true }
}

// MARK: - Full UITextInput Editable Vertical Mongolian View

/// Editable / selectable iOS `UIView` conforming to `UITextInput` for TB-LR traditional Mongolian.
///
/// Supports:
/// - Full IME marked text (`setMarkedText` / `unmarkText`) and vertical candidate bar geometry (`firstRect(for:)` / `caretRect(for:)`).
/// - Tap caret placement, double-tap `U+202F` NNBSP-preserving word selection, and long-press edit menu (without forcing selection on blank area).
/// - Clipboard (`copy` / `cut` / `paste` / `selectAll`), hardware arrow-key TB-LR navigation, diagnostic squiggles, and VoiceOver.
open class MglTextView: UIView, UITextInput {
    public var text: String {
        didSet {
            if oldValue != text {
                let len = (text as NSString).length
                let clampedLoc = max(0, min(selectedUtf16Range.location, len))
                let clampedLen = max(0, min(selectedUtf16Range.length, len - clampedLoc))
                selectedUtf16Range = NSRange(location: clampedLoc, length: clampedLen)
                if let comp = composingUtf16Range {
                    if comp.location > len {
                        composingUtf16Range = nil
                    } else {
                        let compLen = min(comp.length, len - comp.location)
                        composingUtf16Range = compLen > 0 ? NSRange(location: comp.location, length: compLen) : nil
                    }
                }
                accessibilityValue = text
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

    public var isEditable: Bool = true {
        didSet {
            accessibilityTraits = isEditable ? [.updatesFrequently] : [.staticText]
            setNeedsDisplay()
        }
    }

    public var diagnostics: [MglDiagnosticRange] = [] {
        didSet { setNeedsDisplay() }
    }

    public var onTextChanged: ((String) -> Void)?
    public var onSelectionChanged: ((NSRange) -> Void)?

    public private(set) var session: MglLayoutSession?
    public var selectedUtf16Range: NSRange = NSRange(location: 0, length: 0) {
        didSet {
            if oldValue != selectedUtf16Range {
                setNeedsDisplay()
                onSelectionChanged?(selectedUtf16Range)
            }
        }
    }

    public private(set) var composingUtf16Range: NSRange? {
        didSet { setNeedsDisplay() }
    }

    // UITextInput required properties
    public weak var inputDelegate: UITextInputDelegate?
    public lazy var tokenizer: UITextInputTokenizer = UITextInputStringTokenizer(textInput: self)
    public var markedTextStyle: [NSAttributedString.Key: Any]?

    private var lastMaxHeight: CGFloat = -1
    private var editMenuInteractionStorage: Any?

    public init(text: String = "", style: MglTextStyle = MglTextStyle(), isEditable: Bool = true) {
        self.text = text
        self.style = style
        self.isEditable = isEditable
        super.init(frame: .zero)
        backgroundColor = .clear
        isAccessibilityElement = true
        accessibilityTraits = isEditable ? [.updatesFrequently] : [.staticText]
        accessibilityValue = text
        setupGestures()
        setupEditMenuInteraction()
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    open override var canBecomeFirstResponder: Bool { true }

    open override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if ok { setNeedsDisplay() }
        return ok
    }

    open override func resignFirstResponder() -> Bool {
        let ok = super.resignFirstResponder()
        if ok { setNeedsDisplay() }
        return ok
    }

    // MARK: - UIKeyInput

    public var hasText: Bool { !text.isEmpty }

    public func insertText(_ inserted: String) {
        guard isEditable else { return }
        inputDelegate?.textWillChange(self)
        let targetRange = composingUtf16Range ?? selectedUtf16Range
        composingUtf16Range = nil
        replaceUtf16Range(targetRange, with: inserted)
        inputDelegate?.textDidChange(self)
    }

    public func deleteBackward() {
        guard isEditable else { return }
        inputDelegate?.textWillChange(self)
        if let comp = composingUtf16Range, comp.length > 0 {
            let s = ensureSession()
            let end = comp.location + comp.length
            let prev = s.mapper.previousCodePointOffset(end)
            let updatedCompLen = max(0, prev - comp.location)
            replaceUtf16Range(NSRange(location: prev, length: end - prev), with: "")
            composingUtf16Range = updatedCompLen > 0 ? NSRange(location: comp.location, length: updatedCompLen) : nil
        } else if selectedUtf16Range.length > 0 {
            replaceUtf16Range(selectedUtf16Range, with: "")
        } else if selectedUtf16Range.location > 0 {
            let s = ensureSession()
            let prev = s.mapper.previousCodePointOffset(selectedUtf16Range.location)
            replaceUtf16Range(NSRange(location: prev, length: selectedUtf16Range.location - prev), with: "")
        }
        inputDelegate?.textDidChange(self)
    }

    private func replaceUtf16Range(_ range: NSRange, with replacement: String) {
        let ns = text as NSString
        let loc = max(0, min(range.location, ns.length))
        let len = max(0, min(range.length, ns.length - loc))
        let updated = ns.replacingCharacters(in: NSRange(location: loc, length: len), with: replacement)
        selectedUtf16Range = NSRange(location: loc + (replacement as NSString).length, length: 0)
        text = updated
    }

    // MARK: - UITextInput Text & Marked Text

    public var selectedTextRange: UITextRange? {
        get { MglTextRange(nsRange: selectedUtf16Range) }
        set {
            inputDelegate?.selectionWillChange(self)
            if let r = newValue as? MglTextRange {
                let len = (text as NSString).length
                let loc = max(0, min(r.nsRange.location, len))
                let l = max(0, min(r.nsRange.length, len - loc))
                selectedUtf16Range = NSRange(location: loc, length: l)
            }
            inputDelegate?.selectionDidChange(self)
        }
    }

    public var markedTextRange: UITextRange? {
        guard let comp = composingUtf16Range, comp.length > 0 else { return nil }
        return MglTextRange(nsRange: comp)
    }

    public func setMarkedText(_ markedText: String?, selectedRange: NSRange) {
        guard isEditable else { return }
        inputDelegate?.textWillChange(self)
        let inserted = markedText ?? ""
        let targetRange = composingUtf16Range ?? selectedUtf16Range
        let ns = text as NSString
        let loc = max(0, min(targetRange.location, ns.length))
        let len = max(0, min(targetRange.length, ns.length - loc))
        let updated = ns.replacingCharacters(in: NSRange(location: loc, length: len), with: inserted)
        let insertedLen = (inserted as NSString).length
        composingUtf16Range = insertedLen > 0 ? NSRange(location: loc, length: insertedLen) : nil
        let selLoc = loc + max(0, min(selectedRange.location, insertedLen))
        let selLen = max(0, min(selectedRange.length, loc + insertedLen - selLoc))
        selectedUtf16Range = NSRange(location: selLoc, length: selLen)
        text = updated
        inputDelegate?.textDidChange(self)
    }

    public func unmarkText() {
        guard composingUtf16Range != nil else { return }
        inputDelegate?.textWillChange(self)
        composingUtf16Range = nil
        inputDelegate?.textDidChange(self)
    }

    public func text(in range: UITextRange) -> String? {
        guard let r = range as? MglTextRange else { return nil }
        let ns = text as NSString
        let loc = max(0, min(r.nsRange.location, ns.length))
        let len = max(0, min(r.nsRange.length, ns.length - loc))
        return ns.substring(with: NSRange(location: loc, length: len))
    }

    public func replace(_ range: UITextRange, withText replacement: String) {
        guard isEditable, let r = range as? MglTextRange else { return }
        inputDelegate?.textWillChange(self)
        composingUtf16Range = nil
        replaceUtf16Range(r.nsRange, with: replacement)
        inputDelegate?.textDidChange(self)
    }

    // MARK: - UITextInput Positions & Ranges

    public var beginningOfDocument: UITextPosition {
        MglTextPosition(offset: 0)
    }

    public var endOfDocument: UITextPosition {
        MglTextPosition(offset: (text as NSString).length)
    }

    public func textRange(from fromPosition: UITextPosition, to toPosition: UITextPosition) -> UITextRange? {
        guard let a = fromPosition as? MglTextPosition, let b = toPosition as? MglTextPosition else { return nil }
        let lo = min(a.offset, b.offset)
        let hi = max(a.offset, b.offset)
        return MglTextRange(nsRange: NSRange(location: lo, length: hi - lo))
    }

    public func position(from position: UITextPosition, offset: Int) -> UITextPosition? {
        guard let p = position as? MglTextPosition else { return nil }
        let next = p.offset + offset
        let len = (text as NSString).length
        guard next >= 0 && next <= len else { return nil }
        return MglTextPosition(offset: next)
    }

    public func position(from position: UITextPosition, in direction: UITextLayoutDirection, offset: Int) -> UITextPosition? {
        guard let p = position as? MglTextPosition else { return nil }
        let s = ensureSession()
        switch direction {
        case .down:
            var cur = p.offset
            for _ in 0..<max(0, offset) { cur = s.mapper.nextCodePointOffset(cur) }
            return MglTextPosition(offset: cur)
        case .up:
            var cur = p.offset
            for _ in 0..<max(0, offset) { cur = s.mapper.previousCodePointOffset(cur) }
            return MglTextPosition(offset: cur)
        case .right:
            return MglTextPosition(offset: s.moveCaretHorizontally(utf16Offset: p.offset, columnDelta: offset))
        case .left:
            return MglTextPosition(offset: s.moveCaretHorizontally(utf16Offset: p.offset, columnDelta: -offset))
        @unknown default:
            return self.position(from: position, offset: offset)
        }
    }

    public func compare(_ position: UITextPosition, to other: UITextPosition) -> ComparisonResult {
        guard let a = position as? MglTextPosition, let b = other as? MglTextPosition else { return .orderedSame }
        if a.offset < b.offset { return .orderedAscending }
        if a.offset > b.offset { return .orderedDescending }
        return .orderedSame
    }

    public func offset(from: UITextPosition, to toPosition: UITextPosition) -> Int {
        guard let a = from as? MglTextPosition, let b = toPosition as? MglTextPosition else { return 0 }
        return b.offset - a.offset
    }

    public func position(within range: UITextRange, farthestIn direction: UITextLayoutDirection) -> UITextPosition? {
        guard let r = range as? MglTextRange else { return nil }
        switch direction {
        case .up, .left:
            return MglTextPosition(offset: r.nsRange.location)
        case .down, .right:
            return MglTextPosition(offset: r.nsRange.location + r.nsRange.length)
        @unknown default:
            return MglTextPosition(offset: r.nsRange.location)
        }
    }

    public func characterRange(byExtending position: UITextPosition, in direction: UITextLayoutDirection) -> UITextRange? {
        guard let p = position as? MglTextPosition else { return nil }
        let len = (text as NSString).length
        switch direction {
        case .up, .left:
            return MglTextRange(nsRange: NSRange(location: 0, length: p.offset))
        case .down, .right:
            return MglTextRange(nsRange: NSRange(location: p.offset, length: max(0, len - p.offset)))
        @unknown default:
            return MglTextRange(nsRange: NSRange(location: p.offset, length: 0))
        }
    }

    public func baseWritingDirection(for position: UITextPosition, in direction: UITextStorageDirection) -> NSWritingDirection {
        .leftToRight
    }

    public func setBaseWritingDirection(_ writingDirection: NSWritingDirection, for range: UITextRange) {}

    // MARK: - UITextInput Geometry (TB-LR Native Coordinates)

    public func firstRect(for range: UITextRange) -> CGRect {
        guard let r = range as? MglTextRange else { return .zero }
        let s = ensureSession()
        if r.nsRange.length == 0 {
            return s.caretRect(utf16Offset: r.nsRange.location)
        }
        let rects = s.selectionBoxes(utf16Range: r.nsRange)
        return rects.first ?? s.caretRect(utf16Offset: r.nsRange.location)
    }

    public func caretRect(for position: UITextPosition) -> CGRect {
        guard let p = position as? MglTextPosition else { return .zero }
        return ensureSession().caretRect(utf16Offset: p.offset)
    }

    public func selectionRects(for range: UITextRange) -> [UITextSelectionRect] {
        guard let r = range as? MglTextRange, r.nsRange.length > 0 else { return [] }
        let rects = ensureSession().selectionBoxes(utf16Range: r.nsRange)
        return rects.enumerated().map { idx, rect in
            MglSelectionRect(
                rect: rect,
                containsStart: idx == 0,
                containsEnd: idx == rects.count - 1
            )
        }
    }

    public func closestPosition(to point: CGPoint) -> UITextPosition? {
        let offset = ensureSession().hitTest(point: point).utf16Offset
        return MglTextPosition(offset: offset)
    }

    public func closestPosition(to point: CGPoint, within range: UITextRange) -> UITextPosition? {
        guard let r = range as? MglTextRange else { return closestPosition(to: point) }
        let raw = ensureSession().hitTest(point: point).utf16Offset
        let clamped = max(r.nsRange.location, min(raw, r.nsRange.location + r.nsRange.length))
        return MglTextPosition(offset: clamped)
    }

    public func characterRange(at point: CGPoint) -> UITextRange? {
        let s = ensureSession()
        let start = s.hitTest(point: point).utf16Offset
        let end = s.mapper.nextCodePointOffset(start)
        return MglTextRange(nsRange: NSRange(location: start, length: max(0, end - start)))
    }

    // MARK: - Clipboard & Edit Menu

    open override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        if action == #selector(copy(_:)) {
            return selectedUtf16Range.length > 0
        }
        if action == #selector(cut(_:)) {
            return isEditable && selectedUtf16Range.length > 0
        }
        if action == #selector(paste(_:)) {
            return isEditable && UIPasteboard.general.hasStrings
        }
        if action == #selector(selectAll(_:)) {
            return !text.isEmpty && selectedUtf16Range.length < (text as NSString).length
        }
        return super.canPerformAction(action, withSender: sender)
    }

    open override func copy(_ sender: Any?) {
        guard selectedUtf16Range.length > 0 else { return }
        UIPasteboard.general.string = (text as NSString).substring(with: selectedUtf16Range)
    }

    open override func cut(_ sender: Any?) {
        guard isEditable, selectedUtf16Range.length > 0 else { return }
        copy(sender)
        insertText("")
    }

    open override func paste(_ sender: Any?) {
        guard isEditable, let str = UIPasteboard.general.string, !str.isEmpty else { return }
        insertText(str)
    }

    open override func selectAll(_ sender: Any?) {
        selectedUtf16Range = NSRange(location: 0, length: (text as NSString).length)
    }

    // MARK: - Hardware Keyboard TB-LR Arrow Navigation

    open override var keyCommands: [UIKeyCommand]? {
        [
            UIKeyCommand(input: UIKeyCommand.inputUpArrow, modifierFlags: [], action: #selector(moveCaretUp)),
            UIKeyCommand(input: UIKeyCommand.inputDownArrow, modifierFlags: [], action: #selector(moveCaretDown)),
            UIKeyCommand(input: UIKeyCommand.inputLeftArrow, modifierFlags: [], action: #selector(moveCaretLeftColumn)),
            UIKeyCommand(input: UIKeyCommand.inputRightArrow, modifierFlags: [], action: #selector(moveCaretRightColumn)),
        ]
    }

    @objc private func moveCaretUp() {
        let s = ensureSession()
        let next = s.mapper.previousCodePointOffset(selectedUtf16Range.location)
        selectedUtf16Range = NSRange(location: next, length: 0)
    }

    @objc private func moveCaretDown() {
        let s = ensureSession()
        let next = s.mapper.nextCodePointOffset(selectedUtf16Range.location + selectedUtf16Range.length)
        selectedUtf16Range = NSRange(location: next, length: 0)
    }

    @objc private func moveCaretLeftColumn() {
        guard let pos = position(from: MglTextPosition(offset: selectedUtf16Range.location), in: .left, offset: 1) as? MglTextPosition else { return }
        selectedUtf16Range = NSRange(location: pos.offset, length: 0)
    }

    @objc private func moveCaretRightColumn() {
        guard let pos = position(from: MglTextPosition(offset: selectedUtf16Range.location), in: .right, offset: 1) as? MglTextPosition else { return }
        selectedUtf16Range = NSRange(location: pos.offset, length: 0)
    }

    // MARK: - Gestures & Edit Menu Presentation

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

    private func setupEditMenuInteraction() {
        if #available(iOS 16.0, *) {
            let interaction = UIEditMenuInteraction(delegate: nil)
            addInteraction(interaction)
            editMenuInteractionStorage = interaction
        }
    }

    private func presentEditMenu(at point: CGPoint) {
        if #available(iOS 16.0, *), let interaction = editMenuInteractionStorage as? UIEditMenuInteraction {
            let config = UIEditMenuConfiguration(identifier: nil, sourcePoint: point)
            interaction.presentEditMenu(with: config)
        }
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
        _ = becomeFirstResponder()
        let pt = gesture.location(in: self)
        let s = ensureSession()
        let offset = isInTextContent(pt, session: s)
            ? s.hitTest(point: pt).utf16Offset
            : (text as NSString).length
        selectedUtf16Range = NSRange(location: offset, length: 0)
    }

    @objc private func handleDoubleTap(_ gesture: UITapGestureRecognizer) {
        _ = becomeFirstResponder()
        let pt = gesture.location(in: self)
        let s = ensureSession()
        guard isInTextContent(pt, session: s) else { return }
        let pos = s.hitTest(point: pt).utf16Offset
        selectedUtf16Range = s.wordBoundary(at: pos)
        presentEditMenu(at: pt)
    }

    @objc private func handleLongPress(_ gesture: UILongPressGestureRecognizer) {
        guard gesture.state == .began else { return }
        _ = becomeFirstResponder()
        let pt = gesture.location(in: self)
        let s = ensureSession()
        if isInTextContent(pt, session: s) {
            let pos = s.hitTest(point: pt).utf16Offset
            selectedUtf16Range = s.wordBoundary(at: pos)
        } else {
            // Blank area long-press places caret at end without forcing a character selection.
            selectedUtf16Range = NSRange(location: (text as NSString).length, length: 0)
        }
        presentEditMenu(at: pt)
    }

    // MARK: - Layout & Drawing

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
            defaultStyle: style,
            state: MglCoreGraphicsRenderer.PaintState(
                selectionRange: selectedUtf16Range,
                markedRange: composingUtf16Range,
                diagnostics: diagnostics,
                showCaret: isEditable && isFirstResponder
            )
        )
    }
}
#endif
