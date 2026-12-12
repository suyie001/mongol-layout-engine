import Foundation

/// Layout writing direction controlling whether text delegates to native horizontal
/// Apple text controls (zero Rust FFI calls) or the Rust TB-LR Mongolian engine.
public enum MglWritingMode: Sendable, Hashable {
    /// Standard horizontal layout routed directly to native SwiftUI/UIKit/AppKit.
    case horizontalTb
    /// Traditional Mongolian top-to-bottom, left-to-right vertical columns via Rust FFI.
    case verticalLr
    /// Automatically chooses `.verticalLr` when the first non-whitespace,
    /// non-punctuation scalar belongs to the Mongolian Unicode blocks.
    case auto
}

/// Resolves `.auto` purely in Swift without touching any Rust FFI symbol.
public func mglResolveWritingMode(text: String, mode: MglWritingMode) -> MglWritingMode {
    guard mode == .auto else { return mode }
    for scalar in text.unicodeScalars {
        let v = scalar.value
        if mglIsSkippableLeadingScalar(v) {
            continue
        }
        return mglIsMongolianScalar(v) ? .verticalLr : .horizontalTb
    }
    return .horizontalTb
}

@inline(__always)
private func mglIsMongolianScalar(_ v: UInt32) -> Bool {
    (0x1800...0x18AF).contains(v) || (0x11660...0x1167F).contains(v)
}

@inline(__always)
private func mglIsSkippableLeadingScalar(_ v: UInt32) -> Bool {
    if v <= 0x20 || v == 0x00A0 || v == 0x202F || (0x2000...0x200F).contains(v) || v == 0x3000 {
        return true
    }
    return (0x21...0x2F).contains(v)
        || (0x3A...0x40).contains(v)
        || (0x5B...0x60).contains(v)
        || (0x7B...0x7E).contains(v)
}
