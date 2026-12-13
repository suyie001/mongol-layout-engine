use std::fmt;

use skrifa::GlyphId;
use skrifa::font::glyph::outline::{DrawMemory, DrawOptions, PathSink};

use crate::font_registry::FontRegistry;

/// Errors returned when extracting normalized glyph outlines.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum OutlineError {
    FontNotFound(u32),
    GlyphNotFound { font_id: u32, glyph_id: u32 },
    DrawFailed(String),
}

impl fmt::Display for OutlineError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            OutlineError::FontNotFound(font_id) => write!(f, "font_id {font_id} not registered"),
            OutlineError::GlyphNotFound { font_id, glyph_id } => {
                write!(f, "glyph_id {glyph_id} out of range for font_id {font_id}")
            }
            OutlineError::DrawFailed(msg) => write!(f, "outline draw failed: {msg}"),
        }
    }
}

impl std::error::Error for OutlineError {}

/// A single normalized vector path command in em-square coordinates (`1.0 == 1 em`, Y-up).
#[derive(Debug, Clone, Copy, PartialEq)]
pub enum OutlineCommand {
    MoveTo {
        x: f32,
        y: f32,
    },
    LineTo {
        x: f32,
        y: f32,
    },
    QuadTo {
        cx: f32,
        cy: f32,
        x: f32,
        y: f32,
    },
    CurveTo {
        cx0: f32,
        cy0: f32,
        cx1: f32,
        cy1: f32,
        x: f32,
        y: f32,
    },
    Close,
}

/// Control-point bounding box of a normalized [`GlyphOutline`].
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct OutlineBounds {
    pub min_x: f32,
    pub min_y: f32,
    pub max_x: f32,
    pub max_y: f32,
}

/// Normalized vector outline extracted via `skrifa`.
#[derive(Debug, Clone, PartialEq)]
pub struct GlyphOutline {
    pub font_id: u32,
    pub glyph_id: u32,
    pub units_per_em: u16,
    pub commands: Vec<OutlineCommand>,
    pub bounds: Option<OutlineBounds>,
}

struct NormalizedSink {
    inv_upem: f32,
    commands: Vec<OutlineCommand>,
    min_x: f32,
    min_y: f32,
    max_x: f32,
    max_y: f32,
    has_points: bool,
}

impl NormalizedSink {
    fn new(units_per_em: u16) -> Self {
        Self {
            inv_upem: 1.0 / f32::from(units_per_em.max(1)),
            commands: Vec::new(),
            min_x: f32::INFINITY,
            min_y: f32::INFINITY,
            max_x: f32::NEG_INFINITY,
            max_y: f32::NEG_INFINITY,
            has_points: false,
        }
    }

    #[inline]
    fn norm(&mut self, x: f32, y: f32) -> (f32, f32) {
        let nx = x * self.inv_upem;
        let ny = y * self.inv_upem;
        self.has_points = true;
        if nx < self.min_x {
            self.min_x = nx;
        }
        if nx > self.max_x {
            self.max_x = nx;
        }
        if ny < self.min_y {
            self.min_y = ny;
        }
        if ny > self.max_y {
            self.max_y = ny;
        }
        (nx, ny)
    }
}

impl PathSink for NormalizedSink {
    fn move_to(&mut self, x: f32, y: f32) {
        let (x, y) = self.norm(x, y);
        self.commands.push(OutlineCommand::MoveTo { x, y });
    }

    fn line_to(&mut self, x: f32, y: f32) {
        let (x, y) = self.norm(x, y);
        self.commands.push(OutlineCommand::LineTo { x, y });
    }

    fn quad_to(&mut self, cx0: f32, cy0: f32, x: f32, y: f32) {
        let (cx, cy) = self.norm(cx0, cy0);
        let (x, y) = self.norm(x, y);
        self.commands.push(OutlineCommand::QuadTo { cx, cy, x, y });
    }

    fn curve_to(&mut self, cx0: f32, cy0: f32, cx1: f32, cy1: f32, x: f32, y: f32) {
        let (cx0, cy0) = self.norm(cx0, cy0);
        let (cx1, cy1) = self.norm(cx1, cy1);
        let (x, y) = self.norm(x, y);
        self.commands.push(OutlineCommand::CurveTo {
            cx0,
            cy0,
            cx1,
            cy1,
            x,
            y,
        });
    }

    fn close(&mut self) {
        self.commands.push(OutlineCommand::Close);
    }
}

/// Extracts a 1-em normalized vector outline for `(font_id, glyph_id)` using `skrifa`
/// at the font's default variation coordinates (`weight = 400`).
///
/// Valid empty glyphs (such as space) return `Ok` with an empty `commands` vector and `bounds: None`.
pub fn extract_outline(
    registry: &FontRegistry,
    font_id: u32,
    glyph_id: u32,
) -> Result<GlyphOutline, OutlineError> {
    extract_outline_with_weight(registry, font_id, glyph_id, 400)
}

/// Extracts a 1-em normalized vector outline for `(font_id, glyph_id)` at the requested
/// OpenType `wght` axis coordinate (`100..=900`) when the registered font is a Variable Font.
/// For static fonts (or `weight == 400`), uses the default font instance with zero overhead.
pub fn extract_outline_with_weight(
    registry: &FontRegistry,
    font_id: u32,
    glyph_id: u32,
    weight: u16,
) -> Result<GlyphOutline, OutlineError> {
    let record = registry
        .get(font_id)
        .ok_or(OutlineError::FontNotFound(font_id))?;

    if glyph_id >= u32::from(record.glyph_count) {
        return Err(OutlineError::GlyphNotFound { font_id, glyph_id });
    }

    let varied_font = if weight != 400 && !record.skrifa_font.axes().is_empty() {
        Some(
            record
                .skrifa_font
                .instance_builder()
                .variations([(skrifa::Tag::new(b"wght"), f32::from(weight.clamp(1, 1000)))])
                .build(),
        )
    } else {
        None
    };
    let active_font = varied_font.as_ref().unwrap_or(&record.skrifa_font);

    let glyphs = active_font.outline_glyphs();
    let Some(outline) = glyphs.get(GlyphId::new(glyph_id)) else {
        return Ok(GlyphOutline {
            font_id,
            glyph_id,
            units_per_em: record.units_per_em,
            commands: Vec::new(),
            bounds: None,
        });
    };

    let mut sink = NormalizedSink::new(record.units_per_em);
    let options = DrawOptions::new();
    outline
        .draw(&options, DrawMemory::Scratch, &mut sink)
        .map_err(|e| OutlineError::DrawFailed(e.to_string()))?;

    let bounds = if sink.has_points {
        Some(OutlineBounds {
            min_x: sink.min_x,
            min_y: sink.min_y,
            max_x: sink.max_x,
            max_y: sink.max_y,
        })
    } else {
        None
    };

    Ok(GlyphOutline {
        font_id,
        glyph_id,
        units_per_em: record.units_per_em,
        commands: sink.commands,
        bounds,
    })
}
