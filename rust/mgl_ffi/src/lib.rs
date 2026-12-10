use std::ffi::c_char;
use std::slice;
use std::sync::{OnceLock, RwLock};

use mgl_core::FontRegistry;

static REGISTRY: OnceLock<RwLock<FontRegistry>> = OnceLock::new();

fn registry() -> &'static RwLock<FontRegistry> {
    REGISTRY.get_or_init(|| RwLock::new(FontRegistry::new()))
}

/// Returns a static NUL-terminated UTF-8 version string for the `mgl_ffi` library.
#[unsafe(no_mangle)]
pub extern "C" fn mgl_version() -> *const c_char {
    c"0.1.0".as_ptr()
}

/// Registers an OpenType font from UTF-8 family name and raw font bytes.
///
/// Returns a positive `font_id` on success, or `0` on invalid input or invalid font data.
///
/// # Safety
/// `family_utf8` must be valid for `family_len` bytes, and `data_ptr` must be valid for `data_len` bytes.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn mgl_font_register(
    family_utf8: *const u8,
    family_len: usize,
    weight: u16,
    italic: bool,
    data_ptr: *const u8,
    data_len: usize,
) -> u32 {
    if family_utf8.is_null() || data_ptr.is_null() || family_len == 0 || data_len == 0 {
        return 0;
    }

    let family_bytes = unsafe { slice::from_raw_parts(family_utf8, family_len) };
    let Ok(family) = std::str::from_utf8(family_bytes) else {
        return 0;
    };
    let font_bytes = unsafe { slice::from_raw_parts(data_ptr, data_len) }.to_vec();

    let Ok(mut guard) = registry().write() else {
        return 0;
    };
    guard
        .register(family.to_owned(), weight, italic, font_bytes)
        .unwrap_or(0)
}

/// Unregisters a previously registered font by `font_id`.
#[unsafe(no_mangle)]
pub extern "C" fn mgl_font_unregister(font_id: u32) -> bool {
    let Ok(mut guard) = registry().write() else {
        return false;
    };
    guard.unregister(font_id)
}

/// Returns the number of currently registered fonts.
#[unsafe(no_mangle)]
pub extern "C" fn mgl_font_count() -> u32 {
    let Ok(guard) = registry().read() else {
        return 0;
    };
    u32::try_from(guard.len()).unwrap_or(u32::MAX)
}

/// Returns the glyph count (`maxp.numGlyphs`) of the registered font, or `0` if not found.
#[unsafe(no_mangle)]
pub extern "C" fn mgl_font_glyph_count(font_id: u32) -> u32 {
    let Ok(guard) = registry().read() else {
        return 0;
    };
    guard.get(font_id).map(|f| u32::from(f.glyph_count)).unwrap_or(0)
}

/// Clears all registered fonts from memory.
#[unsafe(no_mangle)]
pub extern "C" fn mgl_font_clear_all() {
    if let Ok(mut guard) = registry().write() {
        guard.clear();
    }
}
