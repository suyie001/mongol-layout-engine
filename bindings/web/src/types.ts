export interface MglTextStyle {
  fontFamily?: string;
  fontSize: number;
  weight?: number;
  italic?: boolean;
  lineHeightFactor?: number;
  color?: string;
}

export interface MglLayoutGlyph {
  glyphId: number;
  clusterStart: number;
  clusterEnd: number;
  x: number;
  y: number;
  advance: number;
  xOffset: number;
  yOffset: number;
}

export interface MglLayoutRun {
  byteStart: number;
  byteEnd: number;
  spanIndex: number;
  x: number;
  y: number;
  width: number;
  height: number;
  kind: 'glyphs' | 'fallback' | 'inline-object' | 'ellipsis';
  orientation: 'rotated' | 'upright' | 'tate-chu-yoko';
  refId: number;
  fontSize: number;
  centralSpineEm: number;
  glyphs: MglLayoutGlyph[];
  fallbackText?: string;
}

export interface MglLayoutLine {
  lineIndex: number;
  byteStart: number;
  byteEnd: number;
  rangeWithBreakEnd: number;
  x: number;
  width: number;
  height: number;
  centerBaselineX: number;
  runs: MglLayoutRun[];
}

export interface MglLayoutResult {
  width: number;
  height: number;
  didExceedMaxLines: boolean;
  consumedByteEnd: number;
  lines: MglLayoutLine[];
}

export interface MglPageSlice {
  pageIndex: number;
  byteStart: number;
  byteEnd: number;
  lineCount: number;
  width: number;
  height: number;
}

/** Unpacks the compact `Float32Array` produced by `WasmMglEngine.paginate`. */
export function unpackPageSlices(raw: Float32Array): MglPageSlice[] {
  const count = Math.floor(raw.length / 6);
  const out: MglPageSlice[] = new Array(count);
  for (let i = 0; i < count; i++) {
    const o = i * 6;
    out[i] = {
      pageIndex: raw[o] | 0,
      byteStart: raw[o + 1] | 0,
      byteEnd: raw[o + 2] | 0,
      lineCount: raw[o + 3] | 0,
      width: raw[o + 4],
      height: raw[o + 5],
    };
  }
  return out;
}

/** Unpacks the compact `Float32Array` produced by `WasmMglEngine.layout_snapshot`. */
export function unpackLayoutSnapshot(
  raw: Float32Array,
  fallbackTextById: Map<number, string>,
): MglLayoutResult {
  if (raw.length < 7) {
    return { width: 0, height: 0, didExceedMaxLines: false, consumedByteEnd: 0, lines: [] };
  }
  const width = raw[0];
  const height = raw[1];
  const lineCount = raw[2] | 0;
  const runCount = raw[3] | 0;
  const glyphCount = raw[4] | 0;
  const didExceedMaxLines = raw[5] > 0.5;
  const consumedByteEnd = raw[6] | 0;

  const linesOffset = 7;
  const runsOffset = linesOffset + lineCount * 10;
  const glyphsOffset = runsOffset + runCount * 14;

  const glyphs: MglLayoutGlyph[] = new Array(glyphCount);
  for (let gi = 0; gi < glyphCount; gi++) {
    const o = glyphsOffset + gi * 8;
    glyphs[gi] = {
      glyphId: raw[o] | 0,
      clusterStart: raw[o + 1] | 0,
      clusterEnd: raw[o + 2] | 0,
      x: raw[o + 3],
      y: raw[o + 4],
      advance: raw[o + 5],
      xOffset: raw[o + 6],
      yOffset: raw[o + 7],
    };
  }

  const runs: MglLayoutRun[] = new Array(runCount);
  for (let ri = 0; ri < runCount; ri++) {
    const o = runsOffset + ri * 14;
    const kindNum = raw[o + 7] | 0;
    const kind =
      kindNum === 0
        ? 'glyphs'
        : kindNum === 1
          ? 'fallback'
          : kindNum === 2
            ? 'inline-object'
            : 'ellipsis';
    const oriNum = raw[o + 8] | 0;
    const orientation = oriNum === 1 ? 'upright' : oriNum === 2 ? 'tate-chu-yoko' : 'rotated';
    const refId = raw[o + 9] | 0;
    const centralSpineEm = raw[o + 11];
    const gStart = raw[o + 12] | 0;
    const gCount = raw[o + 13] | 0;

    runs[ri] = {
      byteStart: raw[o] | 0,
      byteEnd: raw[o + 1] | 0,
      spanIndex: raw[o + 2] | 0,
      x: raw[o + 3],
      y: raw[o + 4],
      width: raw[o + 5],
      height: raw[o + 6],
      kind,
      orientation,
      refId,
      fontSize: raw[o + 10],
      centralSpineEm,
      glyphs: kind === 'glyphs' && gCount > 0 ? glyphs.slice(gStart, gStart + gCount) : [],
      fallbackText: kind === 'fallback' ? fallbackTextById.get(refId) : undefined,
    };
  }

  const lines: MglLayoutLine[] = new Array(lineCount);
  for (let li = 0; li < lineCount; li++) {
    const o = linesOffset + li * 10;
    const rStart = raw[o + 8] | 0;
    const rCount = raw[o + 9] | 0;
    lines[li] = {
      lineIndex: raw[o] | 0,
      byteStart: raw[o + 1] | 0,
      byteEnd: raw[o + 2] | 0,
      rangeWithBreakEnd: raw[o + 3] | 0,
      x: raw[o + 4],
      width: raw[o + 5],
      height: raw[o + 6],
      centerBaselineX: raw[o + 7],
      runs: rCount > 0 ? runs.slice(rStart, rStart + rCount) : [],
    };
  }

  return { width, height, didExceedMaxLines, consumedByteEnd, lines };
}
