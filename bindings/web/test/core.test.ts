import test from 'node:test';
import assert from 'node:assert/strict';

import { resolveWritingMode } from '../src/writingMode.ts';
import { Utf8Utf16Mapper } from '../src/utf8Utf16Mapper.ts';
import { unpackLayoutSnapshot, unpackPageSlices } from '../src/types.ts';

test('resolveWritingMode routes Mongolian vs non-Mongolian without WASM', () => {
  assert.equal(resolveWritingMode('Hello 中文 2026', 'auto'), 'horizontal-tb');
  assert.equal(resolveWritingMode('  "ᠮᠣᠩᠭᠣᠯ 中文', 'auto'), 'vertical-lr');
  assert.equal(resolveWritingMode('ᠮᠣᠩᠭᠣᠯ', 'horizontal-tb'), 'horizontal-tb');
});

test('Utf8Utf16Mapper handles Mongolian, NNBSP, CJK, and surrogate pairs', () => {
  const sample = 'ᠮᠣᠩ\u202Fᠤᠨ 𠮷𰻞 👨‍👩‍👧‍👦 🎯';
  const mapper = new Utf8Utf16Mapper(sample);
  const utf8Bytes = new TextEncoder().encode(sample);
  assert.equal(mapper.utf8Length, utf8Bytes.length);
  assert.equal(mapper.utf16ToUtf8(sample.length), utf8Bytes.length);
  assert.equal(mapper.utf8ToUtf16(utf8Bytes.length), sample.length);

  const emojiIdx = sample.indexOf('🎯');
  assert.equal(mapper.clampUtf16Boundary(emojiIdx + 1), emojiIdx);
});

test('unpackLayoutSnapshot decodes v0.2 compact Rust float buffer', () => {
  const raw = new Float32Array([
    // header (7 floats): width, height, lines, runs, glyphs, didExceedMaxLines, consumedByteEnd
    48, 120, 1, 1, 1, 0, 18,
    // line 0 (10 floats)
    0, 0, 18, 18, 0, 48, 120, 24, 0, 1,
    // run 0 (14 floats: includes centralSpineEm = 0.404)
    0, 18, 0, 0, 0, 24, 120, 0, 0, 1, 20, 0.404, 0, 1,
    // glyph 0 (8 floats)
    42, 0, 3, 24, 0, 18, 0, 0,
  ]);
  const layout = unpackLayoutSnapshot(raw, new Map());
  assert.equal(layout.width, 48);
  assert.equal(layout.didExceedMaxLines, false);
  assert.equal(layout.consumedByteEnd, 18);
  assert.equal(layout.lines.length, 1);
  assert.equal(layout.lines[0].runs[0].kind, 'glyphs');
  assert.ok(Math.abs(layout.lines[0].runs[0].centralSpineEm - 0.404) < 0.001);
  assert.equal(layout.lines[0].runs[0].glyphs[0].glyphId, 42);
});

test('unpackPageSlices decodes packed page slices', () => {
  const raw = new Float32Array([
    0, 0, 120, 4, 96, 300,
    1, 120, 250, 5, 120, 300,
  ]);
  const pages = unpackPageSlices(raw);
  assert.equal(pages.length, 2);
  assert.equal(pages[0].byteEnd, 120);
  assert.equal(pages[1].pageIndex, 1);
  assert.equal(pages[1].byteStart, 120);
  assert.equal(pages[1].lineCount, 5);
});
