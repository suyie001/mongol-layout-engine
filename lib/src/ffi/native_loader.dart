import 'dart:ffi';
import 'dart:io';

import 'mgl_ffi_bindings.g.dart';

/// Lazy loader for the `mgl_ffi` native dynamic library.
///
/// The underlying dynamic library is not opened until [bindings] is accessed,
/// keeping horizontal-only (`WritingMode.horizontalTb`) widgets zero-overhead.
final class MglNativeLoader {
  MglNativeLoader._();

  static MglFfiBindings? _bindings;

  /// Whether the Rust FFI dynamic library has been loaded into this process.
  static bool get isLoaded => _bindings != null;

  /// Lazily opens the native library and returns the generated FFI bindings.
  static MglFfiBindings get bindings {
    final existing = _bindings;
    if (existing != null) {
      return existing;
    }
    final lib = _openLibrary();
    final created = MglFfiBindings(lib);
    _bindings = created;
    return created;
  }

  static DynamicLibrary _openLibrary() {
    if (Platform.isIOS) {
      return DynamicLibrary.process();
    }
    if (Platform.isAndroid) {
      return DynamicLibrary.open('libmgl_ffi.so');
    }
    if (Platform.isMacOS) {
      const candidates = <String>[
        'libmgl_ffi.dylib',
        '@executable_path/../Frameworks/libmgl_ffi.dylib',
        'rust/target/release/libmgl_ffi.dylib',
        'rust/target/debug/libmgl_ffi.dylib',
        '../rust/target/release/libmgl_ffi.dylib',
        '../rust/target/debug/libmgl_ffi.dylib',
      ];
      Object? lastError;
      for (final path in candidates) {
        try {
          return DynamicLibrary.open(path);
        } catch (error) {
          lastError = error;
        }
      }
      throw StateError(
        'Failed to load libmgl_ffi.dylib from any candidate path: $lastError',
      );
    }
    throw UnsupportedError(
      'mongol_layout_engine does not support ${Platform.operatingSystem} yet.',
    );
  }
}
