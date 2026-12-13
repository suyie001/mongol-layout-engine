# Changelog

All notable changes to `mongol-layout-engine` are documented in this file.

## [0.2.0] - 2026-12-12

### Added
- **Rust Core (`mgl_core`)**:
  - Dynamic per-font `central_spine_em` extraction from `U+180A` (Mongolian Nirugu) outline bounds (with font-metrics fallback), eliminating hardcoded spine shifts across diverse Mongolian fonts.
  - Full production layout config: `VerticalTextAlign` (`Start`, `Center`, `End`, `Justify` preserving `U+202F` NNBSP), `max_lines`, `max_width`, `ellipsis` truncation (`᠁`), `column_spacing`, `paragraph_spacing`, `letter_spacing`, `word_spacing`.
  - Complete Mongolian & CJK kinsoku (避头尾禁则) rules, including force-broken long words and unbreakable doubled dashes/ellipses (`——` / `……`).
  - CJK vertical punctuation handling: paired brackets/dashes/ellipses (`《》`, `（）`, `【】`, `「」`, `——`, `……`, etc.) rotate 90° CW automatically via `RotatedFallback` while keeping CJK ideographs upright.
  - High-performance streaming e-book pagination (`paginate_shaped`, `paginate_text`, `measure_size`, `layout_page`) capable of paginating 100,000+ characters in ~10 ms without materializing glyph buffers.
- **C-ABI & Cross-Platform Bindings (`mgl_ffi`, `mgl_jni`, `mgl_wasm`, Apple, Android, Web)**:
  - Added C-ABI v2 functions (`mgl_layout_lines_v2`, `mgl_measure_size`, `mgl_paginate`, `mgl_page_list_*`) and synced `central_spine_em`, `did_exceed_max_lines`, `consumed_byte_end`, and `paginate` across Flutter, Apple (Swift), Android (JNI + Kotlin), and Web (WASM + TypeScript).
- **Flutter SDK (`bindings/flutter`)**:
  - Added standalone `MglTextPainter` for direct `CustomPainter` layout, line-range painting, hit-testing, caret/selection queries, and word boundaries.
  - Added `MglPaginator` and `MglPageSlice`, plus a 10,000+ char e-book pagination demo tab in the example app.
  - Added `TextStyle.backgroundColor`, vertical right-edge `TextDecoration.underline`, center-spine `TextDecoration.lineThrough`, and OpenType `vert` feature for upright CJK pause/terminal punctuation.
  - Implemented intrinsic sizing (`compute{Min,Max}Intrinsic{Width,Height}`) via `mgl_measure_size`.
- **CI**:
  - Added GitHub Actions workflow (`.github/workflows/ci.yml`) running Rust, Flutter, Apple Swift, and Web TypeScript test suites.

### Changed
- Unified package and crate versions across the monorepo to `0.2.0`.
- Rebuilt `bindings/apple/Artifacts/MglFfi.xcframework` against v0.2 C-ABI headers.
- Removed stale pre-monorepo root `example/` directory.

## [0.1.0] - 2026-12-11

### Added
- Initial release of the `harfrust` + `skrifa` Rust TB-LR vertical Mongolian layout engine and multi-platform bindings (Flutter, Apple, Android, Web, HarmonyOS/Desktop scaffolding).
- Dual-engine `WritingMode` lazy-loading architecture, 3-tier `.notdef` fallback pipeline, `MglFontRegistry`, `MglText`, `MglSelectableText`, `MglTextField`, and `ParagraphShapeCache`.
