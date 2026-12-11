import 'dart:typed_data';

/// Bidirectional O(1) byte/code-unit offset mapper between UTF-16 ([String])
/// indices and Rust UTF-8 byte offsets, supporting supplementary-plane
/// surrogate pairs (e.g., `𠮷`, `𰻞`, `🎯`, `👨‍👩‍👧‍👦`).
final class Utf8Utf16Mapper {
  Utf8Utf16Mapper(this.text) {
    final u16Len = text.length;
    var u8Total = 0;
    for (final rune in text.runes) {
      u8Total += _utf8ByteLen(rune);
    }
    _utf16ToUtf8 = Uint32List(u16Len + 1);
    _utf8ToUtf16 = Uint32List(u8Total + 1);

    var u16 = 0;
    var u8 = 0;
    for (final rune in text.runes) {
      final cpU16 = rune > 0xFFFF ? 2 : 1;
      final cpU8 = _utf8ByteLen(rune);
      for (var i = 0; i < cpU16; i++) {
        _utf16ToUtf8[u16 + i] = u8;
      }
      for (var j = 0; j < cpU8; j++) {
        _utf8ToUtf16[u8 + j] = u16;
      }
      u16 += cpU16;
      u8 += cpU8;
    }
    _utf16ToUtf8[u16] = u8;
    _utf8ToUtf16[u8] = u16;
    utf8Length = u8;
  }

  final String text;
  late final int utf8Length;
  late final Uint32List _utf16ToUtf8;
  late final Uint32List _utf8ToUtf16;

  static int _utf8ByteLen(int rune) {
    if (rune <= 0x7F) return 1;
    if (rune <= 0x7FF) return 2;
    if (rune <= 0xFFFF) return 3;
    return 4;
  }

  /// Maps a Dart UTF-16 offset into a valid Rust UTF-8 byte offset.
  int utf16ToUtf8(int utf16Offset) {
    if (utf16Offset <= 0) return 0;
    if (utf16Offset >= text.length) return utf8Length;
    return _utf16ToUtf8[utf16Offset];
  }

  /// Maps a Rust UTF-8 byte offset back into a valid UTF-16 code-unit boundary.
  int utf8ToUtf16(int utf8Offset) {
    if (utf8Offset <= 0) return 0;
    if (utf8Offset >= utf8Length) return text.length;
    return _utf8ToUtf16[utf8Offset];
  }

  /// Snaps [offset] to a valid code-point boundary in [text] (never inside a surrogate pair).
  int clampUtf16Boundary(int offset) {
    if (offset <= 0) return 0;
    if (offset >= text.length) return text.length;
    return _utf8ToUtf16[_utf16ToUtf8[offset]];
  }

  /// Returns the start UTF-16 offset of the code point immediately before [utf16Offset].
  int previousCodePointOffset(int utf16Offset) {
    final cur = clampUtf16Boundary(utf16Offset);
    if (cur <= 0) return 0;
    var prev = cur - 1;
    final unit = text.codeUnitAt(prev);
    if (unit >= 0xDC00 && unit <= 0xDFFF && prev > 0) {
      final lead = text.codeUnitAt(prev - 1);
      if (lead >= 0xD800 && lead <= 0xDBFF) {
        prev--;
      }
    }
    return prev;
  }

  /// Returns the end UTF-16 offset of the code point starting at [utf16Offset].
  int nextCodePointOffset(int utf16Offset) {
    final cur = clampUtf16Boundary(utf16Offset);
    if (cur >= text.length) return text.length;
    final unit = text.codeUnitAt(cur);
    if (unit >= 0xD800 && unit <= 0xDBFF && cur + 1 < text.length) {
      final trail = text.codeUnitAt(cur + 1);
      if (trail >= 0xDC00 && trail <= 0xDFFF) {
        return cur + 2;
      }
    }
    return cur + 1;
  }

  /// Moves forward (`delta > 0`) or backward (`delta < 0`) by visual clusters
  /// (keeping FVS1–4, variation selectors, combining marks, and Emoji ZWJ intact).
  int moveClusterStep(int utf16Offset, int delta) {
    var cur = clampUtf16Boundary(utf16Offset);
    if (delta == 0 || text.isEmpty) return cur;

    if (delta > 0) {
      for (var step = 0; step < delta && cur < text.length; step++) {
        cur = nextCodePointOffset(cur);
        // Handle CRLF cleanly as a single break.
        if (cur > 0 &&
            cur < text.length &&
            text.codeUnitAt(cur - 1) == 0x0D &&
            text.codeUnitAt(cur) == 0x0A) {
          cur++;
          continue;
        }
        while (cur < text.length) {
          final cp = _codePointAt(cur);
          if (_isClusterContinuation(cp)) {
            cur = nextCodePointOffset(cur);
            continue;
          }
          if (cp == 0x200D) {
            final afterZwj = nextCodePointOffset(cur);
            if (afterZwj < text.length) {
              cur = nextCodePointOffset(afterZwj);
              continue;
            }
          }
          break;
        }
      }
      return cur;
    }

    for (var step = 0; step < -delta && cur > 0; step++) {
      while (cur > 0) {
        final prev = previousCodePointOffset(cur);
        final cp = _codePointAt(prev);
        cur = prev;
        if (_isClusterContinuation(cp)) {
          continue;
        }
        if (cur > 0) {
          final before = previousCodePointOffset(cur);
          if (_codePointAt(before) == 0x200D) {
            cur = before;
            continue;
          }
          if (text.codeUnitAt(before) == 0x0D &&
              text.codeUnitAt(cur) == 0x0A) {
            cur = before;
          }
        }
        break;
      }
    }
    return cur;
  }

  int _codePointAt(int utf16Offset) {
    final first = text.codeUnitAt(utf16Offset);
    if (first >= 0xD800 && first <= 0xDBFF && utf16Offset + 1 < text.length) {
      final second = text.codeUnitAt(utf16Offset + 1);
      if (second >= 0xDC00 && second <= 0xDFFF) {
        return 0x10000 + ((first - 0xD800) << 10) + (second - 0xDC00);
      }
    }
    return first;
  }

  static bool _isClusterContinuation(int cp) {
    return (cp >= 0x0300 && cp <= 0x036F) ||
        (cp >= 0x180B && cp <= 0x180D) ||
        cp == 0x180F ||
        (cp >= 0x1AB0 && cp <= 0x1AFF) ||
        (cp >= 0x1DC0 && cp <= 0x1DFF) ||
        (cp >= 0xFE00 && cp <= 0xFE0F) ||
        (cp >= 0xFE20 && cp <= 0xFE2F) ||
        (cp >= 0x1F3FB && cp <= 0x1F3FF) ||
        cp == 0x20E3 ||
        (cp >= 0xE0100 && cp <= 0xE01EF);
  }
}
