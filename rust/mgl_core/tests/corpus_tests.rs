use std::path::PathBuf;
use std::time::Instant;

use mgl_core::{
    ExternalMetrics, InlineObject, LayoutConfig, OutlineCommand, OutlineError, ParagraphShapeCache,
    PositionedRunKind, RunOrientation, ScriptKind, ShapedItem, TextRunKind, TextSpanInput,
    VerticalLineBreaker, extract_outline, layout_text, segment, segment_plain_text, shape_runs,
    shape_runs_cached,
};
use mgl_core::FontRegistry;

fn load_noto_mongolian_bytes() -> Vec<u8> {
    let manifest_dir = PathBuf::from(env!("CARGO_MANIFEST_DIR"));
    let font_path = manifest_dir.join("../../example/assets/fonts/NotoSansMongolian-Regular.ttf");
    std::fs::read(&font_path)
        .unwrap_or_else(|e| panic!("failed to read {}: {e}", font_path.display()))
}

fn setup_registry() -> (FontRegistry, u32) {
    let mut registry = FontRegistry::new();
    let bytes = load_noto_mongolian_bytes();
    let id = registry
        .register_with_options(
            "NotoSansMongolian".to_owned(),
            400,
            false,
            0,
            true,
            bytes,
        )
        .expect("register NotoSansMongolian");
    (registry, id)
}

fn assert_no_notdef_in_shaped(items: &[ShapedItem]) {
    for item in items {
        if let ShapedItem::Glyphs(run) = item {
            assert!(
                !run.glyphs.is_empty(),
                "ShapedRun should never be empty for {:?}",
                run.byte_range
            );
            for glyph in &run.glyphs {
                assert_ne!(
                    glyph.glyph_id, 0,
                    "found .notdef (glyph_id == 0) inside ShapedRun at cluster {}..{}",
                    glyph.cluster_start, glyph.cluster_end
                );
            }
        }
    }
}

/// Builds a minimal valid SFNT TrueType font supporting ASCII space (0x20) + custom `codepoints`.
/// Used to verify Tier 1 -> Tier 2 fallback lookup independently of external font files.
fn build_minimal_sfnt(codepoints: &[char], advance: u16) -> Vec<u8> {
    let upem: u16 = 1000;
    let num_glyphs: u16 = 1 + codepoints.len() as u16; // gid 0 = .notdef, 1.. = codepoints

    let mut head = vec![0u8; 54];
    head[0..4].copy_from_slice(&0x0001_0000u32.to_be_bytes()); // major.minor
    head[12..16].copy_from_slice(&0x5F0F_3CF5u32.to_be_bytes()); // magicNumber
    head[18..20].copy_from_slice(&upem.to_be_bytes()); // unitsPerEm
    head[50..52].copy_from_slice(&0i16.to_be_bytes()); // indexToLocFormat = short

    let mut maxp = vec![0u8; 32];
    maxp[0..4].copy_from_slice(&0x0001_0000u32.to_be_bytes()); // v1.0
    maxp[4..6].copy_from_slice(&num_glyphs.to_be_bytes());

    let mut hhea = vec![0u8; 36];
    hhea[0..4].copy_from_slice(&0x0001_0000u32.to_be_bytes());
    hhea[4..6].copy_from_slice(&800i16.to_be_bytes()); // ascender
    hhea[6..8].copy_from_slice(&(-200i16).to_be_bytes()); // descender
    hhea[10..12].copy_from_slice(&advance.to_be_bytes()); // advanceWidthMax
    hhea[34..36].copy_from_slice(&num_glyphs.to_be_bytes()); // numberOfHMetrics

    let mut hmtx = Vec::with_capacity(num_glyphs as usize * 4);
    for _ in 0..num_glyphs {
        hmtx.extend_from_slice(&advance.to_be_bytes());
        hmtx.extend_from_slice(&0i16.to_be_bytes());
    }

    // Minimal glyph 0 empty outline (loca short offsets all 0)
    let loca = vec![0u8; (num_glyphs as usize + 1) * 2];
    let glyf = vec![0u8; 4];

    // Format 12 cmap supporting any Unicode scalar value cleanly
    let mut sorted: Vec<(u32, u32)> = codepoints
        .iter()
        .enumerate()
        .map(|(i, &c)| (c as u32, (i + 1) as u32))
        .collect();
    sorted.sort_by_key(|&(cp, _)| cp);

    let sub_len = 16 + sorted.len() * 12;
    let mut cmap = Vec::with_capacity(4 + 8 + sub_len);
    cmap.extend_from_slice(&0u16.to_be_bytes()); // version
    cmap.extend_from_slice(&1u16.to_be_bytes()); // numTables
    cmap.extend_from_slice(&3u16.to_be_bytes()); // platformID: Windows
    cmap.extend_from_slice(&10u16.to_be_bytes()); // encodingID: Unicode full repertoire
    cmap.extend_from_slice(&12u32.to_be_bytes()); // offset
    // format 12 subtable
    cmap.extend_from_slice(&12u16.to_be_bytes()); // format
    cmap.extend_from_slice(&0u16.to_be_bytes()); // reserved
    cmap.extend_from_slice(&(sub_len as u32).to_be_bytes());
    cmap.extend_from_slice(&0u32.to_be_bytes()); // language
    cmap.extend_from_slice(&(sorted.len() as u32).to_be_bytes()); // numGroups
    for (cp, gid) in sorted {
        cmap.extend_from_slice(&cp.to_be_bytes());
        cmap.extend_from_slice(&cp.to_be_bytes());
        cmap.extend_from_slice(&gid.to_be_bytes());
    }

    // Alphabetically ordered SFNT tables
    let tables: [(&[u8; 4], Vec<u8>); 7] = [
        (b"cmap", cmap),
        (b"glyf", glyf),
        (b"head", head),
        (b"hhea", hhea),
        (b"hmtx", hmtx),
        (b"loca", loca),
        (b"maxp", maxp),
    ];

    let num_tables = tables.len() as u16;
    let header_len = 12 + tables.len() * 16;
    let mut offset = header_len;
    let mut dir = Vec::new();
    let mut body = Vec::new();

    // SFNT offset subtable
    dir.extend_from_slice(&0x0001_0000u32.to_be_bytes());
    dir.extend_from_slice(&num_tables.to_be_bytes());
    dir.extend_from_slice(&64u16.to_be_bytes()); // searchRange
    dir.extend_from_slice(&2u16.to_be_bytes()); // entrySelector
    dir.extend_from_slice(&48u16.to_be_bytes()); // rangeShift

    for (tag, data) in tables {
        let len = data.len() as u32;
        dir.extend_from_slice(tag);
        dir.extend_from_slice(&0u32.to_be_bytes()); // checksum (not checked)
        dir.extend_from_slice(&(offset as u32).to_be_bytes());
        dir.extend_from_slice(&len.to_be_bytes());

        body.extend_from_slice(&data);
        while body.len() % 4 != 0 {
            body.push(0);
        }
        offset = header_len + body.len();
    }

    dir.extend_from_slice(&body);
    dir
}

#[test]
fn corpus_1_basic_mongolian_and_tblr_columns() {
    let (registry, _) = setup_registry();
    let ext = ExternalMetrics::new();

    for sample in [
        "ᠮᠣᠩᠭᠣᠯ ᠪᠢᠴᠢᠭ",
        "ᠨᠢᠭᠡ ᠬᠣᠶᠠᠷ ᠭᠤᠷᠪᠠ ᠳᠦᠷᠪᠡ ᠲᠠᠪᠤ ᠵᠢᠷᠭᠤᠭ᠎ᠠ ᠳᠣᠯᠣᠭ᠎ᠠ ᠨᠠᠢᠮᠠ ᠶᠢᠰᠦ ᠠᠷᠪᠠ",
        "ᠬᠦᠮᠦᠨ ᠪᠦᠷ ᠲᠥᠷᠥᠵᠦ ᠮᠡᠨᠳᠡᠯᠡᠬᠦ ᠡᠷᠬᠡ ᠴᠢᠯᠥᠭᠡ ᠲᠡᠢ᠂",
    ] {
        let (shaped, layout) = layout_text(sample, 20.0, f32::INFINITY, &registry, &ext);
        assert_no_notdef_in_shaped(&shaped.items);
        assert!(shaped.fallback_runs.is_empty(), "unexpected fallback for {sample}");
        assert_eq!(layout.lines.len(), 1);
        assert!(layout.lines[0].height > 0.0);
    }

    // Verify TB-LR column progression: Column 0 on left, Column 1..N strictly to the right.
    let numbers = "ᠨᠢᠭᠡ ᠬᠣᠶᠠᠷ ᠭᠤᠷᠪᠠ ᠳᠦᠷᠪᠡ ᠲᠠᠪᠤ ᠵᠢᠷᠭᠤᠭ᠎ᠠ ᠳᠣᠯᠣᠭ᠎ᠠ ᠨᠠᠢᠮᠠ ᠶᠢᠰᠦ ᠠᠷᠪᠠ";
    let (_, wrapped) = layout_text(numbers, 20.0, 140.0, &registry, &ext);
    assert!(
        wrapped.lines.len() >= 3,
        "expected >= 3 columns, got {}",
        wrapped.lines.len()
    );
    for pair in wrapped.lines.windows(2) {
        assert!(
            pair[1].x > pair[0].x,
            "expected strict TB-LR left-to-right columns, got {} then {}",
            pair[0].x,
            pair[1].x
        );
        assert!(
            (pair[1].x - (pair[0].x + pair[0].width)).abs() < 1e-4,
            "adjacent columns must abut cleanly"
        );
    }
}

#[test]
fn corpus_2_nnbsp_sticky_binding_and_word_selection() {
    let (registry, _) = setup_registry();
    let ext = ExternalMetrics::new();

    // Exact NNBSP corpus: prefix + stem+NNBSP+suffix.
    let prefix = "ᠠ ";
    let stem = "ᠮᠣᠩᠭᠣᠯ";
    let bound_word = "ᠮᠣᠩᠭᠣᠯ\u{202F}ᠤᠨ";
    let full_text = "ᠠ ᠮᠣᠩᠭᠣᠯ\u{202F}ᠤᠨ ᠪᠢᠴᠢᠭ\u{202F}ᠲᠦ";

    let (_, prefix_layout) = layout_text(prefix, 20.0, f32::INFINITY, &registry, &ext);
    let (_, stem_layout) = layout_text(stem, 20.0, f32::INFINITY, &registry, &ext);
    let (_, bound_layout) = layout_text(bound_word, 20.0, f32::INFINITY, &registry, &ext);

    let prefix_h = prefix_layout.lines[0].height;
    let stem_h = stem_layout.lines[0].height;
    let bound_h = bound_layout.lines[0].height;
    assert!(bound_h > stem_h);

    // Critical column height: `prefix + stem` fits, `prefix + stem + \u{202F} + suffix` overflows!
    let critical_max_height = prefix_h + stem_h + (bound_h - stem_h) * 0.4;
    assert!(critical_max_height > prefix_h + stem_h);
    assert!(critical_max_height < prefix_h + bound_h);

    let (shaped, layout) = layout_text(full_text, 20.0, critical_max_height, &registry, &ext);
    assert_no_notdef_in_shaped(&shaped.items);
    assert!(layout.lines.len() >= 2);

    let col0_text = &full_text[layout.lines[0].byte_range.clone()];
    let col1_text = &full_text[layout.lines[1].byte_range.clone()];
    assert_eq!(col0_text, "ᠠ ");
    assert!(
        col1_text.starts_with("ᠮᠣᠩᠭᠣᠯ\u{202F}ᠤᠨ"),
        "NNBSP stem+suffix was split across columns! col0={col0_text:?}, col1={col1_text:?}"
    );

    // Double-click word selection on stem or suffix selects entire stem+NNBSP+suffix.
    let nnbsp_offset = full_text.find('\u{202F}').unwrap();
    let suffix_offset = nnbsp_offset + '\u{202F}'.len_utf8();
    let stem_offset = full_text.find("ᠮᠣᠩᠭᠣᠯ").unwrap();
    let b1 = layout.word_boundary_at(stem_offset);
    let b2 = layout.word_boundary_at(suffix_offset);
    assert_eq!(b1, b2);
    assert_eq!(&full_text[b1], "ᠮᠣᠩᠭᠣᠯ\u{202F}ᠤᠨ");
}

#[test]
fn corpus_2_mvs_fvs_nirugu_never_split_and_shape_cleanly() {
    let (registry, _) = setup_registry();
    let ext = ExternalMetrics::new();

    for sample in [
        "ᠵᠢᠷᠭᠤᠭ\u{180E}ᠠ",
        "ᠳᠣᠯᠣᠭ\u{180E}ᠠ",
        "ᠠ\u{180B}",
        "ᠣ\u{180C}",
        "ᠥ\u{180D}",
        "ᠥ\u{180F}",
        "ᠮᠣᠩᠭᠣᠯ\u{180A}",
    ] {
        let (spans, runs) = segment_plain_text(sample, 20.0);
        assert_eq!(runs.len(), 1, "segmenter split sticky sample {sample:?}: {runs:?}");
        assert_eq!(runs[0].kind, TextRunKind::Shaped(ScriptKind::Mongolian));

        let shaped = shape_runs(sample, &spans, &runs, &registry);
        assert_no_notdef_in_shaped(&shaped.items);
        assert!(shaped.fallback_runs.is_empty(), "unexpected fallback for {sample:?}");

        // Even with tight max_height where wrapping happens, MVS/FVS must stay attached.
        let (_, layout) = layout_text(sample, 20.0, 200.0, &registry, &ext);
        assert_eq!(layout.lines.len(), 1);
    }
}

#[test]
fn corpus_3_mixed_script_notdef_fallback_and_center_baseline() {
    let (registry, _) = setup_registry();

    let standard_mixed = "ᠮᠣᠩᠭᠣᠯ ᠪᠢᠴᠢᠭ 传统蒙古文 Flutter 2026 🎯 ᠮᠣᠩᠭᠣᠯ\u{202F}ᠤᠨ 排版引擎";
    let extreme_notdef = "ᠮᠣᠩᠭᠣᠯ 𠮷 𰻞 👨‍👩‍👧‍👦 café 100% ᠪᠢᠴᠢᠭ";

    for text in [standard_mixed, extreme_notdef] {
        let (spans, runs) = segment_plain_text(text, 20.0);
        let shaped = shape_runs(text, &spans, &runs, &registry);

        // Zero .notdef in any ShapedRun.
        assert_no_notdef_in_shaped(&shaped.items);

        // Verify fallback runs cover all upright ideographs & ZWJ emoji sequences without splitting.
        let fb_slices: Vec<&str> = shaped
            .fallback_runs
            .iter()
            .map(|fb| &text[fb.byte_range.clone()])
            .collect();

        if text == extreme_notdef {
            assert!(fb_slices.contains(&"𠮷"), "missing 𠮷: {fb_slices:?}");
            assert!(fb_slices.contains(&"𰻞"), "missing 𰻞: {fb_slices:?}");
            assert!(fb_slices.contains(&"👨‍👩‍👧‍👦"), "ZWJ emoji split! {fb_slices:?}");
            // Verify upright items are Marked Upright and rotated fallback (like 'é' if missing) is Rotated.
            for fb in &shaped.fallback_runs {
                let s = &text[fb.byte_range.clone()];
                if matches!(s, "𠮷" | "𰻞" | "👨‍👩‍👧‍👦") {
                    assert_eq!(fb.orientation, RunOrientation::Upright);
                }
            }
        } else {
            for ch in ["传", "统", "蒙", "古", "文", "🎯", "排", "版", "引", "擎"] {
                assert!(fb_slices.contains(&ch), "missing upright {ch}: {fb_slices:?}");
            }
        }

        // Feed heterogeneous ExternalMetrics widths into VerticalLineBreaker and verify center alignment.
        let mut ext = ExternalMetrics::new();
        for (idx, fb) in shaped.fallback_runs.iter().enumerate() {
            let w = if idx % 2 == 0 { 28.0 } else { 18.0 };
            let h = if fb.orientation == RunOrientation::Upright { 22.0 } else { 14.0 };
            ext.insert(fb.id, w, h);
        }

        let config = LayoutConfig {
            max_height: 160.0,
            default_font_size: 20.0,
            ..LayoutConfig::default()
        };
        let layout = VerticalLineBreaker::layout(text, &shaped, &ext, &config);
        assert!(layout.lines.len() >= 2);

        for line in &layout.lines {
            for run in &line.runs {
                let run_center_x = run.x + run.width * 0.5;
                assert!(
                    (run_center_x - line.center_baseline_x).abs() < 1e-3,
                    "run {:?} not centered on column center_baseline_x ({} vs {})",
                    run.byte_range,
                    run_center_x,
                    line.center_baseline_x
                );
            }
        }
    }
}

#[test]
fn corpus_4_multi_font_tier2_fallback_and_unregister() {
    let mut registry = FontRegistry::new();
    let noto_bytes = load_noto_mongolian_bytes();

    let font_a = registry
        .register_with_options("FontA".into(), 400, false, 0, true, noto_bytes.clone())
        .expect("register FontA");
    let font_b = registry
        .register_with_options("FontB".into(), 700, false, 0, false, noto_bytes)
        .expect("register FontB");

    // Verify NotoSansMongolian lacks Greek 'Ω' (U+03A9) and 'Ψ' (U+03A8),
    // then register a Tier 2 fallback font covering only 'Ω' so 'Ω' resolves via Tier 2
    // while 'Ψ' falls through cleanly to Tier 3 FallbackRun(Rotated).
    assert!(!registry.get(font_a).unwrap().has_glyph('\u{03A9}'));
    assert!(!registry.get(font_a).unwrap().has_glyph('\u{03A8}'));
    let tier2_bytes = build_minimal_sfnt(&['\u{03A9}', '\u{1820}'], 600);
    let tier2_id = registry
        .register("Tier2Extras".into(), 400, false, tier2_bytes)
        .expect("register Tier2Extras");
    assert!(registry.add_fallback(tier2_id));
    assert_eq!(registry.fallback_chain(), &[tier2_id]);

    let text = "ᠮᠣᠩᠭᠣᠯ ΩΨ ᠪᠢᠴᠢᠭ";
    let split1 = text.find("ΩΨ").unwrap();
    let split2 = text.find("ᠪᠢᠴᠢᠭ").unwrap();

    let spans = vec![
        TextSpanInput {
            byte_range: 0..split1,
            font_family: Some("FontA".into()),
            ..TextSpanInput::plain(0..split1, 20.0)
        },
        TextSpanInput {
            byte_range: split1..split2,
            font_family: Some("FontA".into()),
            ..TextSpanInput::plain(split1..split2, 20.0)
        },
        TextSpanInput {
            byte_range: split2..text.len(),
            font_family: Some("FontB".into()),
            weight: 700,
            ..TextSpanInput::plain(split2..text.len(), 20.0)
        },
    ];

    let runs = segment(text, &spans);
    let shaped = shape_runs(text, &spans, &runs, &registry);
    assert_no_notdef_in_shaped(&shaped.items);

    let used_font_ids: Vec<u32> = shaped
        .items
        .iter()
        .filter_map(|item| match item {
            ShapedItem::Glyphs(r) => Some(r.font_id),
            _ => None,
        })
        .collect();
    assert!(used_font_ids.contains(&font_a));
    assert!(used_font_ids.contains(&font_b));
    assert!(
        used_font_ids.contains(&tier2_id),
        "expected Tier 2 font {tier2_id} to resolve missing 'Ω', got {used_font_ids:?}"
    );
    let fb_texts: Vec<&str> = shaped
        .fallback_runs
        .iter()
        .map(|fb| &text[fb.byte_range.clone()])
        .collect();
    assert_eq!(fb_texts, vec!["Ψ"]);

    // Unregister FontB -> spans requesting FontB cleanly fall back to default FontA.
    assert_eq!(registry.unregister_family("FontB"), 1);
    let shaped_after = shape_runs(text, &spans, &runs, &registry);
    assert_no_notdef_in_shaped(&shaped_after.items);
    let after_ids: Vec<u32> = shaped_after
        .items
        .iter()
        .filter_map(|item| match item {
            ShapedItem::Glyphs(r) => Some(r.font_id),
            _ => None,
        })
        .collect();
    assert!(!after_ids.contains(&font_b));
    assert!(after_ids.contains(&font_a));
}

#[test]
fn outline_extractor_normalized_commands_and_errors() {
    let (registry, font_id) = setup_registry();
    let sample = "ᠮᠣᠩᠭᠣᠯ ᠪᠢᠴᠢᠭ";
    let (spans, runs) = segment_plain_text(sample, 20.0);
    let shaped = shape_runs(sample, &spans, &runs, &registry);

    let mut non_empty_outlines = 0usize;
    for item in &shaped.items {
        if let ShapedItem::Glyphs(run) = item {
            for g in &run.glyphs {
                let outline = extract_outline(&registry, run.font_id, g.glyph_id)
                    .expect("valid glyph outline");
                assert_eq!(outline.units_per_em, 1000);
                if !outline.commands.is_empty() {
                    non_empty_outlines += 1;
                    assert!(matches!(outline.commands[0], OutlineCommand::MoveTo { .. }));
                    let bounds = outline.bounds.expect("non-empty glyph has bounds");
                    assert!(bounds.max_x >= bounds.min_x);
                    assert!(bounds.max_y >= bounds.min_y);
                    // Normalized em-square coordinates stay within reasonable bounds.
                    assert!(bounds.max_x.abs() < 5.0 && bounds.max_y.abs() < 5.0);
                }
            }
        }
    }
    assert!(non_empty_outlines > 5);

    // Space glyph is valid and returns empty commands without error.
    let space_gid = registry.get(font_id).unwrap().map_char(' ').unwrap();
    let space_outline = extract_outline(&registry, font_id, space_gid).unwrap();
    assert!(space_outline.commands.is_empty());
    assert!(space_outline.bounds.is_none());

    // Error paths.
    assert_eq!(
        extract_outline(&registry, 9999, 1),
        Err(OutlineError::FontNotFound(9999))
    );
    assert_eq!(
        extract_outline(&registry, font_id, 65000),
        Err(OutlineError::GlyphNotFound {
            font_id,
            glyph_id: 65000
        })
    );
}

#[test]
fn corpus_5_edge_cases_hittest_caret_selection_and_inline_object() {
    let (registry, _) = setup_registry();
    let ext = ExternalMetrics::new();

    // 1. Empty string
    let (_, empty_layout) = layout_text("", 20.0, 200.0, &registry, &ext);
    assert_eq!(empty_layout.lines.len(), 1);
    assert!(empty_layout.caret_rect(0).width > 0.0);
    assert_eq!(empty_layout.hit_test(5.0, 5.0).byte_offset, 0);
    assert!(empty_layout.selection_boxes(0, 0).is_empty());
    assert_eq!(empty_layout.word_boundary_at(0), 0..0);

    // 2. Pure newlines: "\n" and "\n\n\n"
    let (_, nl1) = layout_text("\n", 20.0, 200.0, &registry, &ext);
    assert_eq!(nl1.lines.len(), 2);
    assert!(nl1.lines[1].x > nl1.lines[0].x);

    let (_, nl3) = layout_text("\n\n\n", 20.0, 200.0, &registry, &ext);
    assert_eq!(nl3.lines.len(), 4);
    for i in 0..4 {
        let caret = nl3.caret_rect(i);
        assert!(
            (caret.x - nl3.lines[i].x).abs() < 1e-4,
            "caret at offset {i} did not dock on column {i}: {caret:?} vs {:?}",
            nl3.lines[i]
        );
    }
    let nl_sel = nl3.selection_boxes(0, 3);
    assert_eq!(nl_sel.len(), 3);

    // 3. Overlong 40-char unbroken Mongolian word forces break safely without infinite loop.
    let long_word = "ᠮ".repeat(40);
    let (_, long_layout) = layout_text(&long_word, 20.0, 75.0, &registry, &ext);
    assert!(long_layout.lines.len() >= 3);
    assert_eq!(long_layout.lines.first().unwrap().byte_range.start, 0);
    assert_eq!(long_layout.lines.last().unwrap().byte_range.end, long_word.len());
    for pair in long_layout.lines.windows(2) {
        assert_eq!(pair[0].byte_range.end, pair[1].byte_range.start);
        assert!(pair[0].byte_range.len() > 0);
    }

    // 4. Multi-column selection and hit-test clamping.
    let multi = "ᠨᠢᠭᠡ ᠬᠣᠶᠠᠷ ᠭᠤᠷᠪᠠ ᠳᠦᠷᠪᠡ ᠲᠠᠪᠤ ᠵᠢᠷᠭᠤᠭ᠎ᠠ ᠳᠣᠯᠣᠭ᠎ᠠ ᠨᠠᠢᠮᠠ ᠶᠢᠰᠦ ᠠᠷᠪᠠ";
    let (_, multi_layout) = layout_text(multi, 20.0, 120.0, &registry, &ext);
    assert!(multi_layout.lines.len() >= 3);

    let col0_end = multi_layout.hit_test(multi_layout.lines[0].center_baseline_x, 5000.0);
    assert_eq!(col0_end.line_index, 0);
    assert_eq!(col0_end.byte_offset, multi_layout.lines[0].byte_range.end);

    let far_right = multi_layout.hit_test(99999.0, 10.0);
    assert_eq!(far_right.line_index, multi_layout.lines.len() - 1);

    let sel_start = multi_layout.lines[0].byte_range.start;
    let sel_end = multi_layout.lines[2].byte_range.end;
    let boxes = multi_layout.selection_boxes(sel_start, sel_end);
    assert_eq!(boxes.len(), 3);
    for pair in boxes.windows(2) {
        assert!(pair[1].x > pair[0].x);
        assert!(!pair[0].intersects(&pair[1]), "selection boxes must not overlap");
    }

    // 5. InlineObject (WidgetSpan equivalent).
    let widget_text = "ᠮᠣᠩᠭᠣᠯ\u{FFFC}ᠪᠢᠴᠢᠭ";
    let obj_start = widget_text.find('\u{FFFC}').unwrap();
    let obj_end = obj_start + '\u{FFFC}'.len_utf8();
    let spans = vec![
        TextSpanInput::plain(0..obj_start, 20.0),
        TextSpanInput {
            inline_object: Some(InlineObject {
                id: 7,
                width: 32.0,
                height: 40.0,
            }),
            ..TextSpanInput::plain(obj_start..obj_end, 20.0)
        },
        TextSpanInput::plain(obj_end..widget_text.len(), 20.0),
    ];
    let runs = segment(widget_text, &spans);
    let shaped = shape_runs(widget_text, &spans, &runs, &registry);
    let layout = VerticalLineBreaker::layout(
        widget_text,
        &shaped,
        &ext,
        &LayoutConfig {
            max_height: 400.0,
            default_font_size: 20.0,
            ..LayoutConfig::default()
        },
    );
    assert_eq!(layout.lines.len(), 1);
    assert!(layout.lines[0].width >= 32.0);
    assert!(layout.lines[0].runs.iter().any(|r| matches!(
        r.kind,
        PositionedRunKind::InlineObject { object_id: 7 }
    )));
}

#[test]
fn corpus_5_performance_1500_chars_under_5ms_release() {
    let (registry, _) = setup_registry();
    let unit = "ᠮᠣᠩᠭᠣᠯ\u{202F}ᠤᠨ ᠪᠢᠴᠢᠭ 传统蒙古文 Flutter 2026 🎯 ᠬᠦᠮᠦᠨ ᠪᠦᠷ ᠲᠥᠷᠥᠵᠦ ᠮᠡᠨᠳᠡᠯᠡᠬᠦ ᠡᠷᠬᠡ ᠴᠢᠯᠥᠭᠡ ᠲᠡᠢ᠂ ";
    let mut corpus = String::new();
    while corpus.chars().count() < 1600 {
        corpus.push_str(unit);
    }
    assert!(corpus.chars().count() >= 1500);

    // Pre-populate external metrics once (simulating Dart LRU fallback cache) and warm up.
    let (spans, runs) = segment_plain_text(&corpus, 18.0);
    let warm_shaped = shape_runs(&corpus, &spans, &runs, &registry);
    let mut ext = ExternalMetrics::new();
    for fb in &warm_shaped.fallback_runs {
        ext.insert(fb.id, 21.6, 20.0);
    }
    let config = LayoutConfig {
        max_height: 500.0,
        default_font_size: 18.0,
        ..LayoutConfig::default()
    };

    // Timed end-to-end Rust core pass (best of 5 iterations after warm-up).
    let mut best_ms = f64::INFINITY;
    for _ in 0..5 {
        let t0 = Instant::now();
        let (sp, rn) = segment_plain_text(&corpus, 18.0);
        let sh = shape_runs(&corpus, &sp, &rn, &registry);
        let ly = VerticalLineBreaker::layout(&corpus, &sh, &ext, &config);
        let elapsed_ms = t0.elapsed().as_secs_f64() * 1000.0;
        assert!(ly.lines.len() >= 10);
        if elapsed_ms < best_ms {
            best_ms = elapsed_ms;
        }
    }

    eprintln!(
        "[perf] {} chars -> best segment+shape+layout: {:.3} ms (debug_assertions={})",
        corpus.chars().count(),
        best_ms,
        cfg!(debug_assertions)
    );

    #[cfg(not(debug_assertions))]
    assert!(
        best_ms < 5.0,
        "1500+ char mixed corpus took {best_ms:.3} ms in release mode (budget < 5.0 ms)"
    );
    #[cfg(debug_assertions)]
    assert!(
        best_ms < 50.0,
        "1500+ char mixed corpus took {best_ms:.3} ms in debug mode"
    );
}

#[test]
fn corpus_m4_incremental_paragraph_cache_hits_and_exact_parity() {
    let (mut registry, _) = setup_registry();
    let mut paragraphs = Vec::new();
    for i in 0..20 {
        paragraphs.push(format!(
            "ᠮᠣᠩᠭᠣᠯ\u{202F}ᠤᠨ ᠪᠢᠴᠢᠭ 传统段落 {i} ᠬᠦᠮᠦᠨ ᠪᠦᠷ ᠲᠥᠷᠥᠵᠦ ᠮᠡᠨᠳᠡᠯᠡᠬᠦ ᠡᠷᠬᠡ ᠴᠢᠯᠥᠭᠡ ᠲᠡᠢ᠂"
        ));
    }
    let doc_v1 = paragraphs.join("\n");
    let mut cache = ParagraphShapeCache::default();

    // Cold pass fills cache.
    let (spans1, runs1) = segment_plain_text(&doc_v1, 18.0);
    let (shaped1, stats1) = shape_runs_cached(&doc_v1, &spans1, &runs1, &registry, &mut cache);
    let uncached1 = shape_runs(&doc_v1, &spans1, &runs1, &registry);
    assert_eq!(shaped1, uncached1);
    assert!(stats1.misses >= 20);

    // Edit 1 character inside paragraph 10 -> all other 19 paragraphs hit cache!
    paragraphs[10].push('ᠠ');
    let doc_v2 = paragraphs.join("\n");
    let (spans2, runs2) = segment_plain_text(&doc_v2, 18.0);
    let t0 = Instant::now();
    let (shaped2, stats2) = shape_runs_cached(&doc_v2, &spans2, &runs2, &registry, &mut cache);
    let elapsed_ms = t0.elapsed().as_secs_f64() * 1000.0;
    let uncached2 = shape_runs(&doc_v2, &spans2, &runs2, &registry);

    assert_eq!(shaped2, uncached2);
    assert!(
        stats2.hits >= 19,
        "expected >= 19 cached paragraph hits, got {stats2:?}"
    );
    assert_eq!(
        stats2.misses, 1,
        "expected exactly 1 cache miss for edited paragraph, got {stats2:?}"
    );
    eprintln!(
        "[perf-incremental] {} chars (1-char edit) -> hits={}, misses={}, elapsed={:.3} ms",
        doc_v2.chars().count(),
        stats2.hits,
        stats2.misses,
        elapsed_ms
    );

    #[cfg(not(debug_assertions))]
    assert!(
        elapsed_ms < 1.5,
        "incremental re-shape took {elapsed_ms:.3} ms (budget < 1.5 ms)"
    );

    // Mutating registry bumps generation and automatically invalidates cache.
    let noto_bytes = load_noto_mongolian_bytes();
    let _ = registry
        .register("SecondFont".into(), 700, false, noto_bytes)
        .unwrap();
    let (_, stats3) = shape_runs_cached(&doc_v2, &spans2, &runs2, &registry, &mut cache);
    assert!(stats3.misses >= 20);
}
