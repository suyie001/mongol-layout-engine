use std::collections::BTreeMap;
use std::fmt;
use std::sync::Arc;

use skrifa::FontRef;
use skrifa::font::glyph::outline::{DrawMemory, DrawOptions, PathSink};
use skrifa::raw::TableProvider;

/// Errors returned when registering or validating a font.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum FontError {
    EmptyData,
    EmptyFamily,
    InvalidFont(String),
}

impl fmt::Display for FontError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            FontError::EmptyData => write!(f, "font data is empty"),
            FontError::EmptyFamily => write!(f, "font family name is empty"),
            FontError::InvalidFont(msg) => write!(f, "invalid OpenType font: {msg}"),
        }
    }
}

impl std::error::Error for FontError {}

/// Metadata, raw bytes, and cached parser handles for a registered OpenType font.
#[derive(Clone)]
pub struct FontRecord {
    pub id: u32,
    pub family: String,
    pub weight: u16,
    pub italic: bool,
    pub font_index: u32,
    pub data: Arc<Vec<u8>>,
    pub glyph_count: u16,
    pub units_per_em: u16,
    /// Typographic / hhea ascender in font units (positive, above baseline).
    pub ascent: f32,
    /// Typographic / hhea descender in font units (negative, below baseline).
    pub descent: f32,
    /// Typographic / hhea line gap in font units.
    pub line_gap: f32,
    /// Vertical center axis offset in em units (`(y_min + y_max) * 0.5 / upem`) used to align
    /// rotated Mongolian glyphs along the column's `center_baseline_x`.
    pub central_spine_em: f32,
    /// Glyph ID for ASCII space (`U+0020`), used as an invisible blank glyph when suppressing
    /// font-baked visible diagnostic boxes for default-ignorable control characters.
    pub space_glyph_id: u32,
    /// Glyph ID for `U+25CC` (Dotted Circle), used to suppress synthetic dotted circles
    /// inserted by fonts/shapers when the source text does not contain `U+25CC`.
    pub dotted_circle_glyph_id: Option<u32>,
    /// Nominal `cmap` glyph IDs of default-ignorable Mongolian/joining control characters
    /// (`U+180B..=U+180F`, `U+200C`, `U+200D`, `U+202F`) that have non-empty visible outlines
    /// (e.g. Noto Sans Mongolian v3's UTN #57 dashed boxes `[1]`, `[2]`, `[3]`, `[ ]`).
    pub visible_control_glyph_ids: Vec<u32>,
    pub skrifa_font: skrifa::font::Font,
    pub harfrust_font: harfrust::Font,
}

impl fmt::Debug for FontRecord {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("FontRecord")
            .field("id", &self.id)
            .field("family", &self.family)
            .field("weight", &self.weight)
            .field("italic", &self.italic)
            .field("font_index", &self.font_index)
            .field("glyph_count", &self.glyph_count)
            .field("units_per_em", &self.units_per_em)
            .field("ascent", &self.ascent)
            .field("descent", &self.descent)
            .field("line_gap", &self.line_gap)
            .field("central_spine_em", &self.central_spine_em)
            .finish()
    }
}

impl FontRecord {
    /// Looks up a Unicode scalar value in the font's `cmap` table.
    /// Returns `None` if unmapped (including mappings to `.notdef` / glyph ID 0).
    pub fn map_char(&self, ch: char) -> Option<u32> {
        self.skrifa_font
            .charmap()
            .map_unicode(ch)
            .map(|gid| gid.to_u32())
            .filter(|&gid| gid != 0)
    }

    /// Returns `true` if the font maps `ch` to a non-`.notdef` glyph ID.
    pub fn has_glyph(&self, ch: char) -> bool {
        self.map_char(ch).is_some()
    }

    /// Returns the font's natural line-height multiplier in em units (at least 1.0).
    pub fn line_height_em(&self) -> f32 {
        let upem = f32::from(self.units_per_em.max(1));
        ((self.ascent - self.descent + self.line_gap) / upem).max(1.0)
    }
}

/// In-memory registry holding dynamically loaded OpenType fonts and fallback chains.
#[derive(Debug, Default)]
pub struct FontRegistry {
    next_id: u32,
    generation: u64,
    fonts: BTreeMap<u32, FontRecord>,
    default_font_id: Option<u32>,
    fallback_chain: Vec<u32>,
}

impl FontRegistry {
    /// Creates an empty font registry.
    pub fn new() -> Self {
        Self {
            next_id: 1,
            generation: 1,
            fonts: BTreeMap::new(),
            default_font_id: None,
            fallback_chain: Vec::new(),
        }
    }

    /// Monotonically increasing counter incremented on every registry mutation.
    /// Used by [`ParagraphShapeCache`](crate::ParagraphShapeCache) to invalidate stale entries.
    pub fn generation(&self) -> u64 {
        self.generation
    }

    fn bump_generation(&mut self) {
        self.generation = self.generation.wrapping_add(1).max(1);
    }

    /// Validates and registers raw OpenType font bytes at collection index 0,
    /// returning a stable `font_id > 0`.
    pub fn register(
        &mut self,
        family: String,
        weight: u16,
        italic: bool,
        bytes: Vec<u8>,
    ) -> Result<u32, FontError> {
        self.register_with_options(family, weight, italic, 0, false, bytes)
    }

    /// Validates and registers raw OpenType font bytes with collection `font_index`
    /// and optional explicit default flag, returning a stable `font_id > 0`.
    pub fn register_with_options(
        &mut self,
        family: String,
        weight: u16,
        italic: bool,
        font_index: u32,
        is_default: bool,
        bytes: Vec<u8>,
    ) -> Result<u32, FontError> {
        if family.trim().is_empty() {
            return Err(FontError::EmptyFamily);
        }
        if bytes.is_empty() {
            return Err(FontError::EmptyData);
        }

        let (glyph_count, units_per_em) = {
            let font = FontRef::from_index(&bytes, font_index)
                .map_err(|e| FontError::InvalidFont(e.to_string()))?;
            let maxp = font
                .maxp()
                .map_err(|e| FontError::InvalidFont(format!("missing maxp table: {e}")))?;
            let head = font
                .head()
                .map_err(|e| FontError::InvalidFont(format!("missing head table: {e}")))?;
            (maxp.num_glyphs(), head.units_per_em())
        };

        let data = Arc::new(bytes);
        let shared_blob: Arc<dyn AsRef<[u8]> + Send + Sync> = data.clone();
        let skrifa_font = skrifa::font::Font::new(shared_blob.clone(), font_index)
            .ok_or_else(|| FontError::InvalidFont("failed to build skrifa Font".into()))?;
        let harfrust_font = harfrust::Font::new(shared_blob, font_index)
            .ok_or_else(|| FontError::InvalidFont("failed to build harfrust Font".into()))?;

        let (ascent, descent, line_gap) = extract_line_metrics(&skrifa_font, units_per_em);
        let central_spine_em =
            compute_central_spine_em(&skrifa_font, units_per_em, ascent, descent);
        let space_glyph_id = skrifa_font
            .charmap()
            .map_unicode(' ')
            .map(|gid| gid.to_u32())
            .unwrap_or(0);
        let dotted_circle_glyph_id = skrifa_font
            .charmap()
            .map_unicode('\u{25CC}')
            .map(|gid| gid.to_u32())
            .filter(|&gid| gid != 0);
        let visible_control_glyph_ids = detect_visible_control_glyph_ids(
            &skrifa_font,
            &harfrust_font,
            space_glyph_id,
            dotted_circle_glyph_id,
        );

        let id = self.allocate_id();
        let record = FontRecord {
            id,
            family,
            weight,
            italic,
            font_index,
            data,
            glyph_count,
            units_per_em,
            ascent,
            descent,
            line_gap,
            central_spine_em,
            space_glyph_id,
            dotted_circle_glyph_id,
            visible_control_glyph_ids,
            skrifa_font,
            harfrust_font,
        };
        self.fonts.insert(id, record);

        if is_default || self.default_font_id.is_none() {
            self.default_font_id = Some(id);
        }
        self.bump_generation();

        Ok(id)
    }

    fn allocate_id(&mut self) -> u32 {
        loop {
            let candidate = if self.next_id == 0 { 1 } else { self.next_id };
            self.next_id = candidate.wrapping_add(1).max(1);
            if !self.fonts.contains_key(&candidate) {
                return candidate;
            }
        }
    }

    /// Sets the default fallback font ID when `resolve` receives `None` or an unknown family.
    /// Returns `false` if `font_id` is not registered.
    pub fn set_default(&mut self, font_id: u32) -> bool {
        if self.fonts.contains_key(&font_id) {
            self.default_font_id = Some(font_id);
            self.bump_generation();
            true
        } else {
            false
        }
    }

    /// Returns the active default font ID, if any fonts are registered.
    pub fn default_font_id(&self) -> Option<u32> {
        self.default_font_id
    }

    /// Replaces the Tier 2 in-Rust fallback chain, ignoring unregistered or duplicate IDs.
    pub fn set_fallback_chain(&mut self, font_ids: Vec<u32>) {
        let mut deduped = Vec::with_capacity(font_ids.len());
        for id in font_ids {
            if self.fonts.contains_key(&id) && !deduped.contains(&id) {
                deduped.push(id);
            }
        }
        self.fallback_chain = deduped;
        self.bump_generation();
    }

    /// Appends a registered font ID to the Tier 2 fallback chain if not already present.
    pub fn add_fallback(&mut self, font_id: u32) -> bool {
        if !self.fonts.contains_key(&font_id) {
            return false;
        }
        if !self.fallback_chain.contains(&font_id) {
            self.fallback_chain.push(font_id);
            self.bump_generation();
        }
        true
    }

    /// Returns the ordered list of Tier 2 fallback font IDs.
    pub fn fallback_chain(&self) -> &[u32] {
        &self.fallback_chain
    }

    /// Unregisters a font by `font_id`, releasing its byte buffer when no longer referenced.
    pub fn unregister(&mut self, font_id: u32) -> bool {
        let removed = self.fonts.remove(&font_id).is_some();
        if removed {
            self.fallback_chain.retain(|&id| id != font_id);
            if self.default_font_id == Some(font_id) {
                self.default_font_id = self.fonts.keys().next().copied();
            }
            self.bump_generation();
        }
        removed
    }

    /// Unregisters all font faces matching `family`, returning the number of removed faces.
    pub fn unregister_family(&mut self, family: &str) -> usize {
        let ids_to_remove: Vec<u32> = self
            .fonts
            .values()
            .filter(|record| record.family == family)
            .map(|record| record.id)
            .collect();
        let count = ids_to_remove.len();
        for id in ids_to_remove {
            self.unregister(id);
        }
        count
    }

    /// Resolves a `(family, weight, italic)` request to a registered `font_id`.
    ///
    /// Falls back to `default_font_id` (or the first registered font) if `family` is
    /// `None` or no face matches the requested family.
    pub fn resolve(&self, family: Option<&str>, weight: u16, italic: bool) -> Option<u32> {
        if let Some(target_family) = family.filter(|f| !f.trim().is_empty()) {
            let best_exact = self
                .fonts
                .values()
                .filter(|r| r.family == target_family)
                .min_by_key(|r| (r.italic != italic, (r.weight as i32 - weight as i32).abs(), r.id))
                .map(|r| r.id);
            if best_exact.is_some() {
                return best_exact;
            }

            let best_ci = self
                .fonts
                .values()
                .filter(|r| r.family.eq_ignore_ascii_case(target_family))
                .min_by_key(|r| (r.italic != italic, (r.weight as i32 - weight as i32).abs(), r.id))
                .map(|r| r.id);
            if best_ci.is_some() {
                return best_ci;
            }
        }

        self.default_font_id
            .filter(|id| self.fonts.contains_key(id))
            .or_else(|| self.fonts.keys().next().copied())
    }

    /// Returns a reference to a registered font record by ID.
    pub fn get(&self, font_id: u32) -> Option<&FontRecord> {
        self.fonts.get(&font_id)
    }

    /// Returns the number of currently registered fonts.
    pub fn len(&self) -> usize {
        self.fonts.len()
    }

    /// Returns `true` if no fonts are currently registered.
    pub fn is_empty(&self) -> bool {
        self.fonts.is_empty()
    }

    /// Removes all registered fonts, default selection, and fallback chain entries.
    pub fn clear(&mut self) {
        self.fonts.clear();
        self.default_font_id = None;
        self.fallback_chain.clear();
        self.bump_generation();
    }
}

fn extract_line_metrics(font: &skrifa::font::Font, units_per_em: u16) -> (f32, f32, f32) {
    let raw = font.metrics();
    let scaled = raw.scaled_f32(f32::from(units_per_em.max(1)));
    let line = if raw.use_typo_metrics {
        scaled.typo_line().or_else(|| scaled.h_line())
    } else {
        scaled.h_line().or_else(|| scaled.typo_line())
    };
    if let Some(box_metrics) = line {
        (
            box_metrics.ascender,
            box_metrics.descender,
            box_metrics.line_gap,
        )
    } else {
        let upem = f32::from(units_per_em.max(1));
        (upem * 0.8, -upem * 0.2, 0.0)
    }
}

struct SpineBoundsSink {
    min_y: f32,
    max_y: f32,
    has_points: bool,
}

impl SpineBoundsSink {
    fn new() -> Self {
        Self {
            min_y: f32::INFINITY,
            max_y: f32::NEG_INFINITY,
            has_points: false,
        }
    }

    #[inline]
    fn record_y(&mut self, y: f32) {
        self.has_points = true;
        if y < self.min_y {
            self.min_y = y;
        }
        if y > self.max_y {
            self.max_y = y;
        }
    }
}

impl PathSink for SpineBoundsSink {
    fn move_to(&mut self, _x: f32, y: f32) {
        self.record_y(y);
    }
    fn line_to(&mut self, _x: f32, y: f32) {
        self.record_y(y);
    }
    fn quad_to(&mut self, _cx0: f32, cy0: f32, _x: f32, y: f32) {
        self.record_y(cy0);
        self.record_y(y);
    }
    fn curve_to(&mut self, _cx0: f32, cy0: f32, _cx1: f32, cy1: f32, _x: f32, y: f32) {
        self.record_y(cy0);
        self.record_y(cy1);
        self.record_y(y);
    }
    fn close(&mut self) {}
}

fn compute_central_spine_em(
    font: &skrifa::font::Font,
    units_per_em: u16,
    ascent: f32,
    descent: f32,
) -> f32 {
    const DEFAULT_CENTRAL_SPINE_EM: f32 = 0.40;
    let upem = f32::from(units_per_em.max(1));

    // 1. Prefer U+180A (Unicode Nirugu), falling back to U+E26C (Menksoft PUA Nirugu) for legacy fonts.
    let nirugu_gid = font
        .charmap()
        .map_unicode('\u{180A}')
        .filter(|gid| gid.to_u32() != 0)
        .or_else(|| {
            font.charmap()
                .map_unicode('\u{E26C}')
                .filter(|gid| gid.to_u32() != 0)
        });
    if let Some(gid) = nirugu_gid
        && let Some(outline) = font.outline_glyphs().get(gid)
    {
        let mut sink = SpineBoundsSink::new();
        let options = DrawOptions::new();
        if outline
            .draw(&options, DrawMemory::Scratch, &mut sink)
            .is_ok()
            && sink.has_points
        {
            let mid = (sink.min_y + sink.max_y) * 0.5 / upem;
            if mid.is_finite() {
                return mid;
            }
        }
    }

    // 2. Fall back to typographic / hhea vertical midpoint (ascent + descent) * 0.5 / upem.
    let metric_mid = (ascent + descent) * 0.5 / upem;
    if metric_mid.is_finite() && (ascent != 0.0 || descent != 0.0) {
        return metric_mid;
    }

    // 3. Final fallback default.
    DEFAULT_CENTRAL_SPINE_EM
}

/// Inspects default-ignorable Mongolian & joining control characters by both `cmap` and
/// standalone `harfrust` Mongolian shaping, collecting any output glyph IDs that contain
/// visible vector outlines (such as Noto Sans Mongolian v3's UTN #57 diagnostic dashed boxes
/// `mvs.nominal`, `fvs1`–`fvs4`, `nnbsp`). Fonts whose control glyphs are already invisible
/// are unaffected, and valid contextual substitutions (e.g. `mvs.narrow`, `mvs.wide`,
/// `fvs1.effective`) use distinct empty glyphs and remain untouched.
fn detect_visible_control_glyph_ids(
    font: &skrifa::font::Font,
    harfrust_font: &harfrust::Font,
    space_glyph_id: u32,
    dotted_circle_glyph_id: Option<u32>,
) -> Vec<u32> {
    const CONTROL_CHARS: [char; 8] = [
        '\u{180B}', // FVS1
        '\u{180C}', // FVS2
        '\u{180D}', // FVS3
        '\u{180E}', // MVS
        '\u{180F}', // FVS4
        '\u{200C}', // ZWNJ
        '\u{200D}', // ZWJ
        '\u{202F}', // NNBSP
    ];
    let charmap = font.charmap();
    let outlines = font.outline_glyphs();
    let options = DrawOptions::new();
    let shaper_font = harfrust::ShaperFont::new(harfrust_font);
    let mut buf = harfrust::Buffer::new();
    let mong_script = harfrust::Script::from_iso15924_tag(harfrust::Tag::new(b"Mong"));
    let mut result = Vec::new();

    let mut maybe_record = |raw_gid: u32| {
        if raw_gid == 0
            || raw_gid == space_glyph_id
            || dotted_circle_glyph_id == Some(raw_gid)
            || result.contains(&raw_gid)
        {
            return;
        }
        let gid = skrifa::GlyphId::new(raw_gid);
        if let Some(outline) = outlines.get(gid) {
            let mut sink = SpineBoundsSink::new();
            if outline.draw(&options, DrawMemory::default(), &mut sink).is_ok() && sink.has_points {
                result.push(raw_gid);
            }
        }
    };

    for ch in CONTROL_CHARS {
        if let Some(gid) = charmap.map_unicode(ch) {
            maybe_record(gid.to_u32());
        }

        buf.clear();
        let mut utf8 = [0u8; 4];
        buf.push_str(ch.encode_utf8(&mut utf8));
        buf.set_direction(harfrust::Direction::LeftToRight);
        buf.set_script(mong_script);
        if harfrust::shape(&shaper_font, &mut buf, harfrust::ShapeOptions::default()).is_ok() {
            for info in buf.glyph_infos() {
                maybe_record(info.glyph_id);
            }
        }
    }
    result
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn rejects_empty_and_corrupt_bytes() {
        let mut reg = FontRegistry::new();
        assert_eq!(
            reg.register("Test".into(), 400, false, Vec::new()),
            Err(FontError::EmptyData)
        );
        assert_eq!(
            reg.register("   ".into(), 400, false, vec![1, 2, 3, 4]),
            Err(FontError::EmptyFamily)
        );
        let err = reg.register("Test".into(), 400, false, vec![0xDE, 0xAD, 0xBE, 0xEF]);
        assert!(matches!(err, Err(FontError::InvalidFont(_))));
        assert!(reg.is_empty());
    }
}
