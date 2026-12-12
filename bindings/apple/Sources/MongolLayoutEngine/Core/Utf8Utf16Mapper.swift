import Foundation

/// Bidirectional O(1) offset mapper between UTF-16 (`NSString` / `NSRange`) code units
/// and Rust UTF-8 byte offsets, preserving supplementary-plane surrogate pairs.
public final class MglUtf8Utf16Mapper: @unchecked Sendable {
    public let text: String
    public let utf16Length: Int
    public let utf8Length: Int

    private let utf16ToUtf8Table: [Int]
    private let utf8ToUtf16Table: [Int]
    private let utf16Units: [UInt16]

    public init(text: String) {
        self.text = text
        let units = Array(text.utf16)
        self.utf16Units = units
        self.utf16Length = units.count

        var totalUtf8 = 0
        for scalar in text.unicodeScalars {
            totalUtf8 += Self.utf8Len(scalar.value)
        }
        self.utf8Length = totalUtf8

        var u16ToU8 = Array(repeating: 0, count: units.count + 1)
        var u8ToU16 = Array(repeating: 0, count: totalUtf8 + 1)

        var u16 = 0
        var u8 = 0
        for scalar in text.unicodeScalars {
            let cpU16 = scalar.value > 0xFFFF ? 2 : 1
            let cpU8 = Self.utf8Len(scalar.value)
            for i in 0..<cpU16 {
                u16ToU8[u16 + i] = u8
            }
            for j in 0..<cpU8 {
                u8ToU16[u8 + j] = u16
            }
            u16 += cpU16
            u8 += cpU8
        }
        u16ToU8[u16] = u8
        u8ToU16[u8] = u16

        self.utf16ToUtf8Table = u16ToU8
        self.utf8ToUtf16Table = u8ToU16
    }

    @inline(__always)
    private static func utf8Len(_ v: UInt32) -> Int {
        if v <= 0x7F { return 1 }
        if v <= 0x7FF { return 2 }
        if v <= 0xFFFF { return 3 }
        return 4
    }

    public func utf16ToUtf8(_ offset: Int) -> Int {
        if offset <= 0 { return 0 }
        if offset >= utf16Length { return utf8Length }
        return utf16ToUtf8Table[offset]
    }

    public func utf8ToUtf16(_ offset: Int) -> Int {
        if offset <= 0 { return 0 }
        if offset >= utf8Length { return utf16Length }
        return utf8ToUtf16Table[offset]
    }

    public func clampUtf16Boundary(_ offset: Int) -> Int {
        if offset <= 0 { return 0 }
        if offset >= utf16Length { return utf16Length }
        return utf8ToUtf16Table[utf16ToUtf8Table[offset]]
    }

    public func previousCodePointOffset(_ offset: Int) -> Int {
        let cur = clampUtf16Boundary(offset)
        if cur <= 0 { return 0 }
        var prev = cur - 1
        let unit = utf16Units[prev]
        if (0xDC00...0xDFFF).contains(unit), prev > 0 {
            let lead = utf16Units[prev - 1]
            if (0xD800...0xDBFF).contains(lead) {
                prev -= 1
            }
        }
        return prev
    }

    public func nextCodePointOffset(_ offset: Int) -> Int {
        let cur = clampUtf16Boundary(offset)
        if cur >= utf16Length { return utf16Length }
        let unit = utf16Units[cur]
        if (0xD800...0xDBFF).contains(unit), cur + 1 < utf16Length {
            let trail = utf16Units[cur + 1]
            if (0xDC00...0xDFFF).contains(trail) {
                return cur + 2
            }
        }
        return cur + 1
    }

    public func moveClusterStep(_ offset: Int, delta: Int) -> Int {
        var cur = clampUtf16Boundary(offset)
        if delta == 0 || utf16Length == 0 { return cur }

        if delta > 0 {
            for _ in 0..<delta where cur < utf16Length {
                cur = nextCodePointOffset(cur)
                if cur > 0 && cur < utf16Length && utf16Units[cur - 1] == 0x0D && utf16Units[cur] == 0x0A {
                    cur += 1
                    continue
                }
                while cur < utf16Length {
                    let cp = codePointAt(cur)
                    if Self.isClusterContinuation(cp) {
                        cur = nextCodePointOffset(cur)
                        continue
                    }
                    if cp == 0x200D {
                        let afterZwj = nextCodePointOffset(cur)
                        if afterZwj < utf16Length {
                            cur = nextCodePointOffset(afterZwj)
                            continue
                        }
                    }
                    break
                }
            }
            return cur
        }

        for _ in 0..<(-delta) where cur > 0 {
            while cur > 0 {
                let prev = previousCodePointOffset(cur)
                let cp = codePointAt(prev)
                cur = prev
                if Self.isClusterContinuation(cp) {
                    continue
                }
                if cur > 0 {
                    let before = previousCodePointOffset(cur)
                    if codePointAt(before) == 0x200D {
                        cur = before
                        continue
                    }
                    if utf16Units[before] == 0x0D && utf16Units[cur] == 0x0A {
                        cur = before
                    }
                }
                break
            }
        }
        return cur
    }

    private func codePointAt(_ offset: Int) -> UInt32 {
        let first = UInt32(utf16Units[offset])
        if (0xD800...0xDBFF).contains(first), offset + 1 < utf16Length {
            let second = UInt32(utf16Units[offset + 1])
            if (0xDC00...0xDFFF).contains(second) {
                return 0x10000 + ((first - 0xD800) << 10) + (second - 0xDC00)
            }
        }
        return first
    }

    private static func isClusterContinuation(_ cp: UInt32) -> Bool {
        (0x0300...0x036F).contains(cp)
            || (0x180B...0x180D).contains(cp)
            || cp == 0x180F
            || (0x1AB0...0x1AFF).contains(cp)
            || (0x1DC0...0x1DFF).contains(cp)
            || (0xFE00...0xFE0F).contains(cp)
            || (0xFE20...0xFE2F).contains(cp)
            || (0x1F3FB...0x1F3FF).contains(cp)
            || cp == 0x20E3
            || (0xE0100...0xE01EF).contains(cp)
    }
}
