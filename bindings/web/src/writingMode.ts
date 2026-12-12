export type WritingMode = 'horizontal-tb' | 'vertical-lr' | 'auto';

/** Resolves `'auto'` purely in TypeScript without fetching or instantiating WASM. */
export function resolveWritingMode(text: string, mode: WritingMode): 'horizontal-tb' | 'vertical-lr' {
  if (mode !== 'auto') return mode;
  for (const ch of text) {
    const cp = ch.codePointAt(0)!;
    if (isSkippableLeading(cp)) continue;
    return isMongolianCodePoint(cp) ? 'vertical-lr' : 'horizontal-tb';
  }
  return 'horizontal-tb';
}

function isMongolianCodePoint(cp: number): boolean {
  return (cp >= 0x1800 && cp <= 0x18AF) || (cp >= 0x11660 && cp <= 0x1167F);
}

function isSkippableLeading(cp: number): boolean {
  if (cp <= 0x20 || cp === 0x00A0 || cp === 0x202F || (cp >= 0x2000 && cp <= 0x200F) || cp === 0x3000) {
    return true;
  }
  return (
    (cp >= 0x21 && cp <= 0x2F) ||
    (cp >= 0x3A && cp <= 0x40) ||
    (cp >= 0x5B && cp <= 0x60) ||
    (cp >= 0x7B && cp <= 0x7E)
  );
}
