import 'package:ffi/ffi.dart';

import 'src/ffi/native_loader.dart';

export 'src/encoding/mgl_encoding.dart'
    show MglEncoding, MglEncodingConverter, MglEncodingMode;
export 'src/ffi/native_loader.dart' show MglNativeLoader;
export 'src/fonts/mgl_font_registry.dart' show MglFontRegistry;
export 'src/layout/utf8_utf16_mapper.dart' show Utf8Utf16Mapper;
export 'src/layout/vertical_layout_coordinator.dart'
    show
        MglLayoutGlyph,
        MglLayoutLine,
        MglLayoutResult,
        MglLayoutRun,
        MglLayoutSession,
        MglPageSlice,
        MglPaginator,
        MglRunKind,
        MglRunOrientation,
        VerticalLayoutCoordinator,
        VerticalTextAlign;
export 'src/painting/mgl_text_painter.dart' show MglTextPainter;
export 'src/rendering/glyph_path_cache.dart' show GlyphPathCache;
export 'src/rendering/render_vertical_editable.dart'
    show RenderVerticalEditable;
export 'src/rendering/render_vertical_paragraph.dart'
    show RenderVerticalParagraph, VerticalParagraphParentData;
export 'src/widgets/mgl_book_reader.dart'
    show
        MglBookBlock,
        MglBookChapter,
        MglBookCover,
        MglBookCoverPage,
        MglBookDocument,
        MglBookImageBlock,
        MglBookImagePage,
        MglBookImagePlacement,
        MglBookPage,
        MglBookPaginationEngine,
        MglBookReader,
        MglBookRichBlock,
        MglBookRichPage,
        MglBookTextBlock,
        MglBookTextPage,
        MglBookTheme,
        MglPaginatedBook;
export 'src/widgets/mgl_ruby_text.dart'
    show MglRubySegment, MglRubySide, MglRubyText;
export 'src/widgets/mgl_selectable_text.dart' show MglSelectableText;
export 'src/widgets/mgl_text.dart' show MglText;
export 'src/widgets/mgl_text_editing_controller.dart'
    show MglTextEditingController;
export 'src/widgets/mgl_text_field.dart' show MglTextField;
export 'src/widgets/writing_mode.dart' show WritingMode, resolveWritingMode;

/// Lazily loads the Rust `mgl_ffi` library and returns its semantic version.
String mglVersion() {
  final ptr = MglNativeLoader.bindings.mgl_version();
  return ptr.cast<Utf8>().toDartString();
}
