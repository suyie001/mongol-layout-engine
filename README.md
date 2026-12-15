# mongol_layout_engine

面向 **Flutter、Apple（iOS / macOS / IMK）、Android 与 Web（WASM）** 的传统蒙古文（TB-LR / `vertical-lr`）跨端排版与编辑引擎。核心采用纯 Rust 轻量栈（`harfrust` + `skrifa` + 紧凑 C-ABI / JNI / WASM），上层直接对接各平台原生矢量渲染与交互控件，内置 **双引擎 `WritingMode` 零开销分流**、**多蒙文字体动态注册**、**中蒙英 Emoji 三级缺字动态回退** 与 **十万字级流式分页**。

## 为什么做 `mongol-layout-engine`？

传统蒙古文是全球极少数采用 **自上而下、列从左向右（TB-LR / `vertical-lr`）** 书写的连写文字，同时包含复杂的上下文变形、词干-格后缀粘连控制符（`U+202F` NNBSP、`U+180E` MVS、`FVS1–FVS4`）以及大量中蒙英数与 Emoji 混排需求。在现有跨端与原生开发生态中，几乎所有常见实现都存在结构性短板：

- **整体旋转横排文本（`RotatedBox` / `Canvas.rotate(90°)` / 简单旋转封装）**：会把多列顺序翻转成 TB-RL（或需要各种逆序 Hack），汉字与 Emoji 横躺无法正立，中轴线不齐，且光标、选区与输入法候选框坐标全部失真。
- **WebView / HTML `writing-mode: vertical-lr`**：单实例常驻内存动辄 50–150 MB，首屏冷启动需数百毫秒，无法在 iOS 48 MB 键盘扩展、macOS IMK 候选窗或列表高刷场景使用；且 Android WebView 与 iOS WebKit 对 `U+202F`、FVS 与竖排标点的行为并不一致。
- **系统原生文本控件（CoreText / Android `TextView`）**：Android `StaticLayout` 原生不支持 TB-LR 竖排；Apple CoreText 的竖排模式面向中日韩 TB-RL（列从右向左），并非蒙古文 TB-LR；不同系统版本与厂商 ROM 断行和连写结果差异极大。
- **自研传统 C++ 重型引擎（HarfBuzz + FreeType + ICU + 自研光栅化）**：单端体积轻松膨胀 10–30 MB+，跨端交叉编译和内存安全维护成本极高，且重复实现了系统 GPU 矢量光栅化管线。

因此我们构建了 `mongol-layout-engine`：**用不到 1 MB 级别的纯 Rust 共享排版内核**统一五端（Flutter / iOS / macOS / Android / Web）的断行、塑形、中轴对齐与分页几何，再把字形轮廓与回退文本交给各平台原生渲染器（Flutter Canvas / CoreGraphics / Android Canvas / Web Canvas2D）绘制，兼得 **排版精度、原生性能、极限包体与全端像素级一致**。

### 与其他传统蒙古文竖排方案对比

| 维度 | 整体旋转方案<br>（`RotatedBox` / 纯 Dart 封装） | WebView / CSS<br>`vertical-lr` | 平台原生控件<br>（CoreText / `TextView`） | C++ 重型引擎自研<br>（HarfBuzz + FreeType + ICU） | **`mongol-layout-engine`**<br>（Rust `harfrust`+`skrifa` + 原生绘制） |
| --- | --- | --- | --- | --- | --- |
| **TB-LR 列序正确性** | ❌ 易反序或依赖 Hack | ⚠️ 各浏览器内核细节有差异 | ❌ Android 无原生支持；CoreText 为 TB-RL | ✅ 需从零自研全部逻辑 | ✅ **原生 TB-LR（`+Y` 列内 / `+X` 跨列）** |
| **中蒙英 Emoji 混排与纵中横** | ❌ 汉字/Emoji 横躺、中轴错位 | ⚠️ 跨端基线与纵中横不一致 | ❌ 不支持统一中轴混排 | ✅ 需自行实现回退与对齐 | ✅ **自动提取 `U+180A` 中轴、汉字/Emoji 正立、纵中横与三级 `.notdef` 回退** |
| **`U+202F` / MVS / FVS / 禁则** | ❌ 依赖横排断词器，易劈裂后缀 | ⚠️ 旧版 WebView 易断错或显示控制符虚线框 | ❌ 跨系统行为不可控 | ✅ 需额外维护规则与 ICU 数据 | ✅ **严格保护 NNBSP/MVS/FVS、避头尾禁则、自动抑制 Noto v3 诊断虚线框** |
| **编辑 / IME / 无障碍** | ❌ 选区、光标、IME 坐标失真 | ⚠️ 与原生手势/输入法联动生硬 | ❌ 无法覆盖双端 | ⚠️ 需逐端手写编辑交互 | ✅ **原生级光标/选区/IME 几何上报 + VoiceOver / TalkBack / Semantics** |
| **跨端排版一致性** | ❌ 高度依赖宿主文本引擎 | ⚠️ 受系统 WebView 内核版本影响 | ❌ iOS / Android 完全割裂 | ✅ 一致但维护成本高 | ✅ **Flutter / Apple / Android / Web 共享同一份 Rust 内核** |
| **内存与包体控制** | ✅ 较轻 | ❌ 50–150 MB 内存（无法进 iOS 扩展/输入法） | ✅ 零增量 | ❌ 10–30 MB+ 增量体积 | ✅ **无 ICU/FreeType/捆绑字体；WASM 364 KB gzip / Android 3-ABI AAR 1.9 MB** |

### 实测性能与包体数据对比（Release）

> 以下 `mongol-layout-engine` 数据均为本仓库 Release 构建实测基线（可通过 `cargo test --release` 与各端测试直接复现）；对比栏为对应技术路线的典型工程量级参考。

| 指标 | `mongol-layout-engine` 实测（Release） | 典型 WebView / CSS 方案 | 典型无缓存全量重排 / C++ 重型栈 |
| --- | --- | --- | --- |
| **1,620 字中蒙英 Emoji 混排全量布局**<br>（`segment + shape + layout`） | **2.39 ms**（`< 5 ms` 目标，稳跑 120fps 帧预算内） | 首次挂载与布局常见 **50–300 ms+** | 无分段落缓存时每次编辑重复触发全量重排 |
| **20 段落（1,350 字）单字符编辑增量重排**<br>（`ParagraphShapeCache`） | **0.11 ms**（59 命中 / 1 未命中，命中率 >98%） | DOM Reflow 通常 **5–30 ms** | 全量重排耗时随全文长度线性增长 |
| **100,000+ 字电子书长章节流式分页**<br>（`paginate_text` / `MglPaginator`） | **~10 ms**（零字形缓冲实例化，`< 50 ms` 目标） | 大 DOM 分栏常见 **数百 ms 至数秒**且易 OOM | 全量生成字形后切页内存峰值高 |
| **macOS/iOS 离屏 `@3x` PNG 卡片导出**<br>（`MglImageExporter` + 布局） | **~6 ms**（纯 CoreGraphics 矢量离屏渲染） | 需无头渲染/截屏，耗时高且易模糊 | 需额外部署软件光栅化器 |
| **WebAssembly 端到端链路**<br>（加载 + 注册字体 + v0.3 混排 + 纵中横 + 分页） | **17.2 ms**（Node.js 实测） | — | — |
| **二进制 / 产物增量体积** | • macOS `libmgl_ffi.dylib`（arm64）：**1.03 MB / ~544 KB gzip**<br>• Android 3-ABI Release AAR：**1.9 MB**（`arm64` 1.3 MB / `v7a` 860 KB）<br>• Web `mgl_wasm_bg.wasm`：**874 KB / ~364 KB gzip** | 依赖系统 WebView（运行时内存 **50–150 MB**） | HarfBuzz + FreeType + ICU 全量常见 **10–30 MB+** |
| **强制捆绑字体 / 横排模式加载开销** | **0 KB 强制字体**；横排模式（`horizontalTb` / 非蒙文 `auto`）**0 字节 FFI 加载** | 需打包或网络加载字体；WebView 进程常驻 | 常捆绑重字体与 ICU 数据文件 |

## 核心特性

- **原生 TB-LR 竖排引擎（绝不 `RotatedBox` 整体旋转）**：列内自上而下（`+Y`）、多列自左向右（`+X`），支持 `U+202F`（NNBSP）词干与格后缀绑定、`U+180E`（MVS）、`FVS1–FVS4`（`U+180B–U+180D` / `U+180F`）与 `U+180A`（Nirugu）零劈裂，自动提取字体 `U+180A` 轮廓中轴（`central_spine_em`）实现多蒙文字体精准对齐，并自动抑制 Noto Sans Mongolian v3 孤立控制符诊断虚线框。
- **出版级排版、多语种与电子书分页（v0.2–v0.3）**：支持 `VerticalTextAlign`（`start` / `center` / `end` / `justify`）、`maxLines` / `ellipsis`（`᠁`）截断、避头尾标点禁则、中蒙混排竖排标点旋转与 `vert` 特性、纵中横（Tate-chu-yoko）、首行缩进/悬挂缩进/制表位、OpenType 语言标签（`MNG`/`TOD`/`MCH`/`SIB`）与可变字体 `wght` 字重轴、以及十万字级流式电子书分页（`MglPaginator`，~10 ms）。
- **独立画布绘制器 `MglTextPainter`**：对标 Flutter `TextPainter`，支持在 `CustomPainter` 中直接测量、分页切片绘制（`startLine` / `endLine`）与命中测试。
- **双引擎 `WritingMode` 零开销分流**：
  - `WritingMode.horizontalTb`（及非蒙文 `WritingMode.auto`）直接透传给 Flutter 原生 `Text` / `SelectableRegion` / `EditableText`，**完全不加载 Rust 动态库**。
  - `WritingMode.verticalLr` 进入 Rust 排版内核 + Flutter 矢量渲染与编辑外壳。
- **三级缺字（`.notdef`）动态回退**：Tier 1 指定蒙文字体 → Tier 2 Rust 内置回退链 → Tier 3 Flutter 系统 `ui.Paragraph`（带 LRU 缓存），完整保留 `𠮷`、`𰻞`、`👨‍👩‍👧‍👦` 等代理对与 ZWJ Emoji 组合序列，屏幕零豆腐块。
- **多蒙文字体动态加载（包体零强制字体）**：插件本体不捆绑任何字体文件，业务方通过 `MglFontRegistry.registerAsset` / `registerBytes` / `registerFile` 按需加载任意标准 Unicode OpenType 蒙文字体（`.ttf` / `.otf` / `.ttc`），支持同段 `TextSpan` 混排与动态卸载。
- **完整竖排编辑闭环**：`MglSelectableText` 与 `MglTextField`（配合 `MglTextEditingController`）支持 `TextInputClient` IME 几何坐标上报、横向短线闪烁光标、侧边竖排 Composing 下划线、跨列选区高亮、左右锚定工具栏、双击不劈开 `U+202F` 选词、硬件方向键重映射与光标越界自动横滑。
- **Dart Build Hooks（Native Assets）**：通过 `hook/build.dart` 兼容 Flutter 3.38+ / SPM，修改 Rust 代码后 `flutter run` / `flutter test` / `flutter build` 自动触发对应目标平台增量编译与打包，无需 CocoaPods 脚本或手动拷贝动态库。

## 快速上手

### 1. 注册蒙文字体

```dart
import 'package:mongol_layout_engine/mongol_layout_engine.dart';

await MglFontRegistry.registerAsset(
  family: 'MongolRegular',
  assetPath: 'assets/fonts/NotoSansMongolian-Regular.ttf',
  isDefault: true,
);
```

### 2. 双引擎文本显示（支持 `TextSpan` 与 `WidgetSpan`）

```dart
MglText.rich(
  TextSpan(
    style: const TextStyle(fontFamily: 'MongolRegular', fontSize: 22),
    children: [
      const TextSpan(text: 'ᠮᠣᠩᠭᠣᠯ\u{202F}ᠤᠨ ᠪᠢᠴᠢᠭ 传统蒙古文 Flutter 🎯 '),
      WidgetSpan(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
          child: const Text('Badge'),
        ),
      ),
    ],
  ),
  writingMode: WritingMode.auto,
);
```

### 3. 可选文本与竖排编辑器

```dart
final controller = MglTextEditingController(
  text: 'ᠮᠣᠩᠭᠣᠯ\u{202F}ᠤᠨ ᠪᠢᠴᠢᠭ\u{202F}ᠲᠦ',
);

MglSelectableText(
  'ᠮᠣᠩᠭᠣᠯ\u{202F}ᠤᠨ ᠪᠢᠴᠢᠭ 传统蒙古文 🎯',
  writingMode: WritingMode.verticalLr,
);

MglTextField(
  controller: controller,
  writingMode: WritingMode.verticalLr,
  hintText: 'ᠮᠣᠩᠭᠣᠯ ᠪᠢᠴᠢᠭ...',
);
```

### 4. 对齐、截断、装饰线与电子书分页（v0.2）

```dart
// 1) 居中 / 两端对齐、最大列数截断与侧边下划线 / 删除线
MglText(
  'ᠮᠣᠩᠭᠣᠯ\u{202F}ᠤᠨ ᠪᠢᠴᠢᠭ 《传统》 2026',
  writingMode: WritingMode.verticalLr,
  verticalTextAlign: VerticalTextAlign.justify,
  maxLines: 3,
  overflow: TextOverflow.ellipsis, // 自动使用蒙文省略号 '᠁'
  columnSpacing: 4,
  paragraphSpacing: 12,
  style: const TextStyle(
    fontFamily: 'MongolRegular',
    fontSize: 20,
    backgroundColor: Color(0xFFFEF3C7),
    decoration: TextDecoration.underline, // 竖排右侧边下划线
  ),
);

// 2) 十万字级电子书分页 + MglTextPainter 自定义画布绘制
final pages = MglPaginator.paginate(
  text: chapterText,
  style: const TextStyle(fontFamily: 'MongolRegular', fontSize: 20),
  pageSize: const Size(360, 560),
  columnSpacing: 6,
  paragraphSpacing: 14,
);

final painter = MglTextPainter(
  text: TextSpan(
    text: chapterText.substring(pages[0].utf16Start, pages[0].utf16End),
    style: const TextStyle(fontFamily: 'MongolRegular', fontSize: 20),
  ),
  columnSpacing: 6,
  paragraphSpacing: 14,
)..layout(maxHeight: 560);
painter.paint(canvas, Offset.zero);
```

## 各端 SDK 文档与使用案例

| 平台 | 技术栈与产物 | 说明文档与示例 |
| --- | --- | --- |
| **Flutter** | Dart Build Hooks (`@Native` FFI) + 自绘渲染层 + `Semantics` | [bindings/flutter/README.md](bindings/flutter/README.md) |
| **Apple (macOS / iOS)** | SwiftPM + `MglFfi.xcframework` + AppKit / UIKit / SwiftUI / IMK / `MglImageExporter` | [bindings/apple/README.md](bindings/apple/README.md) |
| **Android** | Kotlin + View / Compose + 三架构 `libmgl_jni.so` + Release AAR (~1.9 MB) | [bindings/android/README.md](bindings/android/README.md) |
| **Web (WASM)** | `wasm-bindgen` + `mgl_wasm_bg.wasm` (~364 KB gzip) + Canvas2D / `Path2D` | [bindings/web/README.md](bindings/web/README.md) |

## 仓库结构（多端 Monorepo）

```text
mongol-layout-engine/
├── rust/                  # 共享 Rust 核心（mgl_core / mgl_ffi / mgl_jni / mgl_wasm）
├── assets/fonts/          # 共享测试基准字体（不随任何 SDK 本体强制打包）
├── scripts/               # 跨端构建脚本（XCFramework / Android JNI / WASM）
└── bindings/
    ├── flutter/           # Flutter SDK（Dart Build Hooks + example/）
    ├── apple/             # Apple 原生 SDK（iOS UIKit/SwiftUI + macOS AppKit/SwiftUI）
    ├── android/           # Android 原生 SDK（Kotlin + Compose / View）
    ├── web/               # Web WASM + Canvas2D TypeScript SDK
    └── harmonyos/desktop/ # P1 平台扩展
```

## 原生构建与开发命令

Flutter 端使用 Dart Build Hooks（[bindings/flutter/hook/build.dart](bindings/flutter/hook/build.dart)）自动编译 `rust/mgl_ffi` 并通过 `@Native` 绑定至 `package:mongol_layout_engine/mgl_ffi`：

```bash
# 运行 Rust 核心引擎与 C-ABI 测试（含 1,620 字性能基准与增量缓存基准）
cargo test --manifest-path rust/Cargo.toml
cargo test --release --manifest-path rust/Cargo.toml -- --nocapture

# 如修改了 rust/mgl_ffi/src/lib.rs 中的导出签名，重新生成 Dart 绑定
cargo build --release --manifest-path rust/Cargo.toml -p mgl_ffi
(cd bindings/flutter && dart run ffigen --config ffigen.yaml)

# 运行 Flutter 静态分析、单元测试与 Golden 视觉回归测试（自动触发 hook/build.dart）
(cd bindings/flutter && flutter analyze && flutter test)

# 运行 Flutter 示例工程
(cd bindings/flutter/example && flutter run -d macos)
```

## 架构文档

更多架构细节与测试语料请参见：
- [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md)
- [docs/ROADMAP.md](docs/ROADMAP.md)
- [docs/TEST_CORPUS.md](docs/TEST_CORPUS.md)
- [docs/RESOURCES.md](docs/RESOURCES.md)
