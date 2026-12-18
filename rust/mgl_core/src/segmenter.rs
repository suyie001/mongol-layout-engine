use std::ops::Range;

use crate::encoding::{
    MglEncoding, MglEncodingMode, is_menksoft_char, is_menksoft_sticky, is_z52_char,
};

/// Orientation of a run within a TB-LR vertical column.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum RunOrientation {
    /// Rotated 90° clockwise relative to horizontal baseline (Mongolian, Latin, half-width).
    Rotated,
    /// Upright unrotated glyph cluster (CJK ideographs, Kana, Hangul, fullwidth, Emoji).
    Upright,
    /// Tate-chu-yoko (纵中横): short horizontal upright run (e.g. 1–2 digit dates/numbers)
    /// centered horizontally within a single vertical column.
    TateChuYoko,
}

/// An OpenType feature tag and integer value (e.g. `ss01 = 1`, `liga = 0`).
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub struct OpenTypeFeature {
    pub tag: [u8; 4],
    pub value: u32,
}

impl OpenTypeFeature {
    pub const fn new(tag: [u8; 4], value: u32) -> Self {
        Self { tag, value }
    }
}

/// Primary script classification for runs shaped by `harfrust`.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum ScriptKind {
    Mongolian,
    Latin,
}

/// Caller-supplied inline widget/object placeholder dimensions in logical pixels.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct InlineObject {
    pub id: u32,
    pub width: f32,
    pub height: f32,
}

/// Styled input span over a UTF-8 byte range in the source text.
#[derive(Debug, Clone, PartialEq)]
pub struct TextSpanInput {
    pub byte_range: Range<usize>,
    pub font_family: Option<String>,
    pub font_id: Option<u32>,
    pub weight: u16,
    pub italic: bool,
    pub font_size: f32,
    pub line_height_factor: f32,
    pub inline_object: Option<InlineObject>,
    /// Optional OpenType/BCP-47 language tag (`"MNG"`, `"TOD"`, `"MCH"`, `"SIB"`, `"mn"`, `"xwo"`, `"mnc"`, `"sjo"`).
    pub language: Option<String>,
    /// Optional OpenType feature overrides (e.g. `ss01=1`, `calt=0`).
    pub features: Vec<OpenTypeFeature>,
    /// When `true`, renders this span horizontally upright inside a single column (纵中横).
    pub tate_chu_yoko: bool,
    /// Character encoding of this span (`Unicode`, `Menksoft`, or `Z52`).
    pub encoding: MglEncoding,
    /// Rendering strategy for legacy encodings (`TranscodeToUnicode` or `DirectRender`).
    pub encoding_mode: MglEncodingMode,
}

impl TextSpanInput {
    /// Creates a plain-text span using the default registered font at `font_size`.
    pub fn plain(byte_range: Range<usize>, font_size: f32) -> Self {
        Self {
            byte_range,
            font_family: None,
            font_id: None,
            weight: 400,
            italic: false,
            font_size,
            line_height_factor: 1.2,
            inline_object: None,
            language: None,
            features: Vec::new(),
            tate_chu_yoko: false,
            encoding: MglEncoding::Unicode,
            encoding_mode: MglEncodingMode::TranscodeToUnicode,
        }
    }
}

/// Kind of segmented run produced by [`segment`].
#[derive(Debug, Clone, Copy, PartialEq)]
pub enum TextRunKind {
    Shaped(ScriptKind),
    UprightFallback,
    /// Rotated 90° clockwise system-fallback cluster (e.g. CJK paired brackets `《》` `（）`,
    /// dashes `——`, ellipses `……`) so vertical glyphs wrap/connect along the vertical axis
    /// with zero missing-glyph risk.
    RotatedFallback,
    /// Indivisible horizontal upright Tate-chu-yoko run (e.g. 2-digit numbers `"12"`).
    TateChuYokoFallback,
    HardBreak,
    InlineObject(InlineObject),
}

/// A contiguous run of text sharing style, orientation, and shaping strategy.
#[derive(Debug, Clone, PartialEq)]
pub struct TextRun {
    pub byte_range: Range<usize>,
    pub span_index: usize,
    pub orientation: RunOrientation,
    pub kind: TextRunKind,
}

/// Returns `true` for Mongolian script codepoints (`U+1800..=U+18AF`, `U+11660..=U+1167F`).
#[inline]
pub fn is_mongolian_char(c: char) -> bool {
    ('\u{1800}'..='\u{18AF}').contains(&c) || ('\u{11660}'..='\u{1167F}').contains(&c)
}

/// Returns `true` for Mongolian joining/binding control characters that must never
/// trigger a run split or line break (`NNBSP`, `MVS`, `FVS1..=FVS4`, `Nirugu`).
#[inline]
pub fn is_mongolian_sticky(c: char) -> bool {
    matches!(
        c,
        '\u{202F}' | '\u{180E}' | '\u{180B}'..='\u{180D}' | '\u{180F}' | '\u{180A}'
    )
}

/// Returns `true` for CJK/fullwidth paired brackets, book-title marks, dashes, and ellipses
/// that should rotate 90° clockwise in vertical TB-LR layout (`《` -> `︽`, `（` -> `︵`,
/// `—` -> `︱`, `…` -> `︙`) without mutating source bytes or risking missing `U+FE3x` glyphs.
#[inline]
pub fn is_rotated_cjk_punctuation(c: char) -> bool {
    matches!(
        c,
        '《' | '》' // U+300A, U+300B
            | '〈' | '〉' // U+3008, U+3009
            | '「' | '」' // U+300C, U+300D
            | '『' | '』' // U+300E, U+300F
            | '【' | '】' // U+3010, U+3011
            | '〔' | '〕' // U+3014, U+3015
            | '〖' | '〗' // U+3016, U+3017
            | '〘' | '〙' // U+3018, U+3019
            | '〚' | '〛' // U+301A, U+301B
            | '（' | '）' // U+FF08, U+FF09
            | '［' | '］' // U+FF3B, U+FF3D
            | '｛' | '｝' // U+FF5B, U+FF5D
            | '～' | '〜' // U+FF5E, U+301C
            | '—' | '―' | '–' // U+2014, U+2015, U+2013
            | '…' // U+2026
    )
}

/// Returns `true` for upright CJK ideographs, Kana, Hangul, CJK punctuation, and fullwidth forms.
#[inline]
pub fn is_upright_cjk_or_fullwidth(c: char) -> bool {
    matches!(c as u32,
        0x2E80..=0x303F   // CJK Radicals, Kangxi, Symbols & Punctuation
        | 0x3040..=0x30FF // Hiragana & Katakana
        | 0x3100..=0x31BF // Bopomofo & Kanbun
        | 0x31C0..=0x31EF // CJK Strokes
        | 0x3200..=0x33FF // Enclosed CJK & Compatibility
        | 0x3400..=0x4DBF // CJK Extension A
        | 0x4E00..=0x9FFF // CJK Unified Ideographs
        | 0xAC00..=0xD7AF // Hangul Syllables
        | 0xF900..=0xFAFF // CJK Compatibility Ideographs
        | 0xFE30..=0xFE4F // CJK Compatibility Forms
        | 0xFF00..=0xFFEF // Halfwidth and Fullwidth Forms
        | 0x20000..=0x323AF // CJK Extensions B..G (includes 𠮷, 𰻞)
    )
}

/// Returns `true` for base Emoji / Pictograph codepoints intended to render upright.
#[inline]
pub fn is_emoji_base(c: char) -> bool {
    matches!(c as u32,
        0x203C | 0x2049 | 0x2122 | 0x2139
        | 0x2194..=0x21AA
        | 0x231A..=0x23FF
        | 0x24C2
        | 0x25AA..=0x25FE
        | 0x2600..=0x27BF
        | 0x2934..=0x2935
        | 0x2B05..=0x2B55
        | 0x3030 | 0x303D | 0x3297 | 0x3299
        | 0x1F000..=0x1FAFF
    )
}

#[inline]
fn is_regional_indicator(c: char) -> bool {
    ('\u{1F1E6}'..='\u{1F1FF}').contains(&c)
}

#[inline]
fn is_emoji_modifier_or_vs(c: char) -> bool {
    matches!(c as u32,
        0xFE0E | 0xFE0F
        | 0x1F3FB..=0x1F3FF // Fitzpatrick skin tone modifiers
        | 0x20E3            // Combining enclosing keycap
        | 0xE0020..=0xE007F // Tag characters
    )
}

#[inline]
fn is_ideographic_vs(c: char) -> bool {
    matches!(c as u32, 0xFE00..=0xFE0F | 0xE0100..=0xE01EF)
}

#[inline]
fn is_combining_mark(c: char) -> bool {
    matches!(
        c as u32,
        0x0300..=0x036F | 0x1AB0..=0x1AFF | 0x1DC0..=0x1DFF | 0xFE20..=0xFE2F
    )
}

/// Segments plain text as a single default span and returns `(spans, runs)`.
pub fn segment_plain_text(text: &str, font_size: f32) -> (Vec<TextSpanInput>, Vec<TextRun>) {
    let spans = vec![TextSpanInput::plain(0..text.len(), font_size)];
    let runs = segment(text, &spans);
    (spans, runs)
}

/// Segments `text` using the styled span list into orientation- and script-coherent [`TextRun`]s.
///
/// Guarantees:
/// - Never splits before or after `U+202F` (NNBSP), `U+180E` (MVS), `FVS1..=FVS4`, or `U+180A`.
/// - Keeps Emoji ZWJ sequences, Fitzpatrick modifiers, keycaps, and regional-indicator flags intact.
/// - Emits each upright CJK ideograph / Emoji cluster as an individual `UprightFallback` run.
pub fn segment(text: &str, spans: &[TextSpanInput]) -> Vec<TextRun> {
    segment_with_options(text, spans, 0)
}

/// Like [`segment`], additionally recognizing standalone ASCII digit runs of length
/// `1..=auto_tate_chu_yoko_digits` (when `> 0`, typically `2`) as upright horizontal
/// Tate-chu-yoko (`RunOrientation::TateChuYoko`) runs.
pub fn segment_with_options(
    text: &str,
    spans: &[TextSpanInput],
    auto_tate_chu_yoko_digits: u8,
) -> Vec<TextRun> {
    let mut runs = Vec::new();
    if spans.is_empty() {
        return runs;
    }

    for (span_index, span) in spans.iter().enumerate() {
        let start = span.byte_range.start.min(text.len());
        let end = span.byte_range.end.min(text.len());
        if start > end {
            continue;
        }

        if let Some(obj) = span.inline_object {
            runs.push(TextRun {
                byte_range: start..end,
                span_index,
                orientation: RunOrientation::Upright,
                kind: TextRunKind::InlineObject(obj),
            });
            continue;
        }

        if start == end {
            continue;
        }

        if span.tate_chu_yoko {
            segment_tate_chu_yoko_span(text, start, end, span_index, &mut runs);
            continue;
        }

        segment_span_slice(
            text,
            start,
            end,
            span_index,
            auto_tate_chu_yoko_digits,
            span.encoding,
            span.encoding_mode,
            &mut runs,
        );
    }

    runs
}

fn segment_tate_chu_yoko_span(
    text: &str,
    span_start: usize,
    span_end: usize,
    span_index: usize,
    out: &mut Vec<TextRun>,
) {
    let mut chunk_start = span_start;
    let mut pos = span_start;
    while pos < span_end {
        let rest = &text[pos..span_end];
        let Some(ch) = rest.chars().next() else {
            break;
        };
        let ch_len = ch.len_utf8();
        if ch == '\r' || ch == '\n' {
            if chunk_start < pos {
                out.push(TextRun {
                    byte_range: chunk_start..pos,
                    span_index,
                    orientation: RunOrientation::TateChuYoko,
                    kind: TextRunKind::TateChuYokoFallback,
                });
            }
            let break_len = if ch == '\r' && rest[ch_len..].starts_with('\n') {
                ch_len + 1
            } else {
                ch_len
            };
            out.push(TextRun {
                byte_range: pos..(pos + break_len),
                span_index,
                orientation: RunOrientation::Upright,
                kind: TextRunKind::HardBreak,
            });
            pos += break_len;
            chunk_start = pos;
        } else {
            pos += ch_len;
        }
    }
    if chunk_start < span_end {
        out.push(TextRun {
            byte_range: chunk_start..span_end,
            span_index,
            orientation: RunOrientation::TateChuYoko,
            kind: TextRunKind::TateChuYokoFallback,
        });
    }
}

fn segment_span_slice(
    text: &str,
    span_start: usize,
    span_end: usize,
    span_index: usize,
    auto_tate_chu_yoko_digits: u8,
    encoding: MglEncoding,
    encoding_mode: MglEncodingMode,
    out: &mut Vec<TextRun>,
) {
    let mut active_script: Option<(usize, ScriptKind)> = None;
    let mut pos = span_start;

    while pos < span_end {
        let rest = &text[pos..span_end];
        let Some(ch) = rest.chars().next() else {
            break;
        };
        let ch_len = ch.len_utf8();

        // 1. Hard line breaks: \r\n or \n
        if ch == '\r' || ch == '\n' {
            flush_active(&mut active_script, pos, span_index, out);
            let break_len = if ch == '\r' && rest[ch_len..].starts_with('\n') {
                ch_len + 1
            } else {
                ch_len
            };
            let next_pos = pos + break_len;
            out.push(TextRun {
                byte_range: pos..next_pos,
                span_index,
                orientation: RunOrientation::Upright,
                kind: TextRunKind::HardBreak,
            });
            pos = next_pos;
            continue;
        }

        // 2. Keycap sequences: [0-9#*] + optional FE0F + U+20E3
        if is_keycap_sequence(rest) {
            flush_active(&mut active_script, pos, span_index, out);
            let cluster_end = pos + consume_keycap_len(rest);
            out.push(TextRun {
                byte_range: pos..cluster_end,
                span_index,
                orientation: RunOrientation::Upright,
                kind: TextRunKind::UprightFallback,
            });
            pos = cluster_end;
            continue;
        }

        // 3. Emoji ZWJ / Regional Indicator / VS16 upright presentation
        if is_emoji_cluster_start(rest, ch) {
            flush_active(&mut active_script, pos, span_index, out);
            let cluster_end = pos + consume_emoji_cluster_len(rest);
            out.push(TextRun {
                byte_range: pos..cluster_end,
                span_index,
                orientation: RunOrientation::Upright,
                kind: TextRunKind::UprightFallback,
            });
            pos = cluster_end;
            continue;
        }

        // 3a. Automatic Tate-chu-yoko for short standalone ASCII digit runs (e.g. "12" in "12月8日")
        if auto_tate_chu_yoko_digits > 0 && ch.is_ascii_digit() {
            let prev_is_alnum = text[span_start..pos]
                .chars()
                .next_back()
                .is_some_and(|p| p.is_ascii_alphanumeric());
            if !prev_is_alnum {
                let mut digit_end = pos;
                let mut digit_count = 0usize;
                for c in rest.chars() {
                    if c.is_ascii_digit() {
                        digit_end += 1;
                        digit_count += 1;
                    } else {
                        break;
                    }
                }
                let next_is_ascii_alpha = text[digit_end..span_end]
                    .chars()
                    .next()
                    .is_some_and(|n| n.is_ascii_alphabetic());
                if digit_count >= 1
                    && digit_count <= usize::from(auto_tate_chu_yoko_digits)
                    && !next_is_ascii_alpha
                {
                    flush_active(&mut active_script, pos, span_index, out);
                    out.push(TextRun {
                        byte_range: pos..digit_end,
                        span_index,
                        orientation: RunOrientation::TateChuYoko,
                        kind: TextRunKind::TateChuYokoFallback,
                    });
                    pos = digit_end;
                    continue;
                }
            }
        }

        // 3b. Rotated CJK paired brackets, book-title marks, dashes, and ellipses
        if is_rotated_cjk_punctuation(ch) {
            flush_active(&mut active_script, pos, span_index, out);
            let cluster_end = pos + ch_len;
            out.push(TextRun {
                byte_range: pos..cluster_end,
                span_index,
                orientation: RunOrientation::Rotated,
                kind: TextRunKind::RotatedFallback,
            });
            pos = cluster_end;
            continue;
        }

        // 4. Upright CJK ideographs, Kana, Hangul, fullwidth
        if is_upright_cjk_or_fullwidth(ch) {
            flush_active(&mut active_script, pos, span_index, out);
            let mut cluster_end = pos + ch_len;
            while cluster_end < span_end {
                let next_ch = text[cluster_end..span_end].chars().next();
                if let Some(nc) = next_ch
                    && (is_ideographic_vs(nc) || is_combining_mark(nc))
                {
                    cluster_end += nc.len_utf8();
                    continue;
                }
                break;
            }
            out.push(TextRun {
                byte_range: pos..cluster_end,
                span_index,
                orientation: RunOrientation::Upright,
                kind: TextRunKind::UprightFallback,
            });
            pos = cluster_end;
            continue;
        }

        // 5. Mongolian script & joining controls (Unicode, plus Menksoft/Z52 in DirectRender mode)
        let is_legacy_direct_mongolian = encoding_mode == MglEncodingMode::DirectRender
            && match encoding {
                MglEncoding::Menksoft => is_menksoft_char(ch) || is_menksoft_sticky(ch),
                MglEncoding::Z52 => is_z52_char(ch),
                MglEncoding::Unicode => false,
            };
        if is_mongolian_char(ch) || is_mongolian_sticky(ch) || is_legacy_direct_mongolian {
            extend_script(&mut active_script, pos, ScriptKind::Mongolian, span_index, out);
            pos += ch_len;
            continue;
        }

        // 6. ZWJ/ZWNJ adjacent to Mongolian stays in Mongolian run so OpenType contextual joining works.
        if (ch == '\u{200C}' || ch == '\u{200D}')
            && (active_script.is_some_and(|(_, s)| s == ScriptKind::Mongolian)
                || next_non_ws_is_mongolian(&text[pos + ch_len..span_end]))
        {
            extend_script(&mut active_script, pos, ScriptKind::Mongolian, span_index, out);
            pos += ch_len;
            continue;
        }

        // 7. Spaces/tabs keep the active run (or look ahead if starting after upright/start)
        //    so spaces between Mongolian words stay in the Mongolian run.
        if ch == ' ' || ch == '\t' {
            let target_script = if let Some((_, cur)) = active_script {
                cur
            } else if next_non_ws_is_mongolian(&text[pos + ch_len..span_end]) {
                ScriptKind::Mongolian
            } else {
                ScriptKind::Latin
            };
            extend_script(&mut active_script, pos, target_script, span_index, out);
            pos += ch_len;
            continue;
        }

        // 8. Combining marks attach to the active script run (or Latin fallback).
        if is_combining_mark(ch) {
            let target_script = active_script.map(|(_, s)| s).unwrap_or(ScriptKind::Latin);
            extend_script(&mut active_script, pos, target_script, span_index, out);
            pos += ch_len;
            continue;
        }

        // 9. Remaining characters (Latin, digits, halfwidth punctuation, symbols) -> Rotated Latin.
        extend_script(&mut active_script, pos, ScriptKind::Latin, span_index, out);
        pos += ch_len;
    }

    flush_active(&mut active_script, span_end, span_index, out);
}

#[inline]
fn flush_active(
    active: &mut Option<(usize, ScriptKind)>,
    end: usize,
    span_index: usize,
    out: &mut Vec<TextRun>,
) {
    if let Some((start, script)) = active.take()
        && start < end
    {
        out.push(TextRun {
            byte_range: start..end,
            span_index,
            orientation: RunOrientation::Rotated,
            kind: TextRunKind::Shaped(script),
        });
    }
}

#[inline]
fn extend_script(
    active: &mut Option<(usize, ScriptKind)>,
    pos: usize,
    script: ScriptKind,
    span_index: usize,
    out: &mut Vec<TextRun>,
) {
    match active {
        Some((_, cur)) if *cur == script => {}
        Some(_) => {
            flush_active(active, pos, span_index, out);
            *active = Some((pos, script));
        }
        None => {
            *active = Some((pos, script));
        }
    }
}

fn next_non_ws_is_mongolian(rest: &str) -> bool {
    for ch in rest.chars() {
        if ch == ' ' || ch == '\t' {
            continue;
        }
        return is_mongolian_char(ch) || is_mongolian_sticky(ch);
    }
    false
}

fn is_keycap_sequence(rest: &str) -> bool {
    let mut chars = rest.chars();
    let Some(first) = chars.next() else {
        return false;
    };
    if !matches!(first, '0'..='9' | '#' | '*') {
        return false;
    }
    match chars.next() {
        Some('\u{20E3}') => true,
        Some('\u{FE0F}') => matches!(chars.next(), Some('\u{20E3}')),
        _ => false,
    }
}

fn consume_keycap_len(rest: &str) -> usize {
    let mut chars = rest.chars();
    let mut len = chars.next().map_or(0, char::len_utf8);
    if let Some(c2) = chars.next() {
        len += c2.len_utf8();
        if c2 == '\u{FE0F}'
            && let Some(c3) = chars.next()
        {
            len += c3.len_utf8();
        }
    }
    len
}

fn is_emoji_cluster_start(rest: &str, ch: char) -> bool {
    if is_emoji_base(ch) {
        return true;
    }
    // Text/symbol character followed explicitly by Emoji Presentation Selector U+FE0F
    let after = &rest[ch.len_utf8()..];
    after.starts_with('\u{FE0F}') && !is_mongolian_char(ch) && !is_upright_cjk_or_fullwidth(ch)
}

fn consume_emoji_cluster_len(rest: &str) -> usize {
    let mut len = 0usize;
    let mut chars = rest.chars();
    let Some(first) = chars.next() else {
        return 0;
    };
    len += first.len_utf8();

    // Pair regional indicators (flag sequences like 🇲🇳).
    if is_regional_indicator(first) {
        if let Some(second) = chars.next()
            && is_regional_indicator(second)
        {
            len += second.len_utf8();
        }
        return len;
    }

    loop {
        let tail = &rest[len..];
        let Some(next) = tail.chars().next() else {
            break;
        };
        if is_emoji_modifier_or_vs(next) || is_combining_mark(next) {
            len += next.len_utf8();
            continue;
        }
        if next == '\u{200D}' {
            let after_zwj = &tail[next.len_utf8()..];
            if let Some(joined) = after_zwj.chars().next() {
                len += next.len_utf8() + joined.len_utf8();
                continue;
            }
        }
        break;
    }

    len
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn keeps_mongolian_sticky_controls_in_single_run() {
        for sample in [
            "ᠮᠣᠩᠭᠣᠯ\u{202F}ᠤᠨ ᠪᠢᠴᠢᠭ\u{202F}ᠲᠦ",
            "ᠵᠢᠷᠭᠤᠭ\u{180E}ᠠ",
            "ᠠ\u{180B}",
            "ᠣ\u{180C}",
            "ᠥ\u{180D}",
            "ᠮᠣᠩᠭᠣᠯ\u{180A}",
        ] {
            let (_, runs) = segment_plain_text(sample, 18.0);
            assert_eq!(runs.len(), 1, "expected 1 unsplit run for {sample:?}: {runs:?}");
            assert_eq!(runs[0].orientation, RunOrientation::Rotated);
            assert_eq!(runs[0].kind, TextRunKind::Shaped(ScriptKind::Mongolian));
        }
    }

    #[test]
    fn isolates_zwj_emoji_and_supplementary_cjk_clusters() {
        let text = "ᠮᠣᠩᠭᠣᠯ 𠮷 𰻞 👨‍👩‍👧‍👦 café";
        let (_, runs) = segment_plain_text(text, 20.0);
        let slices: Vec<&str> = runs.iter().map(|r| &text[r.byte_range.clone()]).collect();
        assert!(slices.contains(&"𠮷"), "slices: {slices:?}");
        assert!(slices.contains(&"𰻞"), "slices: {slices:?}");
        assert!(slices.contains(&"👨‍👩‍👧‍👦"), "slices: {slices:?}");
        for r in &runs {
            let s = &text[r.byte_range.clone()];
            if s == "𠮷" || s == "𰻞" || s == "👨‍👩‍👧‍👦" {
                assert_eq!(r.orientation, RunOrientation::Upright);
                assert_eq!(r.kind, TextRunKind::UprightFallback);
            }
        }
    }
}
