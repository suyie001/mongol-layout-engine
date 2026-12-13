import CMglFfi
import CoreGraphics
import Foundation

/// Thread-safe LRU cache mapping `(fontId, glyphId)` to normalized 1-em `CGPath`
/// outlines extracted on demand from Rust via `skrifa`.
///
/// Coordinates are normalized so `1.0 == 1 em`, with Y flipped from OpenType Y-up
/// into flipped (top-left origin, Y-down) CoreGraphics space.
public final class MglGlyphPathCache: @unchecked Sendable {
    public static let shared = MglGlyphPathCache()

    private struct Key: Hashable {
        let fontId: UInt32
        let glyphId: UInt32
        let weight: UInt16
    }

    private enum Entry {
        case path(CGPath)
        case empty
    }

    private let lock = NSLock()
    private var maxEntries: Int
    private var entries: [Key: Entry] = [:]
    private var lruOrder: [Key] = []

    public init(maxEntries: Int = 4096) {
        self.maxEntries = max(0, maxEntries)
    }

    public var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return entries.count
    }

    /// Returns the cached normalized 1-em `CGPath`, loading from Rust on miss.
    /// Returns `nil` for valid blank glyphs (e.g., whitespace).
    public func path(fontId: UInt32, glyphId: UInt32, weight: UInt16 = 400) -> CGPath? {
        let key = Key(fontId: fontId, glyphId: glyphId, weight: weight)
        lock.lock()
        if let existing = entries[key] {
            lock.unlock()
            switch existing {
            case .path(let cgPath): return cgPath
            case .empty: return nil
            }
        }
        lock.unlock()

        guard let loaded = loadFromRust(fontId: fontId, glyphId: glyphId, weight: weight) else {
            return nil
        }

        lock.lock()
        if maxEntries > 0 {
            while entries.count >= maxEntries, let oldest = lruOrder.first {
                lruOrder.removeFirst()
                entries.removeValue(forKey: oldest)
            }
            entries[key] = loaded
            lruOrder.append(key)
        }
        lock.unlock()

        switch loaded {
        case .path(let cgPath): return cgPath
        case .empty: return nil
        }
    }

    private func loadFromRust(fontId: UInt32, glyphId: UInt32, weight: UInt16) -> Entry? {
        MglFontRegistry.shared.markNativeInvoked()
        let maybeHandle = weight == 400
            ? mgl_extract_outline(fontId, glyphId)
            : mgl_extract_outline_with_weight(fontId, glyphId, weight)
        guard let handle = maybeHandle else {
            return nil
        }
        defer { mgl_outline_free(handle) }

        let view = mgl_outline_view(handle)
        guard view.ok else { return nil }
        if view.verbs_len == 0 || view.verbs == nil {
            return .empty
        }

        let mutable = CGMutablePath()
        let verbs = UnsafeBufferPointer(start: view.verbs, count: Int(view.verbs_len))
        let coords = UnsafeBufferPointer(start: view.coords, count: Int(view.coords_len))

        var ci = 0
        for verb in verbs {
            switch verb {
            case 0: // MoveTo
                mutable.move(to: CGPoint(x: CGFloat(coords[ci]), y: CGFloat(-coords[ci + 1])))
                ci += 2
            case 1: // LineTo
                mutable.addLine(to: CGPoint(x: CGFloat(coords[ci]), y: CGFloat(-coords[ci + 1])))
                ci += 2
            case 2: // QuadTo
                mutable.addQuadCurve(
                    to: CGPoint(x: CGFloat(coords[ci + 2]), y: CGFloat(-coords[ci + 3])),
                    control: CGPoint(x: CGFloat(coords[ci]), y: CGFloat(-coords[ci + 1]))
                )
                ci += 4
            case 3: // CurveTo
                mutable.addCurve(
                    to: CGPoint(x: CGFloat(coords[ci + 4]), y: CGFloat(-coords[ci + 5])),
                    control1: CGPoint(x: CGFloat(coords[ci]), y: CGFloat(-coords[ci + 1])),
                    control2: CGPoint(x: CGFloat(coords[ci + 2]), y: CGFloat(-coords[ci + 3]))
                )
                ci += 6
            case 4: // Close
                mutable.closeSubpath()
            default:
                break
            }
        }
        return .path(mutable)
    }

    public func evictFont(_ fontId: UInt32) {
        lock.lock()
        entries = entries.filter { $0.key.fontId != fontId }
        lruOrder.removeAll { $0.fontId == fontId }
        lock.unlock()
    }

    /// Evicts oldest cached glyph outlines until at most `maxEntries` remain and updates the cap.
    /// Pass `0` to clear immediately (e.g., on iOS Keyboard Extension `didReceiveMemoryWarning`).
    public func trim(maxEntries newLimit: Int) {
        let clamped = max(0, newLimit)
        lock.lock()
        maxEntries = clamped
        if clamped == 0 {
            entries.removeAll()
            lruOrder.removeAll()
        } else {
            while entries.count > clamped, !lruOrder.isEmpty {
                let oldest = lruOrder.removeFirst()
                entries.removeValue(forKey: oldest)
            }
        }
        lock.unlock()
    }

    public func clear() {
        lock.lock()
        entries.removeAll()
        lruOrder.removeAll()
        lock.unlock()
    }
}
