import 'dart:convert';
import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import '../ffi/native_loader.dart';

/// Character encoding of Traditional Mongolian text.
enum MglEncoding {
  /// Standard Unicode Mongolian (`U+1800–U+18AF` / `U+11660–U+1167F`).
  unicode,

  /// Menksoft PUA presentation forms (`U+E234–U+E34F`, 蒙科立).
  menksoft,

  /// Z52 Mongolian encoding.
  z52,
}

/// Strategy for rendering non-Unicode Mongolian encodings.
enum MglEncodingMode {
  /// Transcode Menksoft/Z52 input into standard Unicode before OpenType shaping & layout.
  transcodeToUnicode,

  /// Keep raw legacy codepoints untouched and route directly to a legacy font
  /// as Mongolian vertical TB-LR runs (for A/B comparison and legacy font rendering).
  directRender,
}

/// Native Rust-backed Mongolian encoding detector and bidirectional converter.
final class MglEncodingConverter {
  MglEncodingConverter._();

  /// Detects the dominant Mongolian encoding in [text] (`unicode` or `menksoft`).
  static MglEncoding detect(String text) {
    if (text.isEmpty) return MglEncoding.unicode;
    final bytes = utf8.encode(text);
    final ptr = calloc<Uint8>(bytes.length);
    try {
      ptr.asTypedList(bytes.length).setAll(0, bytes);
      final code = MglNativeLoader.bindings.mgl_detect_encoding(ptr, bytes.length);
      return _fromCode(code);
    } finally {
      calloc.free(ptr);
    }
  }

  /// Converts [text] from [from] encoding into [to] encoding.
  static String convert(
    String text, {
    required MglEncoding from,
    required MglEncoding to,
  }) {
    if (from == to || text.isEmpty) return text;
    final bytes = utf8.encode(text);
    final inPtr = calloc<Uint8>(bytes.length);
    final outLenPtr = calloc<UintPtr>(1);
    Pointer<Uint8> outPtr = nullptr;
    try {
      inPtr.asTypedList(bytes.length).setAll(0, bytes);
      outPtr = MglNativeLoader.bindings.mgl_convert_encoding(
        inPtr,
        bytes.length,
        from.index,
        to.index,
        outLenPtr,
      );
      if (outPtr == nullptr) return text;
      final outLen = outLenPtr.value;
      if (outLen == 0) return '';
      final copied = Uint8List.fromList(outPtr.asTypedList(outLen));
      return utf8.decode(copied, allowMalformed: true);
    } finally {
      if (outPtr != nullptr) {
        MglNativeLoader.bindings.mgl_string_free(outPtr, outLenPtr.value);
      }
      calloc.free(inPtr);
      calloc.free(outLenPtr);
    }
  }

  static MglEncoding _fromCode(int code) {
    switch (code) {
      case 1:
        return MglEncoding.menksoft;
      case 2:
        return MglEncoding.z52;
      default:
        return MglEncoding.unicode;
    }
  }
}
