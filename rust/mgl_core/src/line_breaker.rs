use std::collections::BTreeMap;
use std::ops::Range;

use crate::layout::VerticalLayout;
use crate::segmenter::{RunOrientation, is_mongolian_char, is_mongolian_sticky};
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

/// Vertical alignment of runs within each TB-LR column.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub enum VerticalTextAlign {
    /// Top of column (default).
    #[default]
    Start,
    /// Vertically centered inside `max_height`.
    Center,
    /// Bottom of column (`max_height`).
    End,
    /// Justified to `max_height` by stretching inter-word `U+0020` spaces
    /// (never `U+202F` NNBSP, never on the final line or lines ending in `\n`).
    Justify,
}

/// Layout parameters controlling TB-LR column wrapping.
#[derive(Debug, Clone, PartialEq)]
pub struct LayoutConfig {
    pub max_height: f32,
    /// Maximum total width across columns; `f32::INFINITY` disables width clipping.
    pub max_width: f32,
    /// Maximum number of columns (`None` = unlimited).
    pub max_lines: Option<usize>,
    /// Optional ellipsis string (e.g. `"᠁"` or `"..."`) appended when truncated.
    pub ellipsis: Option<String>,
    /// Vertical alignment within each column.
    pub text_align: VerticalTextAlign,
    /// Extra horizontal spacing between adjacent columns (default `0.0`).
    pub column_spacing: f32,
    /// Extra horizontal spacing after a hard break `\n` (default `0.0`).
    pub paragraph_spacing: f32,
    /// Extra tracking between non-joining characters (never splits Mongolian cursive joins).
    pub letter_spacing: f32,
    /// Extra spacing added to inter-word whitespace (never stretches `U+202F` NNBSP).
    pub word_spacing: f32,
    /// Top indent (in logical px along `+Y`) applied to the first column of each paragraph (default `0.0`).
    pub first_line_indent: f32,
    /// Top indent (in logical px along `+Y`) applied to soft-wrapped continuation columns (default `0.0`).
    pub hanging_indent: f32,
    /// Vertical tab-stop interval in logical px (`0.0` defaults to `4 * default_font_size`).
    pub tab_size: f32,
    pub default_font_size: f32,
    pub default_line_height_factor: f32,
    pub caret_thickness: f32,
}

impl Default for LayoutConfig {
    fn default() -> Self {
        Self {
            max_height: f32::INFINITY,
            max_width: f32::INFINITY,
            max_lines: None,
            ellipsis: None,
            text_align: VerticalTextAlign::Start,
            column_spacing: 0.0,
            paragraph_spacing: 0.0,
            letter_spacing: 0.0,
            word_spacing: 0.0,
            first_line_indent: 0.0,
            hanging_indent: 0.0,
            tab_size: 0.0,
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
        weight: u16,
        font_size: f32,
        central_spine_em: f32,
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
    Ellipsis {
        font_size: f32,
        orientation: RunOrientation,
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
    /// Lays out `shaped` items into TB-LR vertical columns bounded by `config.max_height`,
    /// optional `config.max_width`, and optional `config.max_lines`.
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
        let max_width = if config.max_width.is_finite() {
            config.max_width.max(1.0)
        } else {
            f32::INFINITY
        };
        let max_lines = config.max_lines.map(|m| m.max(1));
        let col_spacing = config.column_spacing.max(0.0);
        let para_spacing = config.paragraph_spacing.max(0.0);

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

        let tokens = build_tokens(
            text,
            shaped,
            external,
            config.letter_spacing,
            config.word_spacing,
        );

        let tab_step = resolve_tab_step(config);
        let min_tab_advance = (config.default_font_size * 0.5).max(1.0);
        let mut lines: Vec<VerticalLineMetrics> = Vec::new();
        let mut cur_x = 0.0f32;
        let mut is_paragraph_start = true;
        let mut cur_y = column_indent_y(is_paragraph_start, config, max_height);
        let mut cur_runs: Vec<PositionedRun> = Vec::new();
        let mut cur_start: Option<usize> = None;
        let mut cur_end = 0usize;
        let mut did_exceed = false;

        // Returns `false` if this line cannot be added due to `max_lines` or `max_width`.
        let try_flush_line = |lines: &mut Vec<VerticalLineMetrics>,
                              cur_x: &mut f32,
                              cur_y: &mut f32,
                              is_paragraph_start: &mut bool,
                              cur_runs: &mut Vec<PositionedRun>,
                              cur_start: &mut Option<usize>,
                              cur_end: &mut usize,
                              break_end: usize,
                              fallback_start: usize,
                              is_hard_break: bool|
         -> bool {
            let line_index = lines.len();
            if max_lines.is_some_and(|ml| line_index >= ml) {
                cur_runs.clear();
                return false;
            }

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

            // Always allow at least one column so pagination makes forward progress.
            if line_index > 0 && *cur_x + width > max_width + 1e-4 {
                cur_runs.clear();
                return false;
            }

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

            *cur_x += width + col_spacing + if is_hard_break { para_spacing } else { 0.0 };
            *is_paragraph_start = is_hard_break;
            *cur_y = column_indent_y(*is_paragraph_start, config, max_height);
            *cur_start = None;
            *cur_end = range_with_break_end;
            true
        };

        let mut token_idx = 0usize;
        while token_idx < tokens.len() {
            if max_lines.is_some_and(|ml| lines.len() >= ml)
                || (!lines.is_empty() && cur_x >= max_width + 1e-4)
            {
                did_exceed = true;
                break;
            }
            match &tokens[token_idx] {
                BreakToken::HardBreak { byte_range } => {
                    let break_start = byte_range.start;
                    let break_end = byte_range.end;
                    if !try_flush_line(
                        &mut lines,
                        &mut cur_x,
                        &mut cur_y,
                        &mut is_paragraph_start,
                        &mut cur_runs,
                        &mut cur_start,
                        &mut cur_end,
                        break_end,
                        break_start,
                        true,
                    ) {
                        did_exceed = true;
                        break;
                    }
                    token_idx += 1;
                }
                BreakToken::Unit(unit) => {
                    let effective_h = measure_unit_height_at(text, unit, cur_y, tab_step, min_tab_advance);
                    if cur_runs.is_empty() || cur_y + effective_h <= max_height + 1e-4 {
                        if !cur_runs.is_empty() || cur_y + effective_h <= max_height + 1e-4 {
                            // Fits in current column!
                            place_unit_parts(
                                text,
                                &unit.parts,
                                tab_step,
                                min_tab_advance,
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
                            let mut aborted = false;
                            while !remaining.is_empty() {
                                if max_lines.is_some_and(|ml| lines.len() >= ml)
                                    || (!lines.is_empty() && cur_x >= max_width + 1e-4)
                                {
                                    did_exceed = true;
                                    aborted = true;
                                    break;
                                }
                                let avail_h = (max_height - cur_y).max(1.0);
                                let (head, tail) = split_unit_to_fit(text, &remaining, avail_h);
                                place_unit_parts(
                                    text,
                                    &head.parts,
                                    tab_step,
                                    min_tab_advance,
                                    &mut cur_y,
                                    &mut cur_runs,
                                    &mut cur_start,
                                    &mut cur_end,
                                );
                                if tail.is_empty() {
                                    break;
                                }
                                let next_pos = cur_end;
                                if !try_flush_line(
                                    &mut lines,
                                    &mut cur_x,
                                    &mut cur_y,
                                    &mut is_paragraph_start,
                                    &mut cur_runs,
                                    &mut cur_start,
                                    &mut cur_end,
                                    next_pos,
                                    next_pos,
                                    false,
                                ) {
                                    did_exceed = true;
                                    aborted = true;
                                    break;
                                }
                                remaining = tail;
                            }
                            if aborted {
                                break;
                            }
                            token_idx += 1;
                        }
                    } else {
                        // Overflow on non-empty column: flush column and retry this unit at top of next column.
                        let next_pos = cur_end;
                        if !try_flush_line(
                            &mut lines,
                            &mut cur_x,
                            &mut cur_y,
                            &mut is_paragraph_start,
                            &mut cur_runs,
                            &mut cur_start,
                            &mut cur_end,
                            next_pos,
                            next_pos,
                            false,
                        ) {
                            did_exceed = true;
                            break;
                        }
                    }
                }
            }
        }

        // Flush final trailing column (including empty trailing column after trailing `\n`),
        // unless we already stopped due to `max_lines` / `max_width`.
        if !did_exceed
            && (!cur_runs.is_empty()
                || lines.is_empty()
                || matches!(tokens.last(), Some(BreakToken::HardBreak { .. })))
        {
            let tail_pos = cur_start.unwrap_or(text.len());
            if !try_flush_line(
                &mut lines,
                &mut cur_x,
                &mut cur_y,
                &mut is_paragraph_start,
                &mut cur_runs,
                &mut cur_start,
                &mut cur_end,
                text.len(),
                tail_pos,
                false,
            ) {
                did_exceed = true;
            }
        }

        if did_exceed
            && let Some(ref ell) = config.ellipsis
            && !ell.is_empty()
            && let Some(last_line) = lines.last_mut()
        {
            apply_ellipsis_to_last_line(last_line, ell, max_height, config.default_font_size);
        }

        if config.text_align != VerticalTextAlign::Start {
            apply_vertical_alignment(text, &mut lines, max_height, config.text_align, did_exceed);
        }

        let consumed_byte_end = if did_exceed {
            lines.last().map_or(0, |l| l.range_with_break.end)
        } else {
            text.len()
        };

        let total_width = lines.last().map_or(0.0, |l| l.right());
        let total_height = lines
            .iter()
            .map(|l| {
                let bottom = l.runs.last().map_or(l.height, |r| r.y + r.height);
                l.height.max(bottom)
            })
            .fold(0.0f32, f32::max);

        VerticalLayout::new(
            text.to_owned(),
            lines,
            total_width,
            total_height,
            config.caret_thickness,
            config.default_font_size,
        )
        .with_overflow(did_exceed, consumed_byte_end)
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
        weight: u16,
        font_size: f32,
        central_spine_em: f32,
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
    letter_spacing: f32,
    word_spacing: f32,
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
                let mut height = measured.height.max(0.0);
                if pure_ascii_ws && word_spacing != 0.0 {
                    height = (height + word_spacing).max(0.0);
                } else if !pure_ascii_ws && letter_spacing != 0.0 {
                    let count = match fb.orientation {
                        RunOrientation::Upright | RunOrientation::TateChuYoko => 1.0,
                        RunOrientation::Rotated => slice.chars().count().max(1) as f32,
                    };
                    height = (height + letter_spacing * count).max(0.0);
                }
                let col_cap = (fb.font_size * fb.line_height_factor).max(1.0);
                let run_w = if fb.orientation == RunOrientation::TateChuYoko {
                    measured.width.max(0.0).min(col_cap)
                } else {
                    measured.width.max(0.0)
                };
                let part = UnitPart {
                    byte_range: fb.byte_range.clone(),
                    span_index: fb.span_index,
                    width: run_w,
                    height,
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
                let mut clusters = group_clusters(&run.glyphs);
                if clusters.is_empty() {
                    continue;
                }
                if word_spacing != 0.0 || letter_spacing != 0.0 {
                    for ci in 0..clusters.len() {
                        let c_slice = &text[clusters[ci].cluster_start..clusters[ci].cluster_end];
                        let is_ascii_ws =
                            !c_slice.is_empty() && c_slice.bytes().all(|b| b == b' ' || b == b'\t');
                        let extra = if is_ascii_ws {
                            word_spacing
                        } else if letter_spacing != 0.0
                            && !c_slice.chars().any(is_mongolian_char)
                            && !c_slice.chars().any(is_mongolian_sticky)
                            && !clusters
                                .get(ci + 1)
                                .is_some_and(|next| next.glyphs.first().is_some_and(|g| g.unsafe_to_break))
                        {
                            letter_spacing
                        } else {
                            0.0
                        };
                        if extra != 0.0 {
                            let c = &mut clusters[ci];
                            if let Some(last_g) = c.glyphs.last_mut() {
                                let new_adv = (last_g.x_advance + extra).max(0.0);
                                let applied = new_adv - last_g.x_advance;
                                last_g.x_advance = new_adv;
                                c.advance = (c.advance + applied).max(0.0);
                            }
                        }
                    }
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
                            weight: run.weight,
                            font_size: run.font_size,
                            central_spine_em: run.central_spine_em,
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
        let prev_start = prev.starts_byte().unwrap_or(0);
        let prev_end = prev.ends_byte().unwrap_or(0);
        let cur_start = part.byte_range.start;
        let cur_end = part.byte_range.end;
        prev_end == cur_start
            && (ends_with_sticky(text, prev_start..prev_end)
                || starts_with_sticky(text, cur_start..cur_end)
                || ends_with_line_end_forbidden(text, prev_start..prev_end)
                || starts_with_line_start_forbidden(text, cur_start..cur_end)
                || ends_without_break_ws(text, prev_start..prev_end, &part))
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
    let cur_first = cur_slice.chars().next();
    // Keep consecutive dashes (`——`) or ellipses (`……`) indivisible across columns.
    if matches!(last_ch, '—' | '―' | '–' | '…') && cur_first == Some(last_ch) {
        return true;
    }
    // Do not glue across rotated CJK punctuation boundaries (kinsoku handles bracket binding).
    if crate::segmenter::is_rotated_cjk_punctuation(last_ch)
        || cur_first.is_some_and(crate::segmenter::is_rotated_cjk_punctuation)
    {
        return false;
    }
    // Only glue across run boundary if neither side is upright CJK/Emoji and there is no whitespace split.
    cur_is_rotated
        && !cur_starts_ws
        && !crate::segmenter::is_upright_cjk_or_fullwidth(last_ch)
        && !crate::segmenter::is_emoji_base(last_ch)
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

/// Characters prohibited from appearing at the top (start) of a vertical column (行首禁则).
#[inline]
pub(crate) fn is_line_start_forbidden(c: char) -> bool {
    matches!(
        c,
        '\u{1802}' // ᠂ Mongolian comma
            | '\u{1803}' // ᠃ Mongolian full stop
            | '\u{1804}' // ᠄ Mongolian colon
            | '\u{1805}' // ᠅ Mongolian four dots
            | '，'
            | '。'
            | '、'
            | '；'
            | '：'
            | '？'
            | '！'
            | '》'
            | '〉'
            | '」'
            | '』'
            | '】'
            | '〕'
            | '〗'
            | '〙'
            | '〛'
            | '）'
            | '］'
            | '｝'
            | '\u{201D}' // ”
            | '\u{2019}' // ’
            | ')'
            | ']'
            | ','
            | '.'
            | '?'
            | '!'
    )
}

/// Characters prohibited from being left stranded at the bottom (end) of a vertical column (行尾禁则).
#[inline]
pub(crate) fn is_line_end_forbidden(c: char) -> bool {
    matches!(
        c,
        '《' | '〈'
            | '「'
            | '『'
            | '【'
            | '〔'
            | '〖'
            | '〘'
            | '〚'
            | '（'
            | '［'
            | '｛'
            | '\u{201C}' // “
            | '\u{2018}' // ‘
            | '('
            | '['
    )
}

fn starts_with_line_start_forbidden(text: &str, range: Range<usize>) -> bool {
    text[range]
        .chars()
        .next()
        .is_some_and(is_line_start_forbidden)
}

fn ends_with_line_end_forbidden(text: &str, range: Range<usize>) -> bool {
    text[range]
        .chars()
        .next_back()
        .is_some_and(is_line_end_forbidden)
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
    // Never break immediately after a line-end-forbidden opening bracket/quote.
    if slice.chars().next_back().is_some_and(is_line_end_forbidden) {
        return false;
    }
    if let Some(next) = next_cluster {
        let next_slice = &text[next.cluster_start..next.cluster_end];
        if next_slice.chars().next().is_some_and(is_mongolian_sticky) {
            return false;
        }
        // Never break immediately before a line-start-forbidden punctuation mark.
        if next_slice
            .chars()
            .next()
            .is_some_and(is_line_start_forbidden)
        {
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
        RunOrientation::Upright | RunOrientation::TateChuYoko => Size::new(col_width, col_width),
        RunOrientation::Rotated => {
            let count = slice.chars().count().max(1) as f32;
            Size::new(col_width, count * font_size * 0.55)
        }
    }
}

#[inline]
fn resolve_tab_step(config: &LayoutConfig) -> f32 {
    if config.tab_size > 0.0 && config.tab_size.is_finite() {
        config.tab_size
    } else {
        (config.default_font_size * 4.0).max(1.0)
    }
}

#[inline]
fn column_indent_y(is_paragraph_start: bool, config: &LayoutConfig, max_height: f32) -> f32 {
    let raw = if is_paragraph_start {
        config.first_line_indent.max(0.0)
    } else {
        config.hanging_indent.max(0.0)
    };
    if max_height.is_finite() {
        raw.min(max_height * 0.5)
    } else {
        raw
    }
}

#[inline]
fn next_tab_advance(cur_y: f32, tab_step: f32, min_tab: f32) -> f32 {
    let next_stop = ((cur_y / tab_step).floor() + 1.0) * tab_step;
    (next_stop - cur_y).max(min_tab)
}

fn measure_unit_height_at(
    text: &str,
    unit: &BreakUnit,
    start_y: f32,
    tab_step: f32,
    min_tab: f32,
) -> f32 {
    let mut y = start_y;
    for part in &unit.parts {
        match &part.kind {
            UnitPartKind::Glyphs { clusters, .. } => {
                for c in clusters {
                    if &text[c.cluster_start..c.cluster_end] == "\t" {
                        y += next_tab_advance(y, tab_step, min_tab);
                    } else {
                        y += c.advance;
                    }
                }
            }
            UnitPartKind::Fallback { .. } => {
                if &text[part.byte_range.clone()] == "\t" {
                    y += next_tab_advance(y, tab_step, min_tab);
                } else {
                    y += part.height;
                }
            }
            UnitPartKind::InlineObject { .. } => {
                y += part.height;
            }
        }
    }
    y - start_y
}

#[allow(clippy::too_many_arguments)]
fn place_unit_parts(
    text: &str,
    parts: &[UnitPart],
    tab_step: f32,
    min_tab: f32,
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
        let mut placed_height = part.height;
        let kind = match &part.kind {
            UnitPartKind::Glyphs {
                font_id,
                weight,
                font_size,
                central_spine_em,
                orientation,
                clusters,
            } => {
                let mut gy = run_y;
                let mut pos_glyphs = Vec::new();
                for c in clusters {
                    let is_tab = &text[c.cluster_start..c.cluster_end] == "\t";
                    let tab_adv = if is_tab {
                        next_tab_advance(gy, tab_step, min_tab)
                    } else {
                        0.0
                    };
                    for (gi, g) in c.glyphs.iter().enumerate() {
                        let adv = if is_tab {
                            if gi == 0 { tab_adv } else { 0.0 }
                        } else {
                            g.x_advance
                        };
                        pos_glyphs.push(PositionedGlyph {
                            glyph_id: g.glyph_id,
                            cluster_start: g.cluster_start,
                            cluster_end: g.cluster_end,
                            x: 0.0,
                            y: gy,
                            advance: adv,
                            x_offset: g.x_offset,
                            y_offset: g.y_offset,
                        });
                        gy += adv;
                    }
                }
                placed_height = gy - run_y;
                PositionedRunKind::Glyphs {
                    font_id: *font_id,
                    weight: *weight,
                    font_size: *font_size,
                    central_spine_em: *central_spine_em,
                    orientation: *orientation,
                    glyphs: pos_glyphs,
                }
            }
            UnitPartKind::Fallback {
                fallback_id,
                font_size,
                orientation,
            } => {
                if &text[part.byte_range.clone()] == "\t" {
                    placed_height = next_tab_advance(run_y, tab_step, min_tab);
                }
                PositionedRunKind::Fallback {
                    fallback_id: *fallback_id,
                    font_size: *font_size,
                    orientation: *orientation,
                }
            }
            UnitPartKind::InlineObject { object_id } => PositionedRunKind::InlineObject {
                object_id: *object_id,
            },
        };

        // Merge into the previous PositionedRun if both share the exact same font/style and touch contiguously.
        let merged = if let (
            Some(prev),
            PositionedRunKind::Glyphs {
                font_id,
                weight,
                font_size,
                orientation,
                glyphs,
                ..
            },
        ) = (cur_runs.last_mut(), &kind)
            && prev.span_index == part.span_index
            && prev.byte_range.end == part.byte_range.start
        {
            if let PositionedRunKind::Glyphs {
                font_id: p_font,
                weight: p_weight,
                font_size: p_size,
                orientation: p_ori,
                glyphs: p_glyphs,
                ..
            } = &mut prev.kind
                && p_font == font_id
                && p_weight == weight
                && (*p_size - *font_size).abs() < 1e-4
                && p_ori == orientation
            {
                p_glyphs.extend(glyphs.iter().cloned());
                prev.byte_range.end = part.byte_range.end;
                prev.width = prev.width.max(part.width);
                prev.height += placed_height;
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
                height: placed_height,
                kind,
            });
        }

        *cur_y += placed_height;
    }
}

fn split_unit_to_fit(text: &str, unit: &BreakUnit, max_height: f32) -> (BreakUnit, BreakUnit) {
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
                    weight,
                    font_size,
                    central_spine_em,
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
                    let mut take = take.max(1).min(clusters.len());
                    // Kinsoku on force-break: avoid starting `tail` with a line-start-forbidden
                    // mark or ending `head` with a line-end-forbidden mark.
                    while take < clusters.len()
                        && starts_with_line_start_forbidden(
                            text,
                            clusters[take].cluster_start..clusters[take].cluster_end,
                        )
                    {
                        if take > 1 {
                            take -= 1;
                            break;
                        } else {
                            take += 1;
                        }
                    }
                    if take > 1
                        && take < clusters.len()
                        && ends_with_line_end_forbidden(
                            text,
                            clusters[take - 1].cluster_start..clusters[take - 1].cluster_end,
                        )
                    {
                        take -= 1;
                    }
                    let head_clusters = clusters[..take].to_vec();
                    let head_h: f32 = head_clusters.iter().map(|c| c.advance).sum();
                    let head_start = head_clusters.first().unwrap().cluster_start;
                    let head_end = head_clusters.last().unwrap().cluster_end;
                    head.push_part(UnitPart {
                        byte_range: head_start..head_end,
                        span_index: part.span_index,
                        width: part.width,
                        height: head_h,
                        kind: UnitPartKind::Glyphs {
                            font_id: *font_id,
                            weight: *weight,
                            font_size: *font_size,
                            central_spine_em: *central_spine_em,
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
                                weight: *weight,
                                font_size: *font_size,
                                central_spine_em: *central_spine_em,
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
        } else if head.is_empty()
            || used + part.height <= max_height + 1e-4
            || starts_with_line_start_forbidden(text, part.byte_range.clone())
        {
            used += part.height;
            head.push_part(part.clone());
        } else {
            tail.push_part(part.clone());
            spilling = true;
        }
    }

    (head, tail)
}

fn estimate_ellipsis_height(ellipsis: &str, font_size: f32) -> f32 {
    let char_count = ellipsis.chars().count().max(1) as f32;
    if ellipsis == "\u{1801}" || ellipsis == "…" {
        font_size * 0.9
    } else {
        (char_count * font_size * 0.45).max(font_size * 0.6)
    }
}

fn apply_ellipsis_to_last_line(
    last_line: &mut VerticalLineMetrics,
    ellipsis: &str,
    max_height: f32,
    default_font_size: f32,
) {
    let ell_font_size = last_line
        .runs
        .last()
        .map(|r| match &r.kind {
            PositionedRunKind::Glyphs { font_size, .. }
            | PositionedRunKind::Fallback { font_size, .. }
            | PositionedRunKind::Ellipsis { font_size, .. } => *font_size,
            PositionedRunKind::InlineObject { .. } => default_font_size,
        })
        .unwrap_or(default_font_size);

    let ell_height = estimate_ellipsis_height(ellipsis, ell_font_size);
    let budget = if max_height.is_finite() {
        (max_height - ell_height).max(0.0)
    } else {
        last_line.height
    };

    while last_line.height > budget + 1e-4 {
        let Some(last_run) = last_line.runs.last_mut() else {
            break;
        };
        match &mut last_run.kind {
            PositionedRunKind::Glyphs { glyphs, .. } if glyphs.len() > 1 => {
                // Pop the last cluster of glyphs.
                let drop_c_start = glyphs.last().unwrap().cluster_start;
                let mut popped_adv = 0.0f32;
                while let Some(g) = glyphs.last() {
                    if g.cluster_start != drop_c_start {
                        break;
                    }
                    popped_adv += g.advance;
                    glyphs.pop();
                }
                if glyphs.is_empty() {
                    last_line.height = (last_line.height - last_run.height).max(0.0);
                    last_line.runs.pop();
                } else {
                    last_run.height = (last_run.height - popped_adv).max(0.0);
                    last_run.byte_range.end = glyphs.last().unwrap().cluster_end;
                    last_line.height = (last_line.height - popped_adv).max(0.0);
                }
            }
            _ => {
                let h = last_run.height;
                last_line.runs.pop();
                last_line.height = (last_line.height - h).max(0.0);
            }
        }
    }

    let trimmed_end = last_line
        .runs
        .last()
        .map_or(last_line.byte_range.start, |r| r.byte_range.end);
    last_line.byte_range.end = trimmed_end;
    last_line.range_with_break.end = trimmed_end;

    let ell_y = last_line.height;
    let span_index = last_line.runs.last().map_or(0, |r| r.span_index);
    last_line.runs.push(PositionedRun {
        byte_range: trimmed_end..trimmed_end,
        span_index,
        x: last_line.x,
        y: ell_y,
        width: last_line.width,
        height: ell_height,
        kind: PositionedRunKind::Ellipsis {
            font_size: ell_font_size,
            orientation: RunOrientation::Rotated,
        },
    });
    last_line.height = ell_y + ell_height;
}

fn shift_line_y(line: &mut VerticalLineMetrics, delta: f32) {
    if delta.abs() <= 1e-5 {
        return;
    }
    for run in &mut line.runs {
        run.y += delta;
        if let PositionedRunKind::Glyphs { glyphs, .. } = &mut run.kind {
            for g in glyphs {
                g.y += delta;
            }
        }
    }
}

fn apply_vertical_alignment(
    text: &str,
    lines: &mut [VerticalLineMetrics],
    max_height: f32,
    align: VerticalTextAlign,
    did_exceed_max_lines: bool,
) {
    if !max_height.is_finite() {
        return;
    }
    let line_count = lines.len();
    for (idx, line) in lines.iter_mut().enumerate() {
        if line.runs.is_empty() || line.height >= max_height - 1e-4 {
            continue;
        }
        match align {
            VerticalTextAlign::Start => {}
            VerticalTextAlign::Center => {
                shift_line_y(line, (max_height - line.height) * 0.5);
            }
            VerticalTextAlign::End => {
                shift_line_y(line, max_height - line.height);
            }
            VerticalTextAlign::Justify => {
                let is_last_line = !did_exceed_max_lines && idx + 1 == line_count;
                let ends_with_hard_break = line.range_with_break.end > line.byte_range.end;
                let has_ellipsis = matches!(
                    line.runs.last().map(|r| &r.kind),
                    Some(PositionedRunKind::Ellipsis { .. })
                );
                if is_last_line || ends_with_hard_break || has_ellipsis {
                    continue;
                }
                justify_line(text, line, max_height);
            }
        }
    }
}

/// Identifies internal `U+0020` ASCII space slots (excluding trailing spaces and NEVER
/// touching `U+202F` NNBSP) and distributes `max_height - line.height` evenly among them.
fn justify_line(text: &str, line: &mut VerticalLineMetrics, max_height: f32) {
    // Collect indices of stretchable spaces: (run_idx, Option<glyph_idx>)
    // First, locate the last non-space byte offset in the column so trailing spaces are excluded.
    let line_slice = &text[line.byte_range.clone()];
    let trimmed_len = line_slice.trim_end_matches(' ').len();
    let content_end = line.byte_range.start + trimmed_len;
    if content_end <= line.byte_range.start {
        return;
    }

    let mut gap_count = 0usize;
    for run in &line.runs {
        match &run.kind {
            PositionedRunKind::Glyphs { glyphs, .. } => {
                let mut i = 0;
                while i < glyphs.len() {
                    let c_start = glyphs[i].cluster_start;
                    let c_end = glyphs[i].cluster_end;
                    let mut j = i + 1;
                    while j < glyphs.len()
                        && glyphs[j].cluster_start == c_start
                        && glyphs[j].cluster_end == c_end
                    {
                        j += 1;
                    }
                    if c_end <= content_end && &text[c_start..c_end] == " " {
                        gap_count += 1;
                    }
                    i = j;
                }
            }
            PositionedRunKind::Fallback { .. } => {
                if run.byte_range.end <= content_end && &text[run.byte_range.clone()] == " " {
                    gap_count += 1;
                }
            }
            PositionedRunKind::InlineObject { .. } | PositionedRunKind::Ellipsis { .. } => {}
        }
    }

    if gap_count == 0 {
        return;
    }

    let remaining = max_height - line.height;
    if remaining <= 1e-4 {
        return;
    }
    let extra = remaining / (gap_count as f32);
    let mut shift = 0.0f32;

    for run in &mut line.runs {
        run.y += shift;
        match &mut run.kind {
            PositionedRunKind::Glyphs { glyphs, .. } => {
                let mut run_added = 0.0f32;
                let mut i = 0;
                while i < glyphs.len() {
                    let c_start = glyphs[i].cluster_start;
                    let c_end = glyphs[i].cluster_end;
                    let mut j = i + 1;
                    while j < glyphs.len()
                        && glyphs[j].cluster_start == c_start
                        && glyphs[j].cluster_end == c_end
                    {
                        j += 1;
                    }
                    for g in &mut glyphs[i..j] {
                        g.y += shift;
                    }
                    if c_end <= content_end && &text[c_start..c_end] == " " {
                        glyphs[j - 1].advance += extra;
                        shift += extra;
                        run_added += extra;
                    }
                    i = j;
                }
                run.height += run_added;
            }
            PositionedRunKind::Fallback { .. } => {
                if run.byte_range.end <= content_end && &text[run.byte_range.clone()] == " " {
                    run.height += extra;
                    shift += extra;
                }
            }
            PositionedRunKind::InlineObject { .. } | PositionedRunKind::Ellipsis { .. } => {}
        }
    }

    line.height = max_height;
}

/// Lightweight page boundary descriptor produced by [`paginate_shaped`] / [`paginate_text`].
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct PageSlice {
    pub page_index: usize,
    pub byte_start: usize,
    pub byte_end: usize,
    pub line_count: usize,
    pub width: f32,
    pub height: f32,
}

impl VerticalLineBreaker {
    /// Convenience helper for single-page budget layout (`max_width = page_width`, `max_height = page_height`).
    pub fn layout_page(
        text: &str,
        shaped: &ShapedParagraph,
        external: &ExternalMetrics,
        page_width: f32,
        page_height: f32,
        config: &LayoutConfig,
    ) -> VerticalLayout {
        let mut page_cfg = config.clone();
        page_cfg.max_width = page_width;
        page_cfg.max_height = page_height;
        Self::layout(text, shaped, external, &page_cfg)
    }
}

#[derive(Debug, Clone, Copy)]
struct LightColumn {
    range_with_break_end: usize,
    width: f32,
    height: f32,
    is_hard_break: bool,
}

/// Scans `shaped` into lightweight column metrics without allocating `PositionedRun` or
/// `PositionedGlyph` arrays, invoking `on_column` for each finished column.
/// Returning `false` from `on_column` stops the scan immediately.
fn scan_light_columns<F>(
    text: &str,
    shaped: &ShapedParagraph,
    external: &ExternalMetrics,
    config: &LayoutConfig,
    mut on_column: F,
) where
    F: FnMut(LightColumn) -> bool,
{
    let default_col_width =
        (config.default_font_size * config.default_line_height_factor).max(1.0);
    let max_height = if config.max_height.is_finite() {
        config.max_height.max(1.0)
    } else {
        f32::INFINITY
    };

    if text.is_empty() && shaped.items.is_empty() {
        let _ = on_column(LightColumn {
            range_with_break_end: 0,
            width: default_col_width,
            height: 0.0,
            is_hard_break: false,
        });
        return;
    }

    // Represent each indivisible unit without cloning glyph vectors.
    #[derive(Clone, Copy)]
    enum LightAtom {
        HardBreak {
            end: usize,
        },
        Span {
            byte_start: usize,
            byte_end: usize,
            width: f32,
            height: f32,
            is_rotated: bool,
            is_pure_ascii_ws: bool,
            /// Optional `(item_index, glyph_start_idx, glyph_end_idx)` for cluster force-breaking.
            glyph_slice: Option<(usize, usize, usize)>,
        },
    }

    let mut atoms: Vec<LightAtom> = Vec::with_capacity(shaped.items.len() * 2);

    for (item_idx, item) in shaped.items.iter().enumerate() {
        match item {
            ShapedItem::HardBreak { byte_range, .. } => {
                atoms.push(LightAtom::HardBreak {
                    end: byte_range.end,
                });
            }
            ShapedItem::InlineObject {
                byte_range, object, ..
            } => {
                atoms.push(LightAtom::Span {
                    byte_start: byte_range.start,
                    byte_end: byte_range.end,
                    width: object.width.max(0.0),
                    height: object.height.max(0.0),
                    is_rotated: false,
                    is_pure_ascii_ws: false,
                    glyph_slice: None,
                });
            }
            ShapedItem::Fallback(fb) => {
                let measured = external.get(fb.id).unwrap_or_else(|| {
                    estimate_fallback_size(
                        &text[fb.byte_range.clone()],
                        fb.font_size,
                        fb.line_height_factor,
                        fb.orientation,
                    )
                });
                let slice = &text[fb.byte_range.clone()];
                let pure_ws =
                    !slice.is_empty() && slice.bytes().all(|b| b == b' ' || b == b'\t');
                let mut height = measured.height.max(0.0);
                if pure_ws && config.word_spacing != 0.0 {
                    height = (height + config.word_spacing).max(0.0);
                } else if !pure_ws && config.letter_spacing != 0.0 {
                    let count = match fb.orientation {
                        RunOrientation::Upright | RunOrientation::TateChuYoko => 1.0,
                        RunOrientation::Rotated => slice.chars().count().max(1) as f32,
                    };
                    height = (height + config.letter_spacing * count).max(0.0);
                }
                atoms.push(LightAtom::Span {
                    byte_start: fb.byte_range.start,
                    byte_end: fb.byte_range.end,
                    width: measured.width.max(0.0),
                    height,
                    is_rotated: fb.orientation == RunOrientation::Rotated,
                    is_pure_ascii_ws: pure_ws,
                    glyph_slice: None,
                });
            }
            ShapedItem::Glyphs(run) => {
                let glyphs = &run.glyphs;
                if glyphs.is_empty() {
                    continue;
                }
                let run_width = (run.font_size * run.line_height_factor).max(1.0);
                let is_rotated = run.orientation == RunOrientation::Rotated;

                // Walk clusters in-place and emit indivisible break-unit atoms.
                let mut g_idx = 0usize;
                let mut unit_g_start = 0usize;
                let mut unit_byte_start = glyphs[0].cluster_start;
                let mut unit_height = 0.0f32;

                while g_idx < glyphs.len() {
                    let c_start = glyphs[g_idx].cluster_start;
                    let c_end = glyphs[g_idx].cluster_end;
                    let mut c_adv = 0.0f32;
                    let mut next_g = g_idx;
                    while next_g < glyphs.len()
                        && glyphs[next_g].cluster_start == c_start
                        && glyphs[next_g].cluster_end == c_end
                    {
                        c_adv += glyphs[next_g].x_advance;
                        next_g += 1;
                    }

                    let c_slice = &text[c_start..c_end];
                    let is_ws =
                        !c_slice.is_empty() && c_slice.bytes().all(|b| b == b' ' || b == b'\t');
                    if is_ws && config.word_spacing != 0.0 {
                        c_adv = (c_adv + config.word_spacing).max(0.0);
                    } else if !is_ws
                        && config.letter_spacing != 0.0
                        && !c_slice.chars().any(is_mongolian_char)
                        && !c_slice.chars().any(is_mongolian_sticky)
                        && !glyphs.get(next_g).is_some_and(|ng| ng.unsafe_to_break)
                    {
                        c_adv = (c_adv + config.letter_spacing).max(0.0);
                    }

                    unit_height += c_adv;

                    let can_break = if c_slice.chars().any(is_mongolian_sticky)
                        || c_slice.chars().next_back().is_some_and(is_line_end_forbidden)
                    {
                        false
                    } else if let Some(ng) = glyphs.get(next_g) {
                        let next_slice = &text[ng.cluster_start..ng.cluster_end];
                        if next_slice.chars().next().is_some_and(is_mongolian_sticky)
                            || next_slice
                                .chars()
                                .next()
                                .is_some_and(is_line_start_forbidden)
                            || ng.unsafe_to_break
                        {
                            false
                        } else {
                            c_slice.ends_with(' ') || c_slice.ends_with('\t')
                        }
                    } else {
                        true
                    };

                    g_idx = next_g;
                    if can_break || g_idx == glyphs.len() {
                        atoms.push(LightAtom::Span {
                            byte_start: unit_byte_start,
                            byte_end: c_end,
                            width: run_width,
                            height: unit_height,
                            is_rotated,
                            is_pure_ascii_ws: false,
                            glyph_slice: Some((item_idx, unit_g_start, g_idx)),
                        });
                        if g_idx < glyphs.len() {
                            unit_g_start = g_idx;
                            unit_byte_start = glyphs[g_idx].cluster_start;
                            unit_height = 0.0;
                        }
                    }
                }
            }
        }
    }

    // Group glued atoms (sticky / kinsoku / rotated cross-run without whitespace) into light units.
    #[derive(Clone, Copy)]
    enum LightToken {
        HardBreak {
            end: usize,
        },
        Unit {
            atom_start: usize,
            atom_end: usize,
            byte_start: usize,
            byte_end: usize,
            width: f32,
            height: f32,
        },
    }

    let mut tokens: Vec<LightToken> = Vec::with_capacity(atoms.len());
    for (idx, atom) in atoms.iter().enumerate() {
        match *atom {
            LightAtom::HardBreak { end } => tokens.push(LightToken::HardBreak { end }),
            LightAtom::Span {
                byte_start,
                byte_end,
                width,
                height,
                is_rotated,
                is_pure_ascii_ws,
                ..
            } => {
                if is_pure_ascii_ws {
                    if let Some(LightToken::Unit {
                        atom_end,
                        byte_end: prev_end,
                        width: prev_w,
                        height: prev_h,
                        ..
                    }) = tokens.last_mut()
                    {
                        *atom_end = idx + 1;
                        *prev_end = byte_end;
                        *prev_w = (*prev_w).max(width);
                        *prev_h += height;
                        continue;
                    }
                } else if let Some(LightToken::Unit {
                    atom_end,
                    byte_start: prev_start,
                    byte_end: prev_end,
                    width: prev_w,
                    height: prev_h,
                    ..
                }) = tokens.last_mut()
                    && *prev_end == byte_start
                {
                    let prev_range = *prev_start..*prev_end;
                    let cur_range = byte_start..byte_end;
                    let prev_last = text[prev_range.clone()].chars().next_back();
                    let cur_first = text[cur_range.clone()].chars().next();
                    let cur_starts_ws =
                        text[cur_range.clone()].starts_with(' ') || text[cur_range.clone()].starts_with('\t');
                    let dash_or_ellipsis_pair = prev_last.is_some_and(|ch| {
                        matches!(ch, '—' | '―' | '–' | '…') && cur_first == Some(ch)
                    });
                    let rotated_glue = dash_or_ellipsis_pair
                        || (is_rotated
                            && !cur_starts_ws
                            && !cur_first.is_some_and(crate::segmenter::is_rotated_cjk_punctuation)
                            && prev_last.is_some_and(|ch| {
                                ch != ' '
                                    && ch != '\t'
                                    && !is_mongolian_sticky(ch)
                                    && !crate::segmenter::is_rotated_cjk_punctuation(ch)
                                    && !crate::segmenter::is_upright_cjk_or_fullwidth(ch)
                                    && !crate::segmenter::is_emoji_base(ch)
                            }));
                    if ends_with_sticky(text, prev_range.clone())
                        || starts_with_sticky(text, cur_range.clone())
                        || ends_with_line_end_forbidden(text, prev_range)
                        || starts_with_line_start_forbidden(text, cur_range)
                        || rotated_glue
                    {
                        *atom_end = idx + 1;
                        *prev_end = byte_end;
                        *prev_w = (*prev_w).max(width);
                        *prev_h += height;
                        continue;
                    }
                }
                tokens.push(LightToken::Unit {
                    atom_start: idx,
                    atom_end: idx + 1,
                    byte_start,
                    byte_end,
                    width,
                    height,
                });
            }
        }
    }

    let tab_step = resolve_tab_step(config);
    let min_tab = (config.default_font_size * 0.5).max(1.0);
    let mut is_paragraph_start = true;
    let mut cur_y = column_indent_y(is_paragraph_start, config, max_height);
    let mut cur_w = 0.0f32;
    let mut cur_has_content = false;
    let mut cur_end = 0usize;
    let mut emitted_any = false;
    let mut stopped = false;

    for token in &tokens {
        match *token {
            LightToken::HardBreak { end } => {
                let col = LightColumn {
                    range_with_break_end: end.max(cur_end),
                    width: if cur_has_content {
                        cur_w.max(1.0)
                    } else {
                        default_col_width
                    },
                    height: cur_y,
                    is_hard_break: true,
                };
                emitted_any = true;
                is_paragraph_start = true;
                cur_y = column_indent_y(is_paragraph_start, config, max_height);
                cur_w = 0.0;
                cur_has_content = false;
                cur_end = col.range_with_break_end;
                if !on_column(col) {
                    stopped = true;
                    break;
                }
            }
            LightToken::Unit {
                atom_start,
                atom_end,
                byte_start,
                byte_end,
                width,
                height,
            } => {
                let token_h = if text[byte_start..byte_end].contains('\t') {
                    let mut sim_y = cur_y;
                    for atom in &atoms[atom_start..atom_end] {
                        if let LightAtom::Span {
                            byte_start: a_s,
                            byte_end: a_e,
                            height: a_h,
                            ..
                        } = *atom
                        {
                            if &text[a_s..a_e] == "\t" {
                                sim_y += next_tab_advance(sim_y, tab_step, min_tab);
                            } else {
                                sim_y += a_h;
                            }
                        }
                    }
                    sim_y - cur_y
                } else {
                    height
                };
                if cur_has_content && cur_y + token_h > max_height + 1e-4 {
                    let col = LightColumn {
                        range_with_break_end: cur_end,
                        width: cur_w.max(1.0),
                        height: cur_y,
                        is_hard_break: false,
                    };
                    emitted_any = true;
                    is_paragraph_start = false;
                    cur_y = column_indent_y(is_paragraph_start, config, max_height);
                    cur_w = 0.0;
                    cur_has_content = false;
                    if !on_column(col) {
                        stopped = true;
                        break;
                    }
                }

                if !cur_has_content && cur_y + token_h > max_height + 1e-4 {
                    // Force-break overly tall unit along cluster / atom boundaries.
                    let mut u_y = cur_y;
                    let mut u_w = 0.0f32;
                    let mut u_has = false;
                    let mut u_end = cur_end;

                    for atom in &atoms[atom_start..atom_end] {
                        let LightAtom::Span {
                            byte_end: a_end,
                            width: a_w,
                            height: a_h,
                            glyph_slice,
                            ..
                        } = *atom
                        else {
                            continue;
                        };
                        if let Some((item_idx, gs, ge)) = glyph_slice
                            && a_h > max_height + 1e-4
                            && let ShapedItem::Glyphs(run) = &shaped.items[item_idx]
                        {
                            let mut gi = gs;
                            while gi < ge {
                                let c_start = run.glyphs[gi].cluster_start;
                                let c_end = run.glyphs[gi].cluster_end;
                                let mut c_adv = 0.0f32;
                                while gi < ge
                                    && run.glyphs[gi].cluster_start == c_start
                                    && run.glyphs[gi].cluster_end == c_end
                                {
                                    c_adv += run.glyphs[gi].x_advance;
                                    gi += 1;
                                }
                                if u_has && u_y + c_adv > max_height + 1e-4 {
                                    let col = LightColumn {
                                        range_with_break_end: u_end,
                                        width: u_w.max(1.0),
                                        height: u_y,
                                        is_hard_break: false,
                                    };
                                    emitted_any = true;
                                    u_y = 0.0;
                                    u_w = 0.0;
                                    u_has = false;
                                    if !on_column(col) {
                                        stopped = true;
                                        break;
                                    }
                                }
                                u_y += c_adv;
                                u_w = u_w.max(a_w);
                                u_has = true;
                                u_end = c_end;
                            }
                            if stopped {
                                break;
                            }
                        } else {
                            if u_has && u_y + a_h > max_height + 1e-4 {
                                let col = LightColumn {
                                    range_with_break_end: u_end,
                                    width: u_w.max(1.0),
                                    height: u_y,
                                    is_hard_break: false,
                                };
                                emitted_any = true;
                                u_y = 0.0;
                                u_w = 0.0;
                                u_has = false;
                                if !on_column(col) {
                                    stopped = true;
                                    break;
                                }
                            }
                            u_y += a_h;
                            u_w = u_w.max(a_w);
                            u_has = true;
                            u_end = a_end;
                        }
                    }
                    if stopped {
                        break;
                    }
                    cur_y = u_y;
                    cur_w = u_w;
                    cur_has_content = u_has;
                    cur_end = u_end;
                } else {
                    cur_y += token_h;
                    cur_w = cur_w.max(width);
                    cur_has_content = true;
                    cur_end = byte_end;
                }
            }
        }
    }

    if !stopped
        && (cur_has_content
            || !emitted_any
            || matches!(tokens.last(), Some(LightToken::HardBreak { .. })))
    {
        let _ = on_column(LightColumn {
            range_with_break_end: text.len(),
            width: if cur_has_content {
                cur_w.max(1.0)
            } else {
                default_col_width
            },
            height: cur_y,
            is_hard_break: false,
        });
    }
}

/// Lightweight pure size measurement without materializing `PositionedRun` / `PositionedGlyph`.
pub fn measure_size(
    text: &str,
    shaped: &ShapedParagraph,
    external: &ExternalMetrics,
    config: &LayoutConfig,
) -> Size {
    let max_width = if config.max_width.is_finite() {
        config.max_width.max(1.0)
    } else {
        f32::INFINITY
    };
    let max_lines = config.max_lines.map(|m| m.max(1));
    let col_spacing = config.column_spacing.max(0.0);
    let para_spacing = config.paragraph_spacing.max(0.0);

    let mut cur_x = 0.0f32;
    let mut total_width = 0.0f32;
    let mut total_height = 0.0f32;
    let mut line_count = 0usize;

    scan_light_columns(text, shaped, external, config, |col| {
        if max_lines.is_some_and(|ml| line_count >= ml) {
            return false;
        }
        if line_count > 0 && cur_x + col.width > max_width + 1e-4 {
            return false;
        }
        total_width = cur_x + col.width;
        total_height = total_height.max(col.height);
        line_count += 1;
        cur_x += col.width + col_spacing + if col.is_hard_break { para_spacing } else { 0.0 };
        !(max_lines.is_some_and(|ml| line_count >= ml) || cur_x >= max_width + 1e-4)
    });

    Size::new(total_width, total_height)
}

/// Paginates an already-shaped paragraph into contiguous, non-overlapping [`PageSlice`]s
/// bounded by `page_width` and `page_height` without allocating positioned glyph arrays.
pub fn paginate_shaped(
    text: &str,
    shaped: &ShapedParagraph,
    external: &ExternalMetrics,
    page_width: f32,
    page_height: f32,
    config: &LayoutConfig,
) -> Vec<PageSlice> {
    let max_w = if page_width.is_finite() {
        page_width.max(1.0)
    } else {
        f32::INFINITY
    };
    let col_spacing = config.column_spacing.max(0.0);
    let para_spacing = config.paragraph_spacing.max(0.0);

    let mut scan_cfg = config.clone();
    scan_cfg.max_height = page_height;
    scan_cfg.max_width = f32::INFINITY;
    scan_cfg.max_lines = None;

    let mut pages: Vec<PageSlice> = Vec::new();
    let mut page_start = 0usize;
    let mut page_end = 0usize;
    let mut page_lines = 0usize;
    let mut page_cur_x = 0.0f32;
    let mut page_w = 0.0f32;
    let mut page_h = 0.0f32;

    scan_light_columns(text, shaped, external, &scan_cfg, |col| {
        if page_lines > 0 && page_cur_x + col.width > max_w + 1e-4 {
            pages.push(PageSlice {
                page_index: pages.len(),
                byte_start: page_start,
                byte_end: page_end,
                line_count: page_lines,
                width: page_w,
                height: page_h,
            });
            page_start = page_end;
            page_lines = 0;
            page_cur_x = 0.0;
            page_h = 0.0;
        }

        page_w = page_cur_x + col.width;
        page_h = page_h.max(col.height);
        page_lines += 1;
        page_end = col.range_with_break_end;
        page_cur_x +=
            col.width + col_spacing + if col.is_hard_break { para_spacing } else { 0.0 };
        true
    });

    if page_lines > 0 || pages.is_empty() {
        pages.push(PageSlice {
            page_index: pages.len(),
            byte_start: page_start,
            byte_end: text.len(),
            line_count: page_lines,
            width: page_w,
            height: page_h,
        });
    } else if let Some(last) = pages.last_mut() {
        last.byte_end = text.len();
    }

    pages
}

/// Convenience helper: segments, shapes (with paragraph cache), and paginates plain text
/// into contiguous [`PageSlice`]s.
pub fn paginate_text(
    text: &str,
    page_width: f32,
    page_height: f32,
    config: &LayoutConfig,
    registry: &crate::font_registry::FontRegistry,
    external: &ExternalMetrics,
) -> Vec<PageSlice> {
    let (spans, runs) = crate::segmenter::segment_plain_text(text, config.default_font_size);
    let mut cache = crate::shaper::ParagraphShapeCache::new(1024);
    let (shaped, _) = crate::shaper::shape_runs_cached(text, &spans, &runs, registry, &mut cache);
    paginate_shaped(text, &shaped, external, page_width, page_height, config)
}
