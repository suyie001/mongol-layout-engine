import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart';

import '../ffi/native_loader.dart';
import '../rendering/glyph_path_cache.dart';

/// Registry for dynamically loading standard Unicode OpenType Mongolian fonts
/// into the Rust `mgl_core` engine from Flutter assets, files, or raw memory bytes.
final class MglFontRegistry {
  MglFontRegistry._();

  static final Map<int, String> _registeredFamiliesById = <int, String>{};

  /// The currently active default `font_id` in Rust, or `null` if none registered
  /// (note: checking when FFI is unloaded returns `null` without loading Rust FFI).
  static int? get defaultFontId {
    if (!MglNativeLoader.isLoaded) {
      return null;
    }
    final id = MglNativeLoader.bindings.mgl_font_default_id();
    return id == 0 ? null : id;
  }

  /// Returns `true` if [family] corresponds to a font registered in this registry.
  ///
  /// Safe to call even before FFI initialization.
  static bool isRegisteredFamily(String? family) {
    if (family == null || family.isEmpty) {
      return false;
    }
    final target = family.toLowerCase();
    for (final registered in _registeredFamiliesById.values) {
      if (registered.toLowerCase() == target) {
        return true;
      }
    }
    return false;
  }

  /// Loads a font asset via [rootBundle] (or [bundle]) and registers it in Rust.
  static Future<int> registerAsset({
    required String family,
    required String assetPath,
    FontWeight weight = FontWeight.w400,
    bool italic = false,
    int fontIndex = 0,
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
      fontIndex: fontIndex,
      isDefault: isDefault,
    );
  }

  /// Reads an OpenType font file from [filePath] and registers it in Rust.
  static Future<int> registerFile({
    required String family,
    required String filePath,
    FontWeight weight = FontWeight.w400,
    bool italic = false,
    int fontIndex = 0,
    bool isDefault = false,
  }) async {
    final bytes = await File(filePath).readAsBytes();
    return registerBytes(
      family: family,
      bytes: bytes,
      weight: weight,
      italic: italic,
      fontIndex: fontIndex,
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
    int fontIndex = 0,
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

      final fontId = MglNativeLoader.bindings.mgl_font_register_ex(
        familyPtr,
        familyBytes.length,
        weight.value,
        italic,
        fontIndex,
        isDefault,
        dataPtr,
        bytes.length,
      );
      if (fontId == 0) {
        throw StateError('Rust mgl_font_register_ex rejected font "$family".');
      }
      _registeredFamiliesById[fontId] = family;
      return fontId;
    } finally {
      calloc.free(familyPtr);
      calloc.free(dataPtr);
    }
  }

  /// Designates an already registered [fontId] as the default font.
  static bool setDefault(int fontId) =>
      MglNativeLoader.bindings.mgl_font_set_default(fontId);

  /// Replaces the Tier 2 in-Rust fallback font chain.
  static void setFallbackChain(List<int> fontIds) {
    if (fontIds.isEmpty) {
      MglNativeLoader.bindings.mgl_font_set_fallback_chain(nullptr, 0);
      return;
    }
    final ptr = calloc<Uint32>(fontIds.length);
    try {
      ptr.asTypedList(fontIds.length).setAll(0, fontIds);
      MglNativeLoader.bindings.mgl_font_set_fallback_chain(ptr, fontIds.length);
    } finally {
      calloc.free(ptr);
    }
  }

  /// Appends [fontId] to the Tier 2 fallback chain.
  static bool addFallback(int fontId) =>
      MglNativeLoader.bindings.mgl_font_add_fallback(fontId);

  /// Unregisters a font by [fontId], frees its bytes in Rust, and evicts cached paths.
  static bool unregister(int fontId) {
    final removed = MglNativeLoader.bindings.mgl_font_unregister(fontId);
    if (removed) {
      _registeredFamiliesById.remove(fontId);
      GlyphPathCache.shared.evictFont(fontId);
    }
    return removed;
  }

  /// Unregisters all registered faces matching [family] and returns the removed count.
  static int unregisterFamily(String family) {
    final familyBytes = utf8.encode(family);
    if (familyBytes.isEmpty) {
      return 0;
    }
    final familyPtr = calloc<Uint8>(familyBytes.length);
    try {
      familyPtr.asTypedList(familyBytes.length).setAll(0, familyBytes);
      final removedCount = MglNativeLoader.bindings.mgl_font_unregister_family(
        familyPtr,
        familyBytes.length,
      );
      if (removedCount > 0) {
        final idsToEvict = _registeredFamiliesById.entries
            .where((entry) => entry.value == family)
            .map((entry) => entry.key)
            .toList(growable: false);
        for (final id in idsToEvict) {
          _registeredFamiliesById.remove(id);
          GlyphPathCache.shared.evictFont(id);
        }
      }
      return removedCount;
    } finally {
      calloc.free(familyPtr);
    }
  }

  /// Returns the number of fonts currently registered in Rust.
  static int get fontCount => MglNativeLoader.bindings.mgl_font_count();

  /// Returns the glyph count (`maxp.numGlyphs`) for [fontId], or `0` if absent.
  static int glyphCount(int fontId) =>
      MglNativeLoader.bindings.mgl_font_glyph_count(fontId);

  /// Clears all registered fonts from Rust memory and clears cached glyph paths.
  static void clearAll() {
    MglNativeLoader.bindings.mgl_font_clear_all();
    _registeredFamiliesById.clear();
    GlyphPathCache.shared.clear();
  }
}
