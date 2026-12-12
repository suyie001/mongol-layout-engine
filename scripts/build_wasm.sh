#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT_DIR="$ROOT_DIR/bindings/web/pkg"

export PATH="$HOME/.cargo/bin:/opt/homebrew/bin:/usr/local/bin:$PATH"

if ! command -v wasm-pack >/dev/null 2>&1; then
  echo "wasm-pack not found. Install with: cargo install wasm-pack"
  exit 1
fi

wasm-pack build "$ROOT_DIR/rust/mgl_wasm" \
  --target web \
  --release \
  --out-dir "$OUT_DIR"

if command -v wasm-opt >/dev/null 2>&1; then
  wasm-opt -Oz -o "$OUT_DIR/mgl_wasm_bg.wasm" "$OUT_DIR/mgl_wasm_bg.wasm"
fi

echo "[mgl] Built WebAssembly package in $OUT_DIR"
