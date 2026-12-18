import type { MglLayoutLine, MglLayoutResult, MglTextStyle } from './types.ts';
import type { Utf8Utf16Mapper } from './utf8Utf16Mapper.ts';
import {
  drawVerticalLayout,
  MglGlyphPathCache,
  type OutlineProvider,
} from './canvasRenderer.ts';

export interface MglRect {
  x: number;
  y: number;
  width: number;
  height: number;
}

export interface MglCanvasPaintState {
  selectionStart: number;
  selectionEnd: number;
  composingStart?: number;
  composingEnd?: number;
  showCaret?: boolean;
  selectionColor?: string;
  caretColor?: string;
  composingColor?: string;
}

function isWordSeparator(ch: string): boolean {
  if (ch === '\u202F') return false; // NNBSP binds Mongolian stem + case suffix
  return /\s|[,.!?;:()\[\]{}"'«»《》（），。！？；：᠂᠃᠄᠅]/.test(ch);
}

/** Double-click word boundary in UTF-16 code units, preserving `U+202F` (NNBSP) clusters. */
export function wordBoundaryAt(text: string, utf16Offset: number): [number, number] {
  const len = text.length;
  if (len === 0) return [0, 0];
  let idx = Math.max(0, Math.min(utf16Offset, len - 1));
  if (isWordSeparator(text[idx])) {
    return [idx, Math.min(len, idx + 1)];
  }
  let start = idx;
  while (start > 0 && !isWordSeparator(text[start - 1])) start--;
  let end = idx + 1;
  while (end < len && !isWordSeparator(text[end])) end++;
  return [start, end];
}

function findLineForX(lines: MglLayoutLine[], x: number): MglLayoutLine | null {
  if (lines.length === 0) return null;
  let best = lines[0];
  let bestDist = Infinity;
  for (const line of lines) {
    if (x >= line.x && x <= line.x + line.width) return line;
    const cx = line.x + line.width * 0.5;
    const dist = Math.abs(x - cx);
    if (dist < bestDist) {
      bestDist = dist;
      best = line;
    }
  }
  return best;
}

/** Hit-tests a canvas point `(x, y)` in TB-LR layout coordinates and returns a UTF-16 offset. */
export function hitTestLayout(
  layout: MglLayoutResult,
  mapper: Utf8Utf16Mapper,
  x: number,
  y: number,
): number {
  const line = findLineForX(layout.lines, x);
  if (!line || line.runs.length === 0) return mapper.utf8ToUtf16(layout.consumedByteEnd);

  if (y <= line.runs[0].y) return mapper.utf8ToUtf16(line.byteStart);
  if (y >= line.height) return mapper.utf8ToUtf16(line.byteEnd);

  for (const run of line.runs) {
    if (y < run.y) return mapper.utf8ToUtf16(run.byteStart);
    if (y >= run.y && y <= run.y + run.height) {
      if (run.kind === 'glyphs' && run.glyphs.length > 0) {
        for (const g of run.glyphs) {
          if (y <= g.y + g.advance * 0.5) {
            return mapper.utf8ToUtf16(g.clusterByte);
          }
        }
        return mapper.utf8ToUtf16(run.byteEnd);
      }
      const ratio = run.height > 0 ? Math.max(0, Math.min(1, (y - run.y) / run.height)) : 0;
      const startU16 = mapper.utf8ToUtf16(run.byteStart);
      const endU16 = mapper.utf8ToUtf16(run.byteEnd);
      return mapper.clampUtf16Boundary(Math.round(startU16 + (endU16 - startU16) * ratio));
    }
  }
  return mapper.utf8ToUtf16(line.byteEnd);
}

/** Computes the horizontal TB-LR caret bar rect for a UTF-16 offset. */
export function caretRectForOffset(
  layout: MglLayoutResult,
  mapper: Utf8Utf16Mapper,
  utf16Offset: number,
  fallbackFontSize = 22,
): MglRect {
  const byteOff = mapper.utf16ToUtf8(utf16Offset);
  const caretThickness = 2;

  for (const line of layout.lines) {
    if (byteOff >= line.byteStart && byteOff <= line.byteEnd) {
      if (byteOff === line.byteEnd) {
        return { x: line.x + 2, y: line.height, width: Math.max(8, line.width - 4), height: caretThickness };
      }
      for (const run of line.runs) {
        if (byteOff >= run.byteStart && byteOff <= run.byteEnd) {
          if (run.kind === 'glyphs' && run.glyphs.length > 0) {
            for (const g of run.glyphs) {
              if (g.clusterByte >= byteOff) {
                return { x: line.x + 2, y: g.y, width: Math.max(8, line.width - 4), height: caretThickness };
              }
            }
            return { x: line.x + 2, y: run.y + run.height, width: Math.max(8, line.width - 4), height: caretThickness };
          }
          const span = Math.max(1, run.byteEnd - run.byteStart);
          const ratio = Math.max(0, Math.min(1, (byteOff - run.byteStart) / span));
          return {
            x: line.x + 2,
            y: run.y + run.height * ratio,
            width: Math.max(8, line.width - 4),
            height: caretThickness,
          };
        }
      }
      return { x: line.x + 2, y: 0, width: Math.max(8, line.width - 4), height: caretThickness };
    }
  }

  return { x: 2, y: 0, width: fallbackFontSize * 1.2, height: caretThickness };
}

/** Computes per-column vertical highlight rectangles for a UTF-16 selection range. */
export function selectionRectsForRange(
  layout: MglLayoutResult,
  mapper: Utf8Utf16Mapper,
  startUtf16: number,
  endUtf16: number,
): MglRect[] {
  const lo = Math.min(startUtf16, endUtf16);
  const hi = Math.max(startUtf16, endUtf16);
  if (hi <= lo) return [];

  const startByte = mapper.utf16ToUtf8(lo);
  const endByte = mapper.utf16ToUtf8(hi);
  const rects: MglRect[] = [];

  for (const line of layout.lines) {
    if (line.byteEnd <= startByte || line.byteStart >= endByte) continue;
    let top = line.byteStart >= startByte ? 0 : line.height;
    let bottom = line.byteEnd <= endByte ? line.height : 0;

    for (const run of line.runs) {
      if (run.byteEnd <= startByte || run.byteStart >= endByte) continue;
      if (run.kind === 'glyphs' && run.glyphs.length > 0) {
        for (const g of run.glyphs) {
          if (g.clusterByte >= startByte && g.clusterByte < endByte) {
            top = Math.min(top, g.y);
            bottom = Math.max(bottom, g.y + g.advance);
          }
        }
      } else {
        const span = Math.max(1, run.byteEnd - run.byteStart);
        const r0 = Math.max(0, (startByte - run.byteStart) / span);
        const r1 = Math.min(1, (endByte - run.byteStart) / span);
        top = Math.min(top, run.y + run.height * r0);
        bottom = Math.max(bottom, run.y + run.height * r1);
      }
    }

    if (bottom > top) {
      rects.push({ x: line.x, y: top, width: line.width, height: bottom - top });
    }
  }

  return rects;
}

/** Draws selection highlights, composing side underline, and horizontal caret bar onto Canvas2D. */
export function drawVerticalSelectionAndCaret(
  ctx: CanvasRenderingContext2D,
  layout: MglLayoutResult,
  mapper: Utf8Utf16Mapper,
  state: MglCanvasPaintState,
  fallbackFontSize = 22,
): void {
  if (state.selectionEnd > state.selectionStart) {
    ctx.save();
    ctx.fillStyle = state.selectionColor ?? 'rgba(59, 130, 246, 0.28)';
    for (const r of selectionRectsForRange(layout, mapper, state.selectionStart, state.selectionEnd)) {
      ctx.fillRect(r.x, r.y, r.width, r.height);
    }
    ctx.restore();
  }

  if (
    state.composingStart !== undefined &&
    state.composingEnd !== undefined &&
    state.composingEnd > state.composingStart
  ) {
    ctx.save();
    ctx.strokeStyle = state.composingColor ?? '#2563eb';
    ctx.lineWidth = 2;
    for (const r of selectionRectsForRange(layout, mapper, state.composingStart, state.composingEnd)) {
      ctx.beginPath();
      ctx.moveTo(r.x + r.width - 1, r.y);
      ctx.lineTo(r.x + r.width - 1, r.y + r.height);
      ctx.stroke();
    }
    ctx.restore();
  }

  if (state.showCaret && state.selectionStart === state.selectionEnd) {
    const caret = caretRectForOffset(layout, mapper, state.selectionEnd, fallbackFontSize);
    ctx.save();
    ctx.fillStyle = state.caretColor ?? '#1d4ed8';
    ctx.fillRect(caret.x, caret.y, caret.width, caret.height);
    ctx.restore();
  }
}

export interface MglCanvasEditorOptions {
  canvas: HTMLCanvasElement;
  style: MglTextStyle;
  padding?: number;
  layoutFn: (text: string, maxHeight: number, style: MglTextStyle) => {
    layout: MglLayoutResult;
    mapper: Utf8Utf16Mapper;
  };
  outlineProvider: OutlineProvider;
  pathCache?: MglGlyphPathCache;
  onChange?: (text: string) => void;
}

/**
 * Interactive browser Canvas2D editor backed by a hidden `<textarea>` IME proxy.
 * Supports click caret placement, drag selection, double-click NNBSP word selection,
 * IME composition, clipboard copy/cut/paste, and TB-LR arrow keys.
 */
export class MglCanvasEditor {
  private readonly canvas: HTMLCanvasElement;
  private readonly textarea: HTMLTextAreaElement;
  private readonly pathCache: MglGlyphPathCache;
  private readonly padding: number;
  private readonly layoutFn: MglCanvasEditorOptions['layoutFn'];
  private readonly outlineProvider: OutlineProvider;
  private readonly onChange?: (text: string) => void;

  public style: MglTextStyle;
  private text = '';
  private selStart = 0;
  private selEnd = 0;
  private compStart = -1;
  private compEnd = -1;
  private isFocused = false;
  private isDragging = false;
  private dragAnchor = 0;
  private lastLayout: MglLayoutResult | null = null;
  private lastMapper: Utf8Utf16Mapper | null = null;

  constructor(options: MglCanvasEditorOptions) {
    this.canvas = options.canvas;
    this.style = { ...options.style };
    this.padding = options.padding ?? 16;
    this.layoutFn = options.layoutFn;
    this.outlineProvider = options.outlineProvider;
    this.pathCache = options.pathCache ?? new MglGlyphPathCache();
    this.onChange = options.onChange;

    this.textarea = document.createElement('textarea');
    this.textarea.setAttribute('aria-label', 'Traditional Mongolian vertical text editor');
    Object.assign(this.textarea.style, {
      position: 'fixed',
      opacity: '0',
      pointerEvents: 'none',
      width: '1px',
      height: '1px',
      top: '0',
      left: '0',
    });
    document.body.appendChild(this.textarea);

    this.bindEvents();
  }

  getText(): string {
    return this.text;
  }

  setText(newText: string): void {
    this.text = newText;
    this.textarea.value = newText;
    this.selStart = Math.min(this.selStart, newText.length);
    this.selEnd = Math.min(this.selEnd, newText.length);
    this.render();
  }

  getSelection(): [number, number] {
    return [this.selStart, this.selEnd];
  }

  setSelection(start: number, end: number): void {
    const lo = Math.max(0, Math.min(start, end, this.text.length));
    const hi = Math.max(0, Math.min(Math.max(start, end), this.text.length));
    this.selStart = lo;
    this.selEnd = hi;
    this.textarea.setSelectionRange(lo, hi);
    this.render();
  }

  render(): MglLayoutResult | null {
    const ctx = this.canvas.getContext('2d');
    if (!ctx) return null;
    const dpr = window.devicePixelRatio || 1;
    const cssW = this.canvas.clientWidth || 640;
    const cssH = this.canvas.clientHeight || 360;
    if (this.canvas.width !== Math.round(cssW * dpr) || this.canvas.height !== Math.round(cssH * dpr)) {
      this.canvas.width = Math.round(cssW * dpr);
      this.canvas.height = Math.round(cssH * dpr);
    }

    const maxH = Math.max(40, cssH - this.padding * 2);
    const { layout, mapper } = this.layoutFn(this.text, maxH, this.style);
    this.lastLayout = layout;
    this.lastMapper = mapper;

    ctx.save();
    ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
    ctx.clearRect(0, 0, cssW, cssH);
    ctx.translate(this.padding, this.padding);

    drawVerticalSelectionAndCaret(
      ctx,
      layout,
      mapper,
      {
        selectionStart: this.selStart,
        selectionEnd: this.selEnd,
        composingStart: this.compStart >= 0 ? this.compStart : undefined,
        composingEnd: this.compEnd >= 0 ? this.compEnd : undefined,
        showCaret: this.isFocused,
      },
      this.style.fontSize,
    );
    drawVerticalLayout(ctx, layout, this.style, this.outlineProvider, this.pathCache);
    ctx.restore();
    return layout;
  }

  destroy(): void {
    this.textarea.remove();
  }

  private canvasPoint(e: PointerEvent | MouseEvent): [number, number] {
    const rect = this.canvas.getBoundingClientRect();
    return [e.clientX - rect.left - this.padding, e.clientY - rect.top - this.padding];
  }

  private bindEvents(): void {
    this.canvas.addEventListener('pointerdown', (e) => {
      this.textarea.focus();
      if (!this.lastLayout || !this.lastMapper) return;
      const [x, y] = this.canvasPoint(e);
      const offset = hitTestLayout(this.lastLayout, this.lastMapper, x, y);
      this.isDragging = true;
      this.dragAnchor = offset;
      this.setSelection(offset, offset);
    });

    this.canvas.addEventListener('pointermove', (e) => {
      if (!this.isDragging || !this.lastLayout || !this.lastMapper) return;
      const [x, y] = this.canvasPoint(e);
      const offset = hitTestLayout(this.lastLayout, this.lastMapper, x, y);
      this.setSelection(this.dragAnchor, offset);
    });

    window.addEventListener('pointerup', () => {
      this.isDragging = false;
    });

    this.canvas.addEventListener('dblclick', (e) => {
      if (!this.lastLayout || !this.lastMapper) return;
      const [x, y] = this.canvasPoint(e);
      const offset = hitTestLayout(this.lastLayout, this.lastMapper, x, y);
      const [s, end] = wordBoundaryAt(this.text, offset);
      this.setSelection(s, end);
    });

    this.textarea.addEventListener('focus', () => {
      this.isFocused = true;
      this.render();
    });

    this.textarea.addEventListener('blur', () => {
      this.isFocused = false;
      this.render();
    });

    this.textarea.addEventListener('compositionstart', () => {
      this.compStart = this.textarea.selectionStart ?? this.selStart;
      this.compEnd = this.compStart;
    });

    this.textarea.addEventListener('compositionupdate', (e) => {
      this.compEnd = this.compStart + (e.data?.length ?? 0);
      this.syncFromTextarea();
    });

    this.textarea.addEventListener('compositionend', () => {
      this.compStart = -1;
      this.compEnd = -1;
      this.syncFromTextarea();
    });

    this.textarea.addEventListener('input', () => {
      this.syncFromTextarea();
    });

    this.textarea.addEventListener('keydown', (e) => {
      if (!this.lastLayout || !this.lastMapper) return;
      if (e.key === 'ArrowDown' || e.key === 'ArrowUp') {
        e.preventDefault();
        const cur = e.key === 'ArrowDown' ? this.selEnd : this.selStart;
        const next = e.key === 'ArrowDown'
          ? this.lastMapper.nextCodePointOffset(cur)
          : this.lastMapper.previousCodePointOffset(cur);
        if (e.shiftKey) {
          this.setSelection(e.key === 'ArrowDown' ? this.selStart : next, e.key === 'ArrowDown' ? next : this.selEnd);
        } else {
          this.setSelection(next, next);
        }
      } else if (e.key === 'ArrowLeft' || e.key === 'ArrowRight') {
        e.preventDefault();
        const caret = caretRectForOffset(this.lastLayout, this.lastMapper, this.selEnd, this.style.fontSize);
        const step = Math.max(caret.width, this.style.fontSize * (this.style.lineHeightFactor ?? 1.4));
        const targetX = e.key === 'ArrowRight' ? caret.x + caret.width * 0.5 + step : Math.max(0, caret.x + caret.width * 0.5 - step);
        const next = hitTestLayout(this.lastLayout, this.lastMapper, targetX, caret.y);
        this.setSelection(e.shiftKey ? this.selStart : next, next);
      }
    });
  }

  private syncFromTextarea(): void {
    this.text = this.textarea.value;
    this.selStart = this.textarea.selectionStart ?? this.text.length;
    this.selEnd = this.textarea.selectionEnd ?? this.text.length;
    this.render();
    this.onChange?.(this.text);
  }
}
