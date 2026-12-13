import CoreGraphics
import CoreText
import Foundation

/// Visual style for vertical side-edge diagnostic underlines (e.g., grammar/spelling checks).
public enum MglDiagnosticStyle: Sendable, Equatable {
    /// Smooth vertical sine wave along column edge (grammar/spelling error, typically red).
    case wavy
    /// Dotted vertical line along column edge (style/wording suggestion, typically blue).
    case dotted
    /// Solid vertical line along column edge (IME composing range).
    case solidSide
}

/// Diagnostic underline span over a UTF-16 range rendered along the vertical column edge.
public struct MglDiagnosticRange: @unchecked Sendable, Equatable {
    public var utf16Range: NSRange
    public var style: MglDiagnosticStyle
    public var color: CGColor
    public var lineWidth: CGFloat
    /// When `true`, draws along the left edge (`rect.minX + offset`) instead of the right edge.
    public var isLeftEdge: Bool

    public init(
        utf16Range: NSRange,
        style: MglDiagnosticStyle,
        color: CGColor,
        lineWidth: CGFloat = 1.25,
        isLeftEdge: Bool = false
    ) {
        self.utf16Range = utf16Range
        self.style = style
        self.color = color
        self.lineWidth = lineWidth
        self.isLeftEdge = isLeftEdge
    }
}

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
        public var diagnostics: [MglDiagnosticRange]
        public var showCaret: Bool
        public var selectionColor: CGColor
        public var caretColor: CGColor
        public var composingColor: CGColor

        public init(
            selectionRange: NSRange = NSRange(location: 0, length: 0),
            markedRange: NSRange? = nil,
            diagnostics: [MglDiagnosticRange] = [],
            showCaret: Bool = false,
            selectionColor: CGColor = CGColor(red: 0.23, green: 0.51, blue: 0.96, alpha: 0.35),
            caretColor: CGColor = CGColor(red: 0.11, green: 0.31, blue: 0.85, alpha: 1.0),
            composingColor: CGColor = CGColor(red: 0.15, green: 0.39, blue: 0.92, alpha: 1.0)
        ) {
            self.selectionRange = selectionRange
            self.markedRange = markedRange
            self.diagnostics = diagnostics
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

        // 3b. Vertical side-edge diagnostic decorations (wavy / dotted / solidSide).
        if !state.diagnostics.isEmpty {
            drawDiagnostics(session: session, diagnostics: state.diagnostics, in: ctx)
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

            // Span-level background highlight behind glyphs, aligned to column width & run span.
            if let bg = style.backgroundColor, run.height > 0 {
                ctx.saveGState()
                ctx.setFillColor(bg)
                let bgRect = CGRect(x: line.x, y: run.y, width: line.width, height: run.height)
                let bgPath = CGPath(roundedRect: bgRect, cornerWidth: 3.0, cornerHeight: 3.0, transform: nil)
                ctx.addPath(bgPath)
                ctx.fillPath()
                ctx.restoreGState()
            }

            switch run.kind {
            case .glyphs:
                let fontSize = run.fontSize
                let spineShift = run.centralSpineEm * fontSize
                ctx.saveGState()
                ctx.setFillColor(style.color)
                for g in run.glyphs {
                    guard let path = pathCache.path(fontId: run.refId, glyphId: g.glyphId, weight: run.weight) else {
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
                } else if run.orientation == .tateChuYoko {
                    let scaleX = (fb.width > run.width && fb.width > 0) ? (run.width / fb.width) : 1.0
                    let drawW = fb.width * scaleX
                    let dx = line.centerBaselineX - drawW * 0.5
                    ctx.translateBy(x: dx, y: run.y + fb.ascent)
                    ctx.textMatrix = CGAffineTransform(scaleX: scaleX, y: -1)
                    ctx.textPosition = .zero
                    CTLineDraw(fb.ctLine, ctx)
                } else {
                    ctx.translateBy(x: run.x + run.width, y: run.y)
                    ctx.rotate(by: .pi / 2)
                    ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
                    ctx.textPosition = CGPoint(x: 0, y: fb.ascent)
                    CTLineDraw(fb.ctLine, ctx)
                }
                ctx.restoreGState()

            case .ellipsis:
                if let ell = result.ellipsisVisual {
                    if !ell.glyphs.isEmpty {
                        let fontSize = run.fontSize
                        let spineShift = ell.centralSpineEm * fontSize
                        ctx.saveGState()
                        ctx.setFillColor(style.color)
                        var penY = run.y
                        for g in ell.glyphs {
                            if let path = pathCache.path(fontId: ell.fontId, glyphId: g.glyphId) {
                                ctx.saveGState()
                                ctx.translateBy(x: line.centerBaselineX, y: penY + g.xOffset)
                                ctx.rotate(by: .pi / 2)
                                ctx.translateBy(x: 0, y: spineShift - g.yOffset)
                                ctx.scaleBy(x: fontSize, y: fontSize)
                                ctx.addPath(path)
                                ctx.fillPath()
                                ctx.restoreGState()
                            }
                            penY += g.advance
                        }
                        ctx.restoreGState()
                    } else if let fb = ell.fallback {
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
                    }
                }

            case .inlineObject:
                break
            }

            // Span-level vertical side underline (right edge) and center-spine strikethrough.
            if (style.underline || style.strikethrough) && run.height > 0 {
                ctx.saveGState()
                ctx.setStrokeColor(style.decorationColor ?? style.color)
                ctx.setLineWidth(style.decorationThickness)
                if style.underline {
                    let x = line.x + line.width - max(1.0, style.decorationThickness)
                    ctx.move(to: CGPoint(x: x, y: run.y))
                    ctx.addLine(to: CGPoint(x: x, y: run.y + run.height))
                    ctx.strokePath()
                }
                if style.strikethrough {
                    let x = line.centerBaselineX
                    ctx.move(to: CGPoint(x: x, y: run.y))
                    ctx.addLine(to: CGPoint(x: x, y: run.y + run.height))
                    ctx.strokePath()
                }
                ctx.restoreGState()
            }
        }
    }

    private static func drawDiagnostics(
        session: MglLayoutSession,
        diagnostics: [MglDiagnosticRange],
        in ctx: CGContext
    ) {
        for diag in diagnostics where diag.utf16Range.length > 0 {
            let boxes = session.selectionBoxes(utf16Range: diag.utf16Range)
            guard !boxes.isEmpty else { continue }
            ctx.saveGState()
            ctx.setStrokeColor(diag.color)
            ctx.setLineWidth(diag.lineWidth)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)

            for rect in boxes where rect.height > 0.5 {
                let edgeOffset = max(1.5, diag.lineWidth)
                let baseX = diag.isLeftEdge ? (rect.minX + edgeOffset) : (rect.maxX - edgeOffset)
                switch diag.style {
                case .solidSide:
                    ctx.move(to: CGPoint(x: baseX, y: rect.minY))
                    ctx.addLine(to: CGPoint(x: baseX, y: rect.maxY))
                    ctx.strokePath()

                case .dotted:
                    ctx.setLineDash(phase: 0, lengths: [2.0, 2.5])
                    ctx.move(to: CGPoint(x: baseX, y: rect.minY))
                    ctx.addLine(to: CGPoint(x: baseX, y: rect.maxY))
                    ctx.strokePath()
                    ctx.setLineDash(phase: 0, lengths: [])

                case .wavy:
                    let amplitude: CGFloat = 1.5
                    let halfWave: CGFloat = 2.0 // full wavelength = 4.0pt
                    var y = rect.minY
                    var dir: CGFloat = 1.0
                    ctx.move(to: CGPoint(x: baseX, y: y))
                    while y < rect.maxY {
                        let nextY = min(y + halfWave, rect.maxY)
                        let midY = (y + nextY) * 0.5
                        let amp = amplitude * ((nextY - y) / halfWave)
                        ctx.addQuadCurve(
                            to: CGPoint(x: baseX, y: nextY),
                            control: CGPoint(x: baseX + dir * amp, y: midY)
                        )
                        y = nextY
                        dir = -dir
                    }
                    ctx.strokePath()
                }
            }
            ctx.restoreGState()
        }
    }
}

public extension MglLayoutSession {
    /// Returns the first diagnostic range covering the tapped local point (for QuickFix popovers).
    func diagnosticHitTest(
        point: CGPoint,
        in diagnostics: [MglDiagnosticRange],
        hitTolerance: CGFloat = 4.0
    ) -> MglDiagnosticRange? {
        for diag in diagnostics where diag.utf16Range.length > 0 {
            for rect in selectionBoxes(utf16Range: diag.utf16Range) {
                if rect.insetBy(dx: -hitTolerance, dy: -hitTolerance).contains(point) {
                    return diag
                }
            }
        }
        return nil
    }
}
