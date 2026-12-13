import CMglFfi
import Foundation

/// Errors thrown by [`MglFontRegistry`] when loading or registering fonts.
public enum MglFontError: Error, LocalizedError, Equatable {
    case emptyFamily
    case emptyData
    case invalidFont(String)
    case resourceNotFound(String)

    public var errorDescription: String? {
        switch self {
        case .emptyFamily: return "Font family name must not be empty."
        case .emptyData: return "Font byte buffer must not be empty."
        case .invalidFont(let family): return "Rust mgl_font_register_ex rejected font \"\(family)\"."
        case .resourceNotFound(let name): return "Bundle font resource not found: \(name)."
        }
    }
}

/// Thread-safe registry for dynamically loading standard Unicode OpenType Mongolian fonts
/// into the Rust `mgl_core` engine from memory `Data`, file URLs, or app `Bundle` resources.
public final class MglFontRegistry: @unchecked Sendable {
    public static let shared = MglFontRegistry()

    private let lock = NSLock()
    private var familiesById: [UInt32: String] = [:]
    private var _hasInvokedNative = false

    private init() {}

    /// Whether any Rust FFI call has been triggered through the Apple SDK.
    public var hasInvokedNative: Bool {
        lock.lock()
        defer { lock.unlock() }
        return _hasInvokedNative
    }

    internal func markNativeInvoked() {
        lock.lock()
        _hasInvokedNative = true
        lock.unlock()
    }

    /// Returns the Rust `mgl_ffi` semantic version string.
    public static func engineVersion() -> String {
        shared.markNativeInvoked()
        guard let cStr = mgl_version() else { return "" }
        return String(cString: cStr)
    }

    /// Returns `true` if `family` is registered as a Mongolian OpenType font in Rust.
    public func isRegisteredFamily(_ family: String?) -> Bool {
        guard let family, !family.isEmpty else { return false }
        let target = family.lowercased()
        lock.lock()
        defer { lock.unlock() }
        return familiesById.values.contains { $0.lowercased() == target }
    }

    /// Registers a font from an app `Bundle` resource.
    @discardableResult
    public func registerBundleResource(
        family: String,
        resource: String,
        withExtension ext: String? = "ttf",
        bundle: Bundle = .main,
        weight: UInt16 = 400,
        italic: Bool = false,
        fontIndex: UInt32 = 0,
        isDefault: Bool = false
    ) throws -> UInt32 {
        guard let url = bundle.url(forResource: resource, withExtension: ext) else {
            throw MglFontError.resourceNotFound(resource)
        }
        return try registerFile(
            family: family,
            url: url,
            weight: weight,
            italic: italic,
            fontIndex: fontIndex,
            isDefault: isDefault
        )
    }

    /// Reads an OpenType font from `url` and registers it in Rust.
    @discardableResult
    public func registerFile(
        family: String,
        url: URL,
        weight: UInt16 = 400,
        italic: Bool = false,
        fontIndex: UInt32 = 0,
        isDefault: Bool = false
    ) throws -> UInt32 {
        let data = try Data(contentsOf: url)
        return try registerData(
            family: family,
            data: data,
            weight: weight,
            italic: italic,
            fontIndex: fontIndex,
            isDefault: isDefault
        )
    }

    /// Registers raw OpenType font bytes in Rust and returns a positive `fontId`.
    @discardableResult
    public func registerData(
        family: String,
        data: Data,
        weight: UInt16 = 400,
        italic: Bool = false,
        fontIndex: UInt32 = 0,
        isDefault: Bool = false
    ) throws -> UInt32 {
        let trimmed = family.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw MglFontError.emptyFamily }
        guard !data.isEmpty else { throw MglFontError.emptyData }

        markNativeInvoked()
        let familyBytes = Array(family.utf8)
        let fontId: UInt32 = familyBytes.withUnsafeBufferPointer { famBuf in
            data.withUnsafeBytes { rawBuf in
                guard let dataPtr = rawBuf.bindMemory(to: UInt8.self).baseAddress,
                      let famPtr = famBuf.baseAddress else {
                    return 0
                }
                return mgl_font_register_ex(
                    famPtr,
                    UInt(famBuf.count),
                    weight,
                    italic,
                    fontIndex,
                    isDefault,
                    dataPtr,
                    UInt(data.count)
                )
            }
        }
        guard fontId > 0 else {
            throw MglFontError.invalidFont(family)
        }

        lock.lock()
        familiesById[fontId] = family
        lock.unlock()
        return fontId
    }

    @discardableResult
    public func setDefault(_ fontId: UInt32) -> Bool {
        markNativeInvoked()
        return mgl_font_set_default(fontId)
    }

    public var defaultFontId: UInt32? {
        markNativeInvoked()
        let id = mgl_font_default_id()
        return id == 0 ? nil : id
    }

    public func setFallbackChain(_ fontIds: [UInt32]) {
        markNativeInvoked()
        if fontIds.isEmpty {
            mgl_font_set_fallback_chain(nil, 0)
            return
        }
        fontIds.withUnsafeBufferPointer { buf in
            mgl_font_set_fallback_chain(buf.baseAddress, UInt(buf.count))
        }
    }

    @discardableResult
    public func addFallback(_ fontId: UInt32) -> Bool {
        markNativeInvoked()
        return mgl_font_add_fallback(fontId)
    }

    @discardableResult
    public func unregister(_ fontId: UInt32) -> Bool {
        markNativeInvoked()
        let removed = mgl_font_unregister(fontId)
        if removed {
            lock.lock()
            familiesById.removeValue(forKey: fontId)
            lock.unlock()
            MglGlyphPathCache.shared.evictFont(fontId)
        }
        return removed
    }

    @discardableResult
    public func unregisterFamily(_ family: String) -> UInt32 {
        markNativeInvoked()
        let familyBytes = Array(family.utf8)
        guard !familyBytes.isEmpty else { return 0 }
        let removed = familyBytes.withUnsafeBufferPointer { buf in
            mgl_font_unregister_family(buf.baseAddress, UInt(buf.count))
        }
        if removed > 0 {
            lock.lock()
            let ids = familiesById.filter { $0.value == family }.map(\.key)
            for id in ids {
                familiesById.removeValue(forKey: id)
            }
            lock.unlock()
            for id in ids {
                MglGlyphPathCache.shared.evictFont(id)
            }
        }
        return removed
    }

    public var fontCount: UInt32 {
        markNativeInvoked()
        return mgl_font_count()
    }

    public func glyphCount(for fontId: UInt32) -> UInt32 {
        markNativeInvoked()
        return mgl_font_glyph_count(fontId)
    }

    public func clearAll() {
        markNativeInvoked()
        mgl_font_clear_all()
        lock.lock()
        familiesById.removeAll()
        lock.unlock()
        MglGlyphPathCache.shared.clear()
    }

    /// Immediately clears the Rust global `ParagraphShapeCache`.
    public func clearShapeCache() {
        markNativeInvoked()
        mgl_shape_cache_clear()
    }

    /// Sets the maximum entry capacity for the Rust global `ParagraphShapeCache`.
    /// Passing `0` disables caching and releases cached memory immediately.
    public func setShapeCacheCapacity(_ maxEntries: Int) {
        markNativeInvoked()
        mgl_shape_cache_set_capacity(UInt(max(0, maxEntries)))
    }

    /// One-line memory pressure handler for iOS Keyboard Extensions (`didReceiveMemoryWarning`).
    public func handleMemoryWarning(shapeCacheLimit: Int = 32, glyphCacheLimit: Int = 0) {
        setShapeCacheCapacity(shapeCacheLimit)
        clearShapeCache()
        MglGlyphPathCache.shared.trim(maxEntries: glyphCacheLimit)
    }
}
