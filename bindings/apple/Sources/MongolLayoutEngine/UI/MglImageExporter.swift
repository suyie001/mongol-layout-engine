import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum MglImageFormat: Sendable, Equatable {
    case png
    case jpeg(quality: CGFloat = 0.92)
    case webp(quality: CGFloat = 0.90)
}

public enum MglImageExportError: Error, LocalizedError, Equatable {
    case contextCreationFailed
    case imageExtractionFailed
    case destinationCreationFailed(String)
    case encodingFailed

    public var errorDescription: String? {
        switch self {
        case .contextCreationFailed:
            return "Failed to allocate offscreen CoreGraphics bitmap context."
        case .imageExtractionFailed:
            return "Failed to extract CGImage from offscreen context."
        case .destinationCreationFailed(let uti):
            return "ImageIO does not support encoding format UTI: \(uti)."
        case .encodingFailed:
            return "ImageIO failed to finalize encoded image data."
        }
    }
}

public struct MglImageEdgeInsets: Sendable, Equatable {
    public var top: CGFloat
    public var left: CGFloat
    public var bottom: CGFloat
    public var right: CGFloat

    public init(top: CGFloat = 24, left: CGFloat = 24, bottom: CGFloat = 24, right: CGFloat = 24) {
        self.top = top
        self.left = left
        self.bottom = bottom
        self.right = right
    }

    public static func all(_ value: CGFloat) -> MglImageEdgeInsets {
        MglImageEdgeInsets(top: value, left: value, bottom: value, right: value)
    }
}

public struct MglImageExportOptions: @unchecked Sendable, Equatable {
    /// Maximum height of each vertical column in points (text wraps rightward into new columns).
    public var maxColumnHeight: CGFloat
    /// Maximum total canvas width in points.
    public var maxWidth: CGFloat
    /// Outer card padding around the laid-out vertical columns.
    public var padding: MglImageEdgeInsets
    /// Pixel density scale factor (`2.0` for @2x, `3.0` for @3x crisp export).
    public var scale: CGFloat
    /// Card background fill color (supports transparent `alpha = 0` for sticker-style output).
    public var backgroundColor: CGColor
    /// Card corner radius in points (`0` for sharp rectangle).
    public var cornerRadius: CGFloat
    /// Optional card border stroke color.
    public var borderColor: CGColor?
    /// Card border stroke width in points.
    public var borderWidth: CGFloat
    public var columnSpacing: CGFloat
    public var paragraphSpacing: CGFloat
    public var textAlign: MglVerticalTextAlign
    public var maxLines: Int
    public var ellipsis: String?
    public var format: MglImageFormat

    public init(
        maxColumnHeight: CGFloat = 420,
        maxWidth: CGFloat = 1200,
        padding: MglImageEdgeInsets = MglImageEdgeInsets(),
        scale: CGFloat = 3.0,
        backgroundColor: CGColor = CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0),
        cornerRadius: CGFloat = 16,
        borderColor: CGColor? = nil,
        borderWidth: CGFloat = 1.0,
        columnSpacing: CGFloat = 0,
        paragraphSpacing: CGFloat = 0,
        textAlign: MglVerticalTextAlign = .start,
        maxLines: Int = 0,
        ellipsis: String? = nil,
        format: MglImageFormat = .png
    ) {
        self.maxColumnHeight = maxColumnHeight
        self.maxWidth = maxWidth
        self.padding = padding
        self.scale = scale
        self.backgroundColor = backgroundColor
        self.cornerRadius = cornerRadius
        self.borderColor = borderColor
        self.borderWidth = borderWidth
        self.columnSpacing = columnSpacing
        self.paragraphSpacing = paragraphSpacing
        self.textAlign = textAlign
        self.maxLines = maxLines
        self.ellipsis = ellipsis
        self.format = format
    }
}

/// Native offscreen CoreGraphics exporter rendering vertical TB-LR Mongolian + mixed CJK/Emoji
/// text into publication-grade high-DPI PNG / JPEG / WebP card images (zero Rust rasterizer).
public enum MglImageExporter {
    public static func renderToCGImage(
        text: String,
        style: MglTextStyle = MglTextStyle(),
        options: MglImageExportOptions = MglImageExportOptions(),
        diagnostics: [MglDiagnosticRange] = []
    ) throws -> (image: CGImage, pixelSize: CGSize) {
        try renderToCGImage(
            spans: [MglTextSpan(text: text, style: style)],
            defaultStyle: style,
            options: options,
            diagnostics: diagnostics
        )
    }

    public static func renderToCGImage(
        spans: [MglTextSpan],
        defaultStyle: MglTextStyle = MglTextStyle(),
        options: MglImageExportOptions = MglImageExportOptions(),
        diagnostics: [MglDiagnosticRange] = []
    ) throws -> (image: CGImage, pixelSize: CGSize) {
        let scale = max(1.0, options.scale)
        let innerMaxWidth = max(1.0, options.maxWidth - options.padding.left - options.padding.right)
        let session = MglLayoutCoordinator.createSession(
            spans: spans,
            defaultStyle: defaultStyle,
            maxHeight: max(1.0, options.maxColumnHeight),
            maxWidth: innerMaxWidth,
            maxLines: options.maxLines,
            ellipsis: options.ellipsis,
            textAlign: options.textAlign,
            columnSpacing: options.columnSpacing,
            paragraphSpacing: options.paragraphSpacing
        )

        let contentW = max(session.result.width, defaultStyle.fontSize * defaultStyle.lineHeightFactor)
        let contentH = max(session.result.height, defaultStyle.fontSize)
        let logicalW = min(options.maxWidth, ceil(contentW + options.padding.left + options.padding.right))
        let logicalH = ceil(contentH + options.padding.top + options.padding.bottom)

        let pixelW = max(1, Int(ceil(logicalW * scale)))
        let pixelH = max(1, Int(ceil(logicalH * scale)))

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: pixelW,
            height: pixelH,
            bitsPerComponent: 8,
            bytesPerRow: pixelW * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw MglImageExportError.contextCreationFailed
        }

        ctx.setShouldAntialias(true)
        ctx.setAllowsAntialiasing(true)
        ctx.setShouldSmoothFonts(true)

        // Convert CGContext from bottom-left Y-up into top-left Y-down logical point coordinates.
        ctx.translateBy(x: 0, y: CGFloat(pixelH))
        ctx.scaleBy(x: scale, y: -scale)

        let cardRect = CGRect(x: 0, y: 0, width: logicalW, height: logicalH)
        let radius = min(max(0, options.cornerRadius), min(logicalW, logicalH) * 0.5)
        let cardPath = radius > 0
            ? CGPath(roundedRect: cardRect, cornerWidth: radius, cornerHeight: radius, transform: nil)
            : CGPath(rect: cardRect, transform: nil)

        ctx.saveGState()
        ctx.addPath(cardPath)
        ctx.clip()

        if options.backgroundColor.alpha > 0 {
            ctx.setFillColor(options.backgroundColor)
            ctx.fill(cardRect)
        }

        ctx.saveGState()
        ctx.translateBy(x: options.padding.left, y: options.padding.top)
        MglCoreGraphicsRenderer.draw(
            session: session,
            in: ctx,
            dirtyRect: CGRect(x: 0, y: 0, width: contentW, height: contentH),
            defaultStyle: defaultStyle,
            state: MglCoreGraphicsRenderer.PaintState(diagnostics: diagnostics)
        )
        ctx.restoreGState()
        ctx.restoreGState()

        if let borderColor = options.borderColor, options.borderWidth > 0 {
            ctx.saveGState()
            let inset = options.borderWidth * 0.5
            let strokeRect = cardRect.insetBy(dx: inset, dy: inset)
            let strokeRadius = max(0, radius - inset)
            let strokePath = strokeRadius > 0
                ? CGPath(roundedRect: strokeRect, cornerWidth: strokeRadius, cornerHeight: strokeRadius, transform: nil)
                : CGPath(rect: strokeRect, transform: nil)
            ctx.setStrokeColor(borderColor)
            ctx.setLineWidth(options.borderWidth)
            ctx.addPath(strokePath)
            ctx.strokePath()
            ctx.restoreGState()
        }

        guard let cgImage = ctx.makeImage() else {
            throw MglImageExportError.imageExtractionFailed
        }
        return (cgImage, CGSize(width: pixelW, height: pixelH))
    }

    public static func renderToData(
        text: String,
        style: MglTextStyle = MglTextStyle(),
        options: MglImageExportOptions = MglImageExportOptions(),
        diagnostics: [MglDiagnosticRange] = []
    ) throws -> (data: Data, pixelSize: CGSize) {
        try renderToData(
            spans: [MglTextSpan(text: text, style: style)],
            defaultStyle: style,
            options: options,
            diagnostics: diagnostics
        )
    }

    public static func renderToData(
        spans: [MglTextSpan],
        defaultStyle: MglTextStyle = MglTextStyle(),
        options: MglImageExportOptions = MglImageExportOptions(),
        diagnostics: [MglDiagnosticRange] = []
    ) throws -> (data: Data, pixelSize: CGSize) {
        let (cgImage, pixelSize) = try renderToCGImage(
            spans: spans,
            defaultStyle: defaultStyle,
            options: options,
            diagnostics: diagnostics
        )

        let uti: CFString
        var properties: [CFString: Any] = [:]
        switch options.format {
        case .png:
            uti = UTType.png.identifier as CFString
        case .jpeg(let quality):
            uti = UTType.jpeg.identifier as CFString
            properties[kCGImageDestinationLossyCompressionQuality] = max(0.0, min(1.0, quality))
        case .webp(let quality):
            uti = UTType.webP.identifier as CFString
            properties[kCGImageDestinationLossyCompressionQuality] = max(0.0, min(1.0, quality))
        }

        let mutableData = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(mutableData, uti, 1, nil) else {
            throw MglImageExportError.destinationCreationFailed(uti as String)
        }
        CGImageDestinationAddImage(destination, cgImage, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw MglImageExportError.encodingFailed
        }
        return (mutableData as Data, pixelSize)
    }
}
