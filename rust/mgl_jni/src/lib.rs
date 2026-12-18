use std::sync::{Mutex, OnceLock, RwLock};

use jni::JNIEnv;
use jni::objects::{JByteArray, JClass, JFloatArray, JIntArray, JString};
use jni::sys::{jboolean, jfloat, jint, jlong, jstring};
use mgl_core::{
    Affinity, ExternalMetrics, FontRegistry, LayoutConfig, OutlineCommand, ParagraphShapeCache,
    PositionedRunKind, RunOrientation, ShapedParagraph, TextSpanInput, VerticalLayout,
    VerticalLineBreaker, VerticalTextAlign, extract_outline_with_weight, measure_size,
    segment_with_options, shape_runs_cached,
};

static REGISTRY: OnceLock<RwLock<FontRegistry>> = OnceLock::new();
static SHAPE_CACHE: OnceLock<Mutex<ParagraphShapeCache>> = OnceLock::new();

fn registry() -> &'static RwLock<FontRegistry> {
    REGISTRY.get_or_init(|| RwLock::new(FontRegistry::new()))
}

fn shape_cache() -> &'static Mutex<ParagraphShapeCache> {
    SHAPE_CACHE.get_or_init(|| Mutex::new(ParagraphShapeCache::default()))
}

struct JniShapedHandle {
    text: String,
    shaped: ShapedParagraph,
}

struct JniLayoutHandle {
    layout: VerticalLayout,
}

#[inline]
fn encode_orientation(o: RunOrientation) -> f32 {
    match o {
        RunOrientation::Rotated => 0.0,
        RunOrientation::Upright => 1.0,
        RunOrientation::TateChuYoko => 2.0,
    }
}

/// Serializes `VerticalLayout` into a single compact `Vec<f32>` to avoid per-glyph JNI calls.
///
/// Format:
/// - Header (7 floats): `[width, height, lineCount, runCount, glyphCount, didExceedMaxLines, consumedByteEnd]`
/// - Lines (10 floats each): `[lineIndex, byteStart, byteEnd, rangeWithBreakEnd, x, width, height, centerBaselineX, runStart, runCount]`
/// - Runs (14 floats each): `[byteStart, byteEnd, spanIndex, x, y, width, height, kind, orientation, refId, fontSize, centralSpineEm, glyphStart, glyphCount]`
/// - Glyphs (8 floats each): `[glyphId, clusterStart, clusterEnd, x, y, advance, xOffset, yOffset]`
pub fn pack_layout_snapshot(layout: &VerticalLayout) -> Vec<f32> {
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
                        encode_orientation(*orientation),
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
                    encode_orientation(*orientation),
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
                } => (3.0, encode_orientation(*orientation), 0.0, *font_size, 0.40, 0.0, 0.0),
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

fn make_float_array<'local>(env: &mut JNIEnv<'local>, data: &[f32]) -> JFloatArray<'local> {
    let arr = env
        .new_float_array(data.len() as i32)
        .expect("allocate jfloatArray");
    if !data.is_empty() {
        let _ = env.set_float_array_region(&arr, 0, data);
    }
    arr
}

fn make_int_array<'local>(env: &mut JNIEnv<'local>, data: &[i32]) -> JIntArray<'local> {
    let arr = env
        .new_int_array(data.len() as i32)
        .expect("allocate jintArray");
    if !data.is_empty() {
        let _ = env.set_int_array_region(&arr, 0, data);
    }
    arr
}

#[unsafe(no_mangle)]
pub extern "system" fn Java_dev_mongollayout_engine_core_MglNativeBridge_nativeVersion(
    env: JNIEnv,
    _class: JClass,
) -> jstring {
    env.new_string(mgl_core::MGL_CORE_VERSION)
        .map(|s| s.into_raw())
        .unwrap_or(std::ptr::null_mut())
}

#[unsafe(no_mangle)]
pub extern "system" fn Java_dev_mongollayout_engine_core_MglNativeBridge_nativeRegisterFont(
    mut env: JNIEnv,
    _class: JClass,
    family: JString,
    weight: jint,
    italic: jboolean,
    font_index: jint,
    is_default: jboolean,
    bytes: JByteArray,
) -> jint {
    let Ok(family_str) = env.get_string(&family) else {
        return 0;
    };
    let Ok(font_bytes) = env.convert_byte_array(bytes) else {
        return 0;
    };
    let Ok(mut guard) = registry().write() else {
        return 0;
    };
    guard
        .register_with_options(
            family_str.into(),
            weight.clamp(100, 900) as u16,
            italic != 0,
            font_index.max(0) as u32,
            is_default != 0,
            font_bytes,
        )
        .unwrap_or(0) as jint
}

#[unsafe(no_mangle)]
pub extern "system" fn Java_dev_mongollayout_engine_core_MglNativeBridge_nativeUnregisterFont(
    _env: JNIEnv,
    _class: JClass,
    font_id: jint,
) -> jboolean {
    let Ok(mut guard) = registry().write() else {
        return 0;
    };
    u8::from(guard.unregister(font_id.max(0) as u32))
}

#[unsafe(no_mangle)]
pub extern "system" fn Java_dev_mongollayout_engine_core_MglNativeBridge_nativeUnregisterFamily(
    mut env: JNIEnv,
    _class: JClass,
    family: JString,
) -> jint {
    let Ok(family_str) = env.get_string(&family) else {
        return 0;
    };
    let Ok(mut guard) = registry().write() else {
        return 0;
    };
    guard.unregister_family(&String::from(family_str)) as jint
}

#[unsafe(no_mangle)]
pub extern "system" fn Java_dev_mongollayout_engine_core_MglNativeBridge_nativeFontCount(
    _env: JNIEnv,
    _class: JClass,
) -> jint {
    let Ok(guard) = registry().read() else {
        return 0;
    };
    guard.len() as jint
}

#[unsafe(no_mangle)]
pub extern "system" fn Java_dev_mongollayout_engine_core_MglNativeBridge_nativeClearFonts(
    _env: JNIEnv,
    _class: JClass,
) {
    if let Ok(mut guard) = registry().write() {
        guard.clear();
    }
    if let Ok(mut cache) = shape_cache().lock() {
        cache.clear();
    }
}

#[unsafe(no_mangle)]
pub extern "system" fn Java_dev_mongollayout_engine_core_MglNativeBridge_nativeItemizeAndShape(
    mut env: JNIEnv,
    _class: JClass,
    text: JString,
    font_family: JString,
    weight: jint,
    italic: jboolean,
    font_size: jfloat,
    line_height_factor: jfloat,
) -> jlong {
    let Ok(text_str) = env.get_string(&text) else {
        return 0;
    };
    let text_owned: String = text_str.into();
    let family_opt = if font_family.is_null() {
        None
    } else {
        env.get_string(&font_family)
            .ok()
            .map(String::from)
            .filter(|s| !s.is_empty())
    };

    let span = TextSpanInput {
        byte_range: 0..text_owned.len(),
        font_family: family_opt,
        font_id: None,
        weight: if weight <= 0 { 400 } else { weight as u16 },
        italic: italic != 0,
        font_size: if font_size > 0.0 { font_size } else { 16.0 },
        line_height_factor: if line_height_factor > 0.0 {
            line_height_factor
        } else {
            1.2
        },
        inline_object: None,
        language: None,
        features: Vec::new(),
        tate_chu_yoko: false,
        encoding: mgl_core::MglEncoding::Unicode,
        encoding_mode: mgl_core::MglEncodingMode::TranscodeToUnicode,
    };

    let spans = [span];
    let shaped = {
        let Ok(guard) = registry().read() else {
            return 0;
        };
        let runs = segment_with_options(&text_owned, &spans, 0);
        let Ok(mut cache) = shape_cache().lock() else {
            return 0;
        };
        shape_runs_cached(&text_owned, &spans, &runs, &guard, &mut cache).0
    };

    Box::into_raw(Box::new(JniShapedHandle {
        text: text_owned,
        shaped,
    })) as jlong
}

#[unsafe(no_mangle)]
pub extern "system" fn Java_dev_mongollayout_engine_core_MglNativeBridge_nativeFallbackRuns<'local>(
    mut env: JNIEnv<'local>,
    _class: JClass<'local>,
    shaped_handle: jlong,
) -> JFloatArray<'local> {
    if shaped_handle == 0 {
        return make_float_array(&mut env, &[]);
    }
    let handle = unsafe { &*(shaped_handle as *const JniShapedHandle) };
    let mut packed = Vec::with_capacity(handle.shaped.fallback_runs.len() * 7);
    for fb in &handle.shaped.fallback_runs {
        packed.extend_from_slice(&[
            fb.id as f32,
            fb.byte_range.start as f32,
            fb.byte_range.end as f32,
            fb.span_index as f32,
            fb.font_size,
            fb.line_height_factor,
            encode_orientation(fb.orientation),
        ]);
    }
    make_float_array(&mut env, &packed)
}

#[unsafe(no_mangle)]
pub extern "system" fn Java_dev_mongollayout_engine_core_MglNativeBridge_nativeLayoutLines(
    env: JNIEnv,
    _class: JClass,
    shaped_handle: jlong,
    external_metrics: JFloatArray,
    max_height: jfloat,
    default_font_size: jfloat,
    default_line_height_factor: jfloat,
    caret_thickness: jfloat,
) -> jlong {
    if shaped_handle == 0 {
        return 0;
    }
    let handle = unsafe { &*(shaped_handle as *const JniShapedHandle) };
    let mut ext = ExternalMetrics::new();

    if !external_metrics.is_null()
        && let Ok(len) = env.get_array_length(&external_metrics)
        && len >= 3
    {
        let mut buf = vec![0.0f32; len as usize];
        if env.get_float_array_region(&external_metrics, 0, &mut buf).is_ok() {
            for chunk in buf.chunks_exact(3) {
                ext.insert(chunk[0] as u32, chunk[1], chunk[2]);
            }
        }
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
    let layout = VerticalLineBreaker::layout(&handle.text, &handle.shaped, &ext, &config);
    Box::into_raw(Box::new(JniLayoutHandle { layout })) as jlong
}

#[unsafe(no_mangle)]
pub extern "system" fn Java_dev_mongollayout_engine_core_MglNativeBridge_nativeLayoutSnapshot<
    'local,
>(
    mut env: JNIEnv<'local>,
    _class: JClass<'local>,
    layout_handle: jlong,
) -> JFloatArray<'local> {
    if layout_handle == 0 {
        return make_float_array(&mut env, &[]);
    }
    let handle = unsafe { &*(layout_handle as *const JniLayoutHandle) };
    let packed = pack_layout_snapshot(&handle.layout);
    make_float_array(&mut env, &packed)
}

#[unsafe(no_mangle)]
pub extern "system" fn Java_dev_mongollayout_engine_core_MglNativeBridge_nativeHitTest<'local>(
    mut env: JNIEnv<'local>,
    _class: JClass<'local>,
    layout_handle: jlong,
    x: jfloat,
    y: jfloat,
) -> JIntArray<'local> {
    if layout_handle == 0 {
        return make_int_array(&mut env, &[0, 0, 1]);
    }
    let handle = unsafe { &*(layout_handle as *const JniLayoutHandle) };
    let res = handle.layout.hit_test(x, y);
    let aff = match res.affinity {
        Affinity::Upstream => 0,
        Affinity::Downstream => 1,
    };
    make_int_array(&mut env, &[res.byte_offset as i32, res.line_index as i32, aff])
}

#[unsafe(no_mangle)]
pub extern "system" fn Java_dev_mongollayout_engine_core_MglNativeBridge_nativeCaretRect<'local>(
    mut env: JNIEnv<'local>,
    _class: JClass<'local>,
    layout_handle: jlong,
    byte_offset: jint,
) -> JFloatArray<'local> {
    if layout_handle == 0 {
        return make_float_array(&mut env, &[0.0, 0.0, 0.0, 0.0]);
    }
    let handle = unsafe { &*(layout_handle as *const JniLayoutHandle) };
    let r = handle.layout.caret_rect(byte_offset.max(0) as usize);
    make_float_array(&mut env, &[r.x, r.y, r.width, r.height])
}

#[unsafe(no_mangle)]
pub extern "system" fn Java_dev_mongollayout_engine_core_MglNativeBridge_nativeSelectionBoxes<
    'local,
>(
    mut env: JNIEnv<'local>,
    _class: JClass<'local>,
    layout_handle: jlong,
    start_byte: jint,
    end_byte: jint,
) -> JFloatArray<'local> {
    if layout_handle == 0 {
        return make_float_array(&mut env, &[]);
    }
    let handle = unsafe { &*(layout_handle as *const JniLayoutHandle) };
    let boxes = handle
        .layout
        .selection_boxes(start_byte.max(0) as usize, end_byte.max(0) as usize);
    let mut flat = Vec::with_capacity(boxes.len() * 4);
    for r in boxes {
        flat.extend_from_slice(&[r.x, r.y, r.width, r.height]);
    }
    make_float_array(&mut env, &flat)
}

#[unsafe(no_mangle)]
pub extern "system" fn Java_dev_mongollayout_engine_core_MglNativeBridge_nativeWordBoundary<
    'local,
>(
    mut env: JNIEnv<'local>,
    _class: JClass<'local>,
    layout_handle: jlong,
    byte_offset: jint,
) -> JIntArray<'local> {
    if layout_handle == 0 {
        return make_int_array(&mut env, &[0, 0]);
    }
    let handle = unsafe { &*(layout_handle as *const JniLayoutHandle) };
    let range = handle.layout.word_boundary_at(byte_offset.max(0) as usize);
    make_int_array(&mut env, &[range.start as i32, range.end as i32])
}

#[unsafe(no_mangle)]
pub extern "system" fn Java_dev_mongollayout_engine_core_MglNativeBridge_nativeExtractOutline<
    'local,
>(
    mut env: JNIEnv<'local>,
    _class: JClass<'local>,
    font_id: jint,
    glyph_id: jint,
) -> JFloatArray<'local> {
    let extracted = {
        let Ok(guard) = registry().read() else {
            return make_float_array(&mut env, &[0.0]);
        };
        extract_outline_with_weight(&guard, font_id.max(0) as u32, glyph_id.max(0) as u32, 400)
    };

    let Ok(outline) = extracted else {
        return make_float_array(&mut env, &[0.0]);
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
    out.push(1.0); // ok
    out.push(f32::from(outline.units_per_em));
    out.push(verbs.len() as f32);
    out.extend_from_slice(&verbs);
    out.extend_from_slice(&coords);
    make_float_array(&mut env, &out)
}

#[unsafe(no_mangle)]
pub extern "system" fn Java_dev_mongollayout_engine_core_MglNativeBridge_nativePaginate<'local>(
    mut env: JNIEnv<'local>,
    _class: JClass<'local>,
    shaped_handle: jlong,
    external_metrics: JFloatArray<'local>,
    page_width: jfloat,
    page_height: jfloat,
    default_font_size: jfloat,
    default_line_height_factor: jfloat,
    column_spacing: jfloat,
    paragraph_spacing: jfloat,
) -> JFloatArray<'local> {
    if shaped_handle == 0 {
        return make_float_array(&mut env, &[]);
    }
    let shaped_ref = unsafe { &*(shaped_handle as *const JniShapedHandle) };
    let mut ext = ExternalMetrics::new();
    if let Ok(len) = env.get_array_length(&external_metrics) {
        if len >= 3 {
            let mut buf = vec![0.0f32; len as usize];
            if env.get_float_array_region(&external_metrics, 0, &mut buf).is_ok() {
                for chunk in buf.chunks_exact(3) {
                    ext.insert(chunk[0] as u32, chunk[1], chunk[2]);
                }
            }
        }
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
        &shaped_ref.text,
        &shaped_ref.shaped,
        &ext,
        page_width,
        page_height,
        &config,
    );
    let mut flat = Vec::with_capacity(pages.len() * 6);
    for p in pages {
        flat.extend_from_slice(&[
            p.page_index as f32,
            p.byte_start as f32,
            p.byte_end as f32,
            p.line_count as f32,
            p.width,
            p.height,
        ]);
    }
    make_float_array(&mut env, &flat)
}

#[unsafe(no_mangle)]
pub extern "system" fn Java_dev_mongollayout_engine_core_MglNativeBridge_nativeShapeCacheClear(
    _env: JNIEnv,
    _class: JClass,
) {
    if let Ok(mut cache) = shape_cache().lock() {
        cache.clear();
    }
}

#[unsafe(no_mangle)]
pub extern "system" fn Java_dev_mongollayout_engine_core_MglNativeBridge_nativeShapeCacheSetCapacity(
    _env: JNIEnv,
    _class: JClass,
    max_entries: jint,
) {
    if let Ok(mut cache) = shape_cache().lock() {
        cache.set_capacity(max_entries.max(0) as usize);
    }
}

#[unsafe(no_mangle)]
pub extern "system" fn Java_dev_mongollayout_engine_core_MglNativeBridge_nativeItemizeAndShapeV2(
    mut env: JNIEnv,
    _class: JClass,
    text: JString,
    font_family: JString,
    weight: jint,
    italic: jboolean,
    font_size: jfloat,
    line_height_factor: jfloat,
    language: JString,
    auto_tate_chu_yoko_digits: jint,
) -> jlong {
    let Ok(text_str) = env.get_string(&text) else {
        return 0;
    };
    let text_owned: String = text_str.into();
    let family_opt = if font_family.is_null() {
        None
    } else {
        env.get_string(&font_family)
            .ok()
            .map(String::from)
            .filter(|s| !s.is_empty())
    };
    let lang_opt = if language.is_null() {
        None
    } else {
        env.get_string(&language)
            .ok()
            .map(String::from)
            .filter(|s| !s.trim().is_empty())
    };

    let span = TextSpanInput {
        byte_range: 0..text_owned.len(),
        font_family: family_opt,
        font_id: None,
        weight: if weight <= 0 { 400 } else { weight as u16 },
        italic: italic != 0,
        font_size: if font_size > 0.0 { font_size } else { 16.0 },
        line_height_factor: if line_height_factor > 0.0 {
            line_height_factor
        } else {
            1.2
        },
        inline_object: None,
        language: lang_opt,
        features: Vec::new(),
        tate_chu_yoko: false,
        encoding: mgl_core::MglEncoding::Unicode,
        encoding_mode: mgl_core::MglEncodingMode::TranscodeToUnicode,
    };

    let spans = [span];
    let shaped = {
        let Ok(guard) = registry().read() else {
            return 0;
        };
        let runs = segment_with_options(
            &text_owned,
            &spans,
            auto_tate_chu_yoko_digits.clamp(0, 4) as u8,
        );
        let Ok(mut cache) = shape_cache().lock() else {
            return 0;
        };
        shape_runs_cached(&text_owned, &spans, &runs, &guard, &mut cache).0
    };

    Box::into_raw(Box::new(JniShapedHandle {
        text: text_owned,
        shaped,
    })) as jlong
}

#[allow(clippy::too_many_arguments)]
#[unsafe(no_mangle)]
pub extern "system" fn Java_dev_mongollayout_engine_core_MglNativeBridge_nativeLayoutLinesV2<'local>(
    mut env: JNIEnv<'local>,
    _class: JClass<'local>,
    shaped_handle: jlong,
    external_metrics: JFloatArray<'local>,
    max_height: jfloat,
    max_width: jfloat,
    max_lines: jint,
    ellipsis: JString<'local>,
    text_align: jint,
    column_spacing: jfloat,
    paragraph_spacing: jfloat,
    first_line_indent: jfloat,
    hanging_indent: jfloat,
    tab_size: jfloat,
    default_font_size: jfloat,
    default_line_height_factor: jfloat,
    caret_thickness: jfloat,
) -> jlong {
    if shaped_handle == 0 {
        return 0;
    }
    let shaped_ref = unsafe { &*(shaped_handle as *const JniShapedHandle) };
    let mut ext = ExternalMetrics::new();
    if let Ok(len) = env.get_array_length(&external_metrics) {
        if len >= 3 {
            let mut buf = vec![0.0f32; len as usize];
            if env.get_float_array_region(&external_metrics, 0, &mut buf).is_ok() {
                for chunk in buf.chunks_exact(3) {
                    ext.insert(chunk[0] as u32, chunk[1], chunk[2]);
                }
            }
        }
    }
    let ellipsis_opt = if ellipsis.is_null() {
        None
    } else {
        env.get_string(&ellipsis)
            .ok()
            .map(String::from)
            .filter(|s| !s.is_empty())
    };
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
        ellipsis: ellipsis_opt,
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
    let layout = VerticalLineBreaker::layout(&shaped_ref.text, &shaped_ref.shaped, &ext, &config);
    Box::into_raw(Box::new(JniLayoutHandle { layout })) as jlong
}

#[allow(clippy::too_many_arguments)]
#[unsafe(no_mangle)]
pub extern "system" fn Java_dev_mongollayout_engine_core_MglNativeBridge_nativeMeasureSize<'local>(
    mut env: JNIEnv<'local>,
    _class: JClass<'local>,
    shaped_handle: jlong,
    external_metrics: JFloatArray<'local>,
    max_height: jfloat,
    max_width: jfloat,
    max_lines: jint,
    column_spacing: jfloat,
    paragraph_spacing: jfloat,
    default_font_size: jfloat,
    default_line_height_factor: jfloat,
) -> JFloatArray<'local> {
    if shaped_handle == 0 {
        return make_float_array(&mut env, &[0.0, 0.0]);
    }
    let shaped_ref = unsafe { &*(shaped_handle as *const JniShapedHandle) };
    let mut ext = ExternalMetrics::new();
    if let Ok(len) = env.get_array_length(&external_metrics) {
        if len >= 3 {
            let mut buf = vec![0.0f32; len as usize];
            if env.get_float_array_region(&external_metrics, 0, &mut buf).is_ok() {
                for chunk in buf.chunks_exact(3) {
                    ext.insert(chunk[0] as u32, chunk[1], chunk[2]);
                }
            }
        }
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
    let sz = measure_size(&shaped_ref.text, &shaped_ref.shaped, &ext, &config);
    make_float_array(&mut env, &[sz.width, sz.height])
}

#[unsafe(no_mangle)]
pub extern "system" fn Java_dev_mongollayout_engine_core_MglNativeBridge_nativeExtractOutlineWithWeight<'local>(
    mut env: JNIEnv<'local>,
    _class: JClass<'local>,
    font_id: jint,
    glyph_id: jint,
    weight: jint,
) -> JFloatArray<'local> {
    let Ok(guard) = registry().read() else {
        return make_float_array(&mut env, &[0.0]);
    };
    let Ok(outline) = extract_outline_with_weight(
        &guard,
        font_id.max(0) as u32,
        glyph_id.max(0) as u32,
        if weight <= 0 { 400 } else { weight as u16 },
    ) else {
        return make_float_array(&mut env, &[0.0]);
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
    make_float_array(&mut env, &out)
}

#[unsafe(no_mangle)]
pub extern "system" fn Java_dev_mongollayout_engine_core_MglNativeBridge_nativeFreeShaped(
    _env: JNIEnv,
    _class: JClass,
    shaped_handle: jlong,
) {
    if shaped_handle != 0 {
        drop(unsafe { Box::from_raw(shaped_handle as *mut JniShapedHandle) });
    }
}

#[unsafe(no_mangle)]
pub extern "system" fn Java_dev_mongollayout_engine_core_MglNativeBridge_nativeFreeLayout(
    _env: JNIEnv,
    _class: JClass,
    layout_handle: jlong,
) {
    if layout_handle != 0 {
        drop(unsafe { Box::from_raw(layout_handle as *mut JniLayoutHandle) });
    }
}

#[cfg(test)]
mod tests {
    use std::path::PathBuf;

    use super::*;

    #[test]
    fn pack_layout_snapshot_encodes_lines_runs_and_glyphs() {
        let manifest_dir = PathBuf::from(env!("CARGO_MANIFEST_DIR"));
        let font_path = manifest_dir.join("../../assets/fonts/NotoSansMongolian-Regular.ttf");
        let bytes = std::fs::read(&font_path).expect("read NotoSansMongolian");

        let mut reg = FontRegistry::new();
        reg.register_with_options("NotoSansMongolian".into(), 400, false, 0, true, bytes)
            .expect("register font");
        let (_, layout) = mgl_core::layout_text(
            "ᠮᠣᠩᠭᠣᠯ\u{202F}ᠤᠨ 传统 🎯 ᠪᠢᠴᠢᠭ",
            20.0,
            160.0,
            &reg,
            &ExternalMetrics::new(),
        );
        let packed = pack_layout_snapshot(&layout);
        assert!(packed.len() >= 7);
        assert_eq!(packed[2] as usize, layout.lines.len());
        let total_runs: usize = layout.lines.iter().map(|l| l.runs.len()).sum();
        assert_eq!(packed[3] as usize, total_runs);
        assert!(packed[4] as usize > 10);
        assert_eq!(packed[5], 0.0);
        assert_eq!(packed[6] as usize, layout.consumed_byte_end);
    }
}
