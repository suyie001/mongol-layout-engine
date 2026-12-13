import CoreGraphics
import Foundation
import XCTest
@testable import MongolLayoutEngine

final class MongolLayoutEngineTests: XCTestCase {
    private static var fontURL: URL {
        // Locate shared repo fixture: <repo>/assets/fonts/NotoSansMongolian-Regular.ttf
        let thisFile = URL(fileURLWithPath: #filePath)
        return thisFile
            .deletingLastPathComponent() // MongolLayoutEngineTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // apple
            .deletingLastPathComponent() // bindings
            .deletingLastPathComponent() // repo root
            .appendingPathComponent("assets/fonts/NotoSansMongolian-Regular.ttf")
    }

    func test01WritingModeResolutionAndMapperWithoutNativeCall() {
        XCTAssertEqual(mglResolveWritingMode(text: "Hello 中文 2026", mode: .auto), .horizontalTb)
        XCTAssertEqual(mglResolveWritingMode(text: "  \"ᠮᠣᠩᠭᠣᠯ 中文", mode: .auto), .verticalLr)
        XCTAssertEqual(mglResolveWritingMode(text: "ᠮᠣᠩᠭᠣᠯ", mode: .horizontalTb), .horizontalTb)

        let sample = "ᠮᠣᠩ\u{202F}ᠤᠨ 𠮷𰻞 👨‍👩‍👧‍👦 🎯"
        let mapper = MglUtf8Utf16Mapper(text: sample)
        XCTAssertEqual(mapper.utf8Length, sample.utf8.count)
        XCTAssertEqual(mapper.utf16ToUtf8(mapper.utf16Length), sample.utf8.count)
        XCTAssertEqual(mapper.utf8ToUtf16(sample.utf8.count), mapper.utf16Length)

        let familyRange = (sample as NSString).range(of: "👨‍👩‍👧‍👦")
        XCTAssertEqual(mapper.moveClusterStep(familyRange.location, delta: 1), NSMaxRange(familyRange))
        XCTAssertEqual(mapper.moveClusterStep(NSMaxRange(familyRange), delta: -1), familyRange.location)
    }

    func test02FontRegistryAndGlyphPathCache() throws {
        MglFontRegistry.shared.clearAll()
        XCTAssertEqual(MglFontRegistry.engineVersion(), "0.2.0")
        XCTAssertTrue(MglFontRegistry.shared.hasInvokedNative)

        let fontId = try MglFontRegistry.shared.registerFile(
            family: "NotoSansMongolian",
            url: Self.fontURL,
            isDefault: true
        )
        XCTAssertGreaterThan(fontId, 0)
        XCTAssertGreaterThan(MglFontRegistry.shared.glyphCount(for: fontId), 1500)
        XCTAssertTrue(MglFontRegistry.shared.isRegisteredFamily("NotoSansMongolian"))
        XCTAssertFalse(MglFontRegistry.shared.isRegisteredFamily("PingFangSC"))

        let session = MglLayoutCoordinator.createSession(
            text: "ᠮᠣᠩᠭᠣᠯ ᠪᠢᠴᠢᠭ",
            style: MglTextStyle(fontFamily: "NotoSansMongolian", fontSize: 22),
            maxHeight: 300
        )
        XCTAssertEqual(session.result.lines.count, 1)

        var extractedPaths = 0
        for run in session.result.lines[0].runs where run.kind == .glyphs {
            for g in run.glyphs {
                XCTAssertNotEqual(g.glyphId, 0)
                if let path = MglGlyphPathCache.shared.path(fontId: run.refId, glyphId: g.glyphId) {
                    XCTAssertFalse(path.isEmpty)
                    extractedPaths += 1
                }
            }
        }
        XCTAssertGreaterThan(extractedPaths, 5)

        XCTAssertEqual(MglFontRegistry.shared.unregisterFamily("NotoSansMongolian"), 1)
        XCTAssertEqual(MglFontRegistry.shared.fontCount, 0)
    }

    func test03TwoPhaseLayoutMixedScriptNNBSPAndCoreGraphicsPaint() throws {
        MglFontRegistry.shared.clearAll()
        try MglFontRegistry.shared.registerFile(
            family: "NotoSansMongolian",
            url: Self.fontURL,
            isDefault: true
        )

        let text = "ᠮᠣᠩᠭᠣᠯ\u{202F}ᠤᠨ 传统 Flutter 2026 🎯 𠮷 𰻞 👨‍👩‍👧‍👦 ᠪᠢᠴᠢᠭ\u{202F}ᠲᠦ"
        let style = MglTextStyle(fontFamily: "NotoSansMongolian", fontSize: 20)
        let session = MglLayoutCoordinator.createSession(text: text, style: style, maxHeight: 160)

        // Strict TB-LR left-to-right columns.
        XCTAssertGreaterThanOrEqual(session.result.lines.count, 2)
        for i in 0..<(session.result.lines.count - 1) {
            XCTAssertGreaterThan(session.result.lines[i + 1].x, session.result.lines[i].x)
        }

        // Zero .notdef glyphs & centerBaselineX alignment.
        var sawFallback = false
        for line in session.result.lines {
            for run in line.runs {
                XCTAssertEqual(run.x + run.width * 0.5, line.centerBaselineX, accuracy: 0.05)
                if run.kind == .glyphs {
                    for g in run.glyphs {
                        XCTAssertNotEqual(g.glyphId, 0)
                    }
                } else if run.kind == .fallback {
                    sawFallback = true
                    XCTAssertNotNil(run.fallback)
                }
            }
        }
        XCTAssertTrue(sawFallback)

        // NNBSP word selection keeps stem + suffix unbroken.
        let ns = text as NSString
        let wordRange = session.wordBoundary(at: 8) // inside 'ᠤᠨ'
        XCTAssertEqual(ns.substring(with: wordRange), "ᠮᠣᠩᠭᠣᠯ\u{202F}ᠤᠨ")

        // Cross-column selection boxes are strictly non-overlapping left-to-right.
        let boxes = session.selectionBoxes(utf16Range: NSRange(location: 0, length: ns.length))
        XCTAssertGreaterThanOrEqual(boxes.count, 2)
        for i in 0..<(boxes.count - 1) {
            XCTAssertGreaterThan(boxes[i + 1].minX, boxes[i].minX)
        }

        // Offscreen CoreGraphics bitmap draw smoke test.
        let width = max(Int(ceil(session.result.width)), 64)
        let height = max(Int(ceil(session.result.height)), 64)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            XCTFail("Failed to allocate offscreen CGContext")
            return
        }
        MglCoreGraphicsRenderer.draw(
            session: session,
            in: ctx,
            dirtyRect: CGRect(x: 0, y: 0, width: width, height: height),
            defaultStyle: style,
            state: MglCoreGraphicsRenderer.PaintState(
                selectionRange: wordRange,
                markedRange: NSRange(location: 0, length: 4),
                showCaret: true
            )
        )
        XCTAssertNotNil(ctx.makeImage())
    }

    #if canImport(AppKit)
    @MainActor
    func test04AppKitTextViewIMECompositionAndFirstRect() throws {
        MglFontRegistry.shared.clearAll()
        try MglFontRegistry.shared.registerFile(
            family: "NotoSansMongolian",
            url: Self.fontURL,
            isDefault: true
        )

        let view = MglNSTextView(
            text: "ᠮᠣᠩᠭᠣᠯ",
            style: MglTextStyle(fontFamily: "NotoSansMongolian", fontSize: 22),
            isEditable: true
        )
        view.frame = NSRect(x: 0, y: 0, width: 300, height: 220)
        view.selectedUtf16Range = NSRange(location: 6, length: 0)

        view.setMarkedText(" ᠪᠢ", selectedRange: NSRange(location: 3, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertTrue(view.hasMarkedText())
        XCTAssertEqual(view.text, "ᠮᠣᠩᠭᠣᠯ ᠪᠢ")

        var actual = NSRange()
        let imeRect = view.firstRect(forCharacterRange: view.markedRange(), actualRange: &actual)
        XCTAssertGreaterThan(imeRect.width, 0)
        XCTAssertGreaterThan(imeRect.height, 0)

        view.insertText(" ᠪᠢᠴᠢᠭ", replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertFalse(view.hasMarkedText())
        XCTAssertEqual(view.text, "ᠮᠣᠩᠭᠣᠯ ᠪᠢᠴᠢᠭ")
    }
    #endif

    func test05V02CentralSpineMaxLinesAndPagination() throws {
        MglFontRegistry.shared.clearAll()
        try MglFontRegistry.shared.registerFile(
            family: "NotoSansMongolian",
            url: Self.fontURL,
            isDefault: true
        )

        let longText = Array(repeating: "ᠮᠣᠩᠭᠣᠯ\u{202F}ᠤᠨ ᠪᠢᠴᠢᠭ 传统", count: 12).joined(separator: " ")
        let style = MglTextStyle(fontFamily: "NotoSansMongolian", fontSize: 20)

        let truncated = MglLayoutCoordinator.createSession(
            text: longText,
            style: style,
            maxHeight: 140,
            maxLines: 2,
            ellipsis: "᠁",
            textAlign: .justify
        )
        XCTAssertEqual(truncated.result.lines.count, 2)
        XCTAssertTrue(truncated.result.didExceedMaxLines)
        XCTAssertLessThan(truncated.result.consumedByteEnd, longText.utf8.count)
        let firstGlyphRun = truncated.result.lines[0].runs.first(where: { $0.kind == .glyphs })
        XCTAssertNotNil(firstGlyphRun)
        XCTAssertGreaterThan(firstGlyphRun!.centralSpineEm, 0.35)
        XCTAssertLessThan(firstGlyphRun!.centralSpineEm, 0.45)

        let pages = MglLayoutCoordinator.paginate(
            text: longText,
            style: style,
            pageWidth: 90,
            pageHeight: 140
        )
        XCTAssertGreaterThanOrEqual(pages.count, 2)
        XCTAssertEqual(pages.first?.byteStart, 0)
        XCTAssertEqual(pages.last?.byteEnd, longText.utf8.count)
        for i in 0..<(pages.count - 1) {
            XCTAssertEqual(pages[i].byteEnd, pages[i + 1].byteStart)
        }
    }
}
