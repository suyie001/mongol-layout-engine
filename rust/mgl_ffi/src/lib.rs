use std::ffi::c_char;
use std::ptr;
use std::slice;
use std::sync::{Mutex, OnceLock, RwLock};

use mgl_core::{
    Affinity, ExternalMetrics, FontRegistry, InlineObject, LayoutConfig, MglEncoding,
    MglEncodingMode, OutlineCommand, ParagraphShapeCache, PositionedRunKind, RunOrientation,
    ShapedParagraph, TextSpanInput, VerticalLayout, VerticalLineBreaker, VerticalTextAlign,
    convert_encoding, detect_encoding, extract_outline_with_weight, measure_size, paginate_shaped,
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

#[repr(C)]
#[derive(Debug, Clone, Copy)]
pub struct MglSpanInput {
    pub byte_start: u32,
    pub byte_end: u32,
    pub font_family_utf8: *const u8,
    pub font_family_len: usize,
    pub font_id: u32,
    pub weight: u16,
    pub italic: bool,
    pub font_size: f32,
    pub line_height_factor: f32,
    pub inline_object_id: u32,
    pub inline_width: f32,
    pub inline_height: f32,
    /// Optional UTF-8 OpenType/BCP-47 language tag (e.g. `"MNG"`, `"TOD"`, `"MCH"`, `"SIB"`).
    pub language_utf8: *const u8,
    pub language_len: usize,
    /// When `true`, renders this span horizontally upright inside a single vertical column (纵中横).
    pub tate_chu_yoko: bool,
    /// Input encoding: `0 = Unicode`, `1 = Menksoft`, `2 = Z52`.
    pub encoding: u8,
    /// Legacy rendering mode: `0 = TranscodeToUnicode`, `1 = DirectRender`.
    pub encoding_mode: u8,
}

#[repr(C)]
#[derive(Debug, Clone, Copy)]
pub struct MglFallbackRunC {
    pub id: u32,
    pub byte_start: u32,
    pub byte_end: u32,
    pub span_index: u32,
    pub font_size: f32,
    pub line_height_factor: f32,
    /// `0 = Rotated`, `1 = Upright`.
    pub orientation: u8,
}

pub struct MglShapedHandle {
    text: String,
    shaped: ShapedParagraph,
    fallbacks: Vec<MglFallbackRunC>,
}

#[repr(C)]
#[derive(Debug, Clone, Copy)]
pub struct MglExternalMetricC {
    pub fallback_id: u32,
    pub width: f32,
    pub height: f32,
}

#[repr(C)]
#[derive(Debug, Clone, Copy)]
pub struct MglLineC {
    pub line_index: u32,
    pub byte_start: u32,
    pub byte_end: u32,
    pub range_with_break_end: u32,
    pub x: f32,
    pub width: f32,
    pub height: f32,
    pub center_baseline_x: f32,
    pub run_start: u32,
    pub run_count: u32,
}

#[repr(C)]
#[derive(Debug, Clone, Copy)]
pub struct MglRunC {
    pub byte_start: u32,
    pub byte_end: u32,
    pub span_index: u32,
    pub x: f32,
    pub y: f32,
    pub width: f32,
    pub height: f32,
    /// `0 = Glyphs`, `1 = Fallback`, `2 = InlineObject`, `3 = Ellipsis`.
    pub kind: u8,
    /// `0 = Rotated`, `1 = Upright`, `2 = TateChuYoko`.
    pub orientation: u8,
    /// `font_id` (Glyphs), `fallback_id` (Fallback), or `object_id` (InlineObject).
    pub ref_id: u32,
    /// Font weight (`100..=900`, used for Variable Font `wght` axis outline extraction).
    pub weight: u16,
    pub font_size: f32,
    /// Dynamic vertical spine offset in em units (from font Nirugu/metrics; `0.40` default).
    pub central_spine_em: f32,
    pub glyph_start: u32,
    pub glyph_count: u32,
}

#[repr(C)]
#[derive(Debug, Clone, Copy)]
pub struct MglGlyphC {
    pub glyph_id: u32,
    pub cluster_start: u32,
    pub cluster_end: u32,
    pub x: f32,
    pub y: f32,
    pub advance: f32,
    pub x_offset: f32,
    pub y_offset: f32,
}

#[repr(C)]
#[derive(Debug, Clone, Copy)]
pub struct MglLayoutViewC {
    pub width: f32,
    pub height: f32,
    pub did_exceed_max_lines: bool,
    pub consumed_byte_end: u32,
    pub lines: *const MglLineC,
    pub lines_len: usize,
    pub runs: *const MglRunC,
    pub runs_len: usize,
    pub glyphs: *const MglGlyphC,
    pub glyphs_len: usize,
}

#[repr(C)]
#[derive(Debug, Clone, Copy)]
pub struct MglLayoutConfigC {
    pub max_height: f32,
    pub max_width: f32,
    /// `0` means unlimited (`None`).
    pub max_lines: u32,
    pub ellipsis_utf8: *const u8,
    pub ellipsis_len: usize,
    /// `0 = Start`, `1 = Center`, `2 = End`, `3 = Justify`.
    pub text_align: u8,
    pub column_spacing: f32,
    pub paragraph_spacing: f32,
    pub letter_spacing: f32,
    pub word_spacing: f32,
    pub first_line_indent: f32,
    pub hanging_indent: f32,
    pub tab_size: f32,
    pub default_font_size: f32,
    pub default_line_height_factor: f32,
    pub caret_thickness: f32,
}

#[repr(C)]
#[derive(Debug, Clone, Copy)]
pub struct MglSizeC {
    pub width: f32,
    pub height: f32,
}

#[repr(C)]
#[derive(Debug, Clone, Copy)]
pub struct MglPageSliceC {
    pub page_index: u32,
    pub byte_start: u32,
    pub byte_end: u32,
    pub line_count: u32,
    pub width: f32,
    pub height: f32,
}

pub struct MglPageListHandle {
    pages: Vec<MglPageSliceC>,
}

#[repr(C)]
#[derive(Debug, Clone, Copy)]
pub struct MglRectC {
    pub x: f32,
    pub y: f32,
    pub width: f32,
    pub height: f32,
}

#[repr(C)]
#[derive(Debug, Clone, Copy)]
pub struct MglHitTestC {
    pub byte_offset: u32,
    pub line_index: u32,
    /// `0 = Upstream`, `1 = Downstream`.
    pub affinity: u8,
}

#[repr(C)]
#[derive(Debug, Clone, Copy)]
pub struct MglRangeC {
    pub start: u32,
    pub end: u32,
}

pub struct MglLayoutHandle {
    layout: VerticalLayout,
    lines: Vec<MglLineC>,
    runs: Vec<MglRunC>,
    glyphs: Vec<MglGlyphC>,
}

pub struct MglRectListHandle {
    rects: Vec<MglRectC>,
}

#[repr(C)]
#[derive(Debug, Clone, Copy)]
pub struct MglOutlineViewC {
    pub ok: bool,
    pub units_per_em: u16,
    /// Verbs: `0=MoveTo(2)`, `1=LineTo(2)`, `2=QuadTo(4)`, `3=CurveTo(6)`, `4=Close(0)`.
    pub verbs: *const u8,
    pub verbs_len: usize,
    pub coords: *const f32,
    pub coords_len: usize,
}

pub struct MglOutlineHandle {
    ok: bool,
    units_per_em: u16,
    verbs: Vec<u8>,
    coords: Vec<f32>,
}

#[inline]
fn encode_orientation(orientation: RunOrientation) -> u8 {
    match orientation {
        RunOrientation::Rotated => 0,
        RunOrientation::Upright => 1,
        RunOrientation::TateChuYoko => 2,
    }
}

/// Returns a static NUL-terminated UTF-8 version string for the `mgl_ffi` library.
#[unsafe(no_mangle)]
pub extern "C" fn mgl_version() -> *const c_char {
    concat!(env!("CARGO_PKG_VERSION"), "\0").as_ptr() as *const c_char
}

/// Detects the dominant Mongolian encoding in `text_utf8`:
/// `0 = Unicode`, `1 = Menksoft`, `2 = Z52`.
///
/// # Safety
/// `text_utf8` must be valid for `text_len` bytes when `text_len > 0`.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn mgl_detect_encoding(text_utf8: *const u8, text_len: usize) -> u8 {
    if text_utf8.is_null() || text_len == 0 {
        return MglEncoding::Unicode as u8;
    }
    let bytes = unsafe { slice::from_raw_parts(text_utf8, text_len) };
    let Ok(text) = std::str::from_utf8(bytes) else {
        return MglEncoding::Unicode as u8;
    };
    detect_encoding(text) as u8
}

/// Converts UTF-8 text between Mongolian encodings (`0 = Unicode`, `1 = Menksoft`, `2 = Z52`).
///
/// Writes the output byte length (excluding trailing NUL) to `*out_len` and returns a heap
/// pointer that must be freed with [`mgl_string_free`].
///
/// # Safety
/// - `text_utf8` must be valid for `text_len` bytes when `text_len > 0`.
/// - `out_len` may be null or a valid writable pointer.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn mgl_convert_encoding(
    text_utf8: *const u8,
    text_len: usize,
    src_encoding: u8,
    dst_encoding: u8,
    out_len: *mut usize,
) -> *mut u8 {
    let input = if text_utf8.is_null() || text_len == 0 {
        ""
    } else {
        let bytes = unsafe { slice::from_raw_parts(text_utf8, text_len) };
        std::str::from_utf8(bytes).unwrap_or("")
    };
    let mut converted = convert_encoding(
        input,
        MglEncoding::from_u8(src_encoding),
        MglEncoding::from_u8(dst_encoding),
    )
    .into_bytes();
    let byte_len = converted.len();
    converted.push(0); // NUL terminator for C convenience
    let mut boxed = converted.into_boxed_slice();
    let ptr = boxed.as_mut_ptr();
    std::mem::forget(boxed);
    if !out_len.is_null() {
        unsafe { *out_len = byte_len };
    }
    ptr
}

/// Frees a buffer previously returned by [`mgl_convert_encoding`].
///
/// # Safety
/// `ptr` and `byte_len` must match the return value and `*out_len` of [`mgl_convert_encoding`].
#[unsafe(no_mangle)]
pub unsafe extern "C" fn mgl_string_free(ptr: *mut u8, byte_len: usize) {
    if ptr.is_null() {
        return;
    }
    let slice_ptr = ptr::slice_from_raw_parts_mut(ptr, byte_len + 1);
    unsafe { drop(Box::from_raw(slice_ptr)) };
}

/// Registers an OpenType font from UTF-8 family name and raw font bytes.
///
/// Returns a positive `font_id` on success, or `0` on invalid input or invalid font data.
///
/// # Safety
/// `family_utf8` must be valid for `family_len` bytes, and `data_ptr` must be valid for `data_len` bytes.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn mgl_font_register(
    family_utf8: *const u8,
    family_len: usize,
    weight: u16,
    italic: bool,
    data_ptr: *const u8,
    data_len: usize,
) -> u32 {
    unsafe {
        mgl_font_register_ex(
            family_utf8,
            family_len,
            weight,
            italic,
            0,
            false,
            data_ptr,
            data_len,
        )
    }
}

/// Registers an OpenType font with collection `font_index` and explicit `is_default` flag.
///
/// Returns a positive `font_id` on success, or `0` on invalid input or invalid font data.
///
/// # Safety
/// `family_utf8` must be valid for `family_len` bytes, and `data_ptr` must be valid for `data_len` bytes.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn mgl_font_register_ex(
    family_utf8: *const u8,
    family_len: usize,
    weight: u16,
    italic: bool,
    font_index: u32,
    is_default: bool,
    data_ptr: *const u8,
    data_len: usize,
) -> u32 {
    if family_utf8.is_null() || data_ptr.is_null() || family_len == 0 || data_len == 0 {
        return 0;
    }

    let family_bytes = unsafe { slice::from_raw_parts(family_utf8, family_len) };
    let Ok(family) = std::str::from_utf8(family_bytes) else {
        return 0;
    };
    let font_bytes = unsafe { slice::from_raw_parts(data_ptr, data_len) }.to_vec();

    let Ok(mut guard) = registry().write() else {
        return 0;
    };
    guard
        .register_with_options(
            family.to_owned(),
            weight,
            italic,
            font_index,
            is_default,
            font_bytes,
        )
        .unwrap_or(0)
}

/// Unregisters a previously registered font by `font_id`.
#[unsafe(no_mangle)]
pub extern "C" fn mgl_font_unregister(font_id: u32) -> bool {
    let Ok(mut guard) = registry().write() else {
        return false;
    };
    guard.unregister(font_id)
}

/// Unregisters all registered fonts matching a UTF-8 family name and returns the removed count.
///
/// # Safety
/// `family_utf8` must be valid for `family_len` bytes.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn mgl_font_unregister_family(
    family_utf8: *const u8,
    family_len: usize,
) -> u32 {
    if family_utf8.is_null() || family_len == 0 {
        return 0;
    }
    let family_bytes = unsafe { slice::from_raw_parts(family_utf8, family_len) };
    let Ok(family) = std::str::from_utf8(family_bytes) else {
        return 0;
    };
    let Ok(mut guard) = registry().write() else {
        return 0;
    };
    u32::try_from(guard.unregister_family(family)).unwrap_or(u32::MAX)
}

/// Sets the default fallback `font_id` used when no font family is matched.
#[unsafe(no_mangle)]
pub extern "C" fn mgl_font_set_default(font_id: u32) -> bool {
    let Ok(mut guard) = registry().write() else {
        return false;
    };
    guard.set_default(font_id)
}

/// Returns the active default `font_id`, or `0` if none is registered.
#[unsafe(no_mangle)]
pub extern "C" fn mgl_font_default_id() -> u32 {
    let Ok(guard) = registry().read() else {
        return 0;
    };
    guard.default_font_id().unwrap_or(0)
}

/// Replaces the Tier 2 in-Rust fallback font chain.
///
/// # Safety
/// If `len > 0`, `font_ids` must be valid for `len` `u32` elements.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn mgl_font_set_fallback_chain(font_ids: *const u32, len: usize) {
    let ids = if len == 0 || font_ids.is_null() {
        Vec::new()
    } else {
        unsafe { slice::from_raw_parts(font_ids, len) }.to_vec()
    };
    if let Ok(mut guard) = registry().write() {
        guard.set_fallback_chain(ids);
    }
}

/// Appends `font_id` to the Tier 2 fallback chain. Returns `false` if `font_id` is not registered.
#[unsafe(no_mangle)]
pub extern "C" fn mgl_font_add_fallback(font_id: u32) -> bool {
    let Ok(mut guard) = registry().write() else {
        return false;
    };
    guard.add_fallback(font_id)
}

/// Returns the number of currently registered fonts.
#[unsafe(no_mangle)]
pub extern "C" fn mgl_font_count() -> u32 {
    let Ok(guard) = registry().read() else {
        return 0;
    };
    u32::try_from(guard.len()).unwrap_or(u32::MAX)
}

/// Returns the glyph count (`maxp.numGlyphs`) of the registered font, or `0` if not found.
#[unsafe(no_mangle)]
pub extern "C" fn mgl_font_glyph_count(font_id: u32) -> u32 {
    let Ok(guard) = registry().read() else {
        return 0;
    };
    guard
        .get(font_id)
        .map(|f| u32::from(f.glyph_count))
        .unwrap_or(0)
}

/// Clears all registered fonts from memory.
#[unsafe(no_mangle)]
pub extern "C" fn mgl_font_clear_all() {
    if let Ok(mut guard) = registry().write() {
        guard.clear();
    }
    if let Ok(mut cache) = shape_cache().lock() {
        cache.clear();
    }
}

/// Stage A: Segments and shapes UTF-8 text spans via `harfrust`, returning an opaque handle
/// containing shaped runs and any `FallbackRun`s requiring Flutter system font measurement.
///
/// Must be freed with [`mgl_shaped_free`].
///
/// # Safety
/// - `text_utf8` must be valid for `text_len` bytes when `text_len > 0`.
/// - `spans` must be valid for `spans_len` [`MglSpanInput`] entries when `spans_len > 0`.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn mgl_itemize_and_shape(
    text_utf8: *const u8,
    text_len: usize,
    spans: *const MglSpanInput,
    spans_len: usize,
) -> *mut MglShapedHandle {
    unsafe { mgl_itemize_and_shape_v2(text_utf8, text_len, spans, spans_len, 0) }
}

/// Stage A (v2): Segments and shapes UTF-8 text spans via `harfrust`, additionally recognizing
/// standalone ASCII digit runs of length `1..=auto_tate_chu_yoko_digits` as upright horizontal
/// Tate-chu-yoko (`orientation == 2`) runs when `auto_tate_chu_yoko_digits > 0`.
///
/// Must be freed with [`mgl_shaped_free`].
///
/// # Safety
/// - `text_utf8` must be valid for `text_len` bytes when `text_len > 0`.
/// - `spans` must be valid for `spans_len` [`MglSpanInput`] entries when `spans_len > 0`.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn mgl_itemize_and_shape_v2(
    text_utf8: *const u8,
    text_len: usize,
    spans: *const MglSpanInput,
    spans_len: usize,
    auto_tate_chu_yoko_digits: u8,
) -> *mut MglShapedHandle {
    let text = if text_len == 0 || text_utf8.is_null() {
        String::new()
    } else {
        let bytes = unsafe { slice::from_raw_parts(text_utf8, text_len) };
        match std::str::from_utf8(bytes) {
            Ok(s) => s.to_owned(),
            Err(_) => return ptr::null_mut(),
        }
    };

    let mut rust_spans = if spans_len == 0 || spans.is_null() {
        vec![TextSpanInput::plain(0..text.len(), 16.0)]
    } else {
        let raw_spans = unsafe { slice::from_raw_parts(spans, spans_len) };
        let mut parsed = Vec::with_capacity(raw_spans.len());
        for s in raw_spans {
            let start = (s.byte_start as usize).min(text.len());
            let end = (s.byte_end as usize).min(text.len()).max(start);
            let font_family = if !s.font_family_utf8.is_null() && s.font_family_len > 0 {
                let fb = unsafe { slice::from_raw_parts(s.font_family_utf8, s.font_family_len) };
                std::str::from_utf8(fb).ok().map(str::to_owned)
            } else {
                None
            };
            let language = if !s.language_utf8.is_null() && s.language_len > 0 {
                let lb = unsafe { slice::from_raw_parts(s.language_utf8, s.language_len) };
                std::str::from_utf8(lb)
                    .ok()
                    .filter(|l| !l.trim().is_empty())
                    .map(str::to_owned)
            } else {
                None
            };
            let inline_object = if s.inline_object_id > 0 {
                Some(InlineObject {
                    id: s.inline_object_id,
                    width: s.inline_width.max(0.0),
                    height: s.inline_height.max(0.0),
                })
            } else {
                None
            };
            parsed.push(TextSpanInput {
                byte_range: start..end,
                font_family,
                font_id: (s.font_id > 0).then_some(s.font_id),
                weight: if s.weight == 0 { 400 } else { s.weight },
                italic: s.italic,
                font_size: if s.font_size > 0.0 { s.font_size } else { 16.0 },
                line_height_factor: if s.line_height_factor > 0.0 {
                    s.line_height_factor
                } else {
                    1.2
                },
                inline_object,
                language,
                features: Vec::new(),
                tate_chu_yoko: s.tate_chu_yoko,
                encoding: MglEncoding::from_u8(s.encoding),
                encoding_mode: MglEncodingMode::from_u8(s.encoding_mode),
            });
        }
        parsed
    };

    if rust_spans.is_empty() {
        rust_spans.push(TextSpanInput::plain(0..text.len(), 16.0));
    }

    let shaped = {
        let Ok(guard) = registry().read() else {
            return ptr::null_mut();
        };
        let runs = segment_with_options(&text, &rust_spans, auto_tate_chu_yoko_digits);
        let Ok(mut cache) = shape_cache().lock() else {
            return ptr::null_mut();
        };
        shape_runs_cached(&text, &rust_spans, &runs, &guard, &mut cache).0
    };

    let fallbacks: Vec<MglFallbackRunC> = shaped
        .fallback_runs
        .iter()
        .map(|fb| MglFallbackRunC {
            id: fb.id,
            byte_start: fb.byte_range.start as u32,
            byte_end: fb.byte_range.end as u32,
            span_index: fb.span_index as u32,
            font_size: fb.font_size,
            line_height_factor: fb.line_height_factor,
            orientation: encode_orientation(fb.orientation),
        })
        .collect();

    Box::into_raw(Box::new(MglShapedHandle {
        text,
        shaped,
        fallbacks,
    }))
}

/// Returns the number of fallback runs needing external measurement in `handle`.
///
/// # Safety
/// `handle` must be null or a valid pointer returned by [`mgl_itemize_and_shape`].
#[unsafe(no_mangle)]
pub unsafe extern "C" fn mgl_shaped_fallback_count(handle: *const MglShapedHandle) -> usize {
    if handle.is_null() {
        return 0;
    }
    unsafe { (*handle).fallbacks.len() }
}

/// Returns a pointer to the contiguous [`MglFallbackRunC`] array owned by `handle`.
///
/// # Safety
/// `handle` must be null or a valid pointer returned by [`mgl_itemize_and_shape`].
#[unsafe(no_mangle)]
pub unsafe extern "C" fn mgl_shaped_fallbacks_ptr(
    handle: *const MglShapedHandle,
) -> *const MglFallbackRunC {
    if handle.is_null() {
        return ptr::null();
    }
    let fallbacks = unsafe { &(*handle).fallbacks };
    if fallbacks.is_empty() {
        ptr::null()
    } else {
        fallbacks.as_ptr()
    }
}

/// Frees a [`MglShapedHandle`] returned by [`mgl_itemize_and_shape`].
///
/// # Safety
/// `handle` must be null or a live pointer previously returned by [`mgl_itemize_and_shape`],
/// and must not be used after this call.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn mgl_shaped_free(handle: *mut MglShapedHandle) {
    if !handle.is_null() {
        drop(unsafe { Box::from_raw(handle) });
    }
}

fn decode_external_metrics(
    external: *const MglExternalMetricC,
    external_len: usize,
) -> ExternalMetrics {
    let mut ext = ExternalMetrics::new();
    if external_len > 0 && !external.is_null() {
        let items = unsafe { slice::from_raw_parts(external, external_len) };
        for item in items {
            ext.insert(item.fallback_id, item.width, item.height);
        }
    }
    ext
}

fn decode_layout_config(cfg: &MglLayoutConfigC) -> LayoutConfig {
    let ellipsis = if !cfg.ellipsis_utf8.is_null() && cfg.ellipsis_len > 0 {
        let bytes = unsafe { slice::from_raw_parts(cfg.ellipsis_utf8, cfg.ellipsis_len) };
        std::str::from_utf8(bytes)
            .ok()
            .filter(|s| !s.is_empty())
            .map(ToOwned::to_owned)
    } else {
        None
    };
    let text_align = match cfg.text_align {
        1 => VerticalTextAlign::Center,
        2 => VerticalTextAlign::End,
        3 => VerticalTextAlign::Justify,
        _ => VerticalTextAlign::Start,
    };
    LayoutConfig {
        max_height: cfg.max_height,
        max_width: if cfg.max_width > 0.0 {
            cfg.max_width
        } else {
            f32::INFINITY
        },
        max_lines: if cfg.max_lines > 0 {
            Some(cfg.max_lines as usize)
        } else {
            None
        },
        ellipsis,
        text_align,
        column_spacing: cfg.column_spacing.max(0.0),
        paragraph_spacing: cfg.paragraph_spacing.max(0.0),
        letter_spacing: cfg.letter_spacing,
        word_spacing: cfg.word_spacing,
        first_line_indent: cfg.first_line_indent.max(0.0),
        hanging_indent: cfg.hanging_indent.max(0.0),
        tab_size: cfg.tab_size.max(0.0),
        default_font_size: if cfg.default_font_size > 0.0 {
            cfg.default_font_size
        } else {
            16.0
        },
        default_line_height_factor: if cfg.default_line_height_factor > 0.0 {
            cfg.default_line_height_factor
        } else {
            1.2
        },
        caret_thickness: if cfg.caret_thickness > 0.0 {
            cfg.caret_thickness
        } else {
            2.0
        },
    }
}

fn build_layout_handle(
    shaped_ref: &MglShapedHandle,
    ext: &ExternalMetrics,
    config: &LayoutConfig,
) -> *mut MglLayoutHandle {
    let layout = VerticalLineBreaker::layout(&shaped_ref.text, &shaped_ref.shaped, ext, config);

    let mut lines_c = Vec::with_capacity(layout.lines.len());
    let mut runs_c = Vec::new();
    let mut glyphs_c = Vec::new();

    for line in &layout.lines {
        let run_start = runs_c.len() as u32;
        for run in &line.runs {
            let (kind, orientation, ref_id, weight, font_size, central_spine_em, glyph_start, glyph_count) =
                match &run.kind {
                    PositionedRunKind::Glyphs {
                        font_id,
                        weight,
                        font_size,
                        central_spine_em,
                        orientation,
                        glyphs,
                    } => {
                        let g_start = glyphs_c.len() as u32;
                        for g in glyphs {
                            glyphs_c.push(MglGlyphC {
                                glyph_id: g.glyph_id,
                                cluster_start: g.cluster_start as u32,
                                cluster_end: g.cluster_end as u32,
                                x: g.x,
                                y: g.y,
                                advance: g.advance,
                                x_offset: g.x_offset,
                                y_offset: g.y_offset,
                            });
                        }
                        (
                            0u8,
                            encode_orientation(*orientation),
                            *font_id,
                            *weight,
                            *font_size,
                            *central_spine_em,
                            g_start,
                            glyphs.len() as u32,
                        )
                    }
                    PositionedRunKind::Fallback {
                        fallback_id,
                        font_size,
                        orientation,
                    } => (
                        1u8,
                        encode_orientation(*orientation),
                        *fallback_id,
                        400u16,
                        *font_size,
                        0.40,
                        0,
                        0,
                    ),
                    PositionedRunKind::InlineObject { object_id } => {
                        (2u8, 1u8, *object_id, 400u16, 0.0, 0.40, 0, 0)
                    }
                    PositionedRunKind::Ellipsis {
                        font_size,
                        orientation,
                    } => (3u8, encode_orientation(*orientation), 0, 400u16, *font_size, 0.40, 0, 0),
                };

            runs_c.push(MglRunC {
                byte_start: run.byte_range.start as u32,
                byte_end: run.byte_range.end as u32,
                span_index: run.span_index as u32,
                x: run.x,
                y: run.y,
                width: run.width,
                height: run.height,
                kind,
                orientation,
                ref_id,
                weight,
                font_size,
                central_spine_em,
                glyph_start,
                glyph_count,
            });
        }
        let run_count = (runs_c.len() as u32) - run_start;
        lines_c.push(MglLineC {
            line_index: line.line_index as u32,
            byte_start: line.byte_range.start as u32,
            byte_end: line.byte_range.end as u32,
            range_with_break_end: line.range_with_break.end as u32,
            x: line.x,
            width: line.width,
            height: line.height,
            center_baseline_x: line.center_baseline_x,
            run_start,
            run_count,
        });
    }

    Box::into_raw(Box::new(MglLayoutHandle {
        layout,
        lines: lines_c,
        runs: runs_c,
        glyphs: glyphs_c,
    }))
}

/// Stage B: Combines external fallback measurements with shaped runs and computes TB-LR columns.
///
/// Must be freed with [`mgl_layout_free`].
///
/// # Safety
/// - `shaped` must be a valid pointer returned by [`mgl_itemize_and_shape`].
/// - `external` must be valid for `external_len` [`MglExternalMetricC`] entries when `external_len > 0`.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn mgl_layout_lines(
    shaped: *const MglShapedHandle,
    external: *const MglExternalMetricC,
    external_len: usize,
    max_height: f32,
    default_font_size: f32,
    default_line_height_factor: f32,
    caret_thickness: f32,
) -> *mut MglLayoutHandle {
    if shaped.is_null() {
        return ptr::null_mut();
    }
    let shaped_ref = unsafe { &*shaped };
    let ext = decode_external_metrics(external, external_len);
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
    build_layout_handle(shaped_ref, &ext, &config)
}

/// Stage B (v2): Full-featured TB-LR layout accepting [`MglLayoutConfigC`] (alignment,
/// `max_lines`, `max_width`, `ellipsis`, `column_spacing`, `paragraph_spacing`, tracking).
///
/// Must be freed with [`mgl_layout_free`].
///
/// # Safety
/// - `shaped` and `config` must be valid non-null pointers.
/// - `external` must be valid for `external_len` entries when `external_len > 0`.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn mgl_layout_lines_v2(
    shaped: *const MglShapedHandle,
    external: *const MglExternalMetricC,
    external_len: usize,
    config: *const MglLayoutConfigC,
) -> *mut MglLayoutHandle {
    if shaped.is_null() || config.is_null() {
        return ptr::null_mut();
    }
    let shaped_ref = unsafe { &*shaped };
    let cfg = decode_layout_config(unsafe { &*config });
    let ext = decode_external_metrics(external, external_len);
    build_layout_handle(shaped_ref, &ext, &cfg)
}

/// Lightweight pure size measurement without materializing positioned runs or glyphs.
///
/// # Safety
/// - `shaped` and `config` must be valid non-null pointers.
/// - `external` must be valid for `external_len` entries when `external_len > 0`.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn mgl_measure_size(
    shaped: *const MglShapedHandle,
    external: *const MglExternalMetricC,
    external_len: usize,
    config: *const MglLayoutConfigC,
) -> MglSizeC {
    if shaped.is_null() || config.is_null() {
        return MglSizeC {
            width: 0.0,
            height: 0.0,
        };
    }
    let shaped_ref = unsafe { &*shaped };
    let cfg = decode_layout_config(unsafe { &*config });
    let ext = decode_external_metrics(external, external_len);
    let sz = measure_size(&shaped_ref.text, &shaped_ref.shaped, &ext, &cfg);
    MglSizeC {
        width: sz.width,
        height: sz.height,
    }
}

/// Lightweight chapter pagination returning contiguous UTF-8 byte page slices without
/// materializing positioned glyph arrays.
///
/// Must be freed with [`mgl_page_list_free`].
///
/// # Safety
/// - `shaped` and `config` must be valid non-null pointers.
/// - `external` must be valid for `external_len` entries when `external_len > 0`.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn mgl_paginate(
    shaped: *const MglShapedHandle,
    external: *const MglExternalMetricC,
    external_len: usize,
    page_width: f32,
    page_height: f32,
    config: *const MglLayoutConfigC,
) -> *mut MglPageListHandle {
    if shaped.is_null() || config.is_null() {
        return ptr::null_mut();
    }
    let shaped_ref = unsafe { &*shaped };
    let cfg = decode_layout_config(unsafe { &*config });
    let ext = decode_external_metrics(external, external_len);
    let slices = paginate_shaped(
        &shaped_ref.text,
        &shaped_ref.shaped,
        &ext,
        page_width,
        page_height,
        &cfg,
    );
    let pages = slices
        .into_iter()
        .map(|s| MglPageSliceC {
            page_index: s.page_index as u32,
            byte_start: s.byte_start as u32,
            byte_end: s.byte_end as u32,
            line_count: s.line_count as u32,
            width: s.width,
            height: s.height,
        })
        .collect();
    Box::into_raw(Box::new(MglPageListHandle { pages }))
}

/// Returns the number of pages stored in a [`MglPageListHandle`].
///
/// # Safety
/// `handle` must be null or a valid pointer returned by [`mgl_paginate`].
#[unsafe(no_mangle)]
pub unsafe extern "C" fn mgl_page_list_len(handle: *const MglPageListHandle) -> usize {
    if handle.is_null() {
        return 0;
    }
    unsafe { (&*handle).pages.len() }
}

/// Returns a pointer to the contiguous [`MglPageSliceC`] array owned by `handle`.
///
/// # Safety
/// `handle` must be null or a valid pointer returned by [`mgl_paginate`].
#[unsafe(no_mangle)]
pub unsafe extern "C" fn mgl_page_list_ptr(
    handle: *const MglPageListHandle,
) -> *const MglPageSliceC {
    if handle.is_null() {
        return ptr::null();
    }
    let h = unsafe { &*handle };
    if h.pages.is_empty() {
        ptr::null()
    } else {
        h.pages.as_ptr()
    }
}

/// Frees a [`MglPageListHandle`] returned by [`mgl_paginate`].
///
/// # Safety
/// `handle` must be null or a live pointer previously returned by [`mgl_paginate`].
#[unsafe(no_mangle)]
pub unsafe extern "C" fn mgl_page_list_free(handle: *mut MglPageListHandle) {
    if !handle.is_null() {
        drop(unsafe { Box::from_raw(handle) });
    }
}

/// Returns a flat slice view of the columns, runs, and glyphs owned by `handle`.
///
/// # Safety
/// `handle` must be null or a valid pointer returned by [`mgl_layout_lines`].
/// Returned pointers remain valid until [`mgl_layout_free`] is called on `handle`.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn mgl_layout_view(handle: *const MglLayoutHandle) -> MglLayoutViewC {
    if handle.is_null() {
        return MglLayoutViewC {
            width: 0.0,
            height: 0.0,
            did_exceed_max_lines: false,
            consumed_byte_end: 0,
            lines: ptr::null(),
            lines_len: 0,
            runs: ptr::null(),
            runs_len: 0,
            glyphs: ptr::null(),
            glyphs_len: 0,
        };
    }
    let h = unsafe { &*handle };
    MglLayoutViewC {
        width: h.layout.width,
        height: h.layout.height,
        did_exceed_max_lines: h.layout.did_exceed_max_lines,
        consumed_byte_end: h.layout.consumed_byte_end as u32,
        lines: if h.lines.is_empty() {
            ptr::null()
        } else {
            h.lines.as_ptr()
        },
        lines_len: h.lines.len(),
        runs: if h.runs.is_empty() {
            ptr::null()
        } else {
            h.runs.as_ptr()
        },
        runs_len: h.runs.len(),
        glyphs: if h.glyphs.is_empty() {
            ptr::null()
        } else {
            h.glyphs.as_ptr()
        },
        glyphs_len: h.glyphs.len(),
    }
}

/// Hit-tests local `(x, y)` paragraph coordinates against `handle`.
///
/// # Safety
/// `handle` must be null or a valid pointer returned by [`mgl_layout_lines`].
#[unsafe(no_mangle)]
pub unsafe extern "C" fn mgl_layout_hit_test(
    handle: *const MglLayoutHandle,
    x: f32,
    y: f32,
) -> MglHitTestC {
    if handle.is_null() {
        return MglHitTestC {
            byte_offset: 0,
            line_index: 0,
            affinity: 1,
        };
    }
    let h = unsafe { &*handle };
    let res = h.layout.hit_test(x, y);
    MglHitTestC {
        byte_offset: res.byte_offset as u32,
        line_index: res.line_index as u32,
        affinity: match res.affinity {
            Affinity::Upstream => 0,
            Affinity::Downstream => 1,
        },
    }
}

/// Returns the horizontal bar caret rectangle for `byte_offset`.
///
/// # Safety
/// `handle` must be null or a valid pointer returned by [`mgl_layout_lines`].
#[unsafe(no_mangle)]
pub unsafe extern "C" fn mgl_layout_caret_rect(
    handle: *const MglLayoutHandle,
    byte_offset: u32,
) -> MglRectC {
    if handle.is_null() {
        return MglRectC {
            x: 0.0,
            y: 0.0,
            width: 0.0,
            height: 0.0,
        };
    }
    let h = unsafe { &*handle };
    let rect = h.layout.caret_rect(byte_offset as usize);
    MglRectC {
        x: rect.x,
        y: rect.y,
        width: rect.width,
        height: rect.height,
    }
}

/// Returns the Mongolian NNBSP-preserving word byte range around `byte_offset`.
///
/// # Safety
/// `handle` must be null or a valid pointer returned by [`mgl_layout_lines`].
#[unsafe(no_mangle)]
pub unsafe extern "C" fn mgl_layout_word_boundary(
    handle: *const MglLayoutHandle,
    byte_offset: u32,
) -> MglRangeC {
    if handle.is_null() {
        return MglRangeC { start: 0, end: 0 };
    }
    let h = unsafe { &*handle };
    let range = h.layout.word_boundary_at(byte_offset as usize);
    MglRangeC {
        start: range.start as u32,
        end: range.end as u32,
    }
}

/// Computes non-overlapping vertical selection rectangles for `[start_byte, end_byte)`.
///
/// Must be freed with [`mgl_rect_list_free`].
///
/// # Safety
/// `handle` must be null or a valid pointer returned by [`mgl_layout_lines`].
#[unsafe(no_mangle)]
pub unsafe extern "C" fn mgl_layout_selection_boxes(
    handle: *const MglLayoutHandle,
    start_byte: u32,
    end_byte: u32,
) -> *mut MglRectListHandle {
    let rects = if handle.is_null() {
        Vec::new()
    } else {
        let h = unsafe { &*handle };
        h.layout
            .selection_boxes(start_byte as usize, end_byte as usize)
            .into_iter()
            .map(|r| MglRectC {
                x: r.x,
                y: r.y,
                width: r.width,
                height: r.height,
            })
            .collect()
    };
    Box::into_raw(Box::new(MglRectListHandle { rects }))
}

/// Returns the number of rectangles in `handle`.
///
/// # Safety
/// `handle` must be null or a valid pointer returned by [`mgl_layout_selection_boxes`].
#[unsafe(no_mangle)]
pub unsafe extern "C" fn mgl_rect_list_len(handle: *const MglRectListHandle) -> usize {
    if handle.is_null() {
        0
    } else {
        unsafe { (*handle).rects.len() }
    }
}

/// Returns a pointer to the contiguous [`MglRectC`] array owned by `handle`.
///
/// # Safety
/// `handle` must be null or a valid pointer returned by [`mgl_layout_selection_boxes`].
#[unsafe(no_mangle)]
pub unsafe extern "C" fn mgl_rect_list_ptr(handle: *const MglRectListHandle) -> *const MglRectC {
    if handle.is_null() {
        return ptr::null();
    }
    let rects = unsafe { &(*handle).rects };
    if rects.is_empty() {
        ptr::null()
    } else {
        rects.as_ptr()
    }
}

/// Frees a [`MglRectListHandle`] returned by [`mgl_layout_selection_boxes`].
///
/// # Safety
/// `handle` must be null or a live pointer previously returned by [`mgl_layout_selection_boxes`].
#[unsafe(no_mangle)]
pub unsafe extern "C" fn mgl_rect_list_free(handle: *mut MglRectListHandle) {
    if !handle.is_null() {
        drop(unsafe { Box::from_raw(handle) });
    }
}

/// Frees a [`MglLayoutHandle`] returned by [`mgl_layout_lines`].
///
/// # Safety
/// `handle` must be null or a live pointer previously returned by [`mgl_layout_lines`],
/// and must not be used after this call.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn mgl_layout_free(handle: *mut MglLayoutHandle) {
    if !handle.is_null() {
        drop(unsafe { Box::from_raw(handle) });
    }
}

/// Extracts normalized 1-em vector outline commands for `(font_id, glyph_id)` at default weight `400`.
///
/// Must be freed with [`mgl_outline_free`].
#[unsafe(no_mangle)]
pub extern "C" fn mgl_extract_outline(font_id: u32, glyph_id: u32) -> *mut MglOutlineHandle {
    mgl_extract_outline_with_weight(font_id, glyph_id, 400)
}

/// Extracts normalized 1-em vector outline commands for `(font_id, glyph_id)` at the requested
/// Variable Font `wght` coordinate (`100..=900`).
///
/// Must be freed with [`mgl_outline_free`].
#[unsafe(no_mangle)]
pub extern "C" fn mgl_extract_outline_with_weight(
    font_id: u32,
    glyph_id: u32,
    weight: u16,
) -> *mut MglOutlineHandle {
    let extracted = {
        let Ok(guard) = registry().read() else {
            return Box::into_raw(Box::new(MglOutlineHandle {
                ok: false,
                units_per_em: 0,
                verbs: Vec::new(),
                coords: Vec::new(),
            }));
        };
        extract_outline_with_weight(&guard, font_id, glyph_id, weight)
    };

    let handle = match extracted {
        Ok(outline) => {
            let mut verbs = Vec::with_capacity(outline.commands.len());
            let mut coords = Vec::with_capacity(outline.commands.len() * 2);
            for cmd in outline.commands {
                match cmd {
                    OutlineCommand::MoveTo { x, y } => {
                        verbs.push(0);
                        coords.push(x);
                        coords.push(y);
                    }
                    OutlineCommand::LineTo { x, y } => {
                        verbs.push(1);
                        coords.push(x);
                        coords.push(y);
                    }
                    OutlineCommand::QuadTo { cx, cy, x, y } => {
                        verbs.push(2);
                        coords.push(cx);
                        coords.push(cy);
                        coords.push(x);
                        coords.push(y);
                    }
                    OutlineCommand::CurveTo {
                        cx0,
                        cy0,
                        cx1,
                        cy1,
                        x,
                        y,
                    } => {
                        verbs.push(3);
                        coords.push(cx0);
                        coords.push(cy0);
                        coords.push(cx1);
                        coords.push(cy1);
                        coords.push(x);
                        coords.push(y);
                    }
                    OutlineCommand::Close => {
                        verbs.push(4);
                    }
                }
            }
            MglOutlineHandle {
                ok: true,
                units_per_em: outline.units_per_em,
                verbs,
                coords,
            }
        }
        Err(_) => MglOutlineHandle {
            ok: false,
            units_per_em: 0,
            verbs: Vec::new(),
            coords: Vec::new(),
        },
    };

    Box::into_raw(Box::new(handle))
}

/// Returns a view of outline verbs and normalized coordinates owned by `handle`.
///
/// # Safety
/// `handle` must be null or a valid pointer returned by [`mgl_extract_outline`].
#[unsafe(no_mangle)]
pub unsafe extern "C" fn mgl_outline_view(handle: *const MglOutlineHandle) -> MglOutlineViewC {
    if handle.is_null() {
        return MglOutlineViewC {
            ok: false,
            units_per_em: 0,
            verbs: ptr::null(),
            verbs_len: 0,
            coords: ptr::null(),
            coords_len: 0,
        };
    }
    let h = unsafe { &*handle };
    MglOutlineViewC {
        ok: h.ok,
        units_per_em: h.units_per_em,
        verbs: if h.verbs.is_empty() {
            ptr::null()
        } else {
            h.verbs.as_ptr()
        },
        verbs_len: h.verbs.len(),
        coords: if h.coords.is_empty() {
            ptr::null()
        } else {
            h.coords.as_ptr()
        },
        coords_len: h.coords.len(),
    }
}

/// Clears the global [`ParagraphShapeCache`], immediately releasing cached shaping entries.
#[unsafe(no_mangle)]
pub extern "C" fn mgl_shape_cache_clear() {
    if let Ok(mut cache) = shape_cache().lock() {
        cache.clear();
    }
}

/// Dynamically sets the maximum entry capacity of the global [`ParagraphShapeCache`].
///
/// Passing `0` disables caching and clears existing entries (recommended for memory-constrained
/// environments such as iOS Keyboard Extensions: `32..=64` or `0` on memory warning).
#[unsafe(no_mangle)]
pub extern "C" fn mgl_shape_cache_set_capacity(max_entries: usize) {
    if let Ok(mut cache) = shape_cache().lock() {
        cache.set_capacity(max_entries);
    }
}

/// Frees a [`MglOutlineHandle`] returned by [`mgl_extract_outline`].
///
/// # Safety
/// `handle` must be null or a live pointer previously returned by [`mgl_extract_outline`].
#[unsafe(no_mangle)]
pub unsafe extern "C" fn mgl_outline_free(handle: *mut MglOutlineHandle) {
    if !handle.is_null() {
        drop(unsafe { Box::from_raw(handle) });
    }
}

#[cfg(test)]
mod tests {
    use std::path::PathBuf;

    use super::*;

    #[test]
    fn ffi_c_abi_two_phase_layout_and_outline_roundtrip() {
        mgl_font_clear_all();
        let manifest_dir = PathBuf::from(env!("CARGO_MANIFEST_DIR"));
        let font_path =
            manifest_dir.join("../../assets/fonts/NotoSansMongolian-Regular.ttf");
        let bytes = std::fs::read(&font_path).expect("read NotoSansMongolian");

        let fam = b"NotoSansMongolian";
        let font_id = unsafe {
            mgl_font_register_ex(
                fam.as_ptr(),
                fam.len(),
                400,
                false,
                0,
                true,
                bytes.as_ptr(),
                bytes.len(),
            )
        };
        assert!(font_id > 0);
        assert_eq!(mgl_font_default_id(), font_id);
        assert_eq!(mgl_font_count(), 1);

        let text = "ᠮᠣᠩᠭᠣᠯ\u{202F}ᠤᠨ 传统 🎯 ᠪᠢᠴᠢᠭ";
        let span = MglSpanInput {
            byte_start: 0,
            byte_end: text.len() as u32,
            font_family_utf8: fam.as_ptr(),
            font_family_len: fam.len(),
            font_id,
            weight: 400,
            italic: false,
            font_size: 20.0,
            line_height_factor: 1.2,
            inline_object_id: 0,
            inline_width: 0.0,
            inline_height: 0.0,
            language_utf8: ptr::null(),
            language_len: 0,
            tate_chu_yoko: false,
            encoding: 0,
            encoding_mode: 0,
        };

        let shaped = unsafe { mgl_itemize_and_shape(text.as_ptr(), text.len(), &span, 1) };
        assert!(!shaped.is_null());

        let fb_count = unsafe { mgl_shaped_fallback_count(shaped) };
        assert_eq!(fb_count, 3); // '传', '统', '🎯'
        let fb_slice = unsafe { slice::from_raw_parts(mgl_shaped_fallbacks_ptr(shaped), fb_count) };
        let metrics: Vec<MglExternalMetricC> = fb_slice
            .iter()
            .map(|fb| MglExternalMetricC {
                fallback_id: fb.id,
                width: 24.0,
                height: 22.0,
            })
            .collect();

        let layout = unsafe {
            mgl_layout_lines(
                shaped,
                metrics.as_ptr(),
                metrics.len(),
                180.0,
                20.0,
                1.2,
                2.0,
            )
        };
        assert!(!layout.is_null());

        let view = unsafe { mgl_layout_view(layout) };
        assert!(view.lines_len >= 2);
        assert!(view.runs_len >= 3);
        assert!(view.glyphs_len > 10);

        let glyphs = unsafe { slice::from_raw_parts(view.glyphs, view.glyphs_len) };
        assert!(glyphs.iter().all(|g| g.glyph_id != 0));

        // Extract outline for first shaped Mongolian glyph.
        let first_gid = glyphs[0].glyph_id;
        let outline = mgl_extract_outline(font_id, first_gid);
        let ov = unsafe { mgl_outline_view(outline) };
        assert!(ov.ok);
        assert_eq!(ov.units_per_em, 1000);
        assert!(ov.verbs_len > 0);
        assert!(ov.coords_len > 0);
        unsafe { mgl_outline_free(outline) };

        let word = unsafe { mgl_layout_word_boundary(layout, 3) };
        assert_eq!(&text[word.start as usize..word.end as usize], "ᠮᠣᠩᠭᠣᠯ\u{202F}ᠤᠨ");

        let ht = unsafe { mgl_layout_hit_test(layout, 10.0, 5.0) };
        assert_eq!(ht.line_index, 0);

        let caret = unsafe { mgl_layout_caret_rect(layout, 0) };
        assert!(caret.width > 0.0);

        let sel_boxes = unsafe { mgl_layout_selection_boxes(layout, 0, text.len() as u32) };
        let sel_len = unsafe { mgl_rect_list_len(sel_boxes) };
        assert!(sel_len >= 2);
        let sel_slice = unsafe { slice::from_raw_parts(mgl_rect_list_ptr(sel_boxes), sel_len) };
        for pair in sel_slice.windows(2) {
            assert!(pair[1].x > pair[0].x);
        }
        unsafe { mgl_rect_list_free(sel_boxes) };

        unsafe {
            mgl_layout_free(layout);
            mgl_shaped_free(shaped);
        }

        // Verify v2 layout, measure_size, and paginate over C-ABI.
        let shaped2 = unsafe { mgl_itemize_and_shape(text.as_ptr(), text.len(), &span, 1) };
        let ell = "᠁";
        let cfg_c = MglLayoutConfigC {
            max_height: 120.0,
            max_width: f32::INFINITY,
            max_lines: 1,
            ellipsis_utf8: ell.as_ptr(),
            ellipsis_len: ell.len(),
            text_align: 0,
            column_spacing: 4.0,
            paragraph_spacing: 8.0,
            letter_spacing: 0.0,
            word_spacing: 0.0,
            first_line_indent: 0.0,
            hanging_indent: 0.0,
            tab_size: 0.0,
            default_font_size: 20.0,
            default_line_height_factor: 1.2,
            caret_thickness: 2.0,
        };
        let layout_v2 =
            unsafe { mgl_layout_lines_v2(shaped2, metrics.as_ptr(), metrics.len(), &cfg_c) };
        let view2 = unsafe { mgl_layout_view(layout_v2) };
        assert!(view2.did_exceed_max_lines);
        assert_eq!(view2.lines_len, 1);
        assert!(view2.consumed_byte_end < text.len() as u32);
        let runs2 = unsafe { slice::from_raw_parts(view2.runs, view2.runs_len) };
        assert!(runs2.iter().any(|r| r.kind == 0 && (r.central_spine_em - 0.404).abs() < 0.02));
        assert!(runs2.iter().any(|r| r.kind == 3)); // Ellipsis run

        let measured =
            unsafe { mgl_measure_size(shaped2, metrics.as_ptr(), metrics.len(), &cfg_c) };
        assert!(measured.width > 0.0 && measured.height > 0.0);

        let page_list = unsafe {
            mgl_paginate(
                shaped2,
                metrics.as_ptr(),
                metrics.len(),
                40.0,
                120.0,
                &cfg_c,
            )
        };
        let page_len = unsafe { mgl_page_list_len(page_list) };
        assert!(page_len >= 2);
        let pages = unsafe { slice::from_raw_parts(mgl_page_list_ptr(page_list), page_len) };
        assert_eq!(pages[0].byte_start, 0);
        assert_eq!(pages[page_len - 1].byte_end, text.len() as u32);
        unsafe {
            mgl_page_list_free(page_list);
            mgl_layout_free(layout_v2);
            mgl_shaped_free(shaped2);
        }

        assert_eq!(unsafe { mgl_font_unregister_family(fam.as_ptr(), fam.len()) }, 1);
        assert_eq!(mgl_font_count(), 0);
    }

    #[test]
    fn ffi_shape_cache_clear_and_set_capacity_thread_safe() {
        mgl_shape_cache_set_capacity(0);
        assert_eq!(shape_cache().lock().unwrap().capacity(), 0);
        assert!(shape_cache().lock().unwrap().is_empty());

        let handles: Vec<_> = (0..4)
            .map(|i| {
                std::thread::spawn(move || {
                    for step in 0..16 {
                        mgl_shape_cache_set_capacity(((i + step) % 4) * 16);
                        mgl_shape_cache_clear();
                    }
                })
            })
            .collect();
        for h in handles {
            h.join().expect("thread join");
        }

        mgl_shape_cache_set_capacity(512);
        assert_eq!(shape_cache().lock().unwrap().capacity(), 512);
    }

    #[test]
    fn ffi_encoding_convert_detect_and_direct_render() {
        let uni = "ᠮᠣᠩᠭᠣᠯ\u{202F}ᠤᠨ ᠪᠢᠴᠢᠭ";
        assert_eq!(
            unsafe { mgl_detect_encoding(uni.as_ptr(), uni.len()) },
            MglEncoding::Unicode as u8
        );

        let mut menk_len = 0usize;
        let menk_ptr = unsafe {
            mgl_convert_encoding(
                uni.as_ptr(),
                uni.len(),
                MglEncoding::Unicode as u8,
                MglEncoding::Menksoft as u8,
                &mut menk_len,
            )
        };
        assert!(!menk_ptr.is_null() && menk_len > 0);
        let menk = unsafe {
            std::str::from_utf8(slice::from_raw_parts(menk_ptr, menk_len))
                .unwrap()
                .to_owned()
        };
        unsafe { mgl_string_free(menk_ptr, menk_len) };

        assert_eq!(
            unsafe { mgl_detect_encoding(menk.as_ptr(), menk.len()) },
            MglEncoding::Menksoft as u8
        );

        let mut back_len = 0usize;
        let back_ptr = unsafe {
            mgl_convert_encoding(
                menk.as_ptr(),
                menk.len(),
                MglEncoding::Menksoft as u8,
                MglEncoding::Unicode as u8,
                &mut back_len,
            )
        };
        let back = unsafe {
            std::str::from_utf8(slice::from_raw_parts(back_ptr, back_len))
                .unwrap()
                .to_owned()
        };
        unsafe { mgl_string_free(back_ptr, back_len) };
        assert_eq!(back, uni);

        let mut span = TextSpanInput::plain(0..menk.len(), 20.0);
        span.encoding = MglEncoding::Menksoft;
        span.encoding_mode = MglEncodingMode::DirectRender;
        let runs = segment_with_options(&menk, &[span], 0);
        assert_eq!(runs.len(), 1);
        assert_eq!(
            runs[0].kind,
            mgl_core::TextRunKind::Shaped(mgl_core::ScriptKind::Mongolian)
        );
    }
}
