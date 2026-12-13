# `@mongol-layout-engine/web` — WebAssembly + Canvas2D SDK

基于 Rust 核心排版引擎（`harfrust` + `skrifa` + `wasm-bindgen` 紧凑 TypedArray 接口，零 `serde`）与 HTML5 `CanvasRenderingContext2D` / `Path2D` 的传统蒙古文（TB-LR / `vertical-lr`）跨浏览器排版 SDK。

## 核心特性

- **极致轻量 WASM**：经 `opt-level = "z"` + LTO + `wasm-opt -Oz` 优化后，`mgl_wasm_bg.wasm` 仅 **874 KB 未压缩 / ~364 KB gzip**。
- **零 `serde` 扁平缓冲**：所有排版结果（列、Run、字形坐标、动态 `centralSpineEm`、分页切片、矢量轮廓）均通过紧凑 `Float32Array` 一次性跨 WASM 边界传输，避免 JS/WASM 频繁往返与 GC 抖动。
- **双引擎按需加载**：调用纯 JS 的 `resolveWritingMode(text, 'auto')` 判断非蒙文内容时无需加载 `.wasm`。
- **完整 v0.3 能力**：支持 OpenType 语言标签（`MNG`/`TOD`/`MCH`/`SIB`）、可变字体 `wght` 轴、纵中横（`tate-chu-yoko`）、首行/悬挂缩进、Tab 制表位、电子书分页（`paginate`）与缓存容量治理。

---

## 构建与测试

```bash
# 1. 构建优化后的 WASM 包（需要 wasm-pack 与 wasm32-unknown-unknown 目标）
bash scripts/build_wasm.sh
# 产物输出到 bindings/web/pkg/（含 mgl_wasm_bg.wasm、mgl_wasm.js、mgl_wasm.d.ts）

# 2. 运行单元测试 + 真实 WASM 端到端测试（Node 22+ 原生 TypeScript）
npm --prefix bindings/web test
```

---

## 使用案例

### 案例 1：浏览器端加载 WASM 并绘制到 Canvas2D

```ts
import init, { WasmMglEngine } from './pkg/mgl_wasm.js';
import {
  MglGlyphPathCache,
  drawVerticalLayout,
  resolveWritingMode,
  unpackLayoutSnapshot,
} from './src/index.ts';

async function renderMongolianToCanvas(
  canvas: HTMLCanvasElement,
  text: string,
  fontUrl: string,
) {
  // 1. 双引擎分流：非蒙文内容不加载 WASM
  if (resolveWritingMode(text, 'auto') === 'horizontal-tb') {
    const ctx = canvas.getContext('2d')!;
    ctx.font = '20px system-ui, sans-serif';
    ctx.fillText(text, 16, 32);
    return;
  }

  // 2. 初始化 WASM 并动态注册蒙文字体
  await init();
  const engine = new WasmMglEngine();
  const fontBytes = new Uint8Array(await (await fetch(fontUrl)).arrayBuffer());
  engine.register_font('NotoSansMongolian', 400, false, 0, true, fontBytes);

  // 3. Stage A：分段与整形（支持语言标签与自动纵中横）
  const shapedId = engine.itemize_and_shape_v2(
    text,
    'NotoSansMongolian',
    400,
    false,
    22,
    1.2,
    'MNG',
    2, // 自动将 1–2 位独立数字识别为纵中横（如 "12月8日"）
  );

  // 4. 测量系统回退片段（中/英/Emoji/纵中横数字）
  const ctx = canvas.getContext('2d')!;
  const rawFbs = engine.fallback_runs(shapedId);
  const utf8 = new TextEncoder().encode(text);
  const decoder = new TextDecoder();
  const fbTexts = new Map<number, string>();
  const extMetrics: number[] = [];

  for (let i = 0; i + 6 < rawFbs.length; i += 7) {
    const fbId = rawFbs[i] | 0;
    const bStart = rawFbs[i + 1] | 0;
    const bEnd = rawFbs[i + 2] | 0;
    const fontSize = rawFbs[i + 4];
    const ori = rawFbs[i + 6] | 0; // 0=Rotated, 1=Upright, 2=TateChuYoko
    const slice = decoder.decode(utf8.subarray(bStart, bEnd));
    fbTexts.set(fbId, slice);

    ctx.font = `${fontSize}px system-ui, sans-serif`;
    const w = Math.max(ctx.measureText(slice).width, 1);
    const h = fontSize * 1.2;
    if (ori === 1 || ori === 2) {
      extMetrics.push(fbId, w, h);
    } else {
      extMetrics.push(fbId, h, w);
    }
  }

  // 5. Stage B：执行 v0.3 TB-LR 断列排版（含首行/悬挂缩进、Tab、对齐）
  const layoutId = engine.layout_lines_v2(
    shapedId,
    new Float32Array(extMetrics),
    canvas.height - 32, // max_height
    Infinity,           // max_width
    0,                  // max_lines (0 = 不限)
    undefined,          // ellipsis (如 '᠁')
    0,                  // text_align (0=Start, 1=Center, 2=End, 3=Justify)
    6,                  // column_spacing
    14,                 // paragraph_spacing
    40,                 // first_line_indent
    20,                 // hanging_indent
    100,                // tab_size
    22,
    1.2,
    2,
  );

  // 6. 解包并在 Canvas2D 上绘制（带 Path2D LRU 缓存）
  const layout = unpackLayoutSnapshot(engine.layout_snapshot(layoutId), fbTexts);
  const pathCache = new MglGlyphPathCache(4096);
  drawVerticalLayout(
    ctx,
    layout,
    { fontFamily: 'NotoSansMongolian', fontSize: 22, color: '#111827' },
    { extractOutline: (f, g) => engine.extract_outline(f, g) },
    pathCache,
  );

  // 7. 释放 WASM 句柄
  engine.free_layout(layoutId);
  engine.free_shaped(shapedId);
  engine.free();
}
```

### 案例 2：Web 电子书流式分页

```ts
import { unpackPageSlices } from './src/index.ts';

const rawPages = engine.paginate(
  shapedId,
  new Float32Array(extMetrics),
  640, // pageWidth
  480, // pageHeight
  20,  // defaultFontSize
  1.2, // defaultLineHeightFactor
  6,   // columnSpacing
  14,  // paragraphSpacing
);
const pages = unpackPageSlices(rawPages);
console.log(`总页数: ${pages.length}`, pages[0]);
```

### 案例 3：Node.js 服务端 / 自动化测试加载

```ts
import fs from 'node:fs';
import { initSync, WasmMglEngine } from './pkg/mgl_wasm.js';

initSync({ module: fs.readFileSync('./pkg/mgl_wasm_bg.wasm') });
const engine = new WasmMglEngine();
console.log('Engine version:', engine.version());
engine.free();
```
