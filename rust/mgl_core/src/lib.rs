pub mod encoding;
pub mod font_registry;
pub mod layout;
pub mod line_breaker;
pub mod outline;
pub mod segmenter;
pub mod shaper;

/// Semantic version of the `mgl_core` layout engine.
pub const MGL_CORE_VERSION: &str = env!("CARGO_PKG_VERSION");

pub use encoding::{
    MglEncoding, MglEncodingMode, convert_encoding, detect_encoding, is_menksoft_char,
    is_menksoft_sticky, is_z52_char,
};
pub use font_registry::{FontError, FontRecord, FontRegistry};
pub use layout::{Affinity, HitTestResult, VerticalLayout};
pub use line_breaker::{
    ExternalMetrics, LayoutConfig, PageSlice, PositionedGlyph, PositionedRun, PositionedRunKind,
    Rect, Size, VerticalLineBreaker, VerticalLineMetrics, VerticalTextAlign, measure_size,
    paginate_shaped, paginate_text,
};
pub use outline::{
    GlyphOutline, OutlineBounds, OutlineCommand, OutlineError, extract_outline,
    extract_outline_with_weight,
};
pub use segmenter::{
    InlineObject, OpenTypeFeature, RunOrientation, ScriptKind, TextRun, TextRunKind,
    TextSpanInput, segment, segment_plain_text, segment_with_options,
};
pub use shaper::{
    FallbackRun, ParagraphShapeCache, ShapeCacheStats, ShapedGlyph, ShapedItem, ShapedParagraph,
    ShapedRun, shape_runs, shape_runs_cached,
};

/// Convenience helper performing end-to-end plain-text segmentation, shaping, and TB-LR layout.
pub fn layout_text(
    text: &str,
    font_size: f32,
    max_height: f32,
    registry: &FontRegistry,
    external: &ExternalMetrics,
) -> (ShapedParagraph, VerticalLayout) {
    let (spans, runs) = segment_plain_text(text, font_size);
    let shaped = shape_runs(text, &spans, &runs, registry);
    let config = LayoutConfig {
        max_height,
        default_font_size: font_size,
        ..LayoutConfig::default()
    };
    let layout = VerticalLineBreaker::layout(text, &shaped, external, &config);
    (shaped, layout)
}
