use std::collections::HashMap;
use std::ops::Range;

use harfrust::{Buffer, Direction, Feature, Language, Script, ShapeOptions, ShaperFont, Tag, shape};

use crate::font_registry::{FontRecord, FontRegistry};
use crate::segmenter::{
    InlineObject, OpenTypeFeature, RunOrientation, ScriptKind, TextRun, TextRunKind, TextSpanInput,
};

/// A single shaped glyph produced by `harfrust`.
#[derive(Debug, Clone, PartialEq)]
pub struct ShapedGlyph {
    pub glyph_id: u32,
    /// Start UTF-8 byte offset in the full source string.
    pub cluster_start: usize,
    /// End UTF-8 byte offset in the full source string.
    pub cluster_end: usize,
    /// Primary advance along the run axis in logical pixels (along `+Y` for rotated runs).
    pub x_advance: f32,
    pub y_advance: f32,
    pub x_offset: f32,
    pub y_offset: f32,
    pub unsafe_to_break: bool,
}

/// A shaped run backed by a concrete OpenType font in [`FontRegistry`] with zero `.notdef` glyphs.
#[derive(Debug, Clone, PartialEq)]
pub struct ShapedRun {
    pub byte_range: Range<usize>,
    pub span_index: usize,
    pub font_id: u32,
    pub weight: u16,
    pub font_size: f32,
    pub line_height_factor: f32,
    pub units_per_em: u16,
    /// Scaled ascender in logical pixels (positive).
    pub ascent: f32,
    /// Scaled descender in logical pixels (negative).
    pub descent: f32,
    /// Font's vertical spine center offset in em units for rotated Mongolian alignment.
    pub central_spine_em: f32,
    pub orientation: RunOrientation,
    pub glyphs: Vec<ShapedGlyph>,
}

/// A run that could not be shaped by any registered font (or is upright CJK/Emoji),
/// delegated to Flutter's system `ui.Paragraph` fallback renderer.
#[derive(Debug, Clone, PartialEq)]
pub struct FallbackRun {
    pub id: u32,
    pub byte_range: Range<usize>,
    pub span_index: usize,
    pub font_size: f32,
    pub line_height_factor: f32,
    pub orientation: RunOrientation,
}

/// Tagged output item produced by [`shape_runs`].
#[derive(Debug, Clone, PartialEq)]
pub enum ShapedItem {
    Glyphs(ShapedRun),
    Fallback(FallbackRun),
    HardBreak {
        byte_range: Range<usize>,
        span_index: usize,
    },
    InlineObject {
        byte_range: Range<usize>,
        span_index: usize,
        object: InlineObject,
    },
}

/// Full shaping output for a paragraph, preserving order and collecting all [`FallbackRun`]s.
#[derive(Debug, Clone, PartialEq, Default)]
pub struct ShapedParagraph {
    pub items: Vec<ShapedItem>,
    pub fallback_runs: Vec<FallbackRun>,
}

/// Cache hit/miss counters returned by [`shape_runs_cached`].
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub struct ShapeCacheStats {
    pub hits: usize,
    pub misses: usize,
}

#[derive(Debug, Clone, PartialEq, Eq, Hash)]
struct ShapeCacheKey {
    registry_generation: u64,
    primary_font_id: u32,
    weight: u16,
    script: ScriptKind,
    language: Option<String>,
    features: Vec<OpenTypeFeature>,
    font_size_bits: u32,
    line_height_bits: u32,
    text: String,
}

/// Bounded run/paragraph-level shaping cache avoiding full-document `harfrust`
/// re-shaping on incremental edits. Automatically invalidated when
/// [`FontRegistry::generation`] advances.
#[derive(Debug)]
pub struct ParagraphShapeCache {
    max_entries: usize,
    last_generation: u64,
    entries: HashMap<ShapeCacheKey, Vec<ShapedItem>>,
}

impl Default for ParagraphShapeCache {
    fn default() -> Self {
        Self::new(512)
    }
}

impl ParagraphShapeCache {
    pub fn new(max_entries: usize) -> Self {
        Self {
            max_entries,
            last_generation: 0,
            entries: HashMap::new(),
        }
    }

    pub fn capacity(&self) -> usize {
        self.max_entries
    }

    /// Updates the maximum number of cached paragraph/run entries (`0` disables caching)
    /// and releases memory immediately when shrinking below the current entry count.
    pub fn set_capacity(&mut self, max_entries: usize) {
        self.max_entries = max_entries;
        if max_entries == 0 || self.entries.len() > max_entries {
            self.entries.clear();
            self.entries.shrink_to_fit();
        }
    }

    pub fn len(&self) -> usize {
        self.entries.len()
    }

    pub fn is_empty(&self) -> bool {
        self.entries.is_empty()
    }

    pub fn clear(&mut self) {
        self.entries.clear();
        self.entries.shrink_to_fit();
    }

    fn ensure_generation(&mut self, generation: u64) {
        if self.last_generation != generation {
            self.entries.clear();
            self.last_generation = generation;
        }
    }
}

/// Shapes segmented [`TextRun`]s using `cache` so unchanged paragraphs and runs
/// skip `harfrust` shaping during live editing.
pub fn shape_runs_cached(
    text: &str,
    spans: &[TextSpanInput],
    runs: &[TextRun],
    registry: &FontRegistry,
    cache: &mut ParagraphShapeCache,
) -> (ShapedParagraph, ShapeCacheStats) {
    let generation = registry.generation();
    cache.ensure_generation(generation);

    let mut out = ShapedParagraph::default();
    let mut stats = ShapeCacheStats::default();
    let mut next_fallback_id = 1u32;
    let mut scratch_buffer = Buffer::new();

    for run in runs {
        let span = &spans[run.span_index];
        match run.kind {
            TextRunKind::HardBreak => {
                out.items.push(ShapedItem::HardBreak {
                    byte_range: run.byte_range.clone(),
                    span_index: run.span_index,
                });
            }
            TextRunKind::InlineObject(object) => {
                out.items.push(ShapedItem::InlineObject {
                    byte_range: run.byte_range.clone(),
                    span_index: run.span_index,
                    object,
                });
            }
            TextRunKind::UprightFallback => {
                push_fallback(
                    &mut out,
                    &mut next_fallback_id,
                    run.byte_range.clone(),
                    run.span_index,
                    span,
                    RunOrientation::Upright,
                );
            }
            TextRunKind::RotatedFallback => {
                push_fallback(
                    &mut out,
                    &mut next_fallback_id,
                    run.byte_range.clone(),
                    run.span_index,
                    span,
                    RunOrientation::Rotated,
                );
            }
            TextRunKind::TateChuYokoFallback => {
                push_fallback(
                    &mut out,
                    &mut next_fallback_id,
                    run.byte_range.clone(),
                    run.span_index,
                    span,
                    RunOrientation::TateChuYoko,
                );
            }
            TextRunKind::Shaped(script) => {
                let tier1_id = span
                    .font_id
                    .filter(|id| registry.get(*id).is_some())
                    .or_else(|| {
                        registry.resolve(span.font_family.as_deref(), span.weight, span.italic)
                    });

                let Some(primary_id) = tier1_id else {
                    push_rotated_fallback_split_ws(
                        text,
                        run.byte_range.clone(),
                        run.span_index,
                        span,
                        &mut out,
                        &mut next_fallback_id,
                    );
                    continue;
                };

                let slice = &text[run.byte_range.clone()];
                let key = ShapeCacheKey {
                    registry_generation: generation,
                    primary_font_id: primary_id,
                    weight: span.weight,
                    script,
                    language: span.language.clone(),
                    features: span.features.clone(),
                    font_size_bits: span.font_size.to_bits(),
                    line_height_bits: span.line_height_factor.to_bits(),
                    text: slice.to_owned(),
                };

                if cache.max_entries > 0
                    && let Some(cached_items) = cache.entries.get(&key)
                {
                    stats.hits += 1;
                    rebase_cached_items(
                        cached_items,
                        run.byte_range.start,
                        run.span_index,
                        &mut out,
                        &mut next_fallback_id,
                    );
                    continue;
                }

                stats.misses += 1;
                let mut candidates = Vec::with_capacity(1 + registry.fallback_chain().len());
                candidates.push(primary_id);
                for &fb_id in registry.fallback_chain() {
                    if fb_id != primary_id && !candidates.contains(&fb_id) {
                        candidates.push(fb_id);
                    }
                }

                let mut local_out = ShapedParagraph::default();
                let mut local_fb_id = 1u32;
                shape_with_fallback_chain(
                    slice,
                    0..slice.len(),
                    0,
                    span,
                    script,
                    &candidates,
                    registry,
                    &mut scratch_buffer,
                    &mut local_out,
                    &mut local_fb_id,
                );

                rebase_cached_items(
                    &local_out.items,
                    run.byte_range.start,
                    run.span_index,
                    &mut out,
                    &mut next_fallback_id,
                );

                if cache.max_entries > 0 {
                    if cache.entries.len() >= cache.max_entries {
                        cache.entries.clear();
                    }
                    cache.entries.insert(key, local_out.items);
                }
            }
        }
    }

    (out, stats)
}

fn rebase_cached_items(
    cached: &[ShapedItem],
    base_offset: usize,
    span_index: usize,
    out: &mut ShapedParagraph,
    next_fallback_id: &mut u32,
) {
    for item in cached {
        match item {
            ShapedItem::Glyphs(run) => {
                let mut cloned = run.clone();
                cloned.byte_range = (run.byte_range.start + base_offset)..(run.byte_range.end + base_offset);
                cloned.span_index = span_index;
                for g in &mut cloned.glyphs {
                    g.cluster_start += base_offset;
                    g.cluster_end += base_offset;
                }
                out.items.push(ShapedItem::Glyphs(cloned));
            }
            ShapedItem::Fallback(fb) => {
                let rebased = FallbackRun {
                    id: *next_fallback_id,
                    byte_range: (fb.byte_range.start + base_offset)..(fb.byte_range.end + base_offset),
                    span_index,
                    font_size: fb.font_size,
                    line_height_factor: fb.line_height_factor,
                    orientation: fb.orientation,
                };
                *next_fallback_id += 1;
                out.fallback_runs.push(rebased.clone());
                out.items.push(ShapedItem::Fallback(rebased));
            }
            ShapedItem::HardBreak { byte_range, .. } => {
                out.items.push(ShapedItem::HardBreak {
                    byte_range: (byte_range.start + base_offset)..(byte_range.end + base_offset),
                    span_index,
                });
            }
            ShapedItem::InlineObject { byte_range, object, .. } => {
                out.items.push(ShapedItem::InlineObject {
                    byte_range: (byte_range.start + base_offset)..(byte_range.end + base_offset),
                    span_index,
                    object: *object,
                });
            }
        }
    }
}

/// Shapes segmented [`TextRun`]s via `harfrust`, applying Tier 1 -> Tier 2 font lookup
/// and splitting any `.notdef` (`glyph_id == 0`) clusters out as Tier 3 [`FallbackRun`]s.
///
/// Post-condition: No [`ShapedRun`] in the returned [`ShapedParagraph`] contains `glyph_id == 0`.
pub fn shape_runs(
    text: &str,
    spans: &[TextSpanInput],
    runs: &[TextRun],
    registry: &FontRegistry,
) -> ShapedParagraph {
    let mut out = ShapedParagraph::default();
    let mut next_fallback_id = 1u32;
    let mut scratch_buffer = Buffer::new();

    for run in runs {
        let span = &spans[run.span_index];
        match run.kind {
            TextRunKind::HardBreak => {
                out.items.push(ShapedItem::HardBreak {
                    byte_range: run.byte_range.clone(),
                    span_index: run.span_index,
                });
            }
            TextRunKind::InlineObject(object) => {
                out.items.push(ShapedItem::InlineObject {
                    byte_range: run.byte_range.clone(),
                    span_index: run.span_index,
                    object,
                });
            }
            TextRunKind::UprightFallback => {
                push_fallback(
                    &mut out,
                    &mut next_fallback_id,
                    run.byte_range.clone(),
                    run.span_index,
                    span,
                    RunOrientation::Upright,
                );
            }
            TextRunKind::RotatedFallback => {
                push_fallback(
                    &mut out,
                    &mut next_fallback_id,
                    run.byte_range.clone(),
                    run.span_index,
                    span,
                    RunOrientation::Rotated,
                );
            }
            TextRunKind::TateChuYokoFallback => {
                push_fallback(
                    &mut out,
                    &mut next_fallback_id,
                    run.byte_range.clone(),
                    run.span_index,
                    span,
                    RunOrientation::TateChuYoko,
                );
            }
            TextRunKind::Shaped(script) => {
                let tier1_id = span
                    .font_id
                    .filter(|id| registry.get(*id).is_some())
                    .or_else(|| {
                        registry.resolve(span.font_family.as_deref(), span.weight, span.italic)
                    });

                let Some(primary_id) = tier1_id else {
                    push_rotated_fallback_split_ws(
                        text,
                        run.byte_range.clone(),
                        run.span_index,
                        span,
                        &mut out,
                        &mut next_fallback_id,
                    );
                    continue;
                };

                // Build candidate chain: Tier 1 first, then Tier 2 fallback chain (deduped).
                let mut candidates = Vec::with_capacity(1 + registry.fallback_chain().len());
                candidates.push(primary_id);
                for &fb_id in registry.fallback_chain() {
                    if fb_id != primary_id && !candidates.contains(&fb_id) {
                        candidates.push(fb_id);
                    }
                }

                shape_with_fallback_chain(
                    text,
                    run.byte_range.clone(),
                    run.span_index,
                    span,
                    script,
                    &candidates,
                    registry,
                    &mut scratch_buffer,
                    &mut out,
                    &mut next_fallback_id,
                );
            }
        }
    }

    out
}

#[allow(clippy::too_many_arguments)]
fn shape_with_fallback_chain(
    text: &str,
    range: Range<usize>,
    span_index: usize,
    span: &TextSpanInput,
    script: ScriptKind,
    candidates: &[u32],
    registry: &FontRegistry,
    buffer: &mut Buffer,
    out: &mut ShapedParagraph,
    next_fallback_id: &mut u32,
) {
    if range.is_empty() {
        return;
    }
    let Some((&font_id, rest_candidates)) = candidates.split_first() else {
        push_rotated_fallback_split_ws(text, range, span_index, span, out, next_fallback_id);
        return;
    };
    let Some(record) = registry.get(font_id) else {
        shape_with_fallback_chain(
            text,
            range,
            span_index,
            span,
            script,
            rest_candidates,
            registry,
            buffer,
            out,
            next_fallback_id,
        );
        return;
    };

    let subtext = &text[range.clone()];
    let Some(clusters) = shape_cluster_groups(subtext, range.start, record, span, script, buffer)
    else {
        shape_with_fallback_chain(
            text,
            range,
            span_index,
            span,
            script,
            rest_candidates,
            registry,
            buffer,
            out,
            next_fallback_id,
        );
        return;
    };

    // Fast path: no `.notdef` glyphs at all.
    if clusters.iter().all(|c| !c.has_notdef) {
        let glyphs: Vec<ShapedGlyph> = clusters.into_iter().flat_map(|c| c.glyphs).collect();
        out.items.push(ShapedItem::Glyphs(build_shaped_run(
            range,
            span_index,
            record,
            span,
            glyphs,
        )));
        return;
    }

    // Partition into contiguous valid vs `.notdef` cluster spans.
    let mut i = 0;
    while i < clusters.len() {
        let missing = clusters[i].has_notdef;
        let group_start_byte = clusters[i].byte_start;
        let mut group_end_byte = clusters[i].byte_end;
        let mut j = i + 1;
        while j < clusters.len() && clusters[j].has_notdef == missing {
            group_end_byte = clusters[j].byte_end;
            j += 1;
        }

        if !missing {
            let glyphs: Vec<ShapedGlyph> = clusters[i..j]
                .iter()
                .flat_map(|c| c.glyphs.iter().cloned())
                .collect();
            out.items.push(ShapedItem::Glyphs(build_shaped_run(
                group_start_byte..group_end_byte,
                span_index,
                record,
                span,
                glyphs,
            )));
        } else {
            shape_with_fallback_chain(
                text,
                group_start_byte..group_end_byte,
                span_index,
                span,
                script,
                rest_candidates,
                registry,
                buffer,
                out,
                next_fallback_id,
            );
        }

        i = j;
    }
}

struct ClusterGroup {
    byte_start: usize,
    byte_end: usize,
    has_notdef: bool,
    glyphs: Vec<ShapedGlyph>,
}

fn shape_cluster_groups(
    subtext: &str,
    global_base: usize,
    record: &FontRecord,
    span: &TextSpanInput,
    script: ScriptKind,
    buffer: &mut Buffer,
) -> Option<Vec<ClusterGroup>> {
    buffer.clear();
    buffer.push_str(subtext);
    buffer.set_direction(Direction::LeftToRight);
    let tag = match script {
        ScriptKind::Mongolian => Tag::new(b"Mong"),
        ScriptKind::Latin => Tag::new(b"Latn"),
    };
    buffer.set_script(Script::from_iso15924_tag(tag));
    if let Some(ref lang_str) = span.language {
        buffer.set_language(resolve_harfrust_language(lang_str));
    }

    let varied_font = if span.weight != 400 && !record.harfrust_font.axes().is_empty() {
        Some(
            record
                .harfrust_font
                .instance_builder()
                .variations([(Tag::new(b"wght"), f32::from(span.weight.clamp(1, 1000)))])
                .build(),
        )
    } else {
        None
    };
    let active_font = varied_font.as_ref().unwrap_or(&record.harfrust_font);
    let shaper_font = ShaperFont::new(active_font);

    let hf_features: Vec<Feature> = span
        .features
        .iter()
        .map(|f| Feature::new(Tag::new(&f.tag), f.value, ..))
        .collect();
    let options = if hf_features.is_empty() {
        ShapeOptions::default()
    } else {
        ShapeOptions::new().features(&hf_features)
    };
    if shape(&shaper_font, buffer, options).is_err() {
        return None;
    }

    let infos = buffer.glyph_infos();
    let positions = buffer.glyph_positions();
    if infos.is_empty() {
        return None;
    }

    let scale = span.font_size / f32::from(record.units_per_em.max(1));

    // Group glyphs sharing the same cluster value; compute monotonic byte boundaries.
    let mut groups: Vec<ClusterGroup> = Vec::new();
    let mut idx = 0;
    while idx < infos.len() {
        let raw_cluster = infos[idx].cluster as usize;
        let mut end_idx = idx + 1;
        while end_idx < infos.len() && infos[end_idx].cluster as usize == raw_cluster {
            end_idx += 1;
        }
        groups.push(ClusterGroup {
            byte_start: global_base + raw_cluster.min(subtext.len()),
            byte_end: global_base + subtext.len(),
            has_notdef: false,
            glyphs: Vec::with_capacity(end_idx - idx),
        });
        idx = end_idx;
    }

    // Ensure first group covers from `global_base` and consecutive groups touch without gaps.
    if let Some(first) = groups.first_mut() {
        first.byte_start = global_base;
    }
    for g_idx in 0..groups.len() {
        let next_start = if g_idx + 1 < groups.len() {
            groups[g_idx + 1].byte_start.max(groups[g_idx].byte_start)
        } else {
            global_base + subtext.len()
        };
        groups[g_idx].byte_end = next_start;
    }

    // Populate ShapedGlyph entries for each group, suppressing font-baked diagnostic
    // boxes/dotted-circles for default-ignorable Mongolian & joining control characters.
    let mut raw_idx = 0;
    for group in &mut groups {
        let raw_cluster = infos[raw_idx].cluster;
        let local_start = group.byte_start.saturating_sub(global_base).min(subtext.len());
        let local_end = group.byte_end.saturating_sub(global_base).min(subtext.len());
        let cluster_str = &subtext[local_start..local_end];
        let source_has_dotted_circle = cluster_str.contains('\u{25CC}');

        while raw_idx < infos.len() && infos[raw_idx].cluster == raw_cluster {
            let info = &infos[raw_idx];
            let pos = &positions[raw_idx];
            let mut glyph_id = info.glyph_id;
            let mut x_advance = (pos.x_advance as f32) * scale;
            let mut y_advance = (pos.y_advance as f32) * scale;
            let mut x_offset = (pos.x_offset as f32) * scale;
            let mut y_offset = (pos.y_offset as f32) * scale;

            let is_visible_control_box = record.visible_control_glyph_ids.contains(&glyph_id);
            let is_synthetic_dotted_circle =
                record.dotted_circle_glyph_id == Some(glyph_id) && !source_has_dotted_circle;

            if (is_visible_control_box || is_synthetic_dotted_circle) && record.space_glyph_id != 0 {
                glyph_id = record.space_glyph_id;
                x_advance = if is_visible_control_box && cluster_str == "\u{202F}" {
                    span.font_size * 0.25
                } else {
                    0.0
                };
                y_advance = 0.0;
                x_offset = 0.0;
                y_offset = 0.0;
            }

            if glyph_id == 0 {
                group.has_notdef = true;
            }
            group.glyphs.push(ShapedGlyph {
                glyph_id,
                cluster_start: group.byte_start,
                cluster_end: group.byte_end,
                x_advance,
                y_advance,
                x_offset,
                y_offset,
                unsafe_to_break: info.unsafe_to_break(),
            });
            raw_idx += 1;
        }
    }

    Some(groups)
}

fn build_shaped_run(
    byte_range: Range<usize>,
    span_index: usize,
    record: &FontRecord,
    span: &TextSpanInput,
    glyphs: Vec<ShapedGlyph>,
) -> ShapedRun {
    let scale = span.font_size / f32::from(record.units_per_em.max(1));
    ShapedRun {
        byte_range,
        span_index,
        font_id: record.id,
        weight: span.weight,
        font_size: span.font_size,
        line_height_factor: span.line_height_factor,
        units_per_em: record.units_per_em,
        ascent: record.ascent * scale,
        descent: record.descent * scale,
        central_spine_em: record.central_spine_em,
        orientation: RunOrientation::Rotated,
        glyphs,
    }
}

fn push_fallback(
    out: &mut ShapedParagraph,
    next_fallback_id: &mut u32,
    byte_range: Range<usize>,
    span_index: usize,
    span: &TextSpanInput,
    orientation: RunOrientation,
) {
    let fb = FallbackRun {
        id: *next_fallback_id,
        byte_range,
        span_index,
        font_size: span.font_size,
        line_height_factor: span.line_height_factor,
        orientation,
    };
    *next_fallback_id += 1;
    out.fallback_runs.push(fb.clone());
    out.items.push(ShapedItem::Fallback(fb));
}

/// Splits rotated fallback slices along ASCII whitespace boundaries so multi-word
/// fallback phrases (e.g., `"Flutter 2026"`) can wrap between words.
fn push_rotated_fallback_split_ws(
    text: &str,
    range: Range<usize>,
    span_index: usize,
    span: &TextSpanInput,
    out: &mut ShapedParagraph,
    next_fallback_id: &mut u32,
) {
    let sub = &text[range.clone()];
    let base = range.start;
    let mut start = 0usize;
    let bytes = sub.as_bytes();
    while start < bytes.len() {
        let is_ws = bytes[start] == b' ' || bytes[start] == b'\t';
        let mut end = start + 1;
        while end < bytes.len() && (bytes[end] == b' ' || bytes[end] == b'\t') == is_ws {
            end += 1;
        }
        push_fallback(
            out,
            next_fallback_id,
            (base + start)..(base + end),
            span_index,
            span,
            RunOrientation::Rotated,
        );
        start = end;
    }
}

/// Maps OpenType Mongolian-family language tags (`MNG`, `TOD`, `MCH`, `SIB`) or BCP-47 tags
/// (`mn`, `xwo`, `mnc`, `sjo`) to `harfrust::Language` so `locl` lookups select the right script variant.
fn resolve_harfrust_language(raw: &str) -> Option<Language> {
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        return None;
    }
    let upper = trimmed.to_ascii_uppercase();
    match upper.as_str() {
        "MNG" => Language::new(b"mn"),
        "TOD" => Language::new(b"xwo"),
        "MCH" => Language::new(b"mnc"),
        "SIB" => Language::new(b"sjo"),
        _ => Language::new(trimmed.as_bytes()),
    }
}
