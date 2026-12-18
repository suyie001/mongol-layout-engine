import 'dart:collection';
import 'dart:convert';
import 'dart:ffi' hide Size;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:ffi/ffi.dart';
import 'package:flutter/widgets.dart';

import '../encoding/mgl_encoding.dart';
import '../ffi/mgl_ffi_bindings.g.dart';
import '../ffi/native_loader.dart';
import '../fonts/mgl_font_registry.dart';
import 'utf8_utf16_mapper.dart';

/// Orientation of a laid-out run within a TB-LR vertical column.
enum MglRunOrientation { rotated, upright, tateChuYoko }

/// Kind of run inside a [MglLayoutLine].
enum MglRunKind { glyphs, fallback, inlineObject, ellipsis }

/// Vertical alignment of runs inside each TB-LR column.
enum VerticalTextAlign {
  /// Top of column (default).
  start,

  /// Vertically centered inside `maxHeight`.
  center,

  /// Bottom of column (`maxHeight`).
  end,

  /// Justified to `maxHeight` by stretching inter-word `U+0020` spaces
  /// (never `U+202F` NNBSP, never on the final column or before hard `\n`).
  justify,
}

/// Lightweight page boundary descriptor produced by [MglPaginator.paginate].
final class MglPageSlice {
  const MglPageSlice({
    required this.pageIndex,
    required this.byteStart,
    required this.byteEnd,
    required this.utf16Start,
    required this.utf16End,
    required this.lineCount,
    required this.width,
    required this.height,
  });

  final int pageIndex;
  final int byteStart;
  final int byteEnd;
  final int utf16Start;
  final int utf16End;
  final int lineCount;
  final double width;
  final double height;
}

/// A single positioned Mongolian/Latin glyph ready for Canvas rendering.
final class MglLayoutGlyph {
  const MglLayoutGlyph({
    required this.glyphId,
    required this.clusterStart,
    required this.clusterEnd,
    required this.x,
    required this.y,
    required this.advance,
    required this.xOffset,
    required this.yOffset,
  });

  final int glyphId;
  final int clusterStart;
  final int clusterEnd;
  final double x;
  final double y;
  final double advance;
  final double xOffset;
  final double yOffset;
}

/// A laid-out run positioned inside a vertical column.
final class MglLayoutRun {
  const MglLayoutRun({
    required this.byteStart,
    required this.byteEnd,
    required this.spanIndex,
    required this.x,
    required this.y,
    required this.width,
    required this.height,
    required this.kind,
    required this.orientation,
    required this.refId,
    required this.fontSize,
    required this.glyphs,
    this.weight = 400,
    this.centralSpineEm = 0.40,
    this.fallbackParagraph,
  });

  final int byteStart;
  final int byteEnd;
  final int spanIndex;
  final double x;
  final double y;
  final double width;
  final double height;
  final MglRunKind kind;
  final MglRunOrientation orientation;

  /// `font_id` for [MglRunKind.glyphs], `fallback_id` for [MglRunKind.fallback],
  /// or 1-based widget index for [MglRunKind.inlineObject].
  final int refId;

  /// Font weight (`100..=900`), forwarded to Variable Font `wght` outline extraction.
  final int weight;
  final double fontSize;

  /// Dynamic vertical spine offset in em units computed from the font's Nirugu/metrics.
  final double centralSpineEm;
  final List<MglLayoutGlyph> glyphs;
  final ui.Paragraph? fallbackParagraph;
}

/// Metrics and runs for a single TB-LR vertical column.
final class MglLayoutLine {
  const MglLayoutLine({
    required this.lineIndex,
    required this.byteStart,
    required this.byteEnd,
    required this.rangeWithBreakEnd,
    required this.x,
    required this.width,
    required this.height,
    required this.centerBaselineX,
    required this.runs,
  });

  final int lineIndex;
  final int byteStart;
  final int byteEnd;
  final int rangeWithBreakEnd;
  final double x;
  final double width;
  final double height;
  final double centerBaselineX;
  final List<MglLayoutRun> runs;
}

/// Snapshot of a complete two-phase Rust + Flutter TB-LR paragraph layout.
final class MglLayoutResult {
  const MglLayoutResult({
    required this.width,
    required this.height,
    required this.lines,
    required this.spanStyles,
    this.didExceedMaxLines = false,
    this.consumedByteEnd = 0,
  });

  final double width;
  final double height;
  final List<MglLayoutLine> lines;
  final List<TextStyle> spanStyles;
  final bool didExceedMaxLines;
  final int consumedByteEnd;
}

/// Retains a laid-out Rust `MglLayoutHandle` alongside its [result] and [mapper]
/// for interactive queries (`hitTest`, `caretRect`, `selectionBoxes`, `wordBoundary`).
///
/// Call [dispose] when done (backed by a safety [Finalizer]).
final class MglLayoutSession implements Finalizable {
  MglLayoutSession._({
    required this.result,
    required this.mapper,
    required Pointer<MglLayoutHandle> handle,
  }) : _handle = handle {
    _finalizer.attach(this, handle, detach: this);
  }

  static final Finalizer<Pointer<MglLayoutHandle>> _finalizer =
      Finalizer<Pointer<MglLayoutHandle>>((ptr) {
        if (ptr != nullptr && MglNativeLoader.isLoaded) {
          MglNativeLoader.bindings.mgl_layout_free(ptr);
        }
      });

  final MglLayoutResult result;
  final Utf8Utf16Mapper mapper;
  Pointer<MglLayoutHandle> _handle;
  bool _disposed = false;

  /// Maps a local paragraph coordinate to the nearest UTF-16 [TextPosition].
  TextPosition hitTest(Offset localPosition) {
    _ensureOpen();
    final res = MglNativeLoader.bindings.mgl_layout_hit_test(
      _handle,
      localPosition.dx,
      localPosition.dy,
    );
    return TextPosition(
      offset: mapper.utf8ToUtf16(res.byte_offset),
      affinity: res.affinity == 0
          ? TextAffinity.upstream
          : TextAffinity.downstream,
    );
  }

  /// Returns the horizontal short-bar caret [Rect] for a UTF-16 [utf16Offset].
  Rect caretRectForOffset(int utf16Offset) {
    _ensureOpen();
    final utf8Byte = mapper.utf16ToUtf8(utf16Offset);
    final r = MglNativeLoader.bindings.mgl_layout_caret_rect(_handle, utf8Byte);
    return Rect.fromLTWH(r.x, r.y, r.width, r.height);
  }

  /// Returns one vertical selection [Rect] per column covered by `[startUtf16, endUtf16)`.
  List<Rect> selectionBoxesForRange(int startUtf16, int endUtf16) {
    _ensureOpen();
    final lo = mapper.utf16ToUtf8(startUtf16);
    final hi = mapper.utf16ToUtf8(endUtf16);
    if (lo == hi) {
      return const <Rect>[];
    }
    final bindings = MglNativeLoader.bindings;
    final listHandle = bindings.mgl_layout_selection_boxes(_handle, lo, hi);
    if (listHandle == nullptr) {
      return const <Rect>[];
    }
    try {
      final count = bindings.mgl_rect_list_len(listHandle);
      if (count == 0) {
        return const <Rect>[];
      }
      final ptr = bindings.mgl_rect_list_ptr(listHandle);
      if (ptr == nullptr) {
        return const <Rect>[];
      }
      return List<Rect>.generate(count, (i) {
        final r = ptr[i];
        return Rect.fromLTWH(r.x, r.y, r.width, r.height);
      }, growable: false);
    } finally {
      bindings.mgl_rect_list_free(listHandle);
    }
  }

  /// Returns the Mongolian NNBSP-preserving word [TextRange] around [utf16Offset].
  TextRange wordBoundaryAt(int utf16Offset) {
    _ensureOpen();
    final utf8Byte = mapper.utf16ToUtf8(utf16Offset);
    final range = MglNativeLoader.bindings.mgl_layout_word_boundary(
      _handle,
      utf8Byte,
    );
    return TextRange(
      start: mapper.utf8ToUtf16(range.start),
      end: mapper.utf8ToUtf16(range.end),
    );
  }

  /// Moves the caret vertically (`+1` down, `-1` up) along the text stream
  /// while respecting multi-code-unit Emoji / Mongolian FVS clusters.
  int moveCaretVertically(int utf16Offset, int delta) {
    return mapper.moveClusterStep(utf16Offset, delta);
  }

  /// Moves the caret horizontally across TB-LR columns (`+1` right, `-1` left)
  /// while preserving vertical Y alignment.
  int moveCaretHorizontally(int utf16Offset, int columnDelta) {
    if (result.lines.isEmpty || columnDelta == 0) {
      return mapper.clampUtf16Boundary(utf16Offset);
    }
    final caret = caretRectForOffset(utf16Offset);
    var curLine = 0;
    var bestDx = double.infinity;
    for (var i = 0; i < result.lines.length; i++) {
      final d = (caret.left - result.lines[i].x).abs();
      if (d < bestDx) {
        bestDx = d;
        curLine = i;
      }
    }
    final targetIdx = (curLine + columnDelta).clamp(0, result.lines.length - 1);
    if (targetIdx == curLine) {
      final line = result.lines[curLine];
      return mapper.utf8ToUtf16(
        columnDelta < 0 ? line.byteStart : line.byteEnd,
      );
    }
    final targetLine = result.lines[targetIdx];
    return hitTest(Offset(targetLine.centerBaselineX, caret.top + 0.5)).offset;
  }

  void _ensureOpen() {
    if (_disposed || _handle == nullptr) {
      throw StateError('MglLayoutSession has already been disposed.');
    }
  }

  /// Releases the underlying Rust layout handle.
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _finalizer.detach(this);
    if (_handle != nullptr) {
      MglNativeLoader.bindings.mgl_layout_free(_handle);
      _handle = nullptr;
    }
  }
}

/// Coordinates two-phase TB-LR vertical layout between Rust (`mgl_ffi`) and
/// Flutter system font measurement (`ui.Paragraph`).
final class VerticalLayoutCoordinator {
  VerticalLayoutCoordinator._();

  static final _FallbackParagraphCache _fallbackCache =
      _FallbackParagraphCache(maxEntries: 1024);

  /// Clears the shared LRU cache of measured system-fallback [ui.Paragraph]s.
  static void clearFallbackCache() => _fallbackCache.clear();

  /// Executes Stage A (`mgl_itemize_and_shape`) -> Dart fallback measurement ->
  /// Stage B (`mgl_layout_lines_v2`) and returns an immutable [MglLayoutResult].
  static MglLayoutResult layout({
    required InlineSpan textSpan,
    required TextStyle defaultStyle,
    required double maxHeight,
    double maxWidth = double.infinity,
    int? maxLines,
    String? ellipsis,
    VerticalTextAlign textAlign = VerticalTextAlign.start,
    double lineHeightFactor = 1.2,
    double columnSpacing = 0.0,
    double paragraphSpacing = 0.0,
    double letterSpacing = 0.0,
    double wordSpacing = 0.0,
    double firstLineIndent = 0.0,
    double hangingIndent = 0.0,
    double tabSize = 0.0,
    int autoTateChuYokoDigits = 0,
    String? language,
    MglEncoding encoding = MglEncoding.unicode,
    MglEncodingMode encodingMode = MglEncodingMode.transcodeToUnicode,
    List<Size> widgetSpanSizes = const <Size>[],
  }) {
    final session = createSession(
      textSpan: textSpan,
      defaultStyle: defaultStyle,
      maxHeight: maxHeight,
      maxWidth: maxWidth,
      maxLines: maxLines,
      ellipsis: ellipsis,
      textAlign: textAlign,
      lineHeightFactor: lineHeightFactor,
      columnSpacing: columnSpacing,
      paragraphSpacing: paragraphSpacing,
      letterSpacing: letterSpacing,
      wordSpacing: wordSpacing,
      firstLineIndent: firstLineIndent,
      hangingIndent: hangingIndent,
      tabSize: tabSize,
      autoTateChuYokoDigits: autoTateChuYokoDigits,
      language: language,
      encoding: encoding,
      encodingMode: encodingMode,
      widgetSpanSizes: widgetSpanSizes,
    );
    try {
      return session.result;
    } finally {
      session.dispose();
    }
  }

  /// Lightweight pure size measurement via `mgl_measure_size` without materializing
  /// positioned runs or glyph arrays.
  static Size measureSize({
    required InlineSpan textSpan,
    required TextStyle defaultStyle,
    required double maxHeight,
    double maxWidth = double.infinity,
    int? maxLines,
    String? ellipsis,
    VerticalTextAlign textAlign = VerticalTextAlign.start,
    double lineHeightFactor = 1.2,
    double columnSpacing = 0.0,
    double paragraphSpacing = 0.0,
    double letterSpacing = 0.0,
    double wordSpacing = 0.0,
    double firstLineIndent = 0.0,
    double hangingIndent = 0.0,
    double tabSize = 0.0,
    int autoTateChuYokoDigits = 0,
    String? language,
    MglEncoding encoding = MglEncoding.unicode,
    MglEncodingMode encodingMode = MglEncodingMode.transcodeToUnicode,
    List<Size> widgetSpanSizes = const <Size>[],
  }) {
    final flat = _flattenInlineSpan(textSpan, defaultStyle, widgetSpanSizes);
    final utf8Bytes = flat.utf8Bytes;
    final flatSpans = flat.spans;
    final defaultFontSize = defaultStyle.fontSize ?? 16.0;
    final bindings = MglNativeLoader.bindings;
    final nativeAllocations = <Pointer<NativeType>>[];

    Pointer<Uint8> allocBytes(Uint8List bytes) {
      final count = bytes.isEmpty ? 1 : bytes.length;
      final ptr = calloc<Uint8>(count);
      nativeAllocations.add(ptr);
      if (bytes.isNotEmpty) {
        ptr.asTypedList(bytes.length).setAll(0, bytes);
      }
      return ptr;
    }

    Pointer<MglShapedHandle> shapedHandle = nullptr;
    try {
      final shaped = _shapeAndMeasureFallbacks(
        bindings: bindings,
        utf8Bytes: utf8Bytes,
        flatSpans: flatSpans,
        defaultStyle: defaultStyle,
        defaultFontSize: defaultFontSize,
        lineHeightFactor: lineHeightFactor,
        autoTateChuYokoDigits: autoTateChuYokoDigits,
        language: language,
        encoding: encoding,
        encodingMode: encodingMode,
        allocBytes: allocBytes,
        nativeAllocations: nativeAllocations,
      );
      shapedHandle = shaped.handle;
      final cfgPtr = _allocConfig(
        maxHeight: maxHeight,
        maxWidth: maxWidth,
        maxLines: maxLines,
        ellipsis: ellipsis,
        textAlign: textAlign,
        columnSpacing: columnSpacing,
        paragraphSpacing: paragraphSpacing,
        letterSpacing: letterSpacing,
        wordSpacing: wordSpacing,
        firstLineIndent: firstLineIndent,
        hangingIndent: hangingIndent,
        tabSize: tabSize,
        defaultFontSize: defaultFontSize,
        lineHeightFactor: lineHeightFactor,
        caretThickness: 2.0,
        allocBytes: allocBytes,
        nativeAllocations: nativeAllocations,
      );
      final sz = bindings.mgl_measure_size(
        shapedHandle,
        shaped.extPtr,
        shaped.fbCount,
        cfgPtr,
      );
      return Size(sz.width, sz.height);
    } finally {
      if (shapedHandle != nullptr) {
        bindings.mgl_shaped_free(shapedHandle);
      }
      for (final ptr in nativeAllocations) {
        calloc.free(ptr);
      }
    }
  }

  /// Executes Stage A + Stage B (`mgl_layout_lines_v2`) and retains a queryable [MglLayoutSession].
  ///
  /// The caller must call `session.dispose()` when finished.
  static MglLayoutSession createSession({
    required InlineSpan textSpan,
    required TextStyle defaultStyle,
    required double maxHeight,
    double maxWidth = double.infinity,
    int? maxLines,
    String? ellipsis,
    VerticalTextAlign textAlign = VerticalTextAlign.start,
    double lineHeightFactor = 1.2,
    double columnSpacing = 0.0,
    double paragraphSpacing = 0.0,
    double letterSpacing = 0.0,
    double wordSpacing = 0.0,
    double firstLineIndent = 0.0,
    double hangingIndent = 0.0,
    double tabSize = 0.0,
    int autoTateChuYokoDigits = 0,
    String? language,
    MglEncoding encoding = MglEncoding.unicode,
    MglEncodingMode encodingMode = MglEncodingMode.transcodeToUnicode,
    double caretThickness = 2.0,
    List<Size> widgetSpanSizes = const <Size>[],
  }) {
    final flat = _flattenInlineSpan(textSpan, defaultStyle, widgetSpanSizes);
    final utf8Bytes = flat.utf8Bytes;
    final flatSpans = flat.spans;
    final mapper = Utf8Utf16Mapper(flat.plainText);
    final defaultFontSize = defaultStyle.fontSize ?? 16.0;

    final bindings = MglNativeLoader.bindings;
    final nativeAllocations = <Pointer<NativeType>>[];

    Pointer<Uint8> allocBytes(Uint8List bytes) {
      final count = bytes.isEmpty ? 1 : bytes.length;
      final ptr = calloc<Uint8>(count);
      nativeAllocations.add(ptr);
      if (bytes.isNotEmpty) {
        ptr.asTypedList(bytes.length).setAll(0, bytes);
      }
      return ptr;
    }

    Pointer<MglShapedHandle> shapedHandle = nullptr;
    Pointer<MglLayoutHandle> layoutHandle = nullptr;
    var transferOwnership = false;

    try {
      final shaped = _shapeAndMeasureFallbacks(
        bindings: bindings,
        utf8Bytes: utf8Bytes,
        flatSpans: flatSpans,
        defaultStyle: defaultStyle,
        defaultFontSize: defaultFontSize,
        lineHeightFactor: lineHeightFactor,
        autoTateChuYokoDigits: autoTateChuYokoDigits,
        language: language,
        encoding: encoding,
        encodingMode: encodingMode,
        allocBytes: allocBytes,
        nativeAllocations: nativeAllocations,
      );
      shapedHandle = shaped.handle;

      final cfgPtr = _allocConfig(
        maxHeight: maxHeight,
        maxWidth: maxWidth,
        maxLines: maxLines,
        ellipsis: ellipsis,
        textAlign: textAlign,
        columnSpacing: columnSpacing,
        paragraphSpacing: paragraphSpacing,
        letterSpacing: letterSpacing,
        wordSpacing: wordSpacing,
        firstLineIndent: firstLineIndent,
        hangingIndent: hangingIndent,
        tabSize: tabSize,
        defaultFontSize: defaultFontSize,
        lineHeightFactor: lineHeightFactor,
        caretThickness: caretThickness,
        allocBytes: allocBytes,
        nativeAllocations: nativeAllocations,
      );

      // Stage B: compute final TB-LR lines in Rust.
      layoutHandle = bindings.mgl_layout_lines_v2(
        shapedHandle,
        shaped.extPtr,
        shaped.fbCount,
        cfgPtr,
      );
      if (layoutHandle == nullptr) {
        throw StateError('Rust mgl_layout_lines_v2 returned null.');
      }

      final view = bindings.mgl_layout_view(layoutHandle);
      final spanStyles = flatSpans.isEmpty
          ? <TextStyle>[defaultStyle]
          : flatSpans.map((s) => s.style).toList(growable: false);
      final lines = _materializeLines(
        view,
        shaped.fallbackParagraphs,
        spanStyles: spanStyles,
        defaultStyle: defaultStyle,
        ellipsis: ellipsis,
      );
      final result = MglLayoutResult(
        width: view.width,
        height: view.height,
        lines: lines,
        spanStyles: spanStyles,
        didExceedMaxLines: view.did_exceed_max_lines,
        consumedByteEnd: view.consumed_byte_end,
      );

      transferOwnership = true;
      return MglLayoutSession._(
        result: result,
        mapper: mapper,
        handle: layoutHandle,
      );
    } finally {
      if (!transferOwnership && layoutHandle != nullptr) {
        bindings.mgl_layout_free(layoutHandle);
      }
      if (shapedHandle != nullptr) {
        bindings.mgl_shaped_free(shapedHandle);
      }
      for (final ptr in nativeAllocations) {
        calloc.free(ptr);
      }
    }
  }

  static ({
    Pointer<MglShapedHandle> handle,
    Pointer<MglExternalMetricC> extPtr,
    int fbCount,
    Map<int, ui.Paragraph> fallbackParagraphs,
  }) _shapeAndMeasureFallbacks({
    required MglFfiBindings bindings,
    required Uint8List utf8Bytes,
    required List<_FlatSpan> flatSpans,
    required TextStyle defaultStyle,
    required double defaultFontSize,
    required double lineHeightFactor,
    int autoTateChuYokoDigits = 0,
    String? language,
    MglEncoding encoding = MglEncoding.unicode,
    MglEncodingMode encodingMode = MglEncodingMode.transcodeToUnicode,
    required Pointer<Uint8> Function(Uint8List) allocBytes,
    required List<Pointer<NativeType>> nativeAllocations,
  }) {
    final textPtr = allocBytes(utf8Bytes);
    final spanCount = flatSpans.isEmpty ? 1 : flatSpans.length;
    final spansPtr = calloc<MglSpanInput>(spanCount);
    nativeAllocations.add(spansPtr);

    Pointer<Uint8> encodeLang(TextStyle style, List<int> outLen) {
      final tag = language ?? style.locale?.languageCode;
      if (tag != null && tag.isNotEmpty) {
        final bytes = Uint8List.fromList(utf8.encode(tag));
        outLen[0] = bytes.length;
        return allocBytes(bytes);
      }
      outLen[0] = 0;
      return nullptr;
    }

    if (flatSpans.isEmpty) {
      final s = spansPtr[0];
      s.byte_start = 0;
      s.byte_end = 0;
      s.font_family_utf8 = nullptr;
      s.font_family_len = 0;
      s.font_id = 0;
      s.weight = (defaultStyle.fontWeight ?? FontWeight.w400).value;
      s.italic = defaultStyle.fontStyle == FontStyle.italic;
      s.font_size = defaultFontSize;
      s.line_height_factor = lineHeightFactor;
      s.inline_object_id = 0;
      s.inline_width = 0.0;
      s.inline_height = 0.0;
      final lenBox = <int>[0];
      s.language_utf8 = encodeLang(defaultStyle, lenBox);
      s.language_len = lenBox[0];
      s.tate_chu_yoko = false;
      s.encoding = encoding.index;
      s.encoding_mode = encodingMode.index;
    } else {
      for (var i = 0; i < flatSpans.length; i++) {
        final src = flatSpans[i];
        final dst = spansPtr[i];
        dst.byte_start = src.byteStart;
        dst.byte_end = src.byteEnd;

        final fam = src.style.fontFamily;
        if (fam != null && fam.isNotEmpty) {
          final famBytes = Uint8List.fromList(utf8.encode(fam));
          dst.font_family_utf8 = allocBytes(famBytes);
          dst.font_family_len = famBytes.length;
        } else {
          dst.font_family_utf8 = nullptr;
          dst.font_family_len = 0;
        }
        dst.font_id = 0;
        dst.weight = (src.style.fontWeight ?? FontWeight.w400).value;
        dst.italic = src.style.fontStyle == FontStyle.italic;
        dst.font_size = src.style.fontSize ?? defaultFontSize;
        final styleHeight = src.style.height;
        dst.line_height_factor = (styleHeight != null && styleHeight > 0)
            ? styleHeight
            : lineHeightFactor;
        dst.inline_object_id = src.inlineObjectId;
        dst.inline_width = src.inlineWidth;
        dst.inline_height = src.inlineHeight;
        final lenBox = <int>[0];
        dst.language_utf8 = encodeLang(src.style, lenBox);
        dst.language_len = lenBox[0];
        dst.tate_chu_yoko = false;
        dst.encoding = encoding.index;
        dst.encoding_mode = encodingMode.index;
      }
    }

    final shapedHandle = autoTateChuYokoDigits > 0
        ? bindings.mgl_itemize_and_shape_v2(
            utf8Bytes.isEmpty ? nullptr : textPtr,
            utf8Bytes.length,
            spansPtr,
            flatSpans.length,
            autoTateChuYokoDigits.clamp(0, 4),
          )
        : bindings.mgl_itemize_and_shape(
            utf8Bytes.isEmpty ? nullptr : textPtr,
            utf8Bytes.length,
            spansPtr,
            flatSpans.length,
          );
    if (shapedHandle == nullptr) {
      throw StateError('Rust mgl_itemize_and_shape returned null.');
    }

    final fbCount = bindings.mgl_shaped_fallback_count(shapedHandle);
    final fallbackParagraphs = <int, ui.Paragraph>{};
    Pointer<MglExternalMetricC> extPtr = nullptr;

    if (fbCount > 0) {
      final fbPtr = bindings.mgl_shaped_fallbacks_ptr(shapedHandle);
      extPtr = calloc<MglExternalMetricC>(fbCount);
      nativeAllocations.add(extPtr);

      for (var i = 0; i < fbCount; i++) {
        final fb = fbPtr[i];
        final sliceText = utf8.decode(
          utf8Bytes.sublist(fb.byte_start, fb.byte_end),
          allowMalformed: true,
        );
        final spanStyle = fb.span_index < flatSpans.length
            ? flatSpans[fb.span_index].style
            : defaultStyle;

        final isUprightOrTcy = fb.orientation == 1 || fb.orientation == 2;
        final paragraph = _fallbackCache.getOrCreate(
          text: sliceText,
          style: spanStyle,
          fontSize: fb.font_size,
          enableVerticalFeature:
              fb.orientation == 1 && _isVerticalFormCjkPunctuation(sliceText),
        );
        fallbackParagraphs[fb.id] = paragraph;

        final metric = extPtr[i];
        metric.fallback_id = fb.id;
        if (isUprightOrTcy) {
          metric.width = paragraph.maxIntrinsicWidth;
          metric.height = paragraph.height;
        } else {
          metric.width = paragraph.height;
          metric.height = paragraph.maxIntrinsicWidth;
        }
      }
    }

    return (
      handle: shapedHandle,
      extPtr: extPtr,
      fbCount: fbCount,
      fallbackParagraphs: fallbackParagraphs,
    );
  }

  static Pointer<MglLayoutConfigC> _allocConfig({
    required double maxHeight,
    required double maxWidth,
    required int? maxLines,
    required String? ellipsis,
    required VerticalTextAlign textAlign,
    required double columnSpacing,
    required double paragraphSpacing,
    required double letterSpacing,
    required double wordSpacing,
    double firstLineIndent = 0.0,
    double hangingIndent = 0.0,
    double tabSize = 0.0,
    required double defaultFontSize,
    required double lineHeightFactor,
    required double caretThickness,
    required Pointer<Uint8> Function(Uint8List) allocBytes,
    required List<Pointer<NativeType>> nativeAllocations,
  }) {
    final cfgPtr = calloc<MglLayoutConfigC>();
    nativeAllocations.add(cfgPtr);
    final cfg = cfgPtr.ref;
    cfg.max_height = maxHeight.isFinite ? maxHeight : double.infinity;
    cfg.max_width = maxWidth.isFinite ? maxWidth : double.infinity;
    cfg.max_lines = (maxLines != null && maxLines > 0) ? maxLines : 0;
    if (ellipsis != null && ellipsis.isNotEmpty) {
      final ellBytes = Uint8List.fromList(utf8.encode(ellipsis));
      cfg.ellipsis_utf8 = allocBytes(ellBytes);
      cfg.ellipsis_len = ellBytes.length;
    } else {
      cfg.ellipsis_utf8 = nullptr;
      cfg.ellipsis_len = 0;
    }
    cfg.text_align = switch (textAlign) {
      VerticalTextAlign.start => 0,
      VerticalTextAlign.center => 1,
      VerticalTextAlign.end => 2,
      VerticalTextAlign.justify => 3,
    };
    cfg.column_spacing = columnSpacing;
    cfg.paragraph_spacing = paragraphSpacing;
    cfg.letter_spacing = letterSpacing;
    cfg.word_spacing = wordSpacing;
    cfg.first_line_indent = firstLineIndent;
    cfg.hanging_indent = hangingIndent;
    cfg.tab_size = tabSize;
    cfg.default_font_size = defaultFontSize;
    cfg.default_line_height_factor = lineHeightFactor;
    cfg.caret_thickness = caretThickness;
    return cfgPtr;
  }

  static List<MglLayoutLine> _materializeLines(
    MglLayoutViewC view,
    Map<int, ui.Paragraph> fallbackParagraphs, {
    required List<TextStyle> spanStyles,
    required TextStyle defaultStyle,
    String? ellipsis,
  }) {
    if (view.lines_len == 0 || view.lines == nullptr) {
      return const <MglLayoutLine>[];
    }

    final lines = <MglLayoutLine>[];
    for (var li = 0; li < view.lines_len; li++) {
      final lineC = view.lines[li];
      final lineRuns = <MglLayoutRun>[];

      for (var ri = 0; ri < lineC.run_count; ri++) {
        final runC = view.runs[lineC.run_start + ri];
        final kind = switch (runC.kind) {
          0 => MglRunKind.glyphs,
          1 => MglRunKind.fallback,
          3 => MglRunKind.ellipsis,
          _ => MglRunKind.inlineObject,
        };
        final orientation = switch (runC.orientation) {
          1 => MglRunOrientation.upright,
          2 => MglRunOrientation.tateChuYoko,
          _ => MglRunOrientation.rotated,
        };

        final runGlyphs = <MglLayoutGlyph>[];
        if (kind == MglRunKind.glyphs &&
            runC.glyph_count > 0 &&
            view.glyphs != nullptr) {
          for (var gi = 0; gi < runC.glyph_count; gi++) {
            final g = view.glyphs[runC.glyph_start + gi];
            runGlyphs.add(
              MglLayoutGlyph(
                glyphId: g.glyph_id,
                clusterStart: g.cluster_start,
                clusterEnd: g.cluster_end,
                x: g.x,
                y: g.y,
                advance: g.advance,
                xOffset: g.x_offset,
                yOffset: g.y_offset,
              ),
            );
          }
        }

        ui.Paragraph? fallbackParagraph;
        if (kind == MglRunKind.fallback) {
          fallbackParagraph = fallbackParagraphs[runC.ref_id];
        } else if (kind == MglRunKind.ellipsis &&
            ellipsis != null &&
            ellipsis.isNotEmpty) {
          final spanStyle = runC.span_index < spanStyles.length
              ? spanStyles[runC.span_index]
              : defaultStyle;
          fallbackParagraph = _fallbackCache.getOrCreate(
            text: ellipsis,
            style: spanStyle,
            fontSize: runC.font_size,
          );
        }

        lineRuns.add(
          MglLayoutRun(
            byteStart: runC.byte_start,
            byteEnd: runC.byte_end,
            spanIndex: runC.span_index,
            x: runC.x,
            y: runC.y,
            width: runC.width,
            height: runC.height,
            kind: kind,
            orientation: orientation,
            refId: runC.ref_id,
            weight: runC.weight,
            fontSize: runC.font_size,
            centralSpineEm: runC.central_spine_em,
            glyphs: List<MglLayoutGlyph>.unmodifiable(runGlyphs),
            fallbackParagraph: fallbackParagraph,
          ),
        );
      }

      lines.add(
        MglLayoutLine(
          lineIndex: lineC.line_index,
          byteStart: lineC.byte_start,
          byteEnd: lineC.byte_end,
          rangeWithBreakEnd: lineC.range_with_break_end,
          x: lineC.x,
          width: lineC.width,
          height: lineC.height,
          centerBaselineX: lineC.center_baseline_x,
          runs: List<MglLayoutRun>.unmodifiable(lineRuns),
        ),
      );
    }
    return List<MglLayoutLine>.unmodifiable(lines);
  }
}

/// High-performance streaming chapter paginator backed by Rust `mgl_paginate`.
///
/// Computes contiguous page byte/UTF-16 slices in a single pass without materializing
/// positioned glyph arrays, so UI widgets like `PageView.builder` only lay out and
/// paint the currently visible page(s).
final class MglPaginator {
  MglPaginator._();

  static List<MglPageSlice> paginate({
    required String text,
    required TextStyle style,
    required double pageWidth,
    required double pageHeight,
    double lineHeightFactor = 1.2,
    double columnSpacing = 0.0,
    double paragraphSpacing = 0.0,
    double letterSpacing = 0.0,
    double wordSpacing = 0.0,
  }) {
    final flat = _flattenInlineSpan(TextSpan(text: text, style: style), style, const <Size>[]);
    final utf8Bytes = flat.utf8Bytes;
    final flatSpans = flat.spans;
    final mapper = Utf8Utf16Mapper(flat.plainText);
    final defaultFontSize = style.fontSize ?? 16.0;
    final bindings = MglNativeLoader.bindings;
    final nativeAllocations = <Pointer<NativeType>>[];

    Pointer<Uint8> allocBytes(Uint8List bytes) {
      final count = bytes.isEmpty ? 1 : bytes.length;
      final ptr = calloc<Uint8>(count);
      nativeAllocations.add(ptr);
      if (bytes.isNotEmpty) {
        ptr.asTypedList(bytes.length).setAll(0, bytes);
      }
      return ptr;
    }

    Pointer<MglShapedHandle> shapedHandle = nullptr;
    Pointer<MglPageListHandle> pageListHandle = nullptr;
    try {
      final shaped = VerticalLayoutCoordinator._shapeAndMeasureFallbacks(
        bindings: bindings,
        utf8Bytes: utf8Bytes,
        flatSpans: flatSpans,
        defaultStyle: style,
        defaultFontSize: defaultFontSize,
        lineHeightFactor: lineHeightFactor,
        allocBytes: allocBytes,
        nativeAllocations: nativeAllocations,
      );
      shapedHandle = shaped.handle;
      final cfgPtr = VerticalLayoutCoordinator._allocConfig(
        maxHeight: pageHeight,
        maxWidth: pageWidth,
        maxLines: null,
        ellipsis: null,
        textAlign: VerticalTextAlign.start,
        columnSpacing: columnSpacing,
        paragraphSpacing: paragraphSpacing,
        letterSpacing: letterSpacing,
        wordSpacing: wordSpacing,
        defaultFontSize: defaultFontSize,
        lineHeightFactor: lineHeightFactor,
        caretThickness: 2.0,
        allocBytes: allocBytes,
        nativeAllocations: nativeAllocations,
      );
      pageListHandle = bindings.mgl_paginate(
        shapedHandle,
        shaped.extPtr,
        shaped.fbCount,
        pageWidth,
        pageHeight,
        cfgPtr,
      );
      if (pageListHandle == nullptr) {
        return const <MglPageSlice>[];
      }
      final count = bindings.mgl_page_list_len(pageListHandle);
      if (count == 0) {
        return const <MglPageSlice>[];
      }
      final ptr = bindings.mgl_page_list_ptr(pageListHandle);
      if (ptr == nullptr) {
        return const <MglPageSlice>[];
      }
      return List<MglPageSlice>.generate(count, (i) {
        final s = ptr[i];
        return MglPageSlice(
          pageIndex: s.page_index,
          byteStart: s.byte_start,
          byteEnd: s.byte_end,
          utf16Start: mapper.utf8ToUtf16(s.byte_start),
          utf16End: mapper.utf8ToUtf16(s.byte_end),
          lineCount: s.line_count,
          width: s.width,
          height: s.height,
        );
      }, growable: false);
    } finally {
      if (pageListHandle != nullptr) {
        bindings.mgl_page_list_free(pageListHandle);
      }
      if (shapedHandle != nullptr) {
        bindings.mgl_shaped_free(shapedHandle);
      }
      for (final ptr in nativeAllocations) {
        calloc.free(ptr);
      }
    }
  }
}

final class _FlatSpan {
  const _FlatSpan({
    required this.byteStart,
    required this.byteEnd,
    required this.style,
    required this.inlineObjectId,
    required this.inlineWidth,
    required this.inlineHeight,
  });

  final int byteStart;
  final int byteEnd;
  final TextStyle style;
  final int inlineObjectId;
  final double inlineWidth;
  final double inlineHeight;
}

final class _FlattenedSpanResult {
  const _FlattenedSpanResult(this.plainText, this.utf8Bytes, this.spans);

  final String plainText;
  final Uint8List utf8Bytes;
  final List<_FlatSpan> spans;
}

_FlattenedSpanResult _flattenInlineSpan(
  InlineSpan root,
  TextStyle defaultStyle,
  List<Size> widgetSpanSizes,
) {
  final plainBuffer = StringBuffer();
  final builder = BytesBuilder(copy: false);
  final spans = <_FlatSpan>[];
  var nextWidgetIndex = 0;

  void visit(InlineSpan span, TextStyle parentStyle) {
    final effectiveStyle = span.style != null
        ? parentStyle.merge(span.style)
        : parentStyle;

    if (span is TextSpan) {
      final text = span.text;
      if (text != null && text.isNotEmpty) {
        final start = builder.length;
        plainBuffer.write(text);
        builder.add(utf8.encode(text));
        final end = builder.length;
        spans.add(
          _FlatSpan(
            byteStart: start,
            byteEnd: end,
            style: effectiveStyle,
            inlineObjectId: 0,
            inlineWidth: 0.0,
            inlineHeight: 0.0,
          ),
        );
      }
      final children = span.children;
      if (children != null) {
        for (final child in children) {
          visit(child, effectiveStyle);
        }
      }
    } else if (span is WidgetSpan) {
      final widgetIdx = nextWidgetIndex++;
      final size = widgetIdx < widgetSpanSizes.length
          ? widgetSpanSizes[widgetIdx]
          : Size.zero;
      final start = builder.length;
      plainBuffer.write('\uFFFC');
      builder.add(utf8.encode('\uFFFC'));
      final end = builder.length;
      spans.add(
        _FlatSpan(
          byteStart: start,
          byteEnd: end,
          style: effectiveStyle,
          inlineObjectId: widgetIdx + 1,
          inlineWidth: size.width,
          inlineHeight: size.height,
        ),
      );
    }
  }

  visit(root, defaultStyle);
  return _FlattenedSpanResult(
    plainBuffer.toString(),
    builder.takeBytes(),
    spans,
  );
}

/// Returns `true` for upright CJK pause/terminal punctuation whose glyph
/// position benefits from the OpenType `vert` vertical-writing feature.
bool _isVerticalFormCjkPunctuation(String text) {
  if (text.length != 1) return false;
  return switch (text.codeUnitAt(0)) {
    0x3001 || // 、
    0x3002 || // 。
    0xFF0C || // ，
    0xFF1A || // ：
    0xFF1B || // ；
    0xFF01 || // ！
    0xFF1F => // ？
      true,
    _ => false,
  };
}

final class _FallbackParagraphCache {
  _FallbackParagraphCache({this.maxEntries = 1024});

  final int maxEntries;
  final LinkedHashMap<_FallbackCacheKey, ui.Paragraph> _entries =
      LinkedHashMap<_FallbackCacheKey, ui.Paragraph>();

  ui.Paragraph getOrCreate({
    required String text,
    required TextStyle style,
    required double fontSize,
    bool enableVerticalFeature = false,
  }) {
    // Strip any registered Mongolian font family so upright CJK/Emoji/Latin
    // never fall into Noto Sans Mongolian (avoids vertical advance collapse).
    final rawFamily = style.fontFamily;
    final sanitizedFamily =
        (rawFamily != null && !MglFontRegistry.isRegisteredFamily(rawFamily))
        ? rawFamily
        : null;
    final sanitizedFallbacks = style.fontFamilyFallback
        ?.where((f) => !MglFontRegistry.isRegisteredFamily(f))
        .toList(growable: false);

    final weight = (style.fontWeight ?? FontWeight.w400).value;
    final isItalic = style.fontStyle == FontStyle.italic;
    final colorValue = (style.color ?? const Color(0xFF000000)).toARGB32();
    final key = _FallbackCacheKey(
      text: text,
      family: sanitizedFamily,
      fontSize: fontSize,
      weight: weight,
      isItalic: isItalic,
      colorValue: colorValue,
      enableVerticalFeature: enableVerticalFeature,
    );

    final cached = _entries.remove(key);
    if (cached != null) {
      _entries[key] = cached;
      return cached;
    }

    final paraStyle = ui.ParagraphStyle(
      fontFamily: sanitizedFamily,
      fontSize: fontSize,
      fontWeight: style.fontWeight ?? FontWeight.w400,
      fontStyle: style.fontStyle ?? FontStyle.normal,
      textDirection: TextDirection.ltr,
    );
    final paraBuilder = ui.ParagraphBuilder(paraStyle);
    paraBuilder.pushStyle(
      ui.TextStyle(
        color: Color(colorValue),
        fontFamily: sanitizedFamily,
        fontFamilyFallback: sanitizedFallbacks,
        fontSize: fontSize,
        fontWeight: style.fontWeight ?? FontWeight.w400,
        fontStyle: style.fontStyle ?? FontStyle.normal,
        letterSpacing: style.letterSpacing,
        wordSpacing: style.wordSpacing,
        fontFeatures: enableVerticalFeature
            ? const <ui.FontFeature>[ui.FontFeature.enable('vert')]
            : style.fontFeatures,
      ),
    );
    paraBuilder.addText(text);
    final paragraph = paraBuilder.build();
    paragraph.layout(const ui.ParagraphConstraints(width: double.infinity));

    if (_entries.length >= maxEntries) {
      _entries.remove(_entries.keys.first);
    }
    _entries[key] = paragraph;
    return paragraph;
  }

  void clear() => _entries.clear();
}

final class _FallbackCacheKey {
  const _FallbackCacheKey({
    required this.text,
    required this.family,
    required this.fontSize,
    required this.weight,
    required this.isItalic,
    required this.colorValue,
    required this.enableVerticalFeature,
  });

  final String text;
  final String? family;
  final double fontSize;
  final int weight;
  final bool isItalic;
  final int colorValue;
  final bool enableVerticalFeature;

  @override
  bool operator ==(Object other) {
    return other is _FallbackCacheKey &&
        other.text == text &&
        other.family == family &&
        other.fontSize == fontSize &&
        other.weight == weight &&
        other.isItalic == isItalic &&
        other.colorValue == colorValue &&
        other.enableVerticalFeature == enableVerticalFeature;
  }

  @override
  int get hashCode => Object.hash(
    text,
    family,
    fontSize,
    weight,
    isItalic,
    colorValue,
    enableVerticalFeature,
  );
}
