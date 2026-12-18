import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

import { unpackLayoutSnapshot, unpackPageSlices } from '../src/types.ts';
import { Utf8Utf16Mapper } from '../src/utf8Utf16Mapper.ts';
import {
  caretRectForOffset,
  hitTestLayout,
  selectionRectsForRange,
  wordBoundaryAt,
} from '../src/editorController.ts';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const pkgDir = path.resolve(__dirname, '../pkg');
const wasmPath = path.join(pkgDir, 'mgl_wasm_bg.wasm');
const jsGluePath = path.join(pkgDir, 'mgl_wasm.js');
const fontPath = path.resolve(__dirname, '../../../assets/fonts/NotoSansMongolian-Regular.ttf');

const hasWasmBuild = fs.existsSync(wasmPath) && fs.existsSync(jsGluePath);

test('WASM end-to-end: font register, v0.3 Tate-chu-yoko, indents, pagination & outline', { skip: !hasWasmBuild }, async () => {
  const mod = await import(jsGluePath);
  const wasmBytes = fs.readFileSync(wasmPath);
  mod.initSync({ module: wasmBytes });

  const engine = new mod.WasmMglEngine();
  try {
    assert.ok(engine.version().startsWith('0.'));

    const fontBytes = fs.readFileSync(fontPath);
    const fontId = engine.register_font('NotoSansMongolian', 400, false, 0, true, fontBytes);
    assert.ok(fontId > 0);
    assert.equal(engine.font_count(), 1);

    const text = '12月8日\tᠮᠣᠩᠭᠣᠯ\u202Fᠤᠨ ᠪᠢᠴᠢᠭ 🎯';
    const shapedId = engine.itemize_and_shape_v2(
      text,
      'NotoSansMongolian',
      700,
      false,
      20.0,
      1.2,
      'MNG',
      2,
    );
    assert.ok(shapedId > 0);

    const rawFbs = engine.fallback_runs(shapedId);
    const extMetrics: number[] = [];
    const fbTexts = new Map<number, string>();
    const utf8 = new TextEncoder().encode(text);
    const decoder = new TextDecoder();
    for (let i = 0; i + 6 < rawFbs.length; i += 7) {
      const fbId = rawFbs[i] | 0;
      const bStart = rawFbs[i + 1] | 0;
      const bEnd = rawFbs[i + 2] | 0;
      fbTexts.set(fbId, decoder.decode(utf8.subarray(bStart, bEnd)));
      extMetrics.push(fbId, 22.0, 22.0);
    }
    const extArr = new Float32Array(extMetrics);

    const layoutId = engine.layout_lines_v2(
      shapedId,
      extArr,
      300.0,
      Infinity,
      0,
      undefined,
      0,
      4.0,
      8.0,
      32.0, // first_line_indent
      16.0, // hanging_indent
      100.0, // tab_size
      20.0,
      1.2,
      2.0,
    );
    const snap = engine.layout_snapshot(layoutId);
    const layout = unpackLayoutSnapshot(snap, fbTexts);

    assert.ok(layout.lines.length >= 2);
    assert.ok(Math.abs(layout.lines[0].runs[0].y - 32.0) < 0.05);
    assert.ok(Math.abs(layout.lines[1].runs[0].y - 16.0) < 0.05);
    assert.ok(layout.lines[0].runs.some((r) => r.orientation === 'tate-chu-yoko'));

    const glyphRun = layout.lines.flatMap((l) => l.runs).find((r) => r.kind === 'glyphs');
    assert.ok(glyphRun && glyphRun.glyphs.length > 0);
    assert.ok(Math.abs(glyphRun.centralSpineEm - 0.404) < 0.02);

    // Extract normalized outline with Variable Font weight coordinate.
    const outline = engine.extract_outline_with_weight(fontId, glyphRun.glyphs[0].glyphId, 700);
    assert.equal(outline[0], 1);
    assert.ok(outline[2] > 0);

    // Measure size & paginate.
    const sz = engine.measure_size(shapedId, extArr, 120.0, Infinity, 0, 4.0, 8.0, 20.0, 1.2);
    assert.ok(sz[0] > 0 && sz[1] > 0);

    const pages = unpackPageSlices(engine.paginate(shapedId, extArr, 60.0, 120.0, 20.0, 1.2, 4.0, 8.0));
    assert.ok(pages.length >= 1);
    assert.equal(pages[0].byteStart, 0);
    assert.equal(pages[pages.length - 1].byteEnd, utf8.length);

    // Cache memory governance.
    engine.shape_cache_set_capacity(32);
    engine.shape_cache_clear();

    // Editor geometry: hitTest, caretRect, multi-column selectionRects, and NNBSP wordBoundary.
    const mapper = new Utf8Utf16Mapper(text);
    const caret = caretRectForOffset(layout, mapper, 0, 20.0);
    assert.ok(caret.width > 0 && caret.height > 0);
    const hit0 = hitTestLayout(layout, mapper, layout.lines[0].x + 2, 1);
    assert.equal(hit0, 0);
    const selRects = selectionRectsForRange(layout, mapper, 0, text.length);
    assert.ok(selRects.length >= 2);
    const nnbspIdx = text.indexOf('\u202F');
    const [wStart, wEnd] = wordBoundaryAt(text, nnbspIdx);
    assert.equal(text.slice(wStart, wEnd), 'ᠮᠣᠩᠭᠣᠯ\u202Fᠤᠨ');

    engine.free_layout(layoutId);
    engine.free_shaped(shapedId);
  } finally {
    engine.free();
  }
});
