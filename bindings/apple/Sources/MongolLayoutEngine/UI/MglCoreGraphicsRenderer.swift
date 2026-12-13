import CoreGraphics
import CoreText
import Foundation

/// Shared CoreGraphics renderer used by both iOS (`UIView`) and macOS (`NSView`) views.
///
/// Assumes a flipped (top-left origin, `+Y` downward) coordinate context.
public enum MglCoreGraphicsRenderer {
    /// Horizontal baseline shift (in em units) aligning Noto Sans Mongolian's
    /// Nirugu central spine (`~0.40 em`) to `line.centerBaselineX`.
    public static let centralSpineEm: CGFloat = 0.40

    public struct PaintState {
        public var selectionRange: NSRange
        public var markedRange: NSRange?
        public var showCaret: Bool
        public var selectionColor: CGColor
        public var caretColor: CGColor
        public var composingColor: CGColor

        public init(
            selectionRange: NSRange = NSRange(location: 0, length: 0),
            markedRange: NSRange? = nil,
            showCaret: Bool = false,
            selectionColor: CGColor = CGColor(red: 0.23, green: 0.51, blue: 0.96, alpha: 0.35),
            caretColor: CGColor = CGColor(red: 0.11, green: 0.31, blue: 0.85, alpha: 1.0),
            composingColor: CGColor = CGColor(red: 0.15, green: 0.39, blue: 0.92, alpha: 1.0)
        ) {
            self.selectionRange = selectionRange
            self.markedRange = markedRange
            self.showCaret = showCaret
            self.selectionColor = selectionColor
            self.caretColor = caretColor
            self.composingColor = composingColor
        }
    }

    public static func draw(
        session: MglLayoutSession,
        in ctx: CGContext,
        dirtyRect: CGRect,
        defaultStyle: MglTextStyle,
        state: PaintState = PaintState(),
        pathCache: MglGlyphPathCache = .shared
    ) {
        let result = session.result

        // 1. Cross-column selection highlight behind glyphs.
        if state.selectionRange.length > 0 {
            ctx.saveGState()
            ctx.setFillColor(state.selectionColor)
            for rect in session.selectionBoxes(utf16Range: state.selectionRange) {
                ctx.fill(rect)
            }
            ctx.restoreGState()
        }

        // 2. Visible vertical columns with horizontal dirtyRect culling.
        for line in result.lines {
            if !dirtyRect.isNull && !dirtyRect.isInfinite {
                if line.x + line.width < dirtyRect.minX || line.x > dirtyRect.maxX {
                    continue
                }
            }
            drawLine(line: line, result: result, defaultStyle: defaultStyle, in: ctx, pathCache: pathCache)
        }

        // 3. Side vertical IME composing underline along right edge of marked text.
        if let marked = state.markedRange, marked.length > 0 {
            ctx.saveGState()
            ctx.setStrokeColor(state.composingColor)
            ctx.setLineWidth(2.0)
            for rect in session.selectionBoxes(utf16Range: marked) {
                let x = rect.maxX - 1.5
                ctx.move(to: CGPoint(x: x, y: rect.minY))
                ctx.addLine(to: CGPoint(x: x, y: rect.maxY))
                ctx.strokePath()
            }
            ctx.restoreGState()
        }

        // 4. Horizontal short-bar caret.
        if state.showCaret && state.selectionRange.length == 0 {
            let caret = session.caretRect(utf16Offset: state.selectionRange.location)
            ctx.saveGState()
            ctx.setFillColor(state.caretColor)
            ctx.fill(caret)
            ctx.restoreGState()
        }
    }

    private static func drawLine(
        line: MglLayoutLine,
        result: MglLayoutResult,
        defaultStyle: MglTextStyle,
        in ctx: CGContext,
        pathCache: MglGlyphPathCache
    ) {
        for run in line.runs {
            let style = run.spanIndex < result.spanStyles.count
                ? result.spanStyles[run.spanIndex]
                : defaultStyle

            switch run.kind {
            case .glyphs:
                let fontSize = run.fontSize
                let spineShift = run.centralSpineEm * fontSize
                ctx.saveGState()
                ctx.setFillColor(style.color)
                for g in run.glyphs {
                    guard let path = pathCache.path(fontId: run.refId, glyphId: g.glyphId) else {
                        continue
                    }
                    ctx.saveGState()
                    ctx.translateBy(x: g.x, y: g.y + g.xOffset)
                    ctx.rotate(by: .pi / 2)
                    ctx.translateBy(x: 0, y: spineShift - g.yOffset)
                    ctx.scaleBy(x: fontSize, y: fontSize)
                    ctx.addPath(path)
                    ctx.fillPath()
                    ctx.restoreGState()
                }
                ctx.restoreGState()

            case .fallback:
                guard let fb = run.fallback else { continue }
                ctx.saveGState()
                if run.orientation == .upright {
                    ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
                    ctx.textPosition = CGPoint(x: run.x, y: run.y + fb.ascent)
                    CTLineDraw(fb.ctLine, ctx)
                } else {
                    ctx.translateBy(x: run.x + run.width, y: run.y)
                    ctx.rotate(by: .pi / 2)
                    ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
                    ctx.textPosition = CGPoint(x: 0, y: fb.ascent)
                    CTLineDraw(fb.ctLine, ctx)
                }
                ctx.restoreGState()

            case .inlineObject, .ellipsis:
                break
            }
        }
    }
}
