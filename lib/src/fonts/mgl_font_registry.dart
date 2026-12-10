import 'dart:convert';
import 'dart:ffi';

import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart';

import '../ffi/native_loader.dart';

/// Registry for dynamically loading standard Unicode OpenType Mongolian fonts
/// into the Rust `mgl_core` engine from Flutter assets or raw memory bytes.
final class MglFontRegistry {
  MglFontRegistry._();

  static int? _defaultFontId;

  /// The currently designated default `font_id`, if any.
  static int? get defaultFontId => _defaultFontId;

  /// Loads a font asset via [rootBundle] (or [bundle]) and registers it in Rust.
  static Future<int> registerAsset({
    required String family,
    required String assetPath,
    FontWeight weight = FontWeight.w400,
    bool italic = false,
    bool isDefault = false,
    AssetBundle? bundle,
  }) async {
    final byteData = await (bundle ?? rootBundle).load(assetPath);
    final bytes = byteData.buffer.asUint8List(
      byteData.offsetInBytes,
      byteData.lengthInBytes,
    );
    return registerBytes(
      family: family,
      bytes: bytes,
      weight: weight,
      italic: italic,
      isDefault: isDefault,
    );
  }

  /// Registers raw OpenType font [bytes] in Rust and returns a positive `font_id`.
  ///
  /// Throws a [StateError] if [family] is empty, [bytes] is empty, or the
  /// font cannot be parsed by `skrifa`.
  static int registerBytes({
    required String family,
    required Uint8List bytes,
    FontWeight weight = FontWeight.w400,
    bool italic = false,
    bool isDefault = false,
  }) {
    final familyBytes = utf8.encode(family);
    if (familyBytes.isEmpty) {
      throw StateError('Font family must not be empty.');
    }
    if (bytes.isEmpty) {
      throw StateError('Font bytes must not be empty.');
    }

    final familyPtr = calloc<Uint8>(familyBytes.length);
    final dataPtr = calloc<Uint8>(bytes.length);
    try {
      familyPtr.asTypedList(familyBytes.length).setAll(0, familyBytes);
      dataPtr.asTypedList(bytes.length).setAll(0, bytes);

      final fontId = MglNativeLoader.bindings.mgl_font_register(
        familyPtr,
        familyBytes.length,
        weight.value,
        italic,
        dataPtr,
        bytes.length,
      );
      if (fontId == 0) {
        throw StateError('Rust mgl_font_register rejected font "$family".');
      }
      if (isDefault || _defaultFontId == null) {
        _defaultFontId = fontId;
      }
      return fontId;
    } finally {
      calloc.free(familyPtr);
      calloc.free(dataPtr);
    }
  }

  /// Unregisters a font by [fontId] and frees its retained bytes in Rust.
  static bool unregister(int fontId) {
    final removed = MglNativeLoader.bindings.mgl_font_unregister(fontId);
    if (removed && _defaultFontId == fontId) {
      _defaultFontId = null;
    }
    return removed;
  }

  /// Returns the number of fonts currently registered in Rust.
  static int get fontCount => MglNativeLoader.bindings.mgl_font_count();

  /// Returns the glyph count (`maxp.numGlyphs`) for [fontId], or `0` if absent.
  static int glyphCount(int fontId) =>
      MglNativeLoader.bindings.mgl_font_glyph_count(fontId);

  /// Clears all registered fonts from Rust memory.
  static void clearAll() {
    MglNativeLoader.bindings.mgl_font_clear_all();
    _defaultFontId = null;
  }
}
