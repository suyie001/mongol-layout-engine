export enum MglWritingMode {
  HorizontalTb = 'horizontal-tb',
  VerticalLr = 'vertical-lr',
  Auto = 'auto',
}

/** Pure ArkTS writing-mode resolver (zero N-API / libmgl_ffi.so load on horizontal-tb). */
export function resolveWritingMode(text: string, mode: MglWritingMode): MglWritingMode {
  if (mode !== MglWritingMode.Auto) {
    return mode;
  }
  for (let i = 0; i < text.length; i++) {
    const cp = text.codePointAt(i) ?? 0;
    if (cp > 0xFFFF) i++;
    if (cp <= 0x20 || cp === 0x00A0 || cp === 0x202F || cp === 0x3000) {
      continue;
    }
    if ((cp >= 0x1800 && cp <= 0x18AF) || (cp >= 0x11660 && cp <= 0x1167F)) {
      return MglWritingMode.VerticalLr;
    }
    return MglWritingMode.HorizontalTb;
  }
  return MglWritingMode.HorizontalTb;
}
