pub mod font_registry;

/// Semantic version of the `mgl_core` layout engine.
pub const MGL_CORE_VERSION: &str = "0.1.0";

pub use font_registry::{FontError, FontRecord, FontRegistry};
