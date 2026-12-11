use std::collections::BTreeMap;
use std::ops::Range;

use crate::layout::VerticalLayout;
use crate::segmenter::{RunOrientation, is_mongolian_sticky};
use crate::shaper::{ShapedGlyph, ShapedItem, ShapedParagraph};

/// Two-dimensional size in logical pixels.
#[derive(Debug, Clone, Copy, PartialEq, Default)]
pub struct Size {
    pub width: f32,
    pub height: f32,
}

impl Size {
    pub const fn new(width: f32, height: f32) -> Self {
        Self { width, height }
    }
}

/// Axis-aligned rectangle in TB-LR local paragraph coordinates (`+X` columns, `+Y` down).
#[derive(Debug, Clone, Copy, PartialEq, Default)]
pub struct Rect {
    pub x: f32,
    pub y: f32,
    pub width: f32,
    pub height: f32,
}

impl Rect {
    pub const fn new(x: f32, y: f32, width: f32, height: f32) -> Self {
        Self {
            x,
            y,
            width,
            height,
        }
    }

    #[inline]
    pub fn right(&self) -> f32 {
        self.x + self.width
    }

    #[inline]
    pub fn bottom(&self) -> f32 {
        self.y + self.height
    }

    #[inline]
    pub fn intersects(&self, other: &Rect) -> bool {
        self.x < other.right()
            && self.right() > other.x
            && self.y < other.bottom()
            && self.bottom() > other.y
    }
}

/// Pre-measured logical `(width, height)` supplied by Dart for [`FallbackRun`](crate::shaper::FallbackRun)s.
#[derive(Debug, Clone, Default)]
pub struct ExternalMetrics {
    sizes: BTreeMap<u32, Size>,
}

impl ExternalMetrics {
    pub fn new() -> Self {
        Self::default()
    }

    pub fn insert(&mut self, fallback_id: u32, width: f32, height: f32) {
        self.sizes.insert(fallback_id, Size::new(width, height));
    }

    pub fn get(&self, fallback_id: u32) -> Option<Size> {
        self.sizes.get(&fallback_id).copied()
    }
}

/// Layout parameters controlling TB-LR column wrapping.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct LayoutConfig {
    pub max_height: f32,
    pub default_font_size: f32,
    pub default_line_height_factor: f32,
    pub caret_thickness: f32,
}

impl Default for LayoutConfig {
    fn default() -> Self {
        Self {
            max_height: f32::INFINITY,
            default_font_size: 16.0,
            default_line_height_factor: 1.2,
            caret_thickness: 2.0,
        }
    }
}

/// A positioned shaped glyph within a vertical column.
#[derive(Debug, Clone, PartialEq)]
pub struct PositionedGlyph {
    pub glyph_id: u32,
    pub cluster_start: usize,
    pub cluster_end: usize,
    /// Center baseline X of the column in local paragraph coordinates.
    pub x: f32,
    /// Vertical start Y position of this glyph along the column in local paragraph coordinates.
    pub y: f32,
    /// Advance along `+Y`.
    pub advance: f32,
    pub x_offset: f32,
    pub y_offset: f32,
}

/// Variant payload of a positioned run inside a column.
#[derive(Debug, Clone, PartialEq)]
pub enum PositionedRunKind {
    Glyphs {
        font_id: u32,
        font_size: f32,
        orientation: RunOrientation,
        glyphs: Vec<PositionedGlyph>,
    },
    Fallback {
        fallback_id: u32,
        font_size: f32,
        orientation: RunOrientation,
    },
    InlineObject {
        object_id: u32,
    },
}

/// A laid-out run positioned inside a [`VerticalLineMetrics`] column.
#[derive(Debug, Clone, PartialEq)]
pub struct PositionedRun {
    pub byte_range: Range<usize>,
    pub span_index: usize,
    pub x: f32,
    pub y: f32,
    pub width: f32,
    pub height: f32,
    pub kind: PositionedRunKind,
}

/// Metrics and positioned runs for one TB-LR vertical column.
#[derive(Debug, Clone, PartialEq)]
pub struct VerticalLineMetrics {
    pub line_index: usize,
    /// UTF-8 byte range of rendered content in this column (excluding any trailing `\n`).
    pub byte_range: Range<usize>,
    /// UTF-8 byte range including any trailing hard line break.
    pub range_with_break: Range<usize>,
    /// Left edge X coordinate of the column.
    pub x: f32,
    pub width: f32,
    pub height: f32,
    /// Horizontal center axis of the column (`x + width * 0.5`), shared by rotated and upright runs.
    pub center_baseline_x: f32,
    pub runs: Vec<PositionedRun>,
}

impl VerticalLineMetrics {
    #[inline]
    pub fn right(&self) -> f32 {
        self.x + self.width
    }
}

/// Breaks shaped items into TB-LR vertical columns while preserving Mongolian joining rules.
pub struct VerticalLineBreaker;

impl VerticalLineBreaker {
    /// Lays out `shaped` items into TB-LR vertical columns bounded by `config.max_height`.
    pub fn layout(
        text: &str,
        shaped: &ShapedParagraph,
        external: &ExternalMetrics,
        config: &LayoutConfig,
    ) -> VerticalLayout {
        let default_col_width =
            (config.default_font_size * config.default_line_height_factor).max(1.0);
        let max_height = if config.max_height.is_finite() {
            config.max_height.max(1.0)
        } else {
            f32::INFINITY
        };

        if text.is_empty() && shaped.items.is_empty() {
            let empty_line = VerticalLineMetrics {
                line_index: 0,
                byte_range: 0..0,
                range_with_break: 0..0,
                x: 0.0,
                width: default_col_width,
                height: 0.0,
                center_baseline_x: default_col_width * 0.5,
                runs: Vec::new(),
            };
            return VerticalLayout::new(
                text.to_owned(),
                vec![empty_line],
                default_col_width,
                0.0,
                config.caret_thickness,
                config.default_font_size,
            );
        }

        let tokens = build_tokens(text, shaped, external);

        let mut lines: Vec<VerticalLineMetrics> = Vec::new();
        let mut cur_x = 0.0f32;
        let mut cur_y = 0.0f32;
        let mut cur_runs: Vec<PositionedRun> = Vec::new();
        let mut cur_start: Option<usize> = None;
        let mut cur_end = 0usize;

        let flush_line = |lines: &mut Vec<VerticalLineMetrics>,
                          cur_x: &mut f32,
                          cur_y: &mut f32,
                          cur_runs: &mut Vec<PositionedRun>,
                          cur_start: &mut Option<usize>,
                          cur_end: &mut usize,
                          break_end: usize,
                          fallback_start: usize| {
            let line_index = lines.len();
            let start = cur_start.unwrap_or(fallback_start);
            let end = if cur_runs.is_empty() {
                start
            } else {
                *cur_end
            };
            let range_with_break_end = break_end.max(end);

            let width = cur_runs
                .iter()
                .map(|r| r.width)
                .fold(0.0f32, f32::max)
                .max(if cur_runs.is_empty() {
                    default_col_width
                } else {
                    1.0
                });
            let center_baseline_x = *cur_x + width * 0.5;
            let height = *cur_y;

            let mut runs = std::mem::take(cur_runs);
            for run in &mut runs {
                run.x = center_baseline_x - run.width * 0.5;
                if let PositionedRunKind::Glyphs { glyphs, .. } = &mut run.kind {
                    for g in glyphs {
                        g.x = center_baseline_x;
                    }
                }
            }

            lines.push(VerticalLineMetrics {
                line_index,
                byte_range: start..end,
                range_with_break: start..range_with_break_end,
                x: *cur_x,
                width,
                height,
                center_baseline_x,
                runs,
            });

            *cur_x += width;
            *cur_y = 0.0;
            *cur_start = None;
            *cur_end = range_with_break_end;
        };

        let mut token_idx = 0usize;
        while token_idx < tokens.len() {
            match &tokens[token_idx] {
                BreakToken::HardBreak { byte_range } => {
                    let break_start = byte_range.start;
                    let break_end = byte_range.end;
                    flush_line(
                        &mut lines,
                        &mut cur_x,
                        &mut cur_y,
                        &mut cur_runs,
                        &mut cur_start,
                        &mut cur_end,
                        break_end,
                        break_start,
                    );
                    token_idx += 1;
                }
                BreakToken::Unit(unit) => {
                    if cur_runs.is_empty() || cur_y + unit.height <= max_height + 1e-4 {
                        if !cur_runs.is_empty() || unit.height <= max_height + 1e-4 {
                            // Fits in current column!
                            place_unit_parts(
                                &unit.parts,
                                &mut cur_y,
                                &mut cur_runs,
                                &mut cur_start,
                                &mut cur_end,
                            );
                            token_idx += 1;
                        } else {
                            // Empty column, yet single unit still overflows `max_height`:
                            // force-break inside the unit by cluster so progress is strictly > 0.
                            let mut remaining = unit.clone();
                            while !remaining.is_empty() {
                                let (head, tail) = split_unit_to_fit(&remaining, max_height);
                                place_unit_parts(
                                    &head.parts,
                                    &mut cur_y,
                                    &mut cur_runs,
                                    &mut cur_start,
                                    &mut cur_end,
                                );
                                if tail.is_empty() {
                                    break;
                                }
                                let next_pos = cur_end;
                                flush_line(
                                    &mut lines,
                                    &mut cur_x,
                                    &mut cur_y,
                                    &mut cur_runs,
                                    &mut cur_start,
                                    &mut cur_end,
                                    next_pos,
                                    next_pos,
                                );
                                remaining = tail;
                            }
                            token_idx += 1;
                        }
                    } else {
                        // Overflow on non-empty column: flush column and retry this unit at top of next column.
                        let next_pos = cur_end;
                        flush_line(
                            &mut lines,
                            &mut cur_x,
                            &mut cur_y,
                            &mut cur_runs,
                            &mut cur_start,
                            &mut cur_end,
                            next_pos,
                            next_pos,
                        );
                    }
                }
            }
        }

        // Flush final trailing column (including empty trailing column after trailing `\n`).
        if !cur_runs.is_empty() || lines.is_empty() || matches!(tokens.last(), Some(BreakToken::HardBreak { .. })) {
            let tail_pos = cur_start.unwrap_or(text.len());
            flush_line(
                &mut lines,
                &mut cur_x,
                &mut cur_y,
                &mut cur_runs,
                &mut cur_start,
                &mut cur_end,
                text.len(),
                tail_pos,
            );
        }

        let total_width = cur_x;
        let total_height = lines.iter().map(|l| l.height).fold(0.0f32, f32::max);

        VerticalLayout::new(
            text.to_owned(),
            lines,
            total_width,
            total_height,
            config.caret_thickness,
            config.default_font_size,
        )
    }
}

#[derive(Debug, Clone)]
enum BreakToken {
    Unit(BreakUnit),
    HardBreak { byte_range: Range<usize> },
}

#[derive(Debug, Clone, Default)]
struct BreakUnit {
    parts: Vec<UnitPart>,
    height: f32,
}

impl BreakUnit {
    fn is_empty(&self) -> bool {
        self.parts.is_empty()
    }

    fn push_part(&mut self, part: UnitPart) {
        self.height += part.height;
        self.parts.push(part);
    }

    fn starts_byte(&self) -> Option<usize> {
        self.parts.first().map(|p| p.byte_range.start)
    }

    fn ends_byte(&self) -> Option<usize> {
        self.parts.last().map(|p| p.byte_range.end)
    }
}

#[derive(Debug, Clone)]
struct UnitPart {
    byte_range: Range<usize>,
    span_index: usize,
    width: f32,
    height: f32,
    kind: UnitPartKind,
}

#[derive(Debug, Clone)]
enum UnitPartKind {
    Glyphs {
        font_id: u32,
        font_size: f32,
        orientation: RunOrientation,
        clusters: Vec<ClusterSlice>,
    },
    Fallback {
        fallback_id: u32,
        font_size: f32,
        orientation: RunOrientation,
    },
    InlineObject {
        object_id: u32,
    },
}

#[derive(Debug, Clone)]
struct ClusterSlice {
    cluster_start: usize,
    cluster_end: usize,
    advance: f32,
    glyphs: Vec<ShapedGlyph>,
}

fn build_tokens(
    text: &str,
    shaped: &ShapedParagraph,
    external: &ExternalMetrics,
) -> Vec<BreakToken> {
    let mut tokens: Vec<BreakToken> = Vec::new();

    for item in &shaped.items {
        match item {
            ShapedItem::HardBreak { byte_range, .. } => {
                tokens.push(BreakToken::HardBreak {
                    byte_range: byte_range.clone(),
                });
            }
            ShapedItem::InlineObject {
                byte_range,
                span_index,
                object,
            } => {
                let part = UnitPart {
                    byte_range: byte_range.clone(),
                    span_index: *span_index,
                    width: object.width.max(0.0),
                    height: object.height.max(0.0),
                    kind: UnitPartKind::InlineObject {
                        object_id: object.id,
                    },
                };
                push_unit_part_with_glue(text, part, &mut tokens);
            }
            ShapedItem::Fallback(fb) => {
                let measured = external.get(fb.id).unwrap_or_else(|| {
                    estimate_fallback_size(&text[fb.byte_range.clone()], fb.font_size, fb.line_height_factor, fb.orientation)
                });
                let slice = &text[fb.byte_range.clone()];
                let pure_ascii_ws =
                    !slice.is_empty() && slice.bytes().all(|b| b == b' ' || b == b'\t');
                let part = UnitPart {
                    byte_range: fb.byte_range.clone(),
                    span_index: fb.span_index,
                    width: measured.width.max(0.0),
                    height: measured.height.max(0.0),
                    kind: UnitPartKind::Fallback {
                        fallback_id: fb.id,
                        font_size: fb.font_size,
                        orientation: fb.orientation,
                    },
                };
                if pure_ascii_ws {
                    append_part_to_last_unit(part, &mut tokens);
                } else {
                    push_unit_part_with_glue(text, part, &mut tokens);
                }
            }
            ShapedItem::Glyphs(run) => {
                let clusters = group_clusters(&run.glyphs);
                if clusters.is_empty() {
                    continue;
                }
                let run_width = (run.font_size * run.line_height_factor).max(1.0);
                let mut group_start = 0usize;
                while group_start < clusters.len() {
                    let mut group_end = group_start;
                    while group_end < clusters.len() {
                        let c = &clusters[group_end];
                        let next_break_allowed = can_break_after_cluster(
                            text,
                            c.cluster_start..c.cluster_end,
                            clusters.get(group_end + 1),
                        );
                        group_end += 1;
                        if next_break_allowed {
                            break;
                        }
                    }

                    let slice_clusters = clusters[group_start..group_end].to_vec();
                    let height: f32 = slice_clusters.iter().map(|c| c.advance).sum();
                    let byte_start = slice_clusters.first().map_or(run.byte_range.start, |c| c.cluster_start);
                    let byte_end = slice_clusters.last().map_or(run.byte_range.end, |c| c.cluster_end);
                    let part = UnitPart {
                        byte_range: byte_start..byte_end,
                        span_index: run.span_index,
                        width: run_width,
                        height,
                        kind: UnitPartKind::Glyphs {
                            font_id: run.font_id,
                            font_size: run.font_size,
                            orientation: run.orientation,
                            clusters: slice_clusters,
                        },
                    };
                    push_unit_part_with_glue(text, part, &mut tokens);
                    group_start = group_end;
                }
            }
        }
    }

    tokens
}

fn push_unit_part_with_glue(text: &str, part: UnitPart, tokens: &mut Vec<BreakToken>) {
    let glue_to_prev = if let Some(BreakToken::Unit(prev)) = tokens.last() {
        let prev_end = prev.ends_byte().unwrap_or(0);
        let cur_start = part.byte_range.start;
        prev_end == cur_start
            && (ends_with_sticky(text, prev.starts_byte().unwrap_or(0)..prev_end)
                || starts_with_sticky(text, cur_start..part.byte_range.end)
                || ends_without_break_ws(text, prev.starts_byte().unwrap_or(0)..prev_end, &part))
    } else {
        false
    };

    if glue_to_prev && let Some(BreakToken::Unit(prev)) = tokens.last_mut() {
        prev.push_part(part);
        return;
    }

    let mut unit = BreakUnit::default();
    unit.push_part(part);
    tokens.push(BreakToken::Unit(unit));
}

fn append_part_to_last_unit(part: UnitPart, tokens: &mut Vec<BreakToken>) {
    if let Some(BreakToken::Unit(prev)) = tokens.last_mut() {
        prev.push_part(part);
    } else {
        let mut unit = BreakUnit::default();
        unit.push_part(part);
        tokens.push(BreakToken::Unit(unit));
    }
}

fn ends_without_break_ws(text: &str, prev_range: Range<usize>, cur_part: &UnitPart) -> bool {
    let prev_slice = &text[prev_range];
    let Some(last_ch) = prev_slice.chars().next_back() else {
        return false;
    };
    if last_ch == ' ' || last_ch == '\t' || is_mongolian_sticky(last_ch) {
        return false;
    }
    // If the previous part was a non-whitespace Rotated slice and the current part is also Rotated
    // (e.g., "caf" in font A + "é" in Fallback(Rotated) without any space between them), glue them!
    let cur_is_rotated = matches!(
        cur_part.kind,
        UnitPartKind::Glyphs {
            orientation: RunOrientation::Rotated,
            ..
        } | UnitPartKind::Fallback {
            orientation: RunOrientation::Rotated,
            ..
        }
    );
    let cur_slice = &text[cur_part.byte_range.clone()];
    let cur_starts_ws = cur_slice.starts_with(' ') || cur_slice.starts_with('\t');
    // Only glue across run boundary if neither side is upright CJK/Emoji and there is no whitespace split.
    cur_is_rotated && !cur_starts_ws && !crate::segmenter::is_upright_cjk_or_fullwidth(last_ch) && !crate::segmenter::is_emoji_base(last_ch)
}

fn starts_with_sticky(text: &str, range: Range<usize>) -> bool {
    text[range].chars().next().is_some_and(is_mongolian_sticky)
}

fn ends_with_sticky(text: &str, range: Range<usize>) -> bool {
    text[range]
        .chars()
        .next_back()
        .is_some_and(is_mongolian_sticky)
}

fn can_break_after_cluster(
    text: &str,
    cluster_range: Range<usize>,
    next_cluster: Option<&ClusterSlice>,
) -> bool {
    let slice = &text[cluster_range];
    // Never break if this cluster contains or ends with a Mongolian sticky control.
    if slice.chars().any(is_mongolian_sticky) {
        return false;
    }
    if let Some(next) = next_cluster {
        let next_slice = &text[next.cluster_start..next.cluster_end];
        if next_slice.chars().next().is_some_and(is_mongolian_sticky) {
            return false;
        }
        if next.glyphs.first().is_some_and(|g| g.unsafe_to_break) {
            return false;
        }
    }
    slice.ends_with(' ') || slice.ends_with('\t')
}

fn group_clusters(glyphs: &[ShapedGlyph]) -> Vec<ClusterSlice> {
    let mut clusters = Vec::new();
    let mut i = 0;
    while i < glyphs.len() {
        let start = glyphs[i].cluster_start;
        let end = glyphs[i].cluster_end;
        let mut j = i + 1;
        while j < glyphs.len() && glyphs[j].cluster_start == start && glyphs[j].cluster_end == end {
            j += 1;
        }
        let slice = glyphs[i..j].to_vec();
        let advance: f32 = slice.iter().map(|g| g.x_advance).sum();
        clusters.push(ClusterSlice {
            cluster_start: start,
            cluster_end: end,
            advance,
            glyphs: slice,
        });
        i = j;
    }
    clusters
}

fn estimate_fallback_size(
    slice: &str,
    font_size: f32,
    line_height_factor: f32,
    orientation: RunOrientation,
) -> Size {
    let col_width = (font_size * line_height_factor).max(1.0);
    match orientation {
        RunOrientation::Upright => Size::new(col_width, col_width),
        RunOrientation::Rotated => {
            let count = slice.chars().count().max(1) as f32;
            Size::new(col_width, count * font_size * 0.55)
        }
    }
}

fn place_unit_parts(
    parts: &[UnitPart],
    cur_y: &mut f32,
    cur_runs: &mut Vec<PositionedRun>,
    cur_start: &mut Option<usize>,
    cur_end: &mut usize,
) {
    for part in parts {
        if cur_start.is_none() {
            *cur_start = Some(part.byte_range.start);
        }
        *cur_end = (*cur_end).max(part.byte_range.end);

        let run_y = *cur_y;
        let kind = match &part.kind {
            UnitPartKind::Glyphs {
                font_id,
                font_size,
                orientation,
                clusters,
            } => {
                let mut gy = run_y;
                let mut pos_glyphs = Vec::new();
                for c in clusters {
                    for g in &c.glyphs {
                        pos_glyphs.push(PositionedGlyph {
                            glyph_id: g.glyph_id,
                            cluster_start: g.cluster_start,
                            cluster_end: g.cluster_end,
                            x: 0.0,
                            y: gy,
                            advance: g.x_advance,
                            x_offset: g.x_offset,
                            y_offset: g.y_offset,
                        });
                        gy += g.x_advance;
                    }
                }
                PositionedRunKind::Glyphs {
                    font_id: *font_id,
                    font_size: *font_size,
                    orientation: *orientation,
                    glyphs: pos_glyphs,
                }
            }
            UnitPartKind::Fallback {
                fallback_id,
                font_size,
                orientation,
            } => PositionedRunKind::Fallback {
                fallback_id: *fallback_id,
                font_size: *font_size,
                orientation: *orientation,
            },
            UnitPartKind::InlineObject { object_id } => PositionedRunKind::InlineObject {
                object_id: *object_id,
            },
        };

        // Merge into the previous PositionedRun if both share the exact same font/style and touch contiguously.
        let merged = if let (Some(prev), PositionedRunKind::Glyphs { font_id, font_size, orientation, glyphs }) =
            (cur_runs.last_mut(), &kind)
            && prev.span_index == part.span_index
            && prev.byte_range.end == part.byte_range.start
        {
            if let PositionedRunKind::Glyphs {
                font_id: p_font,
                font_size: p_size,
                orientation: p_ori,
                glyphs: p_glyphs,
            } = &mut prev.kind
                && p_font == font_id
                && (*p_size - *font_size).abs() < 1e-4
                && p_ori == orientation
            {
                p_glyphs.extend(glyphs.iter().cloned());
                prev.byte_range.end = part.byte_range.end;
                prev.width = prev.width.max(part.width);
                prev.height += part.height;
                true
            } else {
                false
            }
        } else {
            false
        };

        if !merged {
            cur_runs.push(PositionedRun {
                byte_range: part.byte_range.clone(),
                span_index: part.span_index,
                x: 0.0,
                y: run_y,
                width: part.width,
                height: part.height,
                kind,
            });
        }

        *cur_y += part.height;
    }
}

fn split_unit_to_fit(unit: &BreakUnit, max_height: f32) -> (BreakUnit, BreakUnit) {
    let mut head = BreakUnit::default();
    let mut tail = BreakUnit::default();
    let mut used = 0.0f32;
    let mut spilling = false;

    for part in &unit.parts {
        if spilling {
            tail.push_part(part.clone());
            continue;
        }
        if head.is_empty() && part.height > max_height + 1e-4 {
            match &part.kind {
                UnitPartKind::Glyphs {
                    font_id,
                    font_size,
                    orientation,
                    clusters,
                } if clusters.len() > 1 => {
                    let mut take = 0usize;
                    let mut take_h = 0.0f32;
                    for c in clusters {
                        if take > 0 && take_h + c.advance > max_height + 1e-4 {
                            break;
                        }
                        take_h += c.advance;
                        take += 1;
                    }
                    let take = take.max(1).min(clusters.len());
                    let head_clusters = clusters[..take].to_vec();
                    let head_start = head_clusters.first().unwrap().cluster_start;
                    let head_end = head_clusters.last().unwrap().cluster_end;
                    head.push_part(UnitPart {
                        byte_range: head_start..head_end,
                        span_index: part.span_index,
                        width: part.width,
                        height: take_h,
                        kind: UnitPartKind::Glyphs {
                            font_id: *font_id,
                            font_size: *font_size,
                            orientation: *orientation,
                            clusters: head_clusters,
                        },
                    });
                    if take < clusters.len() {
                        let tail_clusters = clusters[take..].to_vec();
                        let tail_h: f32 = tail_clusters.iter().map(|c| c.advance).sum();
                        let tail_start = tail_clusters.first().unwrap().cluster_start;
                        let tail_end = tail_clusters.last().unwrap().cluster_end;
                        tail.push_part(UnitPart {
                            byte_range: tail_start..tail_end,
                            span_index: part.span_index,
                            width: part.width,
                            height: tail_h,
                            kind: UnitPartKind::Glyphs {
                                font_id: *font_id,
                                font_size: *font_size,
                                orientation: *orientation,
                                clusters: tail_clusters,
                            },
                        });
                    }
                    spilling = true;
                }
                _ => {
                    // Single indivisible item larger than max_height: emit it alone in head.
                    head.push_part(part.clone());
                    spilling = true;
                }
            }
        } else if head.is_empty() || used + part.height <= max_height + 1e-4 {
            used += part.height;
            head.push_part(part.clone());
        } else {
            tail.push_part(part.clone());
            spilling = true;
        }
    }

    (head, tail)
}
