import test from 'node:test';
import assert from 'node:assert/strict';

import { resolveWritingMode } from '../src/writingMode.ts';
import { Utf8Utf16Mapper } from '../src/utf8Utf16Mapper.ts';
import { unpackLayoutSnapshot } from '../src/types.ts';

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

test('unpackLayoutSnapshot decodes compact Rust float buffer', () => {
  const raw = new Float32Array([
    // header: width, height, lines, runs, glyphs
    48, 120, 1, 1, 1,
    // line 0
    0, 0, 18, 18, 0, 48, 120, 24, 0, 1,
    // run 0 (glyphs)
    0, 18, 0, 0, 0, 24, 120, 0, 0, 1, 20, 0, 1,
    // glyph 0
    42, 0, 3, 24, 0, 18, 0, 0,
  ]);
  const layout = unpackLayoutSnapshot(raw, new Map());
  assert.equal(layout.width, 48);
  assert.equal(layout.lines.length, 1);
  assert.equal(layout.lines[0].runs[0].kind, 'glyphs');
  assert.equal(layout.lines[0].runs[0].glyphs[0].glyphId, 42);
});
