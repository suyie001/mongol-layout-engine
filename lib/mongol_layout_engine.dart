import 'package:ffi/ffi.dart';

import 'src/ffi/native_loader.dart';

export 'src/ffi/native_loader.dart' show MglNativeLoader;
export 'src/fonts/mgl_font_registry.dart' show MglFontRegistry;
export 'src/widgets/writing_mode.dart' show WritingMode, resolveWritingMode;

/// Lazily loads the Rust `mgl_ffi` library and returns its semantic version.
String mglVersion() {
  final ptr = MglNativeLoader.bindings.mgl_version();
  return ptr.cast<Utf8>().toDartString();
}
