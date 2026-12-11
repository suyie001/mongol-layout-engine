import 'package:ffi/ffi.dart';

import 'src/ffi/native_loader.dart';

export 'src/ffi/native_loader.dart' show MglNativeLoader;
export 'src/fonts/mgl_font_registry.dart' show MglFontRegistry;
export 'src/layout/vertical_layout_coordinator.dart'
    show
        MglLayoutGlyph,
        MglLayoutLine,
        MglLayoutResult,
        MglLayoutRun,
        MglRunKind,
        MglRunOrientation,
        VerticalLayoutCoordinator;
export 'src/rendering/glyph_path_cache.dart' show GlyphPathCache;
export 'src/rendering/render_vertical_paragraph.dart'
    show RenderVerticalParagraph, VerticalParagraphParentData;
export 'src/widgets/mgl_text.dart' show MglText;
export 'src/widgets/writing_mode.dart' show WritingMode, resolveWritingMode;

/// Lazily loads the Rust `mgl_ffi` library and returns its semantic version.
String mglVersion() {
  final ptr = MglNativeLoader.bindings.mgl_version();
  return ptr.cast<Utf8>().toDartString();
}
