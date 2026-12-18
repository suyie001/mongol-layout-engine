//! Optional Traditional Mongolian legacy encoding support:
//! - Standard Unicode (`U+1800..=U+18AF` / `U+11660..=U+1167F`)
//! - Menksoft PUA (`U+E234..=U+E34F`, 蒙科立显现形编码)
//! - Z52 (`a-z`/`A-Z` + Z52 PUA presentation forms)
//!
//! Controlled at compile time via Cargo feature `legacy-encodings` (enabled by default;
//! adds only ~6 KB to the Release binary and can be stripped with `--no-default-features`).

/// Character encoding of input/output Traditional Mongolian text.
#[repr(u8)]
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Default)]
pub enum MglEncoding {
    /// Standard Unicode Mongolian (`U+1800..=U+18AF`).
    #[default]
    Unicode = 0,
    /// Menksoft PUA presentation forms (`U+E234..=U+E34F`).
    Menksoft = 1,
    /// Z52 Mongolian encoding.
    Z52 = 2,
}

impl MglEncoding {
    #[inline]
    pub const fn from_u8(v: u8) -> Self {
        match v {
            1 => Self::Menksoft,
            2 => Self::Z52,
            _ => Self::Unicode,
        }
    }
}

/// Strategy for rendering non-Unicode Mongolian encodings.
#[repr(u8)]
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Default)]
pub enum MglEncodingMode {
    /// Transcode legacy text into standard Unicode before OpenType shaping & layout.
    #[default]
    TranscodeToUnicode = 0,
    /// Keep raw legacy codepoints untouched and route them directly to a legacy font
    /// as `ScriptKind::Mongolian` vertical runs (for A/B comparison & legacy font rendering).
    DirectRender = 1,
}

impl MglEncodingMode {
    #[inline]
    pub const fn from_u8(v: u8) -> Self {
        match v {
            1 => Self::DirectRender,
            _ => Self::TranscodeToUnicode,
        }
    }
}

/// Returns `true` if `c` falls within the Menksoft Mongolian PUA block (`U+E234..=U+E34F`).
#[inline]
pub const fn is_menksoft_char(c: char) -> bool {
    matches!(c, '\u{E234}'..='\u{E34F}')
}

/// Returns `true` if `c` is a Menksoft sticky/binding control (`U+E26C` Nirugu, `U+E26D` NNBSP).
#[inline]
pub const fn is_menksoft_sticky(c: char) -> bool {
    matches!(c, '\u{E26C}' | '\u{E26D}')
}

/// Returns `true` if `c` is a Z52 letter/punctuation codepoint (ASCII Latin/Z52 symbols or Z52 PUA).
#[inline]
pub const fn is_z52_char(c: char) -> bool {
    c.is_ascii_alphabetic()
        || matches!(c, '\u{E000}'..='\u{E0FF}' | '_' | '-' | '\'' | '`' | '~')
}

/// Automatically detects the dominant Mongolian encoding in `text`.
pub fn detect_encoding(text: &str) -> MglEncoding {
    let mut unicode_hits = 0usize;
    let mut menksoft_hits = 0usize;
    for ch in text.chars() {
        if ('\u{1800}'..='\u{18AF}').contains(&ch) || ('\u{11660}'..='\u{1167F}').contains(&ch) {
            unicode_hits += 1;
        } else if is_menksoft_char(ch) {
            menksoft_hits += 1;
        }
    }
    if menksoft_hits > unicode_hits && menksoft_hits > 0 {
        MglEncoding::Menksoft
    } else {
        MglEncoding::Unicode
    }
}

/// Converts `text` from `src` encoding into `dst` encoding.
pub fn convert_encoding(text: &str, src: MglEncoding, dst: MglEncoding) -> String {
    if src == dst || text.is_empty() {
        return text.to_string();
    }
    #[cfg(not(feature = "legacy-encodings"))]
    {
        return text.to_string();
    }
    #[cfg(feature = "legacy-encodings")]
    {
        let unicode = match src {
            MglEncoding::Unicode => text.to_string(),
            MglEncoding::Menksoft => menksoft_to_unicode(text),
            MglEncoding::Z52 => z52_to_unicode(text),
        };
        match dst {
            MglEncoding::Unicode => unicode,
            MglEncoding::Menksoft => unicode_to_menksoft(&unicode),
            MglEncoding::Z52 => unicode_to_z52(&unicode),
        }
    }
}

#[cfg(feature = "legacy-encodings")]
mod tables {
    /// Positional forms (Isolate, Initial, Medial, Final) in Menksoft PUA (`U+E264..=U+E34F`)
    /// for each nominal Unicode Mongolian letter `U+1820..=U+1842`.
    pub(super) struct MenkLetterForms {
        pub unicode: char,
        pub isol: char,
        pub init: char,
        pub medi: char,
        pub fina: char,
    }

    pub(super) const MENK_LETTERS: &[MenkLetterForms] = &[
        MenkLetterForms { unicode: '\u{1820}', isol: '\u{E264}', init: '\u{E265}', medi: '\u{E266}', fina: '\u{E268}' }, // A
        MenkLetterForms { unicode: '\u{1821}', isol: '\u{E26E}', init: '\u{E26F}', medi: '\u{E270}', fina: '\u{E272}' }, // E
        MenkLetterForms { unicode: '\u{1822}', isol: '\u{E275}', init: '\u{E276}', medi: '\u{E277}', fina: '\u{E27B}' }, // I
        MenkLetterForms { unicode: '\u{1823}', isol: '\u{E27D}', init: '\u{E27E}', medi: '\u{E27F}', fina: '\u{E281}' }, // O
        MenkLetterForms { unicode: '\u{1824}', isol: '\u{E283}', init: '\u{E284}', medi: '\u{E285}', fina: '\u{E287}' }, // U
        MenkLetterForms { unicode: '\u{1825}', isol: '\u{E289}', init: '\u{E28A}', medi: '\u{E28B}', fina: '\u{E28F}' }, // OE
        MenkLetterForms { unicode: '\u{1826}', isol: '\u{E292}', init: '\u{E293}', medi: '\u{E294}', fina: '\u{E298}' }, // UE
        MenkLetterForms { unicode: '\u{1827}', isol: '\u{E29B}', init: '\u{E29C}', medi: '\u{E29D}', fina: '\u{E29E}' }, // EE
        MenkLetterForms { unicode: '\u{1828}', isol: '\u{E29F}', init: '\u{E2A0}', medi: '\u{E2A1}', fina: '\u{E2A4}' }, // NA
        MenkLetterForms { unicode: '\u{1829}', isol: '\u{E2A7}', init: '\u{E2A7}', medi: '\u{E2A8}', fina: '\u{E2A9}' }, // ANG
        MenkLetterForms { unicode: '\u{182A}', isol: '\u{E2AA}', init: '\u{E2AB}', medi: '\u{E2AC}', fina: '\u{E2AD}' }, // BA
        MenkLetterForms { unicode: '\u{182B}', isol: '\u{E2AE}', init: '\u{E2AF}', medi: '\u{E2B0}', fina: '\u{E2B1}' }, // PA
        MenkLetterForms { unicode: '\u{182C}', isol: '\u{E2B2}', init: '\u{E2B3}', medi: '\u{E2B6}', fina: '\u{E2BB}' }, // QA
        MenkLetterForms { unicode: '\u{182D}', isol: '\u{E2BE}', init: '\u{E2BF}', medi: '\u{E2C2}', fina: '\u{E2C7}' }, // GA
        MenkLetterForms { unicode: '\u{182E}', isol: '\u{E2CC}', init: '\u{E2CD}', medi: '\u{E2CE}', fina: '\u{E2CF}' }, // MA
        MenkLetterForms { unicode: '\u{182F}', isol: '\u{E2D0}', init: '\u{E2D1}', medi: '\u{E2D2}', fina: '\u{E2D3}' }, // LA
        MenkLetterForms { unicode: '\u{1830}', isol: '\u{E2D4}', init: '\u{E2D5}', medi: '\u{E2D6}', fina: '\u{E2D7}' }, // SA
        MenkLetterForms { unicode: '\u{1831}', isol: '\u{E2D8}', init: '\u{E2D9}', medi: '\u{E2DA}', fina: '\u{E2DB}' }, // SHA
        MenkLetterForms { unicode: '\u{1832}', isol: '\u{E2DC}', init: '\u{E2DD}', medi: '\u{E2DE}', fina: '\u{E2E0}' }, // TA
        MenkLetterForms { unicode: '\u{1833}', isol: '\u{E2E1}', init: '\u{E2E2}', medi: '\u{E2E3}', fina: '\u{E2E6}' }, // DA
        MenkLetterForms { unicode: '\u{1834}', isol: '\u{E2E8}', init: '\u{E2E9}', medi: '\u{E2EA}', fina: '\u{E2EB}' }, // CHA
        MenkLetterForms { unicode: '\u{1835}', isol: '\u{E2EC}', init: '\u{E2ED}', medi: '\u{E2EE}', fina: '\u{E2EF}' }, // JA
        MenkLetterForms { unicode: '\u{1836}', isol: '\u{E2F0}', init: '\u{E2F1}', medi: '\u{E2F2}', fina: '\u{E2F4}' }, // YA
        MenkLetterForms { unicode: '\u{1837}', isol: '\u{E2F5}', init: '\u{E2F6}', medi: '\u{E2F7}', fina: '\u{E2F8}' }, // RA
        MenkLetterForms { unicode: '\u{1838}', isol: '\u{E2F9}', init: '\u{E2FA}', medi: '\u{E2FB}', fina: '\u{E2FC}' }, // WA
        MenkLetterForms { unicode: '\u{1839}', isol: '\u{E2FD}', init: '\u{E2FE}', medi: '\u{E2FF}', fina: '\u{E300}' }, // FA
        MenkLetterForms { unicode: '\u{183A}', isol: '\u{E301}', init: '\u{E302}', medi: '\u{E303}', fina: '\u{E304}' }, // KA
        MenkLetterForms { unicode: '\u{183B}', isol: '\u{E305}', init: '\u{E306}', medi: '\u{E307}', fina: '\u{E308}' }, // KHA
        MenkLetterForms { unicode: '\u{183C}', isol: '\u{E309}', init: '\u{E30A}', medi: '\u{E30B}', fina: '\u{E30C}' }, // TSA
        MenkLetterForms { unicode: '\u{183D}', isol: '\u{E30D}', init: '\u{E30E}', medi: '\u{E30F}', fina: '\u{E310}' }, // ZA
        MenkLetterForms { unicode: '\u{183E}', isol: '\u{E311}', init: '\u{E312}', medi: '\u{E313}', fina: '\u{E314}' }, // HAA
        MenkLetterForms { unicode: '\u{183F}', isol: '\u{E315}', init: '\u{E316}', medi: '\u{E317}', fina: '\u{E318}' }, // ZRA
        MenkLetterForms { unicode: '\u{1840}', isol: '\u{E319}', init: '\u{E31A}', medi: '\u{E31B}', fina: '\u{E31C}' }, // LHA
        MenkLetterForms { unicode: '\u{1841}', isol: '\u{E31D}', init: '\u{E31E}', medi: '\u{E31F}', fina: '\u{E320}' }, // ZHI
        MenkLetterForms { unicode: '\u{1842}', isol: '\u{E321}', init: '\u{E322}', medi: '\u{E323}', fina: '\u{E324}' }, // CHI
    ];

    /// Menksoft punctuation & digit bidirectional pairs `(unicode, menksoft)`.
    pub(super) const MENK_PUNCT: &[(char, char)] = &[
        ('\u{1800}', '\u{E234}'), // Birga
        ('\u{1801}', '\u{E235}'), // Ellipsis
        ('\u{1802}', '\u{E236}'), // Comma
        ('\u{1803}', '\u{E237}'), // Full stop
        ('\u{1804}', '\u{E238}'), // Colon
        ('\u{1805}', '\u{E239}'), // Four dots
        ('\u{1806}', '\u{E23A}'), // Todo soft hyphen
        ('\u{1807}', '\u{E23B}'), // Sibe syllable boundary
        ('\u{1808}', '\u{E23C}'), // Manchu comma
        ('\u{1809}', '\u{E23D}'), // Manchu full stop
        ('\u{180A}', '\u{E26C}'), // Nirugu
        ('\u{202F}', '\u{E26D}'), // NNBSP
        ('\u{1810}', '\u{E244}'), // 0
        ('\u{1811}', '\u{E245}'), // 1
        ('\u{1812}', '\u{E246}'), // 2
        ('\u{1813}', '\u{E247}'), // 3
        ('\u{1814}', '\u{E248}'), // 4
        ('\u{1815}', '\u{E249}'), // 5
        ('\u{1816}', '\u{E24A}'), // 6
        ('\u{1817}', '\u{E24B}'), // 7
        ('\u{1818}', '\u{E24C}'), // 8
        ('\u{1819}', '\u{E24D}'), // 9
    ];

    /// Compact Z52 Latin-codepoint mapping for nominal Unicode Mongolian letters (`U+1820..=U+1842`).
    /// Uses single ASCII letters (`a-z`, `A-Z`) so Z52 strings round-trip losslessly and match
    /// standard Z52 keyboard/font code tables.
    pub(super) const Z52_MAP: &[(char, char)] = &[
        ('\u{1820}', 'a'), // A
        ('\u{1821}', 'e'), // E
        ('\u{1822}', 'i'), // I
        ('\u{1823}', 'o'), // O
        ('\u{1824}', 'u'), // U
        ('\u{1825}', 'O'), // OE
        ('\u{1826}', 'U'), // UE
        ('\u{1827}', 'E'), // EE
        ('\u{1828}', 'n'), // NA
        ('\u{1829}', 'N'), // ANG
        ('\u{182A}', 'b'), // BA
        ('\u{182B}', 'p'), // PA
        ('\u{182C}', 'q'), // QA
        ('\u{182D}', 'g'), // GA
        ('\u{182E}', 'm'), // MA
        ('\u{182F}', 'l'), // LA
        ('\u{1830}', 's'), // SA
        ('\u{1831}', 'S'), // SHA
        ('\u{1832}', 't'), // TA
        ('\u{1833}', 'd'), // DA
        ('\u{1834}', 'c'), // CHA
        ('\u{1835}', 'j'), // JA
        ('\u{1836}', 'y'), // YA
        ('\u{1837}', 'r'), // RA
        ('\u{1838}', 'w'), // WA
        ('\u{1839}', 'f'), // FA
        ('\u{183A}', 'k'), // KA
        ('\u{183B}', 'K'), // KHA
        ('\u{183C}', 'C'), // TSA
        ('\u{183D}', 'z'), // ZA
        ('\u{183E}', 'h'), // HAA
        ('\u{183F}', 'R'), // ZRA
        ('\u{1840}', 'L'), // LHA
        ('\u{1841}', 'Z'), // ZHI
        ('\u{1842}', 'H'), // CHI
        ('\u{180A}', '-'), // Nirugu
        ('\u{202F}', '_'), // NNBSP
        ('\u{180E}', '\''), // MVS
    ];

    #[inline]
    pub(super) fn is_joining_mongolian_letter(c: char) -> bool {
        ('\u{1820}'..='\u{1842}').contains(&c) || c == '\u{180A}'
    }

    #[inline]
    pub(super) fn is_transparent_fvs(c: char) -> bool {
        matches!(c, '\u{180B}'..='\u{180D}' | '\u{180F}')
    }
}

#[cfg(feature = "legacy-encodings")]
pub fn unicode_to_menksoft(text: &str) -> String {
    use tables::*;
    let chars: Vec<char> = text.chars().collect();
    let mut out = String::with_capacity(text.len());

    for i in 0..chars.len() {
        let ch = chars[i];
        // FVS/MVS are absorbed into presentation selection in legacy Menksoft PUA.
        if is_transparent_fvs(ch) || ch == '\u{180E}' {
            continue;
        }
        if let Some(&(_, menk)) = MENK_PUNCT.iter().find(|&&(u, _)| u == ch) {
            out.push(menk);
            continue;
        }
        if let Some(forms) = MENK_LETTERS.iter().find(|f| f.unicode == ch) {
            // Look backward skipping FVS for joining predecessor (MVS breaks joining).
            let mut prev_joins = false;
            let mut j = i;
            while j > 0 {
                j -= 1;
                let p = chars[j];
                if is_transparent_fvs(p) {
                    continue;
                }
                prev_joins = is_joining_mongolian_letter(p);
                break;
            }
            // Look forward skipping FVS for joining successor.
            let mut next_joins = false;
            let mut k = i + 1;
            while k < chars.len() {
                let n = chars[k];
                if is_transparent_fvs(n) {
                    k += 1;
                    continue;
                }
                next_joins = is_joining_mongolian_letter(n);
                break;
            }

            let glyph = match (prev_joins, next_joins) {
                (false, false) => forms.isol,
                (false, true) => forms.init,
                (true, true) => forms.medi,
                (true, false) => forms.fina,
            };
            out.push(glyph);
        } else {
            out.push(ch);
        }
    }
    out
}

#[cfg(feature = "legacy-encodings")]
pub fn menksoft_to_unicode(text: &str) -> String {
    use tables::*;
    let mut out = String::with_capacity(text.len());
    for ch in text.chars() {
        if !is_menksoft_char(ch) {
            out.push(ch);
            continue;
        }
        if let Some(&(uni, _)) = MENK_PUNCT.iter().find(|&&(_, m)| m == ch) {
            out.push(uni);
            continue;
        }
        // Match exact positional slot first, then range-match variant slots inside each letter's PUA band.
        if let Some(forms) = MENK_LETTERS.iter().find(|f| {
            ch == f.isol || ch == f.init || ch == f.medi || ch == f.fina
        }) {
            out.push(forms.unicode);
            continue;
        }
        // Range-match Menksoft alternate positional variants (e.g. dotted/undotted medial/final forms).
        let mut matched = None;
        for w in MENK_LETTERS.windows(2) {
            if ch >= w[0].isol && ch < w[1].isol {
                matched = Some(w[0].unicode);
                break;
            }
        }
        if matched.is_none() {
            if let Some(last) = MENK_LETTERS.last() {
                if ch >= last.isol && ch <= '\u{E34F}' {
                    matched = Some(last.unicode);
                }
            }
        }
        out.push(matched.unwrap_or(ch));
    }
    out
}

#[cfg(feature = "legacy-encodings")]
pub fn unicode_to_z52(text: &str) -> String {
    use tables::*;
    let mut out = String::with_capacity(text.len());
    for ch in text.chars() {
        if is_transparent_fvs(ch) {
            continue;
        }
        if let Some(&(_, z)) = Z52_MAP.iter().find(|&&(u, _)| u == ch) {
            out.push(z);
        } else {
            out.push(ch);
        }
    }
    out
}

#[cfg(feature = "legacy-encodings")]
pub fn z52_to_unicode(text: &str) -> String {
    use tables::*;
    let mut out = String::with_capacity(text.len());
    for ch in text.chars() {
        if let Some(&(uni, _)) = Z52_MAP.iter().find(|&&(_, z)| z == ch) {
            out.push(uni);
        } else {
            out.push(ch);
        }
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn menksoft_roundtrip_and_auto_detect() {
        let sample = "ᠮᠣᠩᠭᠣᠯ\u{202F}ᠤᠨ ᠪᠢᠴᠢᠭ";
        assert_eq!(detect_encoding(sample), MglEncoding::Unicode);

        let menk = convert_encoding(sample, MglEncoding::Unicode, MglEncoding::Menksoft);
        assert_ne!(menk, sample);
        assert_eq!(detect_encoding(&menk), MglEncoding::Menksoft);
        assert!(menk.chars().any(is_menksoft_char));

        let restored = convert_encoding(&menk, MglEncoding::Menksoft, MglEncoding::Unicode);
        assert_eq!(restored, sample);
    }

    #[test]
    fn z52_roundtrip_preserves_mongolian_and_nnbsp() {
        let sample = "ᠮᠣᠩᠭᠣᠯ\u{202F}ᠤᠨ ᠪᠢᠴᠢᠭ";
        let z52 = convert_encoding(sample, MglEncoding::Unicode, MglEncoding::Z52);
        assert_eq!(z52, "moNgol_un bicig");
        let restored = convert_encoding(&z52, MglEncoding::Z52, MglEncoding::Unicode);
        assert_eq!(restored, sample);
    }
}
