# Changelog

All notable changes to `mongol-layout-engine` are documented in this file.

## [0.3.0] - 2026-12-16

### Added
- **Publishing & Typography Primitives (Rust + All Bindings)**:
  - OpenType language tags (`MNG` / `TOD` / `MCH` / `SIB` + BCP-47 mapping), custom `OpenTypeFeature` overrides, and Variable Font `wght` weight axis in both shaping and vector outline extraction.
  - Tate-chu-yoko (`RunOrientation::TateChuYoko`), supporting explicit spans and automatic short-digit upright horizontal-in-vertical runs (`auto_tate_chu_yoko_digits`).
  - Paragraph indentation & tab stops (`first_line_indent`, `hanging_indent`, `tab_size` for `\t`) across both full layout and streaming pagination.
  - Automatic suppression of Noto Sans Mongolian v3 diagnostic dashed boxes (`mvs.nominal`, standalone `FVS1–4`, `uni25CC`) while preserving effective contextual forms.
- **macOS IMK & Apple SDK (`bindings/apple`)**:
  - Shape cache management (`mgl_shape_cache_clear`, `mgl_shape_cache_set_capacity`, `MglGlyphPathCache.trim`, `MglFontRegistry.handleMemoryWarning`).
  - `MglCoreGraphicsRenderer` ellipsis (`᠁`), span background/underline/strikethrough, `MglDiagnosticStyle` (`.wavy`, `.dotted`, `.solidSide`) + `diagnosticHitTest`, `MglLayoutCoordinator.measureSingleColumn`, non-activating transparent `MglNSLabel`, `MglImageExporter` (`@3x` PNG/JPEG/WebP offscreen cards), and `NSAccessibility` / iOS VoiceOver support.
- **Android Native SDK (`rust/mgl_jni` + `bindings/android`)**:
  - 3-ABI JNI Release builds (`arm64-v8a`, `armeabi-v7a`, `x86_64`) and Release AAR (~1.9 MB) with `maven-publish` support.
  - `MglCanvasRenderer` wavy diagnostics, `MglImageExporter`, `handleLowMemory`, TalkBack accessibility, and full `nativeLayoutLinesV2` / `nativeMeasureSize` parity.
- **WebAssembly SDK (`rust/mgl_wasm` + `bindings/web`)**:
  - Optimized `mgl_wasm_bg.wasm` (~364 KB gzip) with Node.js real-WASM E2E tests and npm `exports`/`files` packaging.
- **Flutter SDK (`bindings/flutter`)**:
  - `Semantics` accessibility on `RenderVerticalParagraph` & `RenderVerticalEditable`, distraction-free focus mode in the example editor, and `pub.dev` metadata.
- **CI & Docs**:
  - Full-platform SDK READMEs (`bindings/{flutter,apple,android,web}/README.md`), motivation & benchmark comparison in root `README.md`, and Android + WASM CI jobs in `.github/workflows/ci.yml`.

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
