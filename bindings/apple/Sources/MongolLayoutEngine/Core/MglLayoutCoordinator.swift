import CMglFfi
import CoreGraphics
import CoreText
import Foundation

public enum MglRunOrientation: UInt8, Sendable, Equatable {
    case rotated = 0
    case upright = 1
    case tateChuYoko = 2
}

public enum MglRunKind: UInt8, Sendable, Equatable {
    case glyphs = 0
    case fallback = 1
    case inlineObject = 2
    case ellipsis = 3
}

public enum MglVerticalTextAlign: UInt8, Sendable, Equatable {
    case start = 0
    case center = 1
    case end = 2
    case justify = 3
}

public struct MglPageSlice: Sendable, Equatable {
    public let pageIndex: Int
    public let byteStart: Int
    public let byteEnd: Int
    public let lineCount: Int
    public let width: CGFloat
    public let height: CGFloat
}

public struct MglTextStyle: @unchecked Sendable, Equatable {
    public var fontFamily: String?
    public var fontSize: CGFloat
    public var weight: UInt16
    public var italic: Bool
    public var lineHeightFactor: CGFloat
    public var color: CGColor
    public var backgroundColor: CGColor?
    public var underline: Bool
    public var strikethrough: Bool
    public var decorationColor: CGColor?
    public var decorationThickness: CGFloat
    public var language: String?
    public var tateChuYoko: Bool

    public init(
        fontFamily: String? = nil,
        fontSize: CGFloat = 20,
        weight: UInt16 = 400,
        italic: Bool = false,
        lineHeightFactor: CGFloat = 1.2,
        color: CGColor = CGColor(red: 0.07, green: 0.09, blue: 0.15, alpha: 1.0),
        backgroundColor: CGColor? = nil,
        underline: Bool = false,
        strikethrough: Bool = false,
        decorationColor: CGColor? = nil,
        decorationThickness: CGFloat = 1.25,
        language: String? = nil,
        tateChuYoko: Bool = false
    ) {
        self.fontFamily = fontFamily
        self.fontSize = fontSize
        self.weight = weight
        self.italic = italic
        self.lineHeightFactor = lineHeightFactor
        self.color = color
        self.backgroundColor = backgroundColor
        self.underline = underline
        self.strikethrough = strikethrough
        self.decorationColor = decorationColor
        self.decorationThickness = decorationThickness
        self.language = language
        self.tateChuYoko = tateChuYoko
    }
}

public struct MglLayoutConfig: Sendable, Equatable {
    public var maxWidth: CGFloat
    public var maxLines: Int
    public var ellipsis: String?
    public var textAlign: MglVerticalTextAlign
    public var columnSpacing: CGFloat
    public var paragraphSpacing: CGFloat
    public var letterSpacing: CGFloat
    public var wordSpacing: CGFloat
    public var firstLineIndent: CGFloat
    public var hangingIndent: CGFloat
    public var tabSize: CGFloat
    public var autoTateChuYokoDigits: UInt8
    public var caretThickness: CGFloat

    public init(
        maxWidth: CGFloat = .infinity,
        maxLines: Int = 0,
        ellipsis: String? = nil,
        textAlign: MglVerticalTextAlign = .start,
        columnSpacing: CGFloat = 0,
        paragraphSpacing: CGFloat = 0,
        letterSpacing: CGFloat = 0,
        wordSpacing: CGFloat = 0,
        firstLineIndent: CGFloat = 0,
        hangingIndent: CGFloat = 0,
        tabSize: CGFloat = 0,
        autoTateChuYokoDigits: UInt8 = 0,
        caretThickness: CGFloat = 2.0
    ) {
        self.maxWidth = maxWidth
        self.maxLines = maxLines
        self.ellipsis = ellipsis
        self.textAlign = textAlign
        self.columnSpacing = columnSpacing
        self.paragraphSpacing = paragraphSpacing
        self.letterSpacing = letterSpacing
        self.wordSpacing = wordSpacing
        self.firstLineIndent = firstLineIndent
        self.hangingIndent = hangingIndent
        self.tabSize = tabSize
        self.autoTateChuYokoDigits = autoTateChuYokoDigits
        self.caretThickness = caretThickness
    }
}

public struct MglTextSpan: Sendable, Equatable {
    public var text: String
    public var style: MglTextStyle

    public init(text: String, style: MglTextStyle = MglTextStyle()) {
        self.text = text
        self.style = style
    }
}

public struct MglLayoutGlyph: Sendable, Equatable {
    public let glyphId: UInt32
    public let clusterStart: Int
    public let clusterEnd: Int
    public let x: CGFloat
    public let y: CGFloat
    public let advance: CGFloat
    public let xOffset: CGFloat
    public let yOffset: CGFloat
}

public final class MglMeasuredFallback: @unchecked Sendable {
    public let ctLine: CTLine
    public let ascent: CGFloat
    public let descent: CGFloat
    public let width: CGFloat
    public let height: CGFloat

    init(ctLine: CTLine, ascent: CGFloat, descent: CGFloat, width: CGFloat, height: CGFloat) {
        self.ctLine = ctLine
        self.ascent = ascent
        self.descent = descent
        self.width = width
        self.height = height
    }
}

public struct MglLayoutRun: @unchecked Sendable {
    public let byteStart: Int
    public let byteEnd: Int
    public let spanIndex: Int
    public let x: CGFloat
    public let y: CGFloat
    public let width: CGFloat
    public let height: CGFloat
    public let kind: MglRunKind
    public let orientation: MglRunOrientation
    public let refId: UInt32
    public let weight: UInt16
    public let fontSize: CGFloat
    public let centralSpineEm: CGFloat
    public let glyphs: [MglLayoutGlyph]
    public let fallback: MglMeasuredFallback?
}

public struct MglLayoutLine: @unchecked Sendable {
    public let lineIndex: Int
    public let byteStart: Int
    public let byteEnd: Int
    public let rangeWithBreakEnd: Int
    public let x: CGFloat
    public let width: CGFloat
    public let height: CGFloat
    public let centerBaselineX: CGFloat
    public let runs: [MglLayoutRun]
}

public struct MglEllipsisVisual: @unchecked Sendable {
    public let text: String
    public let fontId: UInt32
    public let centralSpineEm: CGFloat
    public let glyphs: [MglLayoutGlyph]
    public let fallback: MglMeasuredFallback?
}

public struct MglLayoutResult: @unchecked Sendable {
    public let width: CGFloat
    public let height: CGFloat
    public let didExceedMaxLines: Bool
    public let consumedByteEnd: Int
    public let lines: [MglLayoutLine]
    public let spanStyles: [MglTextStyle]
    public let ellipsisVisual: MglEllipsisVisual?
}

public struct MglHitTestPosition: Sendable, Equatable {
    public let utf16Offset: Int
    public let lineIndex: Int
    public let isUpstream: Bool
}

/// Retains a laid-out Rust `MglLayoutHandle` alongside its materialized result and UTF-8/UTF-16 mapper.
public final class MglLayoutSession: @unchecked Sendable {
    public let result: MglLayoutResult
    public let mapper: MglUtf8Utf16Mapper
    private var handle: OpaquePointer?
    private let lock = NSLock()

    internal init(result: MglLayoutResult, mapper: MglUtf8Utf16Mapper, handle: OpaquePointer) {
        self.result = result
        self.mapper = mapper
        self.handle = handle
    }

    deinit {
        if let h = handle {
            mgl_layout_free(h)
        }
    }

    public func hitTest(point: CGPoint) -> MglHitTestPosition {
        lock.lock()
        defer { lock.unlock() }
        guard let h = handle else {
            return MglHitTestPosition(utf16Offset: 0, lineIndex: 0, isUpstream: false)
        }
        let res = mgl_layout_hit_test(h, Float(point.x), Float(point.y))
        return MglHitTestPosition(
            utf16Offset: mapper.utf8ToUtf16(Int(res.byte_offset)),
            lineIndex: Int(res.line_index),
            isUpstream: res.affinity == 0
        )
    }

    public func caretRect(utf16Offset: Int) -> CGRect {
        lock.lock()
        defer { lock.unlock() }
        guard let h = handle else { return .zero }
        let u8 = UInt32(mapper.utf16ToUtf8(utf16Offset))
        let r = mgl_layout_caret_rect(h, u8)
        return CGRect(x: CGFloat(r.x), y: CGFloat(r.y), width: CGFloat(r.width), height: CGFloat(r.height))
    }

    public func selectionBoxes(utf16Range: NSRange) -> [CGRect] {
        guard utf16Range.length > 0 else { return [] }
        lock.lock()
        defer { lock.unlock() }
        guard let h = handle else { return [] }
        let lo = UInt32(mapper.utf16ToUtf8(utf16Range.location))
        let hi = UInt32(mapper.utf16ToUtf8(utf16Range.location + utf16Range.length))
        guard lo != hi, let listHandle = mgl_layout_selection_boxes(h, lo, hi) else {
            return []
        }
        defer { mgl_rect_list_free(listHandle) }
        let count = Int(mgl_rect_list_len(listHandle))
        guard count > 0, let ptr = mgl_rect_list_ptr(listHandle) else { return [] }
        let buf = UnsafeBufferPointer(start: ptr, count: count)
        return buf.map { r in
            CGRect(x: CGFloat(r.x), y: CGFloat(r.y), width: CGFloat(r.width), height: CGFloat(r.height))
        }
    }

    public func wordBoundary(at utf16Offset: Int) -> NSRange {
        lock.lock()
        defer { lock.unlock() }
        guard let h = handle else { return NSRange(location: 0, length: 0) }
        let u8 = UInt32(mapper.utf16ToUtf8(utf16Offset))
        let range = mgl_layout_word_boundary(h, u8)
        let start = mapper.utf8ToUtf16(Int(range.start))
        let end = mapper.utf8ToUtf16(Int(range.end))
        return NSRange(location: start, length: max(0, end - start))
    }

    public func moveCaretVertically(utf16Offset: Int, delta: Int) -> Int {
        mapper.moveClusterStep(utf16Offset, delta: delta)
    }

    public func moveCaretHorizontally(utf16Offset: Int, columnDelta: Int) -> Int {
        guard !result.lines.isEmpty, columnDelta != 0 else {
            return mapper.clampUtf16Boundary(utf16Offset)
        }
        let caret = caretRect(utf16Offset: utf16Offset)
        var curLine = 0
        var bestDx = CGFloat.infinity
        for (i, line) in result.lines.enumerated() {
            let d = abs(caret.minX - line.x)
            if d < bestDx {
                bestDx = d
                curLine = i
            }
        }
        let targetIdx = max(0, min(result.lines.count - 1, curLine + columnDelta))
        if targetIdx == curLine {
            let line = result.lines[curLine]
            return mapper.utf8ToUtf16(columnDelta < 0 ? line.byteStart : line.byteEnd)
        }
        let targetLine = result.lines[targetIdx]
        return hitTest(point: CGPoint(x: targetLine.centerBaselineX, y: caret.minY + 0.5)).utf16Offset
    }
}

/// Two-phase TB-LR vertical layout coordinator bridging Rust `mgl_ffi` and Apple CoreText.
public enum MglLayoutCoordinator {
    public static func createSession(
        text: String,
        style: MglTextStyle = MglTextStyle(),
        maxHeight: CGFloat,
        maxWidth: CGFloat = .infinity,
        maxLines: Int = 0,
        ellipsis: String? = nil,
        textAlign: MglVerticalTextAlign = .start,
        columnSpacing: CGFloat = 0,
        paragraphSpacing: CGFloat = 0,
        letterSpacing: CGFloat = 0,
        wordSpacing: CGFloat = 0,
        firstLineIndent: CGFloat = 0,
        hangingIndent: CGFloat = 0,
        tabSize: CGFloat = 0,
        autoTateChuYokoDigits: UInt8 = 0,
        caretThickness: CGFloat = 2.0
    ) -> MglLayoutSession {
        createSession(
            spans: [MglTextSpan(text: text, style: style)],
            defaultStyle: style,
            maxHeight: maxHeight,
            maxWidth: maxWidth,
            maxLines: maxLines,
            ellipsis: ellipsis,
            textAlign: textAlign,
            columnSpacing: columnSpacing,
            paragraphSpacing: paragraphSpacing,
            letterSpacing: letterSpacing,
            wordSpacing: wordSpacing,
            firstLineIndent: firstLineIndent,
            hangingIndent: hangingIndent,
            tabSize: tabSize,
            autoTateChuYokoDigits: autoTateChuYokoDigits,
            caretThickness: caretThickness
        )
    }

    public static func createSession(
        spans: [MglTextSpan],
        defaultStyle: MglTextStyle = MglTextStyle(),
        maxHeight: CGFloat,
        maxWidth: CGFloat = .infinity,
        maxLines: Int = 0,
        ellipsis: String? = nil,
        textAlign: MglVerticalTextAlign = .start,
        columnSpacing: CGFloat = 0,
        paragraphSpacing: CGFloat = 0,
        letterSpacing: CGFloat = 0,
        wordSpacing: CGFloat = 0,
        firstLineIndent: CGFloat = 0,
        hangingIndent: CGFloat = 0,
        tabSize: CGFloat = 0,
        autoTateChuYokoDigits: UInt8 = 0,
        caretThickness: CGFloat = 2.0
    ) -> MglLayoutSession {
        MglFontRegistry.shared.markNativeInvoked()

        var fullText = ""
        var utf8Bytes: [UInt8] = []
        var flatRanges: [(start: Int, end: Int, style: MglTextStyle)] = []
        for span in spans {
            let start = utf8Bytes.count
            let bytes = Array(span.text.utf8)
            fullText.append(span.text)
            utf8Bytes.append(contentsOf: bytes)
            let end = utf8Bytes.count
            flatRanges.append((start, end, span.style))
        }

        let mapper = MglUtf8Utf16Mapper(text: fullText)
        let familyBuffers: [[UInt8]] = flatRanges.map { item in
            if let fam = item.style.fontFamily, !fam.isEmpty {
                return Array(fam.utf8)
            }
            return []
        }

        // Build MglSpanInput array while keeping family & language UTF-8 pointers alive.
        var spanInputs: [MglSpanInput] = []
        var ownedPointers: [UnsafeMutablePointer<UInt8>?] = []
        defer {
            for ptr in ownedPointers {
                ptr?.deallocate()
            }
        }

        for (i, item) in flatRanges.enumerated() {
            let famBytes = familyBuffers[i]
            let famPtr: UnsafeMutablePointer<UInt8>?
            if !famBytes.isEmpty {
                let alloc = UnsafeMutablePointer<UInt8>.allocate(capacity: famBytes.count)
                alloc.initialize(from: famBytes, count: famBytes.count)
                famPtr = alloc
            } else {
                famPtr = nil
            }
            ownedPointers.append(famPtr)

            let langBytes = item.style.language.map { Array($0.utf8) } ?? []
            let langPtr: UnsafeMutablePointer<UInt8>?
            if !langBytes.isEmpty {
                let alloc = UnsafeMutablePointer<UInt8>.allocate(capacity: langBytes.count)
                alloc.initialize(from: langBytes, count: langBytes.count)
                langPtr = alloc
            } else {
                langPtr = nil
            }
            ownedPointers.append(langPtr)

            spanInputs.append(
                MglSpanInput(
                    byte_start: UInt32(item.start),
                    byte_end: UInt32(item.end),
                    font_family_utf8: famPtr,
                    font_family_len: UInt(famBytes.count),
                    font_id: 0,
                    weight: item.style.weight,
                    italic: item.style.italic,
                    font_size: Float(item.style.fontSize),
                    line_height_factor: Float(item.style.lineHeightFactor),
                    inline_object_id: 0,
                    inline_width: 0,
                    inline_height: 0,
                    language_utf8: langPtr,
                    language_len: UInt(langBytes.count),
                    tate_chu_yoko: item.style.tateChuYoko,
                    encoding: 0,
                    encoding_mode: 0
                )
            )
        }

        // Stage A: segment + shape in Rust.
        let shapedHandle: OpaquePointer? = utf8Bytes.withUnsafeBufferPointer { textBuf in
            spanInputs.withUnsafeBufferPointer { spanBuf in
                mgl_itemize_and_shape_v2(
                    textBuf.baseAddress,
                    UInt(textBuf.count),
                    spanBuf.baseAddress,
                    UInt(spanBuf.count),
                    autoTateChuYokoDigits
                )
            }
        }
        guard let shaped = shapedHandle else {
            fatalError("mgl_itemize_and_shape_v2 returned null")
        }
        defer { mgl_shaped_free(shaped) }

        // Stage B prep: measure all FallbackRuns via CoreText CTLine (stripping Mongolian families).
        let fbCount = Int(mgl_shaped_fallback_count(shaped))
        var extMetrics: [MglExternalMetricC] = []
        var measuredById: [UInt32: MglMeasuredFallback] = [:]

        if fbCount > 0, let fbPtr = mgl_shaped_fallbacks_ptr(shaped) {
            let fbBuf = UnsafeBufferPointer(start: fbPtr, count: fbCount)
            extMetrics.reserveCapacity(fbCount)
            for fb in fbBuf {
                let s = Int(fb.byte_start)
                let e = Int(fb.byte_end)
                let slice = String(decoding: utf8Bytes[s..<e], as: UTF8.self)
                let spanStyle = Int(fb.span_index) < flatRanges.count
                    ? flatRanges[Int(fb.span_index)].style
                    : defaultStyle

                let measured = measureFallback(text: slice, style: spanStyle, fontSize: CGFloat(fb.font_size))
                measuredById[fb.id] = measured

                let isUprightOrTcy = fb.orientation == 1 || fb.orientation == 2
                extMetrics.append(
                    MglExternalMetricC(
                        fallback_id: fb.id,
                        width: Float(isUprightOrTcy ? measured.width : measured.height),
                        height: Float(isUprightOrTcy ? measured.height : measured.width)
                    )
                )
            }
        }

        // Stage B (v2): compute final TB-LR lines in Rust.
        let maxH = maxHeight.isFinite ? Float(maxHeight) : Float.infinity
        let maxW = maxWidth.isFinite ? Float(maxWidth) : Float.infinity
        let ellipsisBytes = ellipsis.map { Array($0.utf8) } ?? []
        let layoutHandle: OpaquePointer? = extMetrics.withUnsafeBufferPointer { extBuf in
            ellipsisBytes.withUnsafeBufferPointer { ellBuf in
                var cfg = MglLayoutConfigC(
                    max_height: maxH,
                    max_width: maxW,
                    max_lines: UInt32(max(0, maxLines)),
                    ellipsis_utf8: ellBuf.isEmpty ? nil : ellBuf.baseAddress,
                    ellipsis_len: UInt(ellBuf.count),
                    text_align: textAlign.rawValue,
                    column_spacing: Float(max(0, columnSpacing)),
                    paragraph_spacing: Float(max(0, paragraphSpacing)),
                    letter_spacing: Float(letterSpacing),
                    word_spacing: Float(wordSpacing),
                    first_line_indent: Float(max(0, firstLineIndent)),
                    hanging_indent: Float(max(0, hangingIndent)),
                    tab_size: Float(max(0, tabSize)),
                    default_font_size: Float(defaultStyle.fontSize),
                    default_line_height_factor: Float(defaultStyle.lineHeightFactor),
                    caret_thickness: Float(caretThickness)
                )
                return mgl_layout_lines_v2(
                    shaped,
                    extBuf.baseAddress,
                    UInt(extBuf.count),
                    &cfg
                )
            }
        }
        guard let layoutPtr = layoutHandle else {
            fatalError("mgl_layout_lines_v2 returned null")
        }

        let view = mgl_layout_view(layoutPtr)
        let lines = materializeLines(view: view, fallbacks: measuredById)
        let styles = flatRanges.isEmpty ? [defaultStyle] : flatRanges.map(\.style)
        let hasEllipsisRun = lines.contains { line in line.runs.contains { $0.kind == .ellipsis } }
        let ellipsisVisual: MglEllipsisVisual? = if hasEllipsisRun, let ell = ellipsis, !ell.isEmpty {
            buildEllipsisVisual(text: ell, style: defaultStyle)
        } else {
            nil
        }
        let result = MglLayoutResult(
            width: CGFloat(view.width),
            height: CGFloat(view.height),
            didExceedMaxLines: view.did_exceed_max_lines,
            consumedByteEnd: Int(view.consumed_byte_end),
            lines: lines,
            spanStyles: styles,
            ellipsisVisual: ellipsisVisual
        )
        return MglLayoutSession(result: result, mapper: mapper, handle: layoutPtr)
    }

    public static func createSession(
        text: String,
        style: MglTextStyle = MglTextStyle(),
        maxHeight: CGFloat,
        config: MglLayoutConfig
    ) -> MglLayoutSession {
        createSession(
            text: text,
            style: style,
            maxHeight: maxHeight,
            maxWidth: config.maxWidth,
            maxLines: config.maxLines,
            ellipsis: config.ellipsis,
            textAlign: config.textAlign,
            columnSpacing: config.columnSpacing,
            paragraphSpacing: config.paragraphSpacing,
            letterSpacing: config.letterSpacing,
            wordSpacing: config.wordSpacing,
            firstLineIndent: config.firstLineIndent,
            hangingIndent: config.hangingIndent,
            tabSize: config.tabSize,
            autoTateChuYokoDigits: config.autoTateChuYokoDigits,
            caretThickness: config.caretThickness
        )
    }

    /// Lightweight pure size measurement via `mgl_measure_size` without materializing glyph buffers.
    public static func measureSize(
        text: String,
        style: MglTextStyle = MglTextStyle(),
        maxHeight: CGFloat,
        maxWidth: CGFloat = .infinity,
        maxLines: Int = 0,
        columnSpacing: CGFloat = 0,
        paragraphSpacing: CGFloat = 0,
        letterSpacing: CGFloat = 0,
        wordSpacing: CGFloat = 0
    ) -> CGSize {
        MglFontRegistry.shared.markNativeInvoked()
        let utf8Bytes = Array(text.utf8)
        let famBytes = style.fontFamily.map { Array($0.utf8) } ?? []

        let shapedHandle: OpaquePointer? = utf8Bytes.withUnsafeBufferPointer { textBuf in
            famBytes.withUnsafeBufferPointer { famBuf in
                var span = MglSpanInput(
                    byte_start: 0,
                    byte_end: UInt32(utf8Bytes.count),
                    font_family_utf8: famBuf.isEmpty ? nil : famBuf.baseAddress,
                    font_family_len: UInt(famBuf.count),
                    font_id: 0,
                    weight: style.weight,
                    italic: style.italic,
                    font_size: Float(style.fontSize),
                    line_height_factor: Float(style.lineHeightFactor),
                    inline_object_id: 0,
                    inline_width: 0,
                    inline_height: 0,
                    language_utf8: nil,
                    language_len: 0,
                    tate_chu_yoko: style.tateChuYoko,
                    encoding: 0,
                    encoding_mode: 0
                )
                return mgl_itemize_and_shape(textBuf.baseAddress, UInt(textBuf.count), &span, 1)
            }
        }
        guard let shaped = shapedHandle else { return .zero }
        defer { mgl_shaped_free(shaped) }

        let fbCount = Int(mgl_shaped_fallback_count(shaped))
        var extMetrics: [MglExternalMetricC] = []
        if fbCount > 0, let fbPtr = mgl_shaped_fallbacks_ptr(shaped) {
            let fbBuf = UnsafeBufferPointer(start: fbPtr, count: fbCount)
            extMetrics.reserveCapacity(fbCount)
            for fb in fbBuf {
                let slice = String(decoding: utf8Bytes[Int(fb.byte_start)..<Int(fb.byte_end)], as: UTF8.self)
                let measured = measureFallback(text: slice, style: style, fontSize: CGFloat(fb.font_size))
                let isUpright = fb.orientation == 1
                extMetrics.append(
                    MglExternalMetricC(
                        fallback_id: fb.id,
                        width: Float(isUpright ? measured.width : measured.height),
                        height: Float(isUpright ? measured.height : measured.width)
                    )
                )
            }
        }

        let sz: MglSizeC = extMetrics.withUnsafeBufferPointer { extBuf in
            var cfg = MglLayoutConfigC(
                max_height: maxHeight.isFinite ? Float(maxHeight) : Float.infinity,
                max_width: maxWidth.isFinite ? Float(maxWidth) : Float.infinity,
                max_lines: UInt32(max(0, maxLines)),
                ellipsis_utf8: nil,
                ellipsis_len: 0,
                text_align: MglVerticalTextAlign.start.rawValue,
                column_spacing: Float(max(0, columnSpacing)),
                paragraph_spacing: Float(max(0, paragraphSpacing)),
                letter_spacing: Float(letterSpacing),
                word_spacing: Float(wordSpacing),
                first_line_indent: 0,
                hanging_indent: 0,
                tab_size: 0,
                default_font_size: Float(style.fontSize),
                default_line_height_factor: Float(style.lineHeightFactor),
                caret_thickness: 2.0
            )
            return mgl_measure_size(shaped, extBuf.baseAddress, UInt(extBuf.count), &cfg)
        }
        return CGSize(width: CGFloat(sz.width), height: CGFloat(sz.height))
    }

    /// Fast single-column measurement helper for IME candidate panels (`maxLines = 1`).
    public static func measureSingleColumn(
        text: String,
        style: MglTextStyle = MglTextStyle(),
        maxHeight: CGFloat,
        columnSpacing: CGFloat = 0,
        paragraphSpacing: CGFloat = 0
    ) -> CGSize {
        measureSize(
            text: text,
            style: style,
            maxHeight: maxHeight,
            maxLines: 1,
            columnSpacing: columnSpacing,
            paragraphSpacing: paragraphSpacing
        )
    }

    private static func buildEllipsisVisual(text: String, style: MglTextStyle) -> MglEllipsisVisual {
        let ellSession = createSession(text: text, style: style, maxHeight: .infinity)
        if let firstGlyphRun = ellSession.result.lines.first?.runs.first(where: { $0.kind == .glyphs }),
           !firstGlyphRun.glyphs.isEmpty {
            return MglEllipsisVisual(
                text: text,
                fontId: firstGlyphRun.refId,
                centralSpineEm: firstGlyphRun.centralSpineEm,
                glyphs: firstGlyphRun.glyphs,
                fallback: nil
            )
        }
        let fb = measureFallback(text: text, style: style, fontSize: style.fontSize)
        return MglEllipsisVisual(
            text: text,
            fontId: 0,
            centralSpineEm: 0.40,
            glyphs: [],
            fallback: fb
        )
    }

    /// Lightweight e-book chapter pagination returning contiguous UTF-8 byte page slices.
    public static func paginate(
        text: String,
        style: MglTextStyle = MglTextStyle(),
        pageWidth: CGFloat,
        pageHeight: CGFloat,
        columnSpacing: CGFloat = 0,
        paragraphSpacing: CGFloat = 0
    ) -> [MglPageSlice] {
        MglFontRegistry.shared.markNativeInvoked()
        let utf8Bytes = Array(text.utf8)
        let famBytes = style.fontFamily.map { Array($0.utf8) } ?? []

        let shapedHandle: OpaquePointer? = utf8Bytes.withUnsafeBufferPointer { textBuf in
            famBytes.withUnsafeBufferPointer { famBuf in
                var span = MglSpanInput(
                    byte_start: 0,
                    byte_end: UInt32(utf8Bytes.count),
                    font_family_utf8: famBuf.isEmpty ? nil : famBuf.baseAddress,
                    font_family_len: UInt(famBuf.count),
                    font_id: 0,
                    weight: style.weight,
                    italic: style.italic,
                    font_size: Float(style.fontSize),
                    line_height_factor: Float(style.lineHeightFactor),
                    inline_object_id: 0,
                    inline_width: 0,
                    inline_height: 0,
                    language_utf8: nil,
                    language_len: 0,
                    tate_chu_yoko: style.tateChuYoko,
                    encoding: 0,
                    encoding_mode: 0
                )
                return mgl_itemize_and_shape(textBuf.baseAddress, UInt(textBuf.count), &span, 1)
            }
        }
        guard let shaped = shapedHandle else { return [] }
        defer { mgl_shaped_free(shaped) }

        let fbCount = Int(mgl_shaped_fallback_count(shaped))
        var extMetrics: [MglExternalMetricC] = []
        if fbCount > 0, let fbPtr = mgl_shaped_fallbacks_ptr(shaped) {
            let fbBuf = UnsafeBufferPointer(start: fbPtr, count: fbCount)
            extMetrics.reserveCapacity(fbCount)
            for fb in fbBuf {
                let slice = String(decoding: utf8Bytes[Int(fb.byte_start)..<Int(fb.byte_end)], as: UTF8.self)
                let measured = measureFallback(text: slice, style: style, fontSize: CGFloat(fb.font_size))
                let isUpright = fb.orientation == 1
                extMetrics.append(
                    MglExternalMetricC(
                        fallback_id: fb.id,
                        width: Float(isUpright ? measured.width : measured.height),
                        height: Float(isUpright ? measured.height : measured.width)
                    )
                )
            }
        }

        let pageList: OpaquePointer? = extMetrics.withUnsafeBufferPointer { extBuf in
            var cfg = MglLayoutConfigC(
                max_height: Float(pageHeight),
                max_width: Float.infinity,
                max_lines: 0,
                ellipsis_utf8: nil,
                ellipsis_len: 0,
                text_align: MglVerticalTextAlign.start.rawValue,
                column_spacing: Float(max(0, columnSpacing)),
                paragraph_spacing: Float(max(0, paragraphSpacing)),
                letter_spacing: 0,
                word_spacing: 0,
                first_line_indent: 0,
                hanging_indent: 0,
                tab_size: 0,
                default_font_size: Float(style.fontSize),
                default_line_height_factor: Float(style.lineHeightFactor),
                caret_thickness: 2.0
            )
            return mgl_paginate(
                shaped,
                extBuf.baseAddress,
                UInt(extBuf.count),
                Float(pageWidth),
                Float(pageHeight),
                &cfg
            )
        }
        guard let list = pageList else { return [] }
        defer { mgl_page_list_free(list) }

        let count = Int(mgl_page_list_len(list))
        guard count > 0, let ptr = mgl_page_list_ptr(list) else { return [] }
        return UnsafeBufferPointer(start: ptr, count: count).map { p in
            MglPageSlice(
                pageIndex: Int(p.page_index),
                byteStart: Int(p.byte_start),
                byteEnd: Int(p.byte_end),
                lineCount: Int(p.line_count),
                width: CGFloat(p.width),
                height: CGFloat(p.height)
            )
        }
    }

    private static func measureFallback(
        text: String,
        style: MglTextStyle,
        fontSize: CGFloat
    ) -> MglMeasuredFallback {
        // Strip any Rust-registered Mongolian font family so CoreText uses system CJK/Emoji/Latin fallback.
        let ctFont: CTFont
        if let fam = style.fontFamily, !fam.isEmpty, !MglFontRegistry.shared.isRegisteredFamily(fam) {
            ctFont = CTFontCreateWithName(fam as CFString, fontSize, nil)
        } else {
            ctFont = CTFontCreateUIFontForLanguage(.system, fontSize, nil)
                ?? CTFontCreateWithName("HelveticaNeue" as CFString, fontSize, nil)
        }

        let attrs: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): ctFont,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): style.color,
        ]
        let attrStr = NSAttributedString(string: text, attributes: attrs)
        let line = CTLineCreateWithAttributedString(attrStr)

        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        var leading: CGFloat = 0
        let width = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
        let height = max(ascent + descent + leading, fontSize)
        return MglMeasuredFallback(
            ctLine: line,
            ascent: ascent,
            descent: descent,
            width: max(width, 1.0),
            height: height
        )
    }

    private static func materializeLines(
        view: MglLayoutViewC,
        fallbacks: [UInt32: MglMeasuredFallback]
    ) -> [MglLayoutLine] {
        guard view.lines_len > 0, let linesPtr = view.lines else { return [] }
        let linesBuf = UnsafeBufferPointer(start: linesPtr, count: Int(view.lines_len))
        let runsBuf = view.runs != nil ? UnsafeBufferPointer(start: view.runs, count: Int(view.runs_len)) : nil
        let glyphsBuf = view.glyphs != nil ? UnsafeBufferPointer(start: view.glyphs, count: Int(view.glyphs_len)) : nil

        return linesBuf.map { lineC in
            var runs: [MglLayoutRun] = []
            if let runsBuf, lineC.run_count > 0 {
                runs.reserveCapacity(Int(lineC.run_count))
                for ri in 0..<Int(lineC.run_count) {
                    let runC = runsBuf[Int(lineC.run_start) + ri]
                    let kind = MglRunKind(rawValue: runC.kind) ?? .glyphs
                    let ori = MglRunOrientation(rawValue: runC.orientation) ?? .rotated

                    var glyphs: [MglLayoutGlyph] = []
                    if kind == .glyphs, let glyphsBuf, runC.glyph_count > 0 {
                        glyphs.reserveCapacity(Int(runC.glyph_count))
                        for gi in 0..<Int(runC.glyph_count) {
                            let g = glyphsBuf[Int(runC.glyph_start) + gi]
                            glyphs.append(
                                MglLayoutGlyph(
                                    glyphId: g.glyph_id,
                                    clusterStart: Int(g.cluster_start),
                                    clusterEnd: Int(g.cluster_end),
                                    x: CGFloat(g.x),
                                    y: CGFloat(g.y),
                                    advance: CGFloat(g.advance),
                                    xOffset: CGFloat(g.x_offset),
                                    yOffset: CGFloat(g.y_offset)
                                )
                            )
                        }
                    }

                    runs.append(
                        MglLayoutRun(
                            byteStart: Int(runC.byte_start),
                            byteEnd: Int(runC.byte_end),
                            spanIndex: Int(runC.span_index),
                            x: CGFloat(runC.x),
                            y: CGFloat(runC.y),
                            width: CGFloat(runC.width),
                            height: CGFloat(runC.height),
                            kind: kind,
                            orientation: ori,
                            refId: runC.ref_id,
                            weight: runC.weight,
                            fontSize: CGFloat(runC.font_size),
                            centralSpineEm: CGFloat(runC.central_spine_em),
                            glyphs: glyphs,
                            fallback: kind == .fallback ? fallbacks[runC.ref_id] : nil
                        )
                    )
                }
            }

            return MglLayoutLine(
                lineIndex: Int(lineC.line_index),
                byteStart: Int(lineC.byte_start),
                byteEnd: Int(lineC.byte_end),
                rangeWithBreakEnd: Int(lineC.range_with_break_end),
                x: CGFloat(lineC.x),
                width: CGFloat(lineC.width),
                height: CGFloat(lineC.height),
                centerBaselineX: CGFloat(lineC.center_baseline_x),
                runs: runs
            )
        }
    }
}
