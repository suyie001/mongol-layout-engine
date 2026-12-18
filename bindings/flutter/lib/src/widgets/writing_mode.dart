/// Layout writing direction controlling which engine handles text rendering.
enum WritingMode {
  /// Standard horizontal layout delegated directly to Flutter (zero FFI load).
  horizontalTb,

  /// Traditional Mongolian top-to-bottom, left-to-right columns via Rust FFI.
  verticalLr,

  /// Automatically picks [verticalLr] when the first non-whitespace,
  /// non-punctuation rune belongs to the Mongolian Unicode blocks.
  auto,
}

/// Resolves [WritingMode.auto] against [text] without loading native FFI.
WritingMode resolveWritingMode(String text, WritingMode mode) {
  if (mode != WritingMode.auto) {
    return mode;
  }
  for (final rune in text.runes) {
    if (_isSkippableLeadingRune(rune)) {
      continue;
    }
    return _isMongolianRune(rune)
        ? WritingMode.verticalLr
        : WritingMode.horizontalTb;
  }
  return WritingMode.horizontalTb;
}

bool _isMongolianRune(int rune) {
  return (rune >= 0x1800 && rune <= 0x18AF) ||
      (rune >= 0x11660 && rune <= 0x1167F) ||
      (rune >= 0xE234 && rune <= 0xE34F); // Menksoft PUA Mongolian
}

bool _isSkippableLeadingRune(int rune) {
  if (rune <= 0x20 ||
      rune == 0x00A0 ||
      rune == 0x202F ||
      (rune >= 0x2000 && rune <= 0x200F) ||
      rune == 0x3000) {
    return true;
  }
  // Common ASCII punctuation/symbols before first script character.
  return (rune >= 0x21 && rune <= 0x2F) ||
      (rune >= 0x3A && rune <= 0x40) ||
      (rune >= 0x5B && rune <= 0x60) ||
      (rune >= 0x7B && rune <= 0x7E);
}
