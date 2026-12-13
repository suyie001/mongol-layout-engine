use std::ops::Range;

use crate::line_breaker::{PositionedRunKind, Rect, VerticalLineMetrics};
use crate::segmenter::{RunOrientation, is_mongolian_char, is_mongolian_sticky};

/// Caret affinity when a byte offset falls on a column wrap boundary.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Affinity {
    Upstream,
    Downstream,
}

/// Result of hit-testing a local `(x, y)` coordinate against a [`VerticalLayout`].
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct HitTestResult {
    pub byte_offset: usize,
    pub line_index: usize,
    pub affinity: Affinity,
}

/// Complete TB-LR vertical paragraph layout supporting hit-testing, caret placement,
/// cross-column selection rectangles, and Mongolian NNBSP-preserving word selection.
#[derive(Debug, Clone, PartialEq)]
pub struct VerticalLayout {
    text: String,
    pub lines: Vec<VerticalLineMetrics>,
    pub width: f32,
    pub height: f32,
    pub caret_thickness: f32,
    default_font_size: f32,
    /// `true` when layout stopped early due to `max_lines` or `max_width`.
    pub did_exceed_max_lines: bool,
    /// Exclusive UTF-8 byte end actually consumed by this layout (for pagination cursors).
    pub consumed_byte_end: usize,
}

impl VerticalLayout {
    pub fn new(
        text: String,
        lines: Vec<VerticalLineMetrics>,
        width: f32,
        height: f32,
        caret_thickness: f32,
        default_font_size: f32,
    ) -> Self {
        let consumed_byte_end = text.len();
        Self {
            text,
            lines,
            width,
            height,
            caret_thickness,
            default_font_size,
            did_exceed_max_lines: false,
            consumed_byte_end,
        }
    }

    pub fn with_overflow(mut self, did_exceed_max_lines: bool, consumed_byte_end: usize) -> Self {
        self.did_exceed_max_lines = did_exceed_max_lines;
        self.consumed_byte_end = consumed_byte_end;
        self
    }

    pub fn text(&self) -> &str {
        &self.text
    }

    fn clamp_char_boundary(&self, offset: usize) -> usize {
        let mut idx = offset.min(self.text.len());
        while idx > 0 && !self.text.is_char_boundary(idx) {
            idx -= 1;
        }
        idx
    }

    /// Maps a local `(x, y)` coordinate inside the vertical paragraph to the closest
    /// UTF-8 byte offset and column index.
    pub fn hit_test(&self, x: f32, y: f32) -> HitTestResult {
        if self.lines.is_empty() {
            return HitTestResult {
                byte_offset: 0,
                line_index: 0,
                affinity: Affinity::Downstream,
            };
        }

        let line = self
            .lines
            .iter()
            .min_by(|a, b| {
                let da = interval_distance(x, a.x, a.right());
                let db = interval_distance(x, b.x, b.right());
                da.total_cmp(&db)
                    .then_with(|| (x - a.center_baseline_x).abs().total_cmp(&(x - b.center_baseline_x).abs()))
            })
            .expect("lines non-empty");

        let line_top = line.runs.first().map_or(0.0, |r| r.y);
        let line_bottom = line.runs.last().map_or(line.height, |r| r.y + r.height);

        if line.runs.is_empty() || y <= line_top {
            return HitTestResult {
                byte_offset: line.byte_range.start,
                line_index: line.line_index,
                affinity: Affinity::Downstream,
            };
        }

        if y >= line_bottom {
            return HitTestResult {
                byte_offset: line.byte_range.end,
                line_index: line.line_index,
                affinity: Affinity::Upstream,
            };
        }

        for run in &line.runs {
            let run_bottom = run.y + run.height;
            if y > run_bottom && run != line.runs.last().unwrap() {
                continue;
            }
            match &run.kind {
                PositionedRunKind::Glyphs { glyphs, .. } => {
                    let mut idx = 0;
                    while idx < glyphs.len() {
                        let c_start = glyphs[idx].cluster_start;
                        let c_end = glyphs[idx].cluster_end;
                        let c_top = glyphs[idx].y;
                        let mut c_adv = glyphs[idx].advance;
                        let mut next = idx + 1;
                        while next < glyphs.len()
                            && glyphs[next].cluster_start == c_start
                            && glyphs[next].cluster_end == c_end
                        {
                            c_adv += glyphs[next].advance;
                            next += 1;
                        }

                        if y <= c_top + c_adv || next == glyphs.len() {
                            let mid = c_top + c_adv * 0.5;
                            let (byte_offset, affinity) = if y < mid {
                                (c_start, Affinity::Downstream)
                            } else {
                                (c_end, Affinity::Upstream)
                            };
                            return HitTestResult {
                                byte_offset,
                                line_index: line.line_index,
                                affinity,
                            };
                        }
                        idx = next;
                    }
                }
                PositionedRunKind::Fallback { orientation, .. } => {
                    if *orientation == RunOrientation::Upright {
                        let mid = run.y + run.height * 0.5;
                        let (byte_offset, affinity) = if y < mid {
                            (run.byte_range.start, Affinity::Downstream)
                        } else {
                            (run.byte_range.end, Affinity::Upstream)
                        };
                        return HitTestResult {
                            byte_offset,
                            line_index: line.line_index,
                            affinity,
                        };
                    }
                    let slice = &self.text[run.byte_range.clone()];
                    let char_count = slice.chars().count().max(1);
                    if char_count == 1 || run.height <= 0.0 {
                        let mid = run.y + run.height * 0.5;
                        let (byte_offset, affinity) = if y < mid {
                            (run.byte_range.start, Affinity::Downstream)
                        } else {
                            (run.byte_range.end, Affinity::Upstream)
                        };
                        return HitTestResult {
                            byte_offset,
                            line_index: line.line_index,
                            affinity,
                        };
                    }
                    let step = run.height / (char_count as f32);
                    let rel = ((y - run.y).max(0.0) / step).round() as usize;
                    let target_char = rel.min(char_count);
                    let byte_offset = if target_char >= char_count {
                        run.byte_range.end
                    } else {
                        run.byte_range.start
                            + slice
                                .char_indices()
                                .nth(target_char)
                                .map_or(slice.len(), |(off, _)| off)
                    };
                    let affinity = if target_char >= char_count {
                        Affinity::Upstream
                    } else {
                        Affinity::Downstream
                    };
                    return HitTestResult {
                        byte_offset,
                        line_index: line.line_index,
                        affinity,
                    };
                }
                PositionedRunKind::InlineObject { .. } => {
                    let mid = run.y + run.height * 0.5;
                    let (byte_offset, affinity) = if y < mid {
                        (run.byte_range.start, Affinity::Downstream)
                    } else {
                        (run.byte_range.end, Affinity::Upstream)
                    };
                    return HitTestResult {
                        byte_offset,
                        line_index: line.line_index,
                        affinity,
                    };
                }
                PositionedRunKind::Ellipsis { .. } => {
                    return HitTestResult {
                        byte_offset: line.byte_range.end,
                        line_index: line.line_index,
                        affinity: Affinity::Upstream,
                    };
                }
            }
        }

        HitTestResult {
            byte_offset: line.byte_range.end,
            line_index: line.line_index,
            affinity: Affinity::Upstream,
        }
    }

    /// Computes the horizontal short-bar caret rectangle for a UTF-8 `byte_offset`.
    pub fn caret_rect(&self, byte_offset: usize) -> Rect {
        if self.lines.is_empty() {
            let w = (self.default_font_size * 1.2).max(1.0);
            return Rect::new(0.0, 0.0, w, self.caret_thickness);
        }

        let offset = self.clamp_char_boundary(byte_offset);
        let line = self.line_for_caret(offset);
        let y = y_for_offset_on_line(&self.text, line, offset);
        Rect::new(line.x, y, line.width, self.caret_thickness)
    }

    /// Computes one non-overlapping vertical selection rectangle per column covered by `start..end`.
    pub fn selection_boxes(&self, start: usize, end: usize) -> Vec<Rect> {
        let lo = self.clamp_char_boundary(start.min(end));
        let hi = self.clamp_char_boundary(start.max(end));
        if lo == hi {
            return Vec::new();
        }

        let mut boxes = Vec::new();
        for line in &self.lines {
            if !line.byte_range.is_empty()
                && lo < line.byte_range.end
                && hi > line.byte_range.start
            {
                let sel_start = lo.max(line.byte_range.start);
                let sel_end = hi.min(line.byte_range.end);
                let top_y = y_for_offset_on_line(&self.text, line, sel_start);
                let bot_y = y_for_offset_on_line(&self.text, line, sel_end);
                boxes.push(Rect::new(
                    line.x,
                    top_y,
                    line.width,
                    (bot_y - top_y).max(1.0),
                ));
            } else if line.byte_range.is_empty()
                && line.range_with_break.end > line.range_with_break.start
                && lo <= line.range_with_break.start
                && hi >= line.range_with_break.end
            {
                boxes.push(Rect::new(
                    line.x,
                    0.0,
                    line.width,
                    (self.default_font_size * 0.6).max(4.0),
                ));
            }
        }
        boxes
    }

    /// Returns the word byte range around `byte_offset` for double-click selection.
    ///
    /// Keeps Mongolian stem + `U+202F` + case suffix (`ᠮᠣᠩᠭᠣᠯ\u{202F}ᠤᠨ`), `U+180E`, `FVS1..=FVS4`,
    /// and `U+180A` unified inside a single word.
    pub fn word_boundary_at(&self, byte_offset: usize) -> Range<usize> {
        if self.text.is_empty() {
            return 0..0;
        }
        let mut offset = self.clamp_char_boundary(byte_offset);
        if offset == self.text.len() && offset > 0 {
            offset = prev_char_start(&self.text, offset);
        }

        let Some(cur) = self.text[offset..].chars().next() else {
            return offset..offset;
        };

        let anchor = if is_word_char(cur) {
            offset
        } else if offset > 0 {
            let prev = prev_char_start(&self.text, offset);
            if self.text[prev..]
                .chars()
                .next()
                .is_some_and(is_word_char)
            {
                prev
            } else {
                return offset..(offset + cur.len_utf8());
            }
        } else {
            return offset..(offset + cur.len_utf8());
        };

        let mut start = anchor;
        while start > 0 {
            let prev = prev_char_start(&self.text, start);
            if self.text[prev..]
                .chars()
                .next()
                .is_some_and(is_word_char)
            {
                start = prev;
            } else {
                break;
            }
        }

        let mut end = anchor;
        while end < self.text.len() {
            let Some(ch) = self.text[end..].chars().next() else {
                break;
            };
            if is_word_char(ch) {
                end += ch.len_utf8();
            } else {
                break;
            }
        }

        start..end
    }

    fn line_for_caret(&self, offset: usize) -> &VerticalLineMetrics {
        // 1. Offset strictly inside a line's rendered byte range
        if let Some(line) = self
            .lines
            .iter()
            .find(|l| offset >= l.byte_range.start && offset < l.byte_range.end)
        {
            return line;
        }
        // 2. Offset right at the end of a hard-broken line (including empty line before \n)
        if let Some(line) = self.lines.iter().find(|l| {
            l.range_with_break.end > l.byte_range.end && offset == l.byte_range.end
        }) {
            return line;
        }
        // 3. Offset matching an empty column (e.g., final empty column after trailing \n)
        if let Some(line) = self
            .lines
            .iter()
            .find(|l| l.byte_range.start == offset && l.byte_range.end == offset)
        {
            return line;
        }
        // 4. Offset matching soft-wrap column end or final line end
        if let Some(line) = self.lines.iter().find(|l| offset <= l.byte_range.end) {
            return line;
        }
        self.lines.last().expect("lines non-empty")
    }
}

#[inline]
fn interval_distance(val: f32, lo: f32, hi: f32) -> f32 {
    if val < lo {
        lo - val
    } else if val > hi {
        val - hi
    } else {
        0.0
    }
}

#[inline]
fn prev_char_start(text: &str, mut idx: usize) -> usize {
    if idx == 0 {
        return 0;
    }
    idx -= 1;
    while idx > 0 && !text.is_char_boundary(idx) {
        idx -= 1;
    }
    idx
}

#[inline]
fn is_word_char(c: char) -> bool {
    is_mongolian_char(c)
        || is_mongolian_sticky(c)
        || c.is_alphanumeric()
        || c == '_'
        || c == '\u{200C}'
        || c == '\u{200D}'
}

fn y_for_offset_on_line(text: &str, line: &VerticalLineMetrics, offset: usize) -> f32 {
    if line.runs.is_empty() {
        return 0.0;
    }
    let line_top = line.runs.first().map_or(0.0, |r| r.y);
    let line_bottom = line
        .runs
        .iter()
        .rev()
        .find(|r| !matches!(r.kind, PositionedRunKind::Ellipsis { .. }))
        .map_or(line.height, |r| r.y + r.height);
    if offset <= line.byte_range.start {
        return line_top;
    }
    if offset >= line.byte_range.end {
        return line_bottom;
    }

    for run in &line.runs {
        if matches!(run.kind, PositionedRunKind::Ellipsis { .. }) {
            continue;
        }
        if offset <= run.byte_range.start {
            return run.y;
        }
        if offset >= run.byte_range.end {
            continue;
        }

        match &run.kind {
            PositionedRunKind::Glyphs { glyphs, .. } => {
                let mut idx = 0;
                while idx < glyphs.len() {
                    let c_start = glyphs[idx].cluster_start;
                    let c_end = glyphs[idx].cluster_end;
                    let c_top = glyphs[idx].y;
                    let mut c_adv = glyphs[idx].advance;
                    let mut next = idx + 1;
                    while next < glyphs.len()
                        && glyphs[next].cluster_start == c_start
                        && glyphs[next].cluster_end == c_end
                    {
                        c_adv += glyphs[next].advance;
                        next += 1;
                    }

                    if offset <= c_start {
                        return c_top;
                    }
                    if offset < c_end {
                        let span_len = (c_end - c_start).max(1) as f32;
                        let frac = ((offset - c_start) as f32) / span_len;
                        return c_top + c_adv * frac;
                    }
                    if offset == c_end {
                        return c_top + c_adv;
                    }
                    idx = next;
                }
                return run.y + run.height;
            }
            PositionedRunKind::Fallback { orientation, .. } => {
                if *orientation == RunOrientation::Upright {
                    let mid_byte = run.byte_range.start + run.byte_range.len() / 2;
                    return if offset <= mid_byte {
                        run.y
                    } else {
                        run.y + run.height
                    };
                }
                let slice = &text[run.byte_range.clone()];
                let total_chars = slice.chars().count().max(1);
                let rel_bytes = offset - run.byte_range.start;
                let char_pos = slice[..rel_bytes.min(slice.len())].chars().count();
                let frac = (char_pos as f32) / (total_chars as f32);
                return run.y + run.height * frac;
            }
            PositionedRunKind::InlineObject { .. } | PositionedRunKind::Ellipsis { .. } => {
                return run.y;
            }
        }
    }

    line_bottom
}
