#
# To learn more about a Podspec see http://guides.cocoapods.org/syntax/podspec.html.
# Run `pod lib lint mongol_layout_engine.podspec` to validate before publishing.
#
Pod::Spec.new do |s|
  s.name             = 'mongol_layout_engine'
  s.version          = '0.0.1'
  s.summary          = 'Traditional Mongolian (TB-LR) layout engine powered by Rust and Flutter.'
  s.description      = <<-DESC
Traditional Mongolian (TB-LR) layout and text editing plugin backed by Rust harfrust + skrifa.
                       DESC
  s.homepage         = 'https://github.com/mongol-layout-engine/mongol-layout-engine'
  s.license          = { :file => '../LICENSE' }
  s.author           = { 'mongol-layout-engine' => 'dev@mongol-layout-engine.dev' }

  s.source           = { :path => '.' }
  s.source_files     = 'Classes/**/*'
  s.vendored_libraries = 'Frameworks/libmgl_ffi.dylib'

  s.script_phase = {
    :name => 'Build Rust mgl_ffi',
    :execution_position => :before_compile,
    :script => <<-SCRIPT
      set -e
      export PATH="/opt/homebrew/bin:$HOME/.cargo/bin:$PATH"
      RUST_DIR="${PODS_TARGET_SRCROOT}/../rust"
      OUT_DIR="${PODS_TARGET_SRCROOT}/Frameworks"
      mkdir -p "$OUT_DIR"
      cargo build --release --manifest-path "$RUST_DIR/Cargo.toml" -p mgl_ffi
      cp "$RUST_DIR/target/release/libmgl_ffi.dylib" "$OUT_DIR/libmgl_ffi.dylib"
      install_name_tool -id "@rpath/libmgl_ffi.dylib" "$OUT_DIR/libmgl_ffi.dylib"
    SCRIPT
  }

  s.dependency 'FlutterMacOS'

  s.platform = :osx, '10.15'
  s.pod_target_xcconfig = { 'DEFINES_MODULE' => 'YES' }
  s.swift_version = '5.0'
end
