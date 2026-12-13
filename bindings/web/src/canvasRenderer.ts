import type { MglLayoutResult, MglTextStyle } from './types.ts';

const CENTRAL_SPINE_EM = 0.40;

export interface OutlineProvider {
  extractOutline(fontId: number, glyphId: number): Float32Array;
}

/** LRU cache mapping `fontId:glyphId` to normalized 1-em `Path2D` instances. */
export class MglGlyphPathCache {
  private readonly maxEntries: number;
  private readonly cache = new Map<string, Path2D | null>();

  constructor(maxEntries = 4096) {
    this.maxEntries = maxEntries;
  }

  getOrLoad(provider: OutlineProvider, fontId: number, glyphId: number): Path2D | null {
    const key = `${fontId}:${glyphId}`;
    if (this.cache.has(key)) {
      const val = this.cache.get(key)!;
      this.cache.delete(key);
      this.cache.set(key, val);
      return val;
    }

    const raw = provider.extractOutline(fontId, glyphId);
    if (raw.length < 3 || raw[0] === 0) return null;
    const verbCount = raw[2] | 0;
    if (verbCount === 0) {
      this.insert(key, null);
      return null;
    }

    const path = new Path2D();
    let ci = 3 + verbCount;
    for (let vi = 0; vi < verbCount; vi++) {
      switch (raw[3 + vi] | 0) {
        case 0:
          path.moveTo(raw[ci], -raw[ci + 1]);
          ci += 2;
          break;
        case 1:
          path.lineTo(raw[ci], -raw[ci + 1]);
          ci += 2;
          break;
        case 2:
          path.quadraticCurveTo(raw[ci], -raw[ci + 1], raw[ci + 2], -raw[ci + 3]);
          ci += 4;
          break;
        case 3:
          path.bezierCurveTo(
            raw[ci], -raw[ci + 1],
            raw[ci + 2], -raw[ci + 3],
            raw[ci + 4], -raw[ci + 5],
          );
          ci += 6;
          break;
        case 4:
          path.closePath();
          break;
      }
    }
    this.insert(key, path);
    return path;
  }

  private insert(key: string, val: Path2D | null): void {
    if (this.cache.size >= this.maxEntries) {
      const oldest = this.cache.keys().next().value;
      if (oldest !== undefined) this.cache.delete(oldest);
    }
    this.cache.set(key, val);
  }

  clear(): void {
    this.cache.clear();
  }
}

/** Paints a laid-out TB-LR paragraph onto a standard HTML5 `CanvasRenderingContext2D`. */
export function drawVerticalLayout(
  ctx: CanvasRenderingContext2D,
  layout: MglLayoutResult,
  style: MglTextStyle,
  provider: OutlineProvider,
  pathCache: MglGlyphPathCache,
): void {
  const color = style.color ?? '#111827';
  ctx.fillStyle = color;

  for (const line of layout.lines) {
    for (const run of line.runs) {
      if (run.kind === 'glyphs') {
        const fs = run.fontSize;
        const spineShift = (run.centralSpineEm || CENTRAL_SPINE_EM) * fs;
        for (const g of run.glyphs) {
          const path = pathCache.getOrLoad(provider, run.refId, g.glyphId);
          if (!path) continue;
          ctx.save();
          ctx.translate(g.x, g.y + g.xOffset);
          ctx.rotate(Math.PI / 2);
          ctx.translate(0, spineShift - g.yOffset);
          ctx.scale(fs, fs);
          ctx.fill(path);
          ctx.restore();
        }
      } else if (run.kind === 'fallback' && run.fallbackText) {
        ctx.save();
        ctx.font = `${run.fontSize}px system-ui, sans-serif`;
        ctx.textBaseline = 'top';
        if (run.orientation === 'upright') {
          ctx.fillText(run.fallbackText, run.x, run.y);
        } else if (run.orientation === 'tate-chu-yoko') {
          const measuredW = ctx.measureText(run.fallbackText).width || run.width;
          const scaleX = measuredW > run.width && measuredW > 0 ? run.width / measuredW : 1;
          const dx = line.centerBaselineX - (measuredW * scaleX) * 0.5;
          ctx.translate(dx, run.y);
          if (scaleX < 1) ctx.scale(scaleX, 1);
          ctx.fillText(run.fallbackText, 0, 0);
        } else {
          ctx.translate(run.x + run.width, run.y);
          ctx.rotate(Math.PI / 2);
          ctx.fillText(run.fallbackText, 0, 0);
        }
        ctx.restore();
      }
    }
  }
}
