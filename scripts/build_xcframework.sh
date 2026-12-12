#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
RUST_MANIFEST="$ROOT_DIR/rust/Cargo.toml"
OUT_DIR="$ROOT_DIR/bindings/apple/Artifacts"
XCFRAMEWORK_PATH="$OUT_DIR/MglFfi.xcframework"
STAGE_DIR="$ROOT_DIR/rust/target/xcframework-stage"

MACOS_ONLY=false
if [[ "${1:-}" == "--macos-only" ]]; then
  MACOS_ONLY=true
fi

export PATH="$HOME/.cargo/bin:/opt/homebrew/bin:/usr/local/bin:$PATH"

rm -rf "$STAGE_DIR" "$XCFRAMEWORK_PATH"
mkdir -p "$STAGE_DIR/headers" "$OUT_DIR"

if [[ "$MACOS_ONLY" == "true" ]]; then
  echo "[mgl] Building mgl_ffi (host macOS release)..."
  cargo build --release --manifest-path "$RUST_MANIFEST" -p mgl_ffi
  HOST_LIB="$ROOT_DIR/rust/target/release/libmgl_ffi.a"
  cp "$ROOT_DIR/rust/mgl_ffi/include/mgl_ffi.h" "$STAGE_DIR/headers/mgl_ffi.h"
  cat > "$STAGE_DIR/headers/module.modulemap" <<'EOF'
module CMglFfi {
    header "mgl_ffi.h"
    export *
}
EOF

  xcodebuild -create-xcframework \
    -library "$HOST_LIB" -headers "$STAGE_DIR/headers" \
    -output "$XCFRAMEWORK_PATH"
else
  echo "[mgl] Building mgl_ffi for macOS (arm64 + x86_64), iOS device (arm64), and iOS simulator (arm64)..."
  TARGETS=(
    "aarch64-apple-darwin"
    "x86_64-apple-darwin"
    "aarch64-apple-ios"
    "aarch64-apple-ios-sim"
  )
  for t in "${TARGETS[@]}"; do
    rustup target add "$t" >/dev/null 2>&1 || true
    cargo build --release --manifest-path "$RUST_MANIFEST" -p mgl_ffi --target "$t"
  done

  cp "$ROOT_DIR/rust/mgl_ffi/include/mgl_ffi.h" "$STAGE_DIR/headers/mgl_ffi.h"
  cat > "$STAGE_DIR/headers/module.modulemap" <<'EOF'
module CMglFfi {
    header "mgl_ffi.h"
    export *
}
EOF

  mkdir -p "$STAGE_DIR/macos"
  lipo -create \
    "$ROOT_DIR/rust/target/aarch64-apple-darwin/release/libmgl_ffi.a" \
    "$ROOT_DIR/rust/target/x86_64-apple-darwin/release/libmgl_ffi.a" \
    -output "$STAGE_DIR/macos/libmgl_ffi.a"

  xcodebuild -create-xcframework \
    -library "$STAGE_DIR/macos/libmgl_ffi.a" -headers "$STAGE_DIR/headers" \
    -library "$ROOT_DIR/rust/target/aarch64-apple-ios/release/libmgl_ffi.a" -headers "$STAGE_DIR/headers" \
    -library "$ROOT_DIR/rust/target/aarch64-apple-ios-sim/release/libmgl_ffi.a" -headers "$STAGE_DIR/headers" \
    -output "$XCFRAMEWORK_PATH"
fi

echo "[mgl] Created $XCFRAMEWORK_PATH"
