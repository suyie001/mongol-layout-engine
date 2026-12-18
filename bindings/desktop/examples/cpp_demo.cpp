#include <cmath>
#include <cstring>
#include <fstream>
#include <iostream>
#include <string>
#include <vector>

#include "mgl_ffi.h"

int main(int argc, char** argv) {
    const std::string font_path =
        argc > 1 ? argv[1] : "../../assets/fonts/NotoSansMongolian-Regular.ttf";

    std::ifstream file(font_path, std::ios::binary | std::ios::ate);
    if (!file) {
        std::cerr << "Failed to open font: " << font_path << "\n";
        return 1;
    }
    const std::streamsize size = file.tellg();
    file.seekg(0, std::ios::beg);
    std::vector<uint8_t> font_bytes(static_cast<size_t>(size));
    if (!file.read(reinterpret_cast<char*>(font_bytes.data()), size)) {
        std::cerr << "Failed to read font bytes\n";
        return 1;
    }

    std::cout << "mgl_ffi version: " << mgl_version() << "\n";

    const std::string family = "NotoSansMongolian";
    const uint32_t font_id = mgl_font_register_ex(
        reinterpret_cast<const uint8_t*>(family.data()),
        family.size(),
        400,
        false,
        0,
        true,
        font_bytes.data(),
        font_bytes.size());
    if (font_id == 0) {
        std::cerr << "mgl_font_register_ex failed\n";
        return 1;
    }

    const std::string text =
        "ᠮᠣᠩᠭᠣᠯ\xE2\x80\xAFᠤᠨ ᠪᠢᠴᠢᠭ\xE2\x80\xAFᠲᠦ 2026 传统蒙古文 C++";
    const std::string lang = "MNG";

    MglSpanInput span{};
    span.byte_start = 0;
    span.byte_end = static_cast<uint32_t>(text.size());
    span.font_family_utf8 = reinterpret_cast<const uint8_t*>(family.data());
    span.font_family_len = family.size();
    span.font_id = font_id;
    span.weight = 400;
    span.italic = false;
    span.font_size = 24.0f;
    span.line_height_factor = 1.35f;
    span.language_utf8 = reinterpret_cast<const uint8_t*>(lang.data());
    span.language_len = lang.size();
    span.tate_chu_yoko = false;

    MglShapedHandle* shaped = mgl_itemize_and_shape_v2(
        reinterpret_cast<const uint8_t*>(text.data()),
        text.size(),
        &span,
        1,
        2);  // auto Tate-chu-yoko for 1..2 digit numbers

    const uintptr_t fb_count = mgl_shaped_fallback_count(shaped);
    const MglFallbackRunC* fbs = mgl_shaped_fallbacks_ptr(shaped);
    std::vector<MglExternalMetricC> metrics;
    metrics.reserve(fb_count);
    for (uintptr_t i = 0; i < fb_count; ++i) {
        MglExternalMetricC m{};
        m.fallback_id = fbs[i].id;
        m.width = fbs[i].font_size * 1.1f;
        m.height = fbs[i].font_size * 1.2f;
        metrics.push_back(m);
    }

    MglLayoutConfigC cfg{};
    cfg.max_height = 220.0f;
    cfg.max_width = INFINITY;
    cfg.max_lines = 0;
    cfg.text_align = 0;  // Start
    cfg.column_spacing = 6.0f;
    cfg.paragraph_spacing = 12.0f;
    cfg.default_font_size = 24.0f;
    cfg.default_line_height_factor = 1.35f;
    cfg.caret_thickness = 2.0f;

    MglLayoutHandle* layout = mgl_layout_lines_v2(
        shaped,
        metrics.empty() ? nullptr : metrics.data(),
        metrics.size(),
        &cfg);

    const MglLayoutViewC view = mgl_layout_view(layout);
    std::cout << "Laid out " << view.lines_len << " TB-LR columns ("
              << view.width << " x " << view.height << " px)\n";

    // Extract normalized 1-em vector outline for the first Mongolian glyph.
    for (uintptr_t ri = 0; ri < view.runs_len; ++ri) {
        const MglRunC& run = view.runs[ri];
        if (run.kind == 0 && run.glyph_count > 0) {
            const MglGlyphC& g = view.glyphs[run.glyph_start];
            MglOutlineHandle* outline = mgl_extract_outline_with_weight(run.ref_id, g.glyph_id, 400);
            const MglOutlineViewC ov = mgl_outline_view(outline);
            std::cout << "First glyph #" << g.glyph_id
                      << " central_spine_em=" << run.central_spine_em
                      << " outline_verbs=" << ov.verbs_len << "\n";
            mgl_outline_free(outline);
            break;
        }
    }

    // Stream-paginate the shaped text into fixed page rectangles.
    MglPageListHandle* pages = mgl_paginate(
        shaped,
        metrics.empty() ? nullptr : metrics.data(),
        metrics.size(),
        120.0f,
        220.0f,
        &cfg);
    std::cout << "Paginated into " << mgl_page_list_len(pages) << " page(s)\n";

    mgl_page_list_free(pages);
    mgl_layout_free(layout);
    mgl_shaped_free(shaped);
    mgl_font_unregister(font_id);
    return 0;
}
