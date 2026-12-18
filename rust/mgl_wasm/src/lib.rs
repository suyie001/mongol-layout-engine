use std::collections::HashMap;

use mgl_core::{
    Affinity, ExternalMetrics, FontRegistry, LayoutConfig, OutlineCommand, ParagraphShapeCache,
    PositionedRunKind, RunOrientation, ShapedParagraph, TextSpanInput, VerticalLayout,
    VerticalLineBreaker, VerticalTextAlign, extract_outline_with_weight, measure_size,
    segment_with_options, shape_runs_cached,
};
use wasm_bindgen::prelude::*;

struct ShapedEntry {
    text: String,
    shaped: ShapedParagraph,
}

/// Zero-`serde` WebAssembly facade over `mgl_core`, returning flat typed arrays
/// (`Float32Array` / `Uint32Array`) for high-throughput Canvas2D / Path2D rendering.
#[wasm_bindgen]
pub struct WasmMglEngine {
    registry: FontRegistry,
    shape_cache: ParagraphShapeCache,
    next_handle_id: u32,
    shaped_handles: HashMap<u32, ShapedEntry>,
    layout_handles: HashMap<u32, VerticalLayout>,
}

impl Default for WasmMglEngine {
    fn default() -> Self {
        Self::new()
    }
}

#[wasm_bindgen]
impl WasmMglEngine {
    #[wasm_bindgen(constructor)]
    pub fn new() -> Self {
        Self {
            registry: FontRegistry::new(),
            shape_cache: ParagraphShapeCache::default(),
            next_handle_id: 1,
            shaped_handles: HashMap::new(),
            layout_handles: HashMap::new(),
        }
    }

    pub fn version(&self) -> String {
        mgl_core::MGL_CORE_VERSION.to_owned()
    }

    pub fn register_font(
        &mut self,
        family: &str,
        weight: u16,
        italic: bool,
        font_index: u32,
        is_default: bool,
        bytes: &[u8],
    ) -> u32 {
        self.registry
            .register_with_options(
                family.to_owned(),
                weight,
                italic,
                font_index,
                is_default,
                bytes.to_vec(),
            )
            .unwrap_or(0)
    }

    pub fn unregister_font(&mut self, font_id: u32) -> bool {
        self.registry.unregister(font_id)
    }

    pub fn unregister_family(&mut self, family: &str) -> u32 {
        self.registry.unregister_family(family) as u32
    }

    pub fn font_count(&self) -> u32 {
        self.registry.len() as u32
    }

    pub fn clear_fonts(&mut self) {
        self.registry.clear();
        self.shape_cache.clear();
    }

    pub fn shape_cache_clear(&mut self) {
        self.shape_cache.clear();
    }

    pub fn shape_cache_set_capacity(&mut self, max_entries: usize) {
        self.shape_cache.set_capacity(max_entries);
    }

    /// Stage A: Segments & shapes `text` using the incremental paragraph cache.
    /// Returns a positive `shaped_id` handle. Free with `free_shaped`.
    pub fn itemize_and_shape(
        &mut self,
        text: &str,
        font_family: Option<String>,
        weight: u16,
        italic: bool,
        font_size: f32,
        line_height_factor: f32,
    ) -> u32 {
        self.itemize_and_shape_v2(
            text,
            font_family,
            weight,
            italic,
            font_size,
            line_height_factor,
            None,
            0,
        )
    }

    /// Stage A (v2): Supports OpenType language tag (`MNG`/`TOD`/`MCH`/`SIB`) and automatic
    /// Tate-chu-yoko (`auto_tate_chu_yoko_digits`).
    #[allow(clippy::too_many_arguments)]
    pub fn itemize_and_shape_v2(
        &mut self,
        text: &str,
        font_family: Option<String>,
        weight: u16,
        italic: bool,
        font_size: f32,
        line_height_factor: f32,
        language: Option<String>,
        auto_tate_chu_yoko_digits: u8,
    ) -> u32 {
        let span = TextSpanInput {
            byte_range: 0..text.len(),
            font_family: font_family.filter(|s| !s.is_empty()),
            font_id: None,
            weight: if weight == 0 { 400 } else { weight },
            italic,
            font_size: if font_size > 0.0 { font_size } else { 16.0 },
            line_height_factor: if line_height_factor > 0.0 {
                line_height_factor
            } else {
                1.2
            },
            inline_object: None,
            language: language.filter(|s| !s.trim().is_empty()),
            features: Vec::new(),
            tate_chu_yoko: false,
            encoding: mgl_core::MglEncoding::Unicode,
            encoding_mode: mgl_core::MglEncodingMode::TranscodeToUnicode,
        };
        let spans = [span];
        let runs = segment_with_options(text, &spans, auto_tate_chu_yoko_digits);
        let (shaped, _) =
            shape_runs_cached(text, &spans, &runs, &self.registry, &mut self.shape_cache);

        let id = self.alloc_handle_id();
        self.shaped_handles.insert(
            id,
            ShapedEntry {
                text: text.to_owned(),
                shaped,
            },
        );
        id
    }

    /// Returns packed `[id, byteStart, byteEnd, spanIndex, fontSize, lineHeightFactor, orientation]`
    /// (7 floats per `FallbackRun`).
    pub fn fallback_runs(&self, shaped_id: u32) -> Vec<f32> {
        let Some(entry) = self.shaped_handles.get(&shaped_id) else {
            return Vec::new();
        };
        let mut out = Vec::with_capacity(entry.shaped.fallback_runs.len() * 7);
        for fb in &entry.shaped.fallback_runs {
            out.extend_from_slice(&[
                fb.id as f32,
                fb.byte_range.start as f32,
                fb.byte_range.end as f32,
                fb.span_index as f32,
                fb.font_size,
                fb.line_height_factor,
                match fb.orientation {
                    RunOrientation::Rotated => 0.0,
                    RunOrientation::Upright => 1.0,
                    RunOrientation::TateChuYoko => 2.0,
                },
            ]);
        }
        out
    }

    /// Stage B: Combines external fallback measurements (`[id, width, height, ...]`)
    /// with shaped runs and returns a `layout_id` handle. Free with `free_layout`.
    pub fn layout_lines(
        &mut self,
        shaped_id: u32,
        ext_metrics: &[f32],
        max_height: f32,
        default_font_size: f32,
        default_line_height_factor: f32,
        caret_thickness: f32,
    ) -> u32 {
        let Some(entry) = self.shaped_handles.get(&shaped_id) else {
            return 0;
        };
        let mut ext = ExternalMetrics::new();
        for chunk in ext_metrics.chunks_exact(3) {
            ext.insert(chunk[0] as u32, chunk[1], chunk[2]);
        }
        let config = LayoutConfig {
            max_height,
            default_font_size: if default_font_size > 0.0 {
                default_font_size
            } else {
                16.0
            },
            default_line_height_factor: if default_line_height_factor > 0.0 {
                default_line_height_factor
            } else {
                1.2
            },
            caret_thickness: if caret_thickness > 0.0 {
                caret_thickness
            } else {
                2.0
            },
            ..LayoutConfig::default()
        };
        let layout = VerticalLineBreaker::layout(&entry.text, &entry.shaped, &ext, &config);
        let id = self.alloc_handle_id();
        self.layout_handles.insert(id, layout);
        id
    }

    /// Stage B (v2): Full v0.3 layout supporting `max_width`, `max_lines`, `ellipsis`,
    /// `text_align`, `column_spacing`, `paragraph_spacing`, `first_line_indent`,
    /// `hanging_indent`, and `tab_size`.
    #[allow(clippy::too_many_arguments)]
    pub fn layout_lines_v2(
        &mut self,
        shaped_id: u32,
        ext_metrics: &[f32],
        max_height: f32,
        max_width: f32,
        max_lines: u32,
        ellipsis: Option<String>,
        text_align: u8,
        column_spacing: f32,
        paragraph_spacing: f32,
        first_line_indent: f32,
        hanging_indent: f32,
        tab_size: f32,
        default_font_size: f32,
        default_line_height_factor: f32,
        caret_thickness: f32,
    ) -> u32 {
        let Some(entry) = self.shaped_handles.get(&shaped_id) else {
            return 0;
        };
        let mut ext = ExternalMetrics::new();
        for chunk in ext_metrics.chunks_exact(3) {
            ext.insert(chunk[0] as u32, chunk[1], chunk[2]);
        }
        let align = match text_align {
            1 => VerticalTextAlign::Center,
            2 => VerticalTextAlign::End,
            3 => VerticalTextAlign::Justify,
            _ => VerticalTextAlign::Start,
        };
        let config = LayoutConfig {
            max_height,
            max_width: if max_width > 0.0 {
                max_width
            } else {
                f32::INFINITY
            },
            max_lines: if max_lines > 0 {
                Some(max_lines as usize)
            } else {
                None
            },
            ellipsis: ellipsis.filter(|s| !s.is_empty()),
            text_align: align,
            column_spacing: column_spacing.max(0.0),
            paragraph_spacing: paragraph_spacing.max(0.0),
            first_line_indent: first_line_indent.max(0.0),
            hanging_indent: hanging_indent.max(0.0),
            tab_size: tab_size.max(0.0),
            default_font_size: if default_font_size > 0.0 {
                default_font_size
            } else {
                16.0
            },
            default_line_height_factor: if default_line_height_factor > 0.0 {
                default_line_height_factor
            } else {
                1.2
            },
            caret_thickness: if caret_thickness > 0.0 {
                caret_thickness
            } else {
                2.0
            },
            ..LayoutConfig::default()
        };
        let layout = VerticalLineBreaker::layout(&entry.text, &entry.shaped, &ext, &config);
        let id = self.alloc_handle_id();
        self.layout_handles.insert(id, layout);
        id
    }

    /// Lightweight pure size measurement returning `[width, height]`.
    #[allow(clippy::too_many_arguments)]
    pub fn measure_size(
        &self,
        shaped_id: u32,
        ext_metrics: &[f32],
        max_height: f32,
        max_width: f32,
        max_lines: u32,
        column_spacing: f32,
        paragraph_spacing: f32,
        default_font_size: f32,
        default_line_height_factor: f32,
    ) -> Vec<f32> {
        let Some(entry) = self.shaped_handles.get(&shaped_id) else {
            return vec![0.0, 0.0];
        };
        let mut ext = ExternalMetrics::new();
        for chunk in ext_metrics.chunks_exact(3) {
            ext.insert(chunk[0] as u32, chunk[1], chunk[2]);
        }
        let config = LayoutConfig {
            max_height,
            max_width: if max_width > 0.0 {
                max_width
            } else {
                f32::INFINITY
            },
            max_lines: if max_lines > 0 {
                Some(max_lines as usize)
            } else {
                None
            },
            column_spacing: column_spacing.max(0.0),
            paragraph_spacing: paragraph_spacing.max(0.0),
            default_font_size: if default_font_size > 0.0 {
                default_font_size
            } else {
                16.0
            },
            default_line_height_factor: if default_line_height_factor > 0.0 {
                default_line_height_factor
            } else {
                1.2
            },
            ..LayoutConfig::default()
        };
        let sz = measure_size(&entry.text, &entry.shaped, &ext, &config);
        vec![sz.width, sz.height]
    }

    /// Returns packed flat layout snapshot (7-float header + lines + 14-float runs + glyphs).
    pub fn layout_snapshot(&self, layout_id: u32) -> Vec<f32> {
        let Some(layout) = self.layout_handles.get(&layout_id) else {
            return Vec::new();
        };
        pack_layout(layout)
    }

    /// Lightweight chapter pagination returning packed `[pageIndex, byteStart, byteEnd, lineCount, width, height]`
    /// (6 floats per page) without materializing glyph buffers.
    pub fn paginate(
        &self,
        shaped_id: u32,
        ext_metrics: &[f32],
        page_width: f32,
        page_height: f32,
        default_font_size: f32,
        default_line_height_factor: f32,
        column_spacing: f32,
        paragraph_spacing: f32,
    ) -> Vec<f32> {
        let Some(entry) = self.shaped_handles.get(&shaped_id) else {
            return Vec::new();
        };
        let mut ext = ExternalMetrics::new();
        for chunk in ext_metrics.chunks_exact(3) {
            ext.insert(chunk[0] as u32, chunk[1], chunk[2]);
        }
        let config = LayoutConfig {
            max_height: page_height,
            column_spacing: column_spacing.max(0.0),
            paragraph_spacing: paragraph_spacing.max(0.0),
            default_font_size: if default_font_size > 0.0 {
                default_font_size
            } else {
                16.0
            },
            default_line_height_factor: if default_line_height_factor > 0.0 {
                default_line_height_factor
            } else {
                1.2
            },
            ..LayoutConfig::default()
        };
        let pages = mgl_core::paginate_shaped(
            &entry.text,
            &entry.shaped,
            &ext,
            page_width,
            page_height,
            &config,
        );
        let mut out = Vec::with_capacity(pages.len() * 6);
        for p in pages {
            out.extend_from_slice(&[
                p.page_index as f32,
                p.byte_start as f32,
                p.byte_end as f32,
                p.line_count as f32,
                p.width,
                p.height,
            ]);
        }
        out
    }

    pub fn hit_test(&self, layout_id: u32, x: f32, y: f32) -> Vec<u32> {
        let Some(layout) = self.layout_handles.get(&layout_id) else {
            return vec![0, 0, 1];
        };
        let res = layout.hit_test(x, y);
        vec![
            res.byte_offset as u32,
            res.line_index as u32,
            match res.affinity {
                Affinity::Upstream => 0,
                Affinity::Downstream => 1,
            },
        ]
    }

    pub fn caret_rect(&self, layout_id: u32, byte_offset: u32) -> Vec<f32> {
        let Some(layout) = self.layout_handles.get(&layout_id) else {
            return vec![0.0, 0.0, 0.0, 0.0];
        };
        let r = layout.caret_rect(byte_offset as usize);
        vec![r.x, r.y, r.width, r.height]
    }

    pub fn selection_boxes(&self, layout_id: u32, start_byte: u32, end_byte: u32) -> Vec<f32> {
        let Some(layout) = self.layout_handles.get(&layout_id) else {
            return Vec::new();
        };
        let boxes = layout.selection_boxes(start_byte as usize, end_byte as usize);
        let mut flat = Vec::with_capacity(boxes.len() * 4);
        for r in boxes {
            flat.extend_from_slice(&[r.x, r.y, r.width, r.height]);
        }
        flat
    }

    pub fn word_boundary(&self, layout_id: u32, byte_offset: u32) -> Vec<u32> {
        let Some(layout) = self.layout_handles.get(&layout_id) else {
            return vec![0, 0];
        };
        let range = layout.word_boundary_at(byte_offset as usize);
        vec![range.start as u32, range.end as u32]
    }

    /// Returns packed `[ok, units_per_em, verb_count, verbs..., coords...]`.
    pub fn extract_outline(&self, font_id: u32, glyph_id: u32) -> Vec<f32> {
        self.extract_outline_with_weight(font_id, glyph_id, 400)
    }

    /// Returns packed `[ok, units_per_em, verb_count, verbs..., coords...]` at Variable Font `weight`.
    pub fn extract_outline_with_weight(&self, font_id: u32, glyph_id: u32, weight: u16) -> Vec<f32> {
        let Ok(outline) = extract_outline_with_weight(&self.registry, font_id, glyph_id, weight)
        else {
            return vec![0.0];
        };
        let mut verbs = Vec::with_capacity(outline.commands.len());
        let mut coords = Vec::with_capacity(outline.commands.len() * 2);
        for cmd in outline.commands {
            match cmd {
                OutlineCommand::MoveTo { x, y } => {
                    verbs.push(0.0);
                    coords.extend_from_slice(&[x, y]);
                }
                OutlineCommand::LineTo { x, y } => {
                    verbs.push(1.0);
                    coords.extend_from_slice(&[x, y]);
                }
                OutlineCommand::QuadTo { cx, cy, x, y } => {
                    verbs.push(2.0);
                    coords.extend_from_slice(&[cx, cy, x, y]);
                }
                OutlineCommand::CurveTo {
                    cx0,
                    cy0,
                    cx1,
                    cy1,
                    x,
                    y,
                } => {
                    verbs.push(3.0);
                    coords.extend_from_slice(&[cx0, cy0, cx1, cy1, x, y]);
                }
                OutlineCommand::Close => {
                    verbs.push(4.0);
                }
            }
        }
        let mut out = Vec::with_capacity(3 + verbs.len() + coords.len());
        out.push(1.0);
        out.push(f32::from(outline.units_per_em));
        out.push(verbs.len() as f32);
        out.extend_from_slice(&verbs);
        out.extend_from_slice(&coords);
        out
    }

    pub fn free_shaped(&mut self, shaped_id: u32) {
        self.shaped_handles.remove(&shaped_id);
    }

    pub fn free_layout(&mut self, layout_id: u32) {
        self.layout_handles.remove(&layout_id);
    }

    fn alloc_handle_id(&mut self) -> u32 {
        let id = self.next_handle_id.max(1);
        self.next_handle_id = id.wrapping_add(1).max(1);
        id
    }
}

fn pack_layout(layout: &VerticalLayout) -> Vec<f32> {
    let mut line_data = Vec::with_capacity(layout.lines.len() * 10);
    let mut run_data = Vec::new();
    let mut glyph_data = Vec::new();
    let mut total_runs = 0usize;
    let mut total_glyphs = 0usize;

    for line in &layout.lines {
        let run_start = total_runs;
        for run in &line.runs {
            let (kind, ori, ref_id, font_size, central_spine_em, g_start, g_count) = match &run.kind {
                PositionedRunKind::Glyphs {
                    font_id,
                    font_size,
                    central_spine_em,
                    orientation,
                    glyphs,
                    ..
                } => {
                    let gs = total_glyphs;
                    for g in glyphs {
                        glyph_data.extend_from_slice(&[
                            g.glyph_id as f32,
                            g.cluster_start as f32,
                            g.cluster_end as f32,
                            g.x,
                            g.y,
                            g.advance,
                            g.x_offset,
                            g.y_offset,
                        ]);
                    }
                    total_glyphs += glyphs.len();
                    (
                        0.0,
                        match orientation {
                            RunOrientation::Rotated => 0.0,
                            RunOrientation::Upright => 1.0,
                            RunOrientation::TateChuYoko => 2.0,
                        },
                        *font_id as f32,
                        *font_size,
                        *central_spine_em,
                        gs as f32,
                        glyphs.len() as f32,
                    )
                }
                PositionedRunKind::Fallback {
                    fallback_id,
                    font_size,
                    orientation,
                } => (
                    1.0,
                    match orientation {
                        RunOrientation::Rotated => 0.0,
                        RunOrientation::Upright => 1.0,
                        RunOrientation::TateChuYoko => 2.0,
                    },
                    *fallback_id as f32,
                    *font_size,
                    0.40,
                    0.0,
                    0.0,
                ),
                PositionedRunKind::InlineObject { object_id } => {
                    (2.0, 1.0, *object_id as f32, 0.0, 0.40, 0.0, 0.0)
                }
                PositionedRunKind::Ellipsis {
                    font_size,
                    orientation,
                } => (
                    3.0,
                    match orientation {
                        RunOrientation::Rotated => 0.0,
                        RunOrientation::Upright => 1.0,
                        RunOrientation::TateChuYoko => 2.0,
                    },
                    0.0,
                    *font_size,
                    0.40,
                    0.0,
                    0.0,
                ),
            };

            run_data.extend_from_slice(&[
                run.byte_range.start as f32,
                run.byte_range.end as f32,
                run.span_index as f32,
                run.x,
                run.y,
                run.width,
                run.height,
                kind,
                ori,
                ref_id,
                font_size,
                central_spine_em,
                g_start,
                g_count,
            ]);
            total_runs += 1;
        }
        let run_count = total_runs - run_start;
        line_data.extend_from_slice(&[
            line.line_index as f32,
            line.byte_range.start as f32,
            line.byte_range.end as f32,
            line.range_with_break.end as f32,
            line.x,
            line.width,
            line.height,
            line.center_baseline_x,
            run_start as f32,
            run_count as f32,
        ]);
    }

    let mut out = Vec::with_capacity(7 + line_data.len() + run_data.len() + glyph_data.len());
    out.extend_from_slice(&[
        layout.width,
        layout.height,
        layout.lines.len() as f32,
        total_runs as f32,
        total_glyphs as f32,
        if layout.did_exceed_max_lines { 1.0 } else { 0.0 },
        layout.consumed_byte_end as f32,
    ]);
    out.extend_from_slice(&line_data);
    out.extend_from_slice(&run_data);
    out.extend_from_slice(&glyph_data);
    out
}

#[cfg(test)]
mod tests {
    use std::path::PathBuf;

    use super::*;

    #[test]
    fn wasm_engine_roundtrip_layout_and_outline() {
        let manifest_dir = PathBuf::from(env!("CARGO_MANIFEST_DIR"));
        let font_path = manifest_dir.join("../../assets/fonts/NotoSansMongolian-Regular.ttf");
        let bytes = std::fs::read(&font_path).expect("read NotoSansMongolian");

        let mut engine = WasmMglEngine::new();
        let font_id = engine.register_font("NotoSansMongolian", 400, false, 0, true, &bytes);
        assert!(font_id > 0);

        let text = "ᠮᠣᠩᠭᠣᠯ\u{202F}ᠤᠨ 传统 🎯 ᠪᠢᠴᠢᠭ";
        let shaped_id = engine.itemize_and_shape(
            text,
            Some("NotoSansMongolian".into()),
            400,
            false,
            20.0,
            1.2,
        );
        let fbs = engine.fallback_runs(shaped_id);
        assert_eq!(fbs.len(), 3 * 7);

        let mut ext = Vec::new();
        for chunk in fbs.chunks_exact(7) {
            ext.extend_from_slice(&[chunk[0], 22.0, 22.0]);
        }
        let layout_id = engine.layout_lines(shaped_id, &ext, 160.0, 20.0, 1.2, 2.0);
        let snap = engine.layout_snapshot(layout_id);
        assert!(snap.len() >= 7);
        assert!(snap[2] >= 2.0);
        assert_eq!(snap[6] as usize, text.len());

        let pages = engine.paginate(shaped_id, &ext, 60.0, 160.0, 20.0, 1.2, 0.0, 0.0);
        assert!(!pages.is_empty());
        assert_eq!(pages.len() % 6, 0);
        assert_eq!(pages[1] as usize, 0);
        assert_eq!(pages[pages.len() - 4] as usize, text.len());

        let wb = engine.word_boundary(layout_id, 3);
        assert_eq!(&text[wb[0] as usize..wb[1] as usize], "ᠮᠣᠩᠭᠣᠯ\u{202F}ᠤᠨ");

        engine.free_layout(layout_id);
        engine.free_shaped(shaped_id);
    }
}
