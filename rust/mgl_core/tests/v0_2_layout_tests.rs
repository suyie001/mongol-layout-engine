use std::path::PathBuf;

use mgl_core::{
    ExternalMetrics, FontRegistry, LayoutConfig, PositionedRunKind, VerticalLineBreaker,
    VerticalTextAlign, segment_plain_text, shape_runs,
};

fn load_noto_mongolian() -> FontRegistry {
    let font_path = PathBuf::from(env!("CARGO_MANIFEST_DIR"))
        .join("../../assets/fonts/NotoSansMongolian-Regular.ttf");
    let bytes = std::fs::read(&font_path).expect("NotoSansMongolian-Regular.ttf must exist");
    let mut reg = FontRegistry::new();
    reg.register("NotoSansMongolian".into(), 400, false, bytes)
        .expect("register NotoSansMongolian");
    reg
}

#[test]
fn dynamic_central_spine_em_computed_from_nirugu_and_propagated() {
    let reg = load_noto_mongolian();
    let fid = reg.default_font_id().expect("default font");
    let rec = reg.get(fid).expect("font record");
    // Noto Sans Mongolian U+180A Nirugu bbox y = [364, 444], upem = 1000 => ~0.404
    assert!(
        (rec.central_spine_em - 0.404).abs() < 0.02,
        "expected central_spine_em near 0.404, got {}",
        rec.central_spine_em
    );

    let text = "ᠮᠣᠩᠭᠣᠯ ᠪᠢᠴᠢᠭ";
    let (spans, runs) = segment_plain_text(text, 20.0);
    let shaped = shape_runs(text, &spans, &runs, &reg);
    let layout = VerticalLineBreaker::layout(
        text,
        &shaped,
        &ExternalMetrics::new(),
        &LayoutConfig {
            max_height: 300.0,
            default_font_size: 20.0,
            ..LayoutConfig::default()
        },
    );

    let mut checked = false;
    for line in &layout.lines {
        for run in &line.runs {
            if let PositionedRunKind::Glyphs {
                central_spine_em, ..
            } = run.kind
            {
                assert!((central_spine_em - rec.central_spine_em).abs() < 1e-5);
                checked = true;
            }
        }
    }
    assert!(checked, "expected at least one Glyphs run");
}

#[test]
fn max_lines_and_ellipsis_truncation() {
    let reg = load_noto_mongolian();
    let text = "ᠮᠣᠩᠭᠣᠯ ᠪᠢᠴᠢᠭ  бол ᠮᠣᠩᠭᠣᠯ\u{202F}ᠤᠨ ᠲᠡᠦᠬᠡ ᠰᠣᠶᠣᠯ\u{202F}ᠤᠨ ᠦᠨᠡᠲᠦ ᠥᠪ ᠮᠥᠨ ᠃";
    let (spans, runs) = segment_plain_text(text, 20.0);
    let shaped = shape_runs(text, &spans, &runs, &reg);

    let cfg = LayoutConfig {
        max_height: 120.0,
        max_lines: Some(2),
        ellipsis: Some("᠁".into()),
        default_font_size: 20.0,
        ..LayoutConfig::default()
    };
    let layout = VerticalLineBreaker::layout(text, &shaped, &ExternalMetrics::new(), &cfg);

    assert!(layout.did_exceed_max_lines);
    assert_eq!(layout.lines.len(), 2);
    assert!(layout.consumed_byte_end < text.len());
    assert!(text.is_char_boundary(layout.consumed_byte_end));

    let last_line = layout.lines.last().unwrap();
    assert!(
        matches!(
            last_line.runs.last().map(|r| &r.kind),
            Some(PositionedRunKind::Ellipsis { .. })
        ),
        "expected trailing Ellipsis run on last line"
    );
    assert!(
        last_line.height <= 120.0 + 1e-2,
        "last line with ellipsis should stay within max_height, got {}",
        last_line.height
    );
}

#[test]
fn justify_stretches_ascii_space_but_never_nnbsp_or_final_or_hard_break_lines() {
    let reg = load_noto_mongolian();
    // Line 1: soft-wrapped with internal U+0020 and U+202F NNBSP
    // Line 2: hard break '\n'
    // Line 3: final line
    let text = "ᠮᠣᠩᠭᠣᠯ\u{202F}ᠤᠨ ᠪᠢᠴᠢᠭ ᠰᠣᠶᠣᠯ ᠲᠡᠦᠬᠡ\nᠮᠣᠩᠭᠣᠯ ᠪᠢᠴᠢᠭ\nᠰᠠᠶᠢᠨ ᠪᠠᠶᠢᠨ᠎ᠠ";
    let (spans, runs) = segment_plain_text(text, 18.0);
    let shaped = shape_runs(text, &spans, &runs, &reg);

    let max_h = 180.0;
    let start_layout = VerticalLineBreaker::layout(
        text,
        &shaped,
        &ExternalMetrics::new(),
        &LayoutConfig {
            max_height: max_h,
            text_align: VerticalTextAlign::Start,
            default_font_size: 18.0,
            ..LayoutConfig::default()
        },
    );
    let justify_layout = VerticalLineBreaker::layout(
        text,
        &shaped,
        &ExternalMetrics::new(),
        &LayoutConfig {
            max_height: max_h,
            text_align: VerticalTextAlign::Justify,
            default_font_size: 18.0,
            ..LayoutConfig::default()
        },
    );

    assert_eq!(start_layout.lines.len(), justify_layout.lines.len());
    assert!(justify_layout.lines.len() >= 3);

    // Column 0 is soft-wrapped and has internal ASCII spaces: must stretch to max_height.
    let col0_start = &start_layout.lines[0];
    let col0_just = &justify_layout.lines[0];
    assert_eq!(col0_just.range_with_break.end, col0_just.byte_range.end);
    assert!(
        (col0_just.height - max_h).abs() < 1e-2,
        "soft-wrapped column 0 should justify to {max_h}, got {}",
        col0_just.height
    );

    // Verify U+202F (NNBSP) cluster advance was NOT stretched.
    let nnbsp_adv_start = find_cluster_advance(text, col0_start, "\u{202F}");
    let nnbsp_adv_just = find_cluster_advance(text, col0_just, "\u{202F}");
    assert!(nnbsp_adv_start.is_some() && nnbsp_adv_just.is_some());
    assert!(
        (nnbsp_adv_start.unwrap() - nnbsp_adv_just.unwrap()).abs() < 1e-4,
        "U+202F NNBSP must never be stretched by Justify"
    );

    // Hard-break lines and final line must NOT be stretched.
    for (s, j) in start_layout.lines.iter().zip(justify_layout.lines.iter()) {
        let is_hard = s.range_with_break.end > s.byte_range.end;
        let is_last = s.line_index + 1 == start_layout.lines.len();
        if is_hard || is_last {
            assert!(
                (s.height - j.height).abs() < 1e-4,
                "line {} (hard={is_hard}, last={is_last}) must not justify",
                s.line_index
            );
        }
    }
}

fn find_cluster_advance(
    text: &str,
    line: &mgl_core::VerticalLineMetrics,
    needle: &str,
) -> Option<f32> {
    for run in &line.runs {
        if let PositionedRunKind::Glyphs { glyphs, .. } = &run.kind {
            for g in glyphs {
                if &text[g.cluster_start..g.cluster_end] == needle {
                    return Some(g.advance);
                }
            }
        }
    }
    None
}

#[test]
fn kinsoku_prevents_forbidden_punctuation_at_column_start_or_end() {
    let reg = load_noto_mongolian();
    // Test Mongolian punctuation (᠂ ᠃) and CJK punctuation (。 ， 《) across many column heights.
    let text = "ᠮᠣᠩᠭᠣᠯ ᠪᠢᠴᠢᠭ᠂ ᠲᠡᠦᠬᠡ᠃ 汉字测试，蒙古文排版。 《标题》测试文本。";
    let (spans, runs) = segment_plain_text(text, 20.0);
    let shaped = shape_runs(text, &spans, &runs, &reg);

    let line_start_forbidden = ['᠂', '᠃', '᠄', '᠅', '，', '。', '、', '》', '」', '）'];
    let line_end_forbidden = ['《', '「', '『', '（', '(', '['];

    for h in [60.0f32, 75.0, 90.0, 105.0, 120.0, 140.0] {
        let layout = VerticalLineBreaker::layout(
            text,
            &shaped,
            &ExternalMetrics::new(),
            &LayoutConfig {
                max_height: h,
                default_font_size: 20.0,
                ..LayoutConfig::default()
            },
        );

        for line in &layout.lines {
            let slice = &text[line.byte_range.clone()];
            if let Some(first_ch) = slice.chars().next() {
                assert!(
                    !line_start_forbidden.contains(&first_ch),
                    "line {} at max_height={h} started with forbidden punctuation '{first_ch}' in slice {slice:?}",
                    line.line_index
                );
            }
            if line.line_index + 1 < layout.lines.len()
                && let Some(last_ch) = slice.trim_end().chars().next_back()
            {
                assert!(
                    !line_end_forbidden.contains(&last_ch),
                    "line {} at max_height={h} ended with forbidden opening punctuation '{last_ch}' in slice {slice:?}",
                    line.line_index
                );
            }
        }
    }
}

#[test]
fn column_spacing_paragraph_spacing_and_center_end_alignment() {
    let reg = load_noto_mongolian();
    let text = "ᠮᠣᠩᠭᠣᠯ\nᠪᠢᠴᠢᠭ";
    let (spans, runs) = segment_plain_text(text, 20.0);
    let shaped = shape_runs(text, &spans, &runs, &reg);

    let cfg = LayoutConfig {
        max_height: 200.0,
        text_align: VerticalTextAlign::Center,
        column_spacing: 6.0,
        paragraph_spacing: 10.0,
        default_font_size: 20.0,
        ..LayoutConfig::default()
    };
    let layout = VerticalLineBreaker::layout(text, &shaped, &ExternalMetrics::new(), &cfg);
    assert_eq!(layout.lines.len(), 2);

    // Column 1 X = col0.width + column_spacing (6) + paragraph_spacing (10)
    let expected_x1 = layout.lines[0].width + 16.0;
    assert!((layout.lines[1].x - expected_x1).abs() < 1e-4);
    // Total width must NOT include trailing spacing after the last column
    assert!((layout.width - layout.lines[1].right()).abs() < 1e-4);

    // Center alignment shifts first run's y to (200 - line.height) / 2
    let col0 = &layout.lines[0];
    let expected_top = (200.0 - col0.height) * 0.5;
    assert!((col0.runs[0].y - expected_top).abs() < 1e-3);
    // Caret at byte 0 must match the shifted top Y
    let caret0 = layout.caret_rect(0);
    assert!((caret0.y - expected_top).abs() < 1e-3);
}

#[test]
fn measure_size_matches_full_layout_and_layout_page_stops_early() {
    let reg = load_noto_mongolian();
    let text = "ᠮᠣᠩᠭᠣᠯ\u{202F}ᠤᠨ ᠪᠢᠴᠢᠭ ᠲᠡᠦᠬᠡ ᠰᠣᠶᠣᠯ\u{202F}ᠤᠨ ᠦᠨᠡᠲᠦ ᠥᠪ ᠮᠥᠨ ᠃ 汉字测试 Flutter 2026";
    let (spans, runs) = segment_plain_text(text, 20.0);
    let shaped = shape_runs(text, &spans, &runs, &reg);
    let ext = ExternalMetrics::new();

    let cfg = LayoutConfig {
        max_height: 150.0,
        column_spacing: 4.0,
        default_font_size: 20.0,
        ..LayoutConfig::default()
    };
    let full = VerticalLineBreaker::layout(text, &shaped, &ext, &cfg);
    let measured = mgl_core::measure_size(text, &shaped, &ext, &cfg);
    assert!(
        (full.width - measured.width).abs() < 1e-2,
        "width mismatch: full={}, measured={}",
        full.width,
        measured.width
    );
    assert!(
        (full.height - measured.height).abs() < 1e-2,
        "height mismatch: full={}, measured={}",
        full.height,
        measured.height
    );

    // layout_page with tight width budget stops early and returns a valid UTF-8 byte cursor
    let page = VerticalLineBreaker::layout_page(text, &shaped, &ext, 60.0, 150.0, &cfg);
    assert!(page.did_exceed_max_lines);
    assert!(page.width <= 60.0 + 1e-2);
    assert!(page.consumed_byte_end > 0 && page.consumed_byte_end < text.len());
    assert!(text.is_char_boundary(page.consumed_byte_end));
}

#[test]
fn paginate_100k_chars_seamless_coverage_and_performance() {
    let reg = load_noto_mongolian();
    let base_para =
        "ᠮᠣᠩᠭᠣᠯ\u{202F}ᠤᠨ ᠪᠢᠴᠢᠭ ᠲᠡᠦᠬᠡ ᠰᠣᠶᠣᠯ\u{202F}ᠤᠨ ᠦᠨᠡᠲᠦ ᠥᠪ ᠮᠥᠨ᠃ 汉字排版测试，蒙古文阅读器分页。\n";
    let base_chars = base_para.chars().count();
    let repeats = (100_000 / base_chars) + 1;
    let mut chapter = String::with_capacity(base_para.len() * repeats);
    for _ in 0..repeats {
        chapter.push_str(base_para);
    }
    assert!(chapter.chars().count() >= 100_000);

    let cfg = LayoutConfig {
        max_height: 600.0,
        column_spacing: 4.0,
        paragraph_spacing: 8.0,
        default_font_size: 18.0,
        ..LayoutConfig::default()
    };

    let t0 = std::time::Instant::now();
    let pages = mgl_core::paginate_text(&chapter, 360.0, 600.0, &cfg, &reg, &ExternalMetrics::new());
    let elapsed_ms = t0.elapsed().as_secs_f64() * 1000.0;

    assert!(pages.len() > 10, "expected many pages for 100k chars, got {}", pages.len());
    assert_eq!(pages.first().unwrap().byte_start, 0);
    assert_eq!(pages.last().unwrap().byte_end, chapter.len());

    let mut total_bytes = 0usize;
    for (idx, p) in pages.iter().enumerate() {
        assert_eq!(p.page_index, idx);
        assert!(p.byte_start < p.byte_end, "page {idx} must be non-empty");
        assert!(chapter.is_char_boundary(p.byte_start));
        assert!(chapter.is_char_boundary(p.byte_end));
        assert!(p.line_count >= 1);
        if idx > 0 {
            assert_eq!(
                pages[idx - 1].byte_end,
                p.byte_start,
                "gap or overlap between page {} and {idx}",
                idx - 1
            );
        }
        total_bytes += p.byte_end - p.byte_start;
    }
    assert_eq!(total_bytes, chapter.len());

    if !cfg!(debug_assertions) {
        assert!(
            elapsed_ms < 50.0,
            "100k-char pagination took {elapsed_ms:.2} ms (target < 50 ms in release)"
        );
    }
}

#[test]
fn cjk_vertical_punctuation_rotates_brackets_and_dashes_while_keeping_ideographs_upright() {
    let reg = load_noto_mongolian();
    let text = "《蒙古秘史》（第一卷）——传统……，。";
    let (spans, runs) = segment_plain_text(text, 20.0);
    let shaped = shape_runs(text, &spans, &runs, &reg);

    // Every paired bracket/dash/ellipsis must be Rotated fallback; ideographs and ， 。 stay Upright.
    let mut rotated_chars = Vec::new();
    let mut upright_chars = Vec::new();
    for fb in &shaped.fallback_runs {
        let s = &text[fb.byte_range.clone()];
        match fb.orientation {
            mgl_core::RunOrientation::Rotated => rotated_chars.push(s),
            mgl_core::RunOrientation::Upright | mgl_core::RunOrientation::TateChuYoko => {
                upright_chars.push(s)
            }
        }
    }
    assert_eq!(
        rotated_chars,
        vec!["《", "》", "（", "）", "—", "—", "…", "…"]
    );
    assert_eq!(
        upright_chars,
        vec!["蒙", "古", "秘", "史", "第", "一", "卷", "传", "统", "，", "。"]
    );

    // Verify `——` never splits across two columns across tight heights.
    for h in [65.0f32, 85.0, 105.0, 130.0] {
        let layout = VerticalLineBreaker::layout(
            text,
            &shaped,
            &ExternalMetrics::new(),
            &LayoutConfig {
                max_height: h,
                default_font_size: 20.0,
                ..LayoutConfig::default()
            },
        );
        for line in &layout.lines {
            let slice = &text[line.byte_range.clone()];
            assert!(
                !slice.ends_with('—') || slice.ends_with("——"),
                "double em-dash '——' was split across columns at max_height={h}: {slice:?}"
            );
            assert!(
                !slice.starts_with('》') && !slice.starts_with('）'),
                "closing bracket landed at column start at max_height={h}: {slice:?}"
            );
            if line.line_index + 1 < layout.lines.len() {
                assert!(
                    !slice.ends_with('《') && !slice.ends_with('（'),
                    "opening bracket stranded at column bottom at max_height={h}: {slice:?}"
                );
            }
        }
    }
}

#[test]
fn suppresses_visible_diagnostic_boxes_and_dotted_circles_for_control_chars() {
    let reg = load_noto_mongolian();
    let font_id = reg.default_font_id().expect("default font");

    // 1. Standalone ZWNJ, ZWJ, MVS, FVS1..FVS4 should never render visible boxes or dotted circles.
    let controls = "\u{200C}\u{200D}\u{180E}\u{180B}\u{180C}\u{180D}\u{180F}";
    let (spans, runs) = segment_plain_text(controls, 20.0);
    let shaped = shape_runs(controls, &spans, &runs, &reg);
    for item in &shaped.items {
        if let mgl_core::ShapedItem::Glyphs(run) = item {
            for g in &run.glyphs {
                assert_eq!(g.x_advance, 0.0, "standalone control char should be zero-width");
                let outline = mgl_core::extract_outline(&reg, font_id, g.glyph_id)
                    .expect("outline extraction");
                assert!(
                    outline.commands.is_empty(),
                    "standalone control char must not draw visible box/circle (gid={})",
                    g.glyph_id
                );
            }
        }
    }

    // 2. Ineffective FVS1 after 'ᠮ' keeps 'ᠮ' visible while suppressing the dashed [1] box.
    let ineffective = "ᠮ\u{180B}";
    let (spans2, runs2) = segment_plain_text(ineffective, 20.0);
    let shaped2 = shape_runs(ineffective, &spans2, &runs2, &reg);
    let mut visible_count = 0;
    for item in &shaped2.items {
        if let mgl_core::ShapedItem::Glyphs(run) = item {
            for g in &run.glyphs {
                let outline = mgl_core::extract_outline(&reg, font_id, g.glyph_id).unwrap();
                if !outline.commands.is_empty() {
                    visible_count += 1;
                }
            }
        }
    }
    assert_eq!(visible_count, 1, "only 'ᠮ' should be visible; ineffective FVS1 box suppressed");

    // 3. Valid MVS sequence 'ᠨ\u{180E}ᠠ' still preserves narrow gap (mvs.narrow > 0 advance).
    let valid_mvs = "ᠨ\u{180E}ᠠ";
    let (spans3, runs3) = segment_plain_text(valid_mvs, 20.0);
    let shaped3 = shape_runs(valid_mvs, &spans3, &runs3, &reg);
    let mvs_glyph = shaped3
        .items
        .iter()
        .find_map(|item| {
            if let mgl_core::ShapedItem::Glyphs(run) = item {
                run.glyphs.get(1)
            } else {
                None
            }
        })
        .expect("mvs glyph");
    assert!(
        mvs_glyph.x_advance > 0.0,
        "valid MVS before 'ᠠ' must keep its narrow gap advance"
    );
}

#[test]
fn v0_3_tate_chu_yoko_auto_digits_and_explicit_span() {
    let reg = load_noto_mongolian();
    let text = "2026年12月8日 第25页";
    let spans = vec![mgl_core::TextSpanInput::plain(0..text.len(), 20.0)];
    let runs = mgl_core::segment_with_options(text, &spans, 2);

    let tcy_slices: Vec<&str> = runs
        .iter()
        .filter(|r| r.orientation == mgl_core::RunOrientation::TateChuYoko)
        .map(|r| &text[r.byte_range.clone()])
        .collect();
    assert_eq!(tcy_slices, vec!["12", "8", "25"]);

    let shaped = shape_runs(text, &spans, &runs, &reg);
    let mut ext = ExternalMetrics::new();
    for fb in &shaped.fallback_runs {
        ext.insert(fb.id, 22.0, 22.0);
    }
    let layout = VerticalLineBreaker::layout(
        text,
        &shaped,
        &ext,
        &LayoutConfig {
            max_height: 400.0,
            default_font_size: 20.0,
            ..LayoutConfig::default()
        },
    );
    let tcy_runs: Vec<&str> = layout.lines[0]
        .runs
        .iter()
        .filter(|r| {
            matches!(
                r.kind,
                PositionedRunKind::Fallback {
                    orientation: mgl_core::RunOrientation::TateChuYoko,
                    ..
                }
            )
        })
        .map(|r| &text[r.byte_range.clone()])
        .collect();
    assert_eq!(tcy_runs, vec!["12", "8", "25"]);
}

#[test]
fn v0_3_first_line_indent_hanging_indent_and_tab_stops() {
    let reg = load_noto_mongolian();
    let text = "ᠮᠣᠩᠭᠣᠯ ᠪᠢᠴᠢᠭ ᠬᠦᠮᠦᠨ ᠪᠦᠷ\nᠠ\tᠪ";
    let (spans, runs) = segment_plain_text(text, 20.0);
    let shaped = shape_runs(text, &spans, &runs, &reg);

    let cfg = LayoutConfig {
        max_height: 120.0,
        first_line_indent: 40.0,
        hanging_indent: 20.0,
        tab_size: 80.0,
        default_font_size: 20.0,
        ..LayoutConfig::default()
    };
    let layout = VerticalLineBreaker::layout(text, &shaped, &ExternalMetrics::new(), &cfg);
    assert!(layout.lines.len() >= 3, "expected wrapped para 1 + para 2");

    // Paragraph 1 first column starts at first_line_indent = 40.0
    assert!((layout.lines[0].runs[0].y - 40.0).abs() < 1e-3);
    // Paragraph 1 soft-wrapped continuation column starts at hanging_indent = 20.0
    assert!((layout.lines[1].runs[0].y - 20.0).abs() < 1e-3);

    // Paragraph 2 (after \n) restarts at first_line_indent = 40.0, and '\t' snaps next glyph to 80.0!
    let para2 = layout.lines.last().unwrap();
    assert!((para2.runs[0].y - 40.0).abs() < 1e-3);
    let b_glyph = para2
        .runs
        .iter()
        .find_map(|r| {
            if let PositionedRunKind::Glyphs { glyphs, .. } = &r.kind {
                glyphs.iter().find(|g| &text[g.cluster_start..g.cluster_end] == "ᠪ")
            } else {
                None
            }
        })
        .expect("glyph after tab");
    assert!(
        (b_glyph.y - 80.0).abs() < 1e-3,
        "expected glyph after \\t to align to tab stop 80.0, got {}",
        b_glyph.y
    );

    // measure_size must match full layout width/height with indents & tabs.
    let measured = mgl_core::measure_size(text, &shaped, &ExternalMetrics::new(), &cfg);
    assert!((measured.width - layout.width).abs() < 1e-2);
}

#[test]
fn v0_3_opentype_language_features_and_weight_outline() {
    let reg = load_noto_mongolian();
    let font_id = reg.default_font_id().unwrap();
    let text = "ᠮᠣᠩᠭᠣᠯ ᡐᡆᡑᡆ ᠮᠠᠨᠵᡠ";

    for lang in ["MNG", "TOD", "MCH", "SIB"] {
        let mut span = mgl_core::TextSpanInput::plain(0..text.len(), 20.0);
        span.language = Some(lang.to_owned());
        span.weight = 700;
        span.features = vec![mgl_core::OpenTypeFeature::new(*b"calt", 1)];
        let spans = [span];
        let runs = mgl_core::segment(text, &spans);
        let shaped = shape_runs(text, &spans, &runs, &reg);
        let first_gid = shaped
            .items
            .iter()
            .find_map(|i| match i {
                mgl_core::ShapedItem::Glyphs(r) => r.glyphs.first().map(|g| g.glyph_id),
                _ => None,
            })
            .expect("shaped glyph");
        assert_ne!(first_gid, 0);
        let outline = mgl_core::extract_outline_with_weight(&reg, font_id, first_gid, 700)
            .expect("outline with weight");
        assert!(!outline.commands.is_empty());
    }
}
