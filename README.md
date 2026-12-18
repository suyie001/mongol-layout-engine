# mongol_layout_engine

面向 **Flutter、Apple（iOS / macOS / IMK）、Android、Web（WASM）与 Desktop（Windows / Linux C/C++）** 的传统蒙古文（TB-LR / `vertical-lr`）跨端排版与编辑引擎。核心采用纯 Rust 轻量栈（`harfrust` + `skrifa` + 紧凑 C-ABI / JNI / WASM），直接对接各端原生矢量渲染管线，兼顾 **出版级排版精度、原生级交互体验、极限包体控制与全端像素级一致**。

---

## 1. Why We Do It?（为什么做 `mongol-layout-engine`？）

传统蒙古文是全球极少数采用 **自上而下、列从左向右（TB-LR / `vertical-lr`）** 书写的连写文字，同时包含复杂的上下文变形、词干-格后缀粘连控制符（`U+202F` NNBSP、`U+180E` MVS、`FVS1–FVS4`）以及大量中蒙英数与 Emoji 混排需求。在现有开发生态（尤其是 Flutter 与移动/桌面端）中，常见实现都存在明显短板：

- **整体旋转横排文本（`RotatedBox` / `Canvas.rotate(90°)` / 纯 Dart 旋转封装）**：多列顺序反转为 TB-RL（或依赖脆弱 Hack），汉字与 Emoji 横躺无法正立，中轴线错位，光标、选区与输入法候选框坐标全部失真。
- **WebView / HTML CSS `writing-mode: vertical-lr`**：单实例常驻内存 50–150 MB，冷启动数百毫秒，无法进入 iOS 48 MB 键盘扩展、macOS IMK 候选窗或列表高刷场景；不同系统 WebView 对 `U+202F`、FVS 与竖排标点表现割裂。
- **系统原生文本控件（CoreText / Android `TextView`）**：Android `StaticLayout` 原生不支持 TB-LR 竖排；Apple CoreText 竖排面向中日韩 TB-RL（列从右向左）而非蒙古文 TB-LR；跨平台与跨系统版本断行差异极大。
- **传统 C++ 重型引擎自研（HarfBuzz + FreeType + ICU + 自研光栅化）**：单端体积动辄膨胀 10–30 MB+，交叉编译与内存安全维护成本高，且重复实现了平台 GPU 光栅化。

因此我们选择 **“~1 MB 纯 Rust 共享排版内核 + 平台原生矢量绘制”**：Rust 只做最擅长的分段、OpenType 塑形、断行禁则、中轴对齐、流式分页与字形轮廓提取，渲染与交互直接复用 Flutter Canvas（及其他端 CoreGraphics / Android Canvas / Web Canvas2D）。

### 与其他传统蒙古文竖排方案对比

| 维度 | 整体旋转方案<br>（`RotatedBox` / 纯 Dart 封装） | WebView / CSS<br>`vertical-lr` | 平台原生控件<br>（CoreText / `TextView`） | C++ 重型引擎自研<br>（HarfBuzz + FreeType + ICU） | **`mongol-layout-engine`**<br>（Rust `harfrust`+`skrifa` + 原生绘制） |
| --- | --- | --- | --- | --- | --- |
| **TB-LR 列序正确性** | ❌ 易反序或依赖 Hack | ⚠️ 各浏览器内核细节有差异 | ❌ Android 无原生支持；CoreText 为 TB-RL | ✅ 需从零自研全部逻辑 | ✅ **原生 TB-LR（`+Y` 列内 / `+X` 跨列）** |
| **中蒙英 Emoji 混排与纵中横** | ❌ 汉字/Emoji 横躺、中轴错位 | ⚠️ 跨端基线与纵中横不一致 | ❌ 不支持统一中轴混排 | ✅ 需自行实现回退与对齐 | ✅ **自动提取 `U+180A` 中轴、汉字/Emoji 正立、纵中横与三级 `.notdef` 回退** |
| **`U+202F` / MVS / FVS / 禁则** | ❌ 依赖横排断词器，易劈裂后缀 | ⚠️ 旧版 WebView 易断错或显示控制符虚线框 | ❌ 跨系统行为不可控 | ✅ 需额外维护规则与 ICU 数据 | ✅ **严格保护 NNBSP/MVS/FVS、避头尾禁则、自动抑制 Noto v3 诊断虚线框** |
| **编辑 / IME / 桌面鼠标 / 无障碍** | ❌ 选区、光标、IME 坐标失真 | ⚠️ 与原生手势/输入法联动生硬 | ❌ 无法覆盖双端 | ⚠️ 需逐端手写编辑交互 | ✅ **原生光标/选区/IME 几何 + 桌面横置光标鼠标拖选 + Undo/Redo + 无障碍** |
| **跨端排版一致性** | ❌ 高度依赖宿主文本引擎 | ⚠️ 受系统 WebView 内核版本影响 | ❌ iOS / Android 完全割裂 | ✅ 一致但维护成本高 | ✅ **Flutter / Apple / Android / Windows / Web 共享同一份 Rust 内核** |
| **内存与包体控制** | ✅ 较轻 | ❌ 50–150 MB 内存 | ✅ 零增量 | ❌ 10–30 MB+ 增量体积 | ✅ **无 ICU/FreeType/捆绑字体；WASM 364 KB gzip / Android 3-ABI AAR 1.9 MB** |

### 实测性能与包体数据对比（Release）

> 以下 `mongol-layout-engine` 数据均为本仓库 Release 构建实测基线（可通过 `cargo test --release` 与各端测试复现）；对比栏为对应技术路线的典型工程量级参考。

| 指标 | `mongol-layout-engine` 实测（Release） | 典型 WebView / CSS 方案 | 典型无缓存全量重排 / C++ 重型栈 |
| --- | --- | --- | --- |
| **1,620 字中蒙英 Emoji 混排全量布局** | **2.39 ms**（`< 5 ms` 目标，稳跑 120fps） | 首次挂载与布局常见 **50–300 ms+** | 无分段落缓存时每次编辑全量重排 |
| **20 段落（1,350 字）单字符编辑增量重排** | **0.11 ms**（`ParagraphShapeCache` 命中率 >98%） | DOM Reflow 通常 **5–30 ms** | 全量重排耗时随全文线性增长 |
| **100,000+ 字电子书长章节流式分页** | **~10 ms**（零字形缓冲实例化，`< 50 ms` 目标） | 大 DOM 分栏常见 **数百 ms 至数秒** | 全量生成字形后切页内存峰值高 |
| **二进制 / 产物增量体积** | • macOS `libmgl_ffi.dylib`：**1.05 MB / ~550 KB gzip**<br>• Android 3-ABI Release AAR：**1.9 MB**<br>• Web `mgl_wasm_bg.wasm`：**874 KB / ~364 KB gzip** | 依赖系统 WebView（常驻 **50–150 MB** 内存） | HarfBuzz + FreeType + ICU 常见 **10–30 MB+** |
| **强制捆绑字体 / 横排模式加载开销** | **0 KB 强制字体**；横排模式（`horizontalTb` / 非蒙文 `auto`）**0 字节 FFI 加载** | 需打包或网络加载字体；进程常驻 | 常捆绑重字体与 ICU 数据 |

---

## 2. What Is It?（它是什么？）

`mongol_layout_engine` 是一套 **纯 Rust 共享排版底座 + 全平台原生渲染/编辑 SDK（Flutter / Apple / Android / Web / Desktop C/C++）** 的传统蒙古文排版与编辑全家桶，开箱提供从底层测量到高层阅读器/编辑器的完整能力：

- **双引擎 `WritingMode` 零开销自动分流**：
  - `WritingMode.horizontalTb`（及非蒙文 `WritingMode.auto`）直接透传给 Flutter 原生 `Text` / `SelectableRegion` / `EditableText`，**完全不加载 Rust 动态库**。
  - `WritingMode.verticalLr`（及含蒙文/蒙科立 PUA 的 `WritingMode.auto`）进入 Rust 排版内核 + Flutter 矢量渲染层。
- **出版级竖排排版与多字体管理**：
  - 支持 `VerticalTextAlign`（`start` / `center` / `end` / `justify`）、`maxLines` / `ellipsis`（`᠁`）、避头尾禁则、中蒙混排竖排标点旋转与 `vert` 特性、纵中横（Tate-chu-yoko）、首行/悬挂缩进、制表位、OpenType 语言标签（`MNG`/`TOD`/`MCH`/`SIB`）与可变字体 `wght` 字重轴。
  - 自动提取字体 `U+180A`（或蒙科立 `U+E26C`）Nirugu 轮廓中轴（`central_spine_em`），自动抑制 Noto Sans Mongolian v3 孤立控制符诊断虚线框。
  - **包体零强制字体**：通过 `MglFontRegistry.registerAsset` / `registerBytes` / `registerFile` 按需加载任意标准 Unicode OpenType 蒙文字体（`.ttf` / `.otf` / `.ttc`），支持同段 `TextSpan` 混排与动态卸载。
  - **三级缺字（`.notdef`）动态回退**：Tier 1 指定蒙文字体 → Tier 2 Rust 回退链 → Tier 3 Flutter 系统 `ui.Paragraph`（带 LRU 缓存），完整保留 `𠮷`、`𰻞`、`👨‍👩‍👧‍👦` 等代理对与 ZWJ Emoji。
- **完整的桌面与移动端竖排编辑闭环（`MglTextField` & `MglSelectableText`）**：
  - 支持按选区独立多样式 `TextSpan`（含实线/波浪下划线、中心删除线、合成加粗/斜体）、`TextInputClient` IME 几何上报、横向短线闪烁光标、内置 100 步 Undo/Redo 历史栈（`MglTextEditingController`）与 `Semantics` 无障碍。
  - **macOS / Windows 桌面体验**：横向 I-beam 悬停光标（`SystemMouseCursors.verticalText`）、无触屏蓝点手柄、左键直接拖选 / 双击选整词（保 `U+202F`）/ 三击选整段 / `Shift+点击` 扩选、右键菜单与完整快捷键（`Cmd/Ctrl+Z/Shift+Z/Y/A/C/X/V`、`Option+方向键/Backspace`、`Cmd+方向键/Backspace`）。
  - **iOS / Android 移动体验**：双端触屏手柄、长按空白处不强制选字直接弹粘贴菜单、双击不劈裂 `U+202F` 选词。
- **开箱即用的高层组件与扩展**：
  - `MglTextPainter`：对标 Flutter `TextPainter`，可直接用于 `CustomPainter` 测量、分页切片绘制与命中测试。
  - `MglPaginator` & `MglBookReader`：十万字级流式分页（~10 ms）与虚拟化电子书阅读器（支持竖排封面、块级/全屏/行内 `WidgetSpan` 插图、竖排图注、目录与多主题）。
  - `MglRubyText`：传统蒙古文竖排旁注（侧边西里尔/拉丁/汉语注音）。
  - `MglEncodingConverter`（Cargo Feature `legacy-encodings`，默认开启，增量仅 ~16 KB，可编译期裁剪）：支持 **Unicode ↔ 蒙科立（Menksoft PUA）↔ Z52** 双向转码、自动识别，以及「转码渲染 / 原码直渲」双模式对比。
- **Dart Build Hooks（Native Assets）**：通过 [bindings/flutter/hook/build.dart](bindings/flutter/hook/build.dart) 自动完成 macOS / iOS / Android / Windows / Linux 的 Rust 增量编译与打包，无需手动拷贝动态库。

---

## 3. How To Do It?（按平台选择快速上手）

> 默认展开 **Flutter** 示例；点击下方任意原生平台即可展开对应语言的完整接入代码（点击标题可折叠/切换）。

<details open>
<summary><strong>🟦 Flutter（默认展开 · Dart Build Hooks 全自动构建）</strong> — <a href="bindings/flutter/README.md">完整文档</a></summary>

### 1) 注册蒙文字体（包体零强制字体）

```dart
import 'package:mongol_layout_engine/mongol_layout_engine.dart';

await MglFontRegistry.registerAsset(
  family: 'MongolRegular',
  assetPath: 'assets/fonts/NotoSansMongolian-Regular.ttf',
  isDefault: true,
);
```

### 2) 双引擎竖排显示（`TextSpan` / `WidgetSpan` / 纵中横 / 编码切换）

```dart
MglText.rich(
  TextSpan(
    style: const TextStyle(fontFamily: 'MongolRegular', fontSize: 22),
    children: [
      const TextSpan(text: 'ᠮᠣᠩᠭᠣᠯ\u{202F}ᠤᠨ ᠪᠢᠴᠢᠭ 2026 传统蒙古文 🎯 '),
      WidgetSpan(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
          child: const Text('Badge'),
        ),
      ),
    ],
  ),
  writingMode: WritingMode.auto,
  verticalTextAlign: VerticalTextAlign.justify,
  autoTateChuYokoDigits: 2,
);
```

### 3) 竖排编辑（选区富文本 + Undo/Redo + 桌面横置光标鼠标选字）

```dart
final controller = MglTextEditingController(
  text: 'ᠮᠣᠩᠭᠣᠯ\u{202F}ᠤᠨ ᠪᠢᠴᠢᠭ\u{202F}ᠲᠦ',
);

MglTextField(
  controller: controller,
  writingMode: WritingMode.verticalLr,
  verticalTextAlign: VerticalTextAlign.start,
  style: const TextStyle(fontFamily: 'MongolRegular', fontSize: 22),
  hintText: 'ᠮᠣᠩᠭᠣᠯ ᠪᠢᠴᠢᠭ...',
);

// 编程式撤销 / 复原（桌面端原生支持 Cmd/Ctrl+Z、Cmd/Ctrl+Shift+Z）
if (controller.canUndo) controller.undo();
if (controller.canRedo) controller.redo();
```

### 4) 电子书阅读器（封面 + 插图 + 10 万字流式分页）、竖排旁注与编码互转

```dart
// 虚拟化电子书阅读器
MglBookReader(
  fontFamily: 'MongolRegular',
  document: MglBookDocument(
    cover: const MglBookCover(title: 'ᠮᠣᠩᠭᠣᠯ ᠨᠣᠮ', author: 'ᠵᠣᠬᠢᠶᠠᠭᠴᠢ'),
    chapters: [
      MglBookChapter(
        title: 'Chapter 1',
        blocks: [
          MglBookTextBlock(chapterText),
          MglBookImageBlock(
            imageBuilder: (_) => Image.asset('assets/images/steppe.png', fit: BoxFit.cover),
            caption: 'ᠵᠢᠷᠤᠭ 1 · 草原晨曦',
          ),
        ],
      ),
    ],
  ),
);

// 侧边旁注（Ruby）
const MglRubyText(
  baseStyle: TextStyle(fontFamily: 'MongolRegular', fontSize: 22),
  segments: [
    MglRubySegment(base: 'ᠮᠣᠩᠭᠣᠯ', ruby: 'монгол'),
    MglRubySegment(base: 'ᠪᠢᠴᠢᠭ', ruby: 'бичиг'),
  ],
);

// Unicode <-> 蒙科立 (Menksoft) <-> Z52 编码互转与转码/直渲对比
final menksoft = MglEncodingConverter.convert(
  'ᠮᠣᠩᠭᠣᠯ\u{202F}ᠤᠨ ᠪᠢᠴᠢᠭ',
  from: MglEncoding.unicode,
  to: MglEncoding.menksoft,
);
MglText(
  menksoft,
  writingMode: WritingMode.verticalLr,
  encoding: MglEncoding.menksoft,
  encodingMode: MglEncodingMode.transcodeToUnicode, // 或 MglEncodingMode.directRender
);
```

</details>

<details>
<summary><strong>🍎 Apple（macOS / iOS / IMK — SwiftPM + CoreGraphics / UIKit / AppKit / SwiftUI）</strong> — <a href="bindings/apple/README.md">完整文档</a></summary>

```swift
import MongolLayoutEngine
import SwiftUI

// 1. 注册蒙文字体
let fontData = try Data(contentsOf: fontURL)
try MglFontRegistry.shared.registerFont(
    family: "NotoSansMongolian",
    data: fontData,
    isDefault: true
)

// 2. SwiftUI 双引擎显示 / 编辑（也可直接使用 AppKit MglNSLabel / MglNSTextView 或 UIKit MglLabel / MglTextView）
struct ContentView: View {
    @State private var text = "ᠮᠣᠩᠭᠣᠯ\u{202F}ᠤᠨ ᠪᠢᠴᠢᠭ 2026 🎯"
    var body: some View {
        MglTextField(text: $text, writingMode: .verticalLr)
    }
}

// 3. 离屏 @3x PNG 卡片导出（适合输入法分享图 / 电子书封面）
let pngData = try MglImageExporter.exportPNG(
    text: "ᠮᠣᠩᠭᠣᠯ\u{202F}ᠤᠨ ᠪᠢᠴᠢᠭ",
    style: MglTextStyle(fontFamily: "NotoSansMongolian", fontSize: 28),
    maxHeight: 420,
    scale: 3.0
)
```

</details>

<details>
<summary><strong>🤖 Android（Kotlin / View / Jetpack Compose + 三架构 Release AAR）</strong> — <a href="bindings/android/README.md">完整文档</a></summary>

```kotlin
import dev.mongollayout.engine.core.MglFontRegistry
import dev.mongollayout.engine.core.MglTextStyle
import dev.mongollayout.engine.core.WritingMode
import dev.mongollayout.engine.compose.MglText

// 1. 从 assets 注册蒙文字体
val fontBytes = context.assets.open("fonts/NotoSansMongolian-Regular.ttf").use { it.readBytes() }
MglFontRegistry.registerFont("NotoSansMongolian", fontBytes, isDefault = true)

// 2. Jetpack Compose 双引擎渲染（也提供原生 View：MglTextView / MglEditText 与 MglImageExporter）
MglText(
    text = "ᠮᠣᠩᠭᠣᠯ\u202Fᠤᠨ ᠪᠢᠴᠢᠭ 传统蒙古文 2026 🎯",
    writingMode = WritingMode.AUTO,
    style = MglTextStyle(fontFamily = "NotoSansMongolian", fontSizePx = 56f),
)
```

</details>

<details>
<summary><strong>🌐 Web（WebAssembly ~364 KB gzip + Canvas2D — TypeScript）</strong> — <a href="bindings/web/README.md">完整文档</a></summary>

```ts
import init, { WasmMglEngine } from '@mongol-layout-engine/web/pkg/mgl_wasm.js';
import {
  MglGlyphPathCache,
  drawVerticalLayout,
  unpackLayoutSnapshot,
} from '@mongol-layout-engine/web';

await init();
const engine = new WasmMglEngine();
const fontBytes = new Uint8Array(await (await fetch('/fonts/NotoSansMongolian-Regular.ttf')).arrayBuffer());
engine.register_font('NotoSansMongolian', 400, false, 0, true, fontBytes);

const shapedId = engine.itemize_and_shape_v2(
  'ᠮᠣᠩᠭᠣᠯ\u202Fᠤᠨ ᠪᠢᠴᠢᠭ 2026 🎯',
  'NotoSansMongolian', 400, false, 24, 1.35, 'MNG', 2,
);
const layoutId = engine.layout_lines_v2(shapedId, new Float32Array(0), 360, Infinity, 0, undefined, 0, 6, 12, 0, 0, 0, 24, 1.35, 0);
const layout = unpackLayoutSnapshot(engine.layout_snapshot(layoutId), new Map());

drawVerticalLayout(ctx, layout, { fontFamily: 'NotoSansMongolian', fontSize: 24 }, {
  extractOutline: (fId, gId) => engine.extract_outline(fId, gId),
}, new MglGlyphPathCache());
```

</details>

<details>
<summary><strong>🖥️ Desktop（Windows / Linux — C / C++17 + CMake）</strong> — <a href="bindings/desktop/CMakeLists.txt">CMake 配置</a></summary>

```cpp
#include "mgl_ffi.h"

// 注册字体 -> 两阶段排版 -> 提取归一化矢量字形轮廓 / 流式分页
uint32_t font_id = mgl_font_register_ex(
    (const uint8_t*)"NotoSansMongolian", 17, 400, false, 0, true,
    font_bytes.data(), font_bytes.size());
MglShapedHandle* shaped = mgl_itemize_and_shape_v2(
    (const uint8_t*)text.data(), text.size(), &span, 1, 2);
MglLayoutHandle* layout = mgl_layout_lines_v2(shaped, metrics.data(), metrics.size(), &cfg);
MglLayoutViewC view = mgl_layout_view(layout);
```

完整可运行示例见 [bindings/desktop/examples/cpp_demo.cpp](bindings/desktop/examples/cpp_demo.cpp)。

</details>

### 各端 SDK 文档与产物总览

| 平台 | 技术栈与产物 | 说明文档与示例 |
| --- | --- | --- |
| **Flutter** | Dart Build Hooks (`@Native` FFI) + 完整编辑/阅读器/旁注/编码切换 | [bindings/flutter/README.md](bindings/flutter/README.md) |
| **Apple (macOS / iOS)** | SwiftPM + `MglFfi.xcframework` + AppKit / UIKit (`UITextInput`) / SwiftUI / IMK / `MglImageExporter` | [bindings/apple/README.md](bindings/apple/README.md) |
| **Android** | Kotlin + View (`MglEditText`) / Compose + 三架构 `libmgl_jni.so` + Release AAR (~1.9 MB) | [bindings/android/README.md](bindings/android/README.md) |
| **Web (WASM)** | `wasm-bindgen` + `mgl_wasm_bg.wasm` (~364 KB gzip) + Canvas2D + 浏览器交互 Demo | [bindings/web/README.md](bindings/web/README.md) |
| **Desktop (C/C++)** | `mgl_ffi.h` C-ABI + CMake C++17 示例 | [bindings/desktop/CMakeLists.txt](bindings/desktop/CMakeLists.txt) |

---

## 4. 传统蒙古文软件生态（Mongolian Software Ecosystem）

`mongol-layout-engine` 是整套现代传统蒙古文软件栈的**排版与视觉交互底座**，与周边基础库及终端产品协同工作：

```mermaid
flowchart TB
  subgraph Core["基础内核层（Rust 共享核心）"]
    MLE["mongol-layout-engine<br/>TB-LR 跨端排版与编辑引擎（开源）"]
    MF["mgl-foundation<br/>编码规范化 / 词典 / 形态学 / L1 纠错"]
  end

  subgraph System["系统输入与 AI 能力层"]
    IME["mgl-ime<br/>跨平台传统蒙古文输入法核心与宿主"]
    AI["传统蒙古文 STT & OCR（私密项目）<br/>语音转传统蒙文 / 拍照识蒙文"]
  end

  subgraph Apps["终端应用层"]
    NOTE["Ulgei Mongol Editor 竖排记事本（私密项目）<br/>macOS / Windows / Android 富文本笔记应用"]
  end

  MF --> IME
  MF --> AI
  MLE --> IME
  MLE --> NOTE
  AI -.->|"STT / OCR 智能输入扩展"| NOTE
  AI -.->|"语音 / 识图协同"| IME
```

| 项目 / 产品 | 定位与职责 | 公开状态 / 链接 |
| --- | --- | --- |
| **`mongol-layout-engine`**（本仓库） | 传统蒙古文 TB-LR 跨端排版、渲染与编辑引擎（Flutter 主力 + Apple / Android / Windows / Web） | 开源 · [GitHub](https://github.com/suyie001/mongol-layout-engine) |
| **`mgl-foundation`** | 传统蒙古文共享基础设施（Unicode 15.1 / UTN #57 / Baiti 规范化、`.mgldict` 词典、黏着语形态学与 L1 确定性纠错） | 基础核心库（配套生态仓库） |
| **`mgl-ime`** | 现代跨平台传统蒙古文输入法核心与原生宿主（macOS IMK / iOS / Android / Windows），基于 `mongol-layout-engine` 渲染竖排候选窗 | 跨平台输入法（配套生态仓库） |
| **Ulgei Mongol Editor（竖排记事本）** | 基于 `mongol-layout-engine` 打造的 macOS / Windows / Android 传统蒙古文竖排富文本笔记与写作应用（选区样式、插图、Todo、编码对比实验室） | **私密项目** · 产品主页与下载链接（待上线后补充） |
| **传统蒙古文 STT / OCR** | 传统蒙古文语音转文字（ASR/STT）与拍照图文识别（OCR）引擎，赋能输入法与记事本智能录入 | **私密项目** · 产品主页与体验链接（待上线后补充） |

---

## 5. 仓库结构与开发命令

```text
mongol-layout-engine/
├── rust/                  # 共享 Rust 核心（mgl_core / mgl_ffi / mgl_jni / mgl_wasm）
├── assets/fonts/          # 共享测试基准字体（不随任何 SDK 本体强制打包）
├── scripts/               # 跨端构建脚本（XCFramework / Android JNI / WASM）
├── docs/                  # 架构设计、路线图、测试语料与规范文档
└── bindings/
    ├── flutter/           # Flutter SDK（主力，Dart Build Hooks + example/）
    ├── apple/             # Apple 原生 SDK（macOS AppKit/IMK + iOS UIKit/SwiftUI）
    ├── android/           # Android 原生 SDK（Kotlin + Compose / View + AAR）
    ├── web/               # Web WASM + Canvas2D TypeScript SDK + 浏览器 Demo
    ├── desktop/           # Windows / Linux C/C++17 示例
    └── harmonyos/         # HarmonyOS 扩展脚手架
```

```bash
# 运行 Rust 核心引擎与 C-ABI 测试（含 1,620 字性能基准、增量缓存与编码转换测试）
cargo test --manifest-path rust/Cargo.toml
cargo test --release --manifest-path rust/Cargo.toml -- --nocapture

# 如修改了 rust/mgl_ffi/src/lib.rs 导出签名，重新生成 Dart 绑定
cargo build --release --manifest-path rust/Cargo.toml -p mgl_ffi
(cd bindings/flutter && dart run ffigen --config ffigen.yaml)

# 运行 Flutter 静态分析、单元测试与 Golden 视觉回归测试（自动触发 hook/build.dart）
(cd bindings/flutter && flutter analyze && flutter test)

# 运行 Flutter 示例工程
(cd bindings/flutter/example && flutter run -d macos)
```

## 架构文档

- [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md)
- [docs/ROADMAP.md](docs/ROADMAP.md)
- [docs/TEST_CORPUS.md](docs/TEST_CORPUS.md)
- [docs/RESOURCES.md](docs/RESOURCES.md)
- [CHANGELOG.md](CHANGELOG.md)
