use std::path::PathBuf;

use harfrust::{Buffer, Direction, Font, Script, ShapeOptions, ShaperFont, Tag, shape};
use mgl_core::FontRegistry;

#[test]
fn loads_noto_sans_mongolian_and_shapes_basic_phrase() {
    let manifest_dir = PathBuf::from(env!("CARGO_MANIFEST_DIR"));
    let font_path = manifest_dir.join("../../example/assets/fonts/NotoSansMongolian-Regular.ttf");
    let bytes = std::fs::read(&font_path)
        .unwrap_or_else(|e| panic!("failed to read {}: {e}", font_path.display()));

    let mut registry = FontRegistry::new();
    let font_id = registry
        .register("NotoSansMongolian".to_owned(), 400, false, bytes.clone())
        .expect("register NotoSansMongolian");
    let record = registry.get(font_id).expect("registered record");

    // Noto Sans Mongolian v3.002 full TTF contains > 1500 glyphs and 1000 UPM.
    assert!(
        record.glyph_count > 1500,
        "unexpected glyph_count: {}",
        record.glyph_count
    );
    assert_eq!(record.units_per_em, 1000);

    let hr_font = Font::new(bytes, 0).expect("harfrust Font::new");
    let shaper_font = ShaperFont::new(&hr_font);

    for sample in ["ᠮᠣᠩᠭᠣᠯ ᠪᠢᠴᠢᠭ", "ᠮᠣᠩᠭᠣᠯ\u{202F}ᠤᠨ"] {
        let mut buffer = Buffer::new();
        buffer.push_str(sample);
        buffer.set_direction(Direction::LeftToRight);
        buffer.set_script(Script::from_iso15924_tag(Tag::new(b"Mong")));
        shape(&shaper_font, &mut buffer, ShapeOptions::default()).expect("shape mongolian");

        let infos = buffer.glyph_infos();
        assert!(!infos.is_empty(), "empty glyph output for {sample}");
        assert!(
            infos.iter().all(|g| g.glyph_id != 0),
            "unexpected .notdef glyph in {sample}: {:?}",
            infos.iter().map(|g| g.glyph_id).collect::<Vec<_>>()
        );
    }

    assert!(registry.unregister(font_id));
    assert!(registry.is_empty());
}
