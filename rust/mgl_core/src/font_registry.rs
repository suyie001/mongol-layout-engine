use std::collections::BTreeMap;
use std::fmt;
use std::sync::Arc;

use skrifa::FontRef;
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

/// Metadata and retained raw bytes for a registered OpenType font.
#[derive(Debug, Clone)]
pub struct FontRecord {
    pub id: u32,
    pub family: String,
    pub weight: u16,
    pub italic: bool,
    pub data: Arc<Vec<u8>>,
    pub glyph_count: u16,
    pub units_per_em: u16,
}

/// In-memory registry holding dynamically loaded OpenType fonts.
#[derive(Debug, Default)]
pub struct FontRegistry {
    next_id: u32,
    fonts: BTreeMap<u32, FontRecord>,
}

impl FontRegistry {
    /// Creates an empty font registry.
    pub fn new() -> Self {
        Self {
            next_id: 1,
            fonts: BTreeMap::new(),
        }
    }

    /// Validates and registers raw OpenType font bytes, returning a stable `font_id > 0`.
    pub fn register(
        &mut self,
        family: String,
        weight: u16,
        italic: bool,
        bytes: Vec<u8>,
    ) -> Result<u32, FontError> {
        if family.trim().is_empty() {
            return Err(FontError::EmptyFamily);
        }
        if bytes.is_empty() {
            return Err(FontError::EmptyData);
        }

        let (glyph_count, units_per_em) = {
            let font = FontRef::from_index(&bytes, 0)
                .map_err(|e| FontError::InvalidFont(e.to_string()))?;
            let maxp = font
                .maxp()
                .map_err(|e| FontError::InvalidFont(format!("missing maxp table: {e}")))?;
            let head = font
                .head()
                .map_err(|e| FontError::InvalidFont(format!("missing head table: {e}")))?;
            (maxp.num_glyphs(), head.units_per_em())
        };

        let id = self.next_id;
        self.next_id = self.next_id.checked_add(1).unwrap_or(1);

        let record = FontRecord {
            id,
            family,
            weight,
            italic,
            data: Arc::new(bytes),
            glyph_count,
            units_per_em,
        };
        self.fonts.insert(id, record);
        Ok(id)
    }

    /// Unregisters a font by `font_id`, releasing its byte buffer when no longer referenced.
    pub fn unregister(&mut self, font_id: u32) -> bool {
        self.fonts.remove(&font_id).is_some()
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

    /// Removes all registered fonts.
    pub fn clear(&mut self) {
        self.fonts.clear();
    }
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
