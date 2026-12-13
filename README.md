# mongol_layout_engine

传统蒙古文（TB-LR / `vertical-lr`）跨端排版与编辑引擎，采用 **Rust 核心排版引擎（`harfrust` + `skrifa` + 紧凑 C-ABI）+ Flutter 自绘与交互外壳** 混合架构，内置 **双引擎 `WritingMode` 自动分流**、**Dart Build Hooks（`hook/build.dart` / Native Assets）全自动增量构建**、**多蒙文字体动态注册** 与 **中蒙英 Emoji 缺字动态回退**。

## 核心特性

- **原生 TB-LR 竖排引擎（绝不 `RotatedBox` 整体旋转）**：列内自上而下（`+Y`）、多列自左向右（`+X`），支持 `U+202F`（NNBSP）词干与格后缀绑定、`U+180E`（MVS）、`FVS1–FVS4`（`U+180B–U+180D` / `U+180F`）与 `U+180A`（Nirugu）零劈裂，自动提取字体 `U+180A` 轮廓中轴（`central_spine_em`）实现多蒙文字体精准对齐。
- **生产级排版与电子书分页（v0.2）**：支持 `VerticalTextAlign`（`start` / `center` / `end` / `justify`）、`maxLines` / `ellipsis`（`᠁`）截断、`columnSpacing` / `paragraphSpacing` / `letterSpacing` / `wordSpacing`、避头尾标点禁则、中蒙混排竖排标点旋转与 `vert` 特性、文字背景色/侧边下划线/中轴删除线、以及十万字级流式电子书分页（`MglPaginator`，~10 ms）。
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

## 性能与包体实测基线（Release）

| 指标 | 实测结果 |
| --- | --- |
| 1,620 字中蒙英 Emoji 混排全量 `segment + shape + layout` | **2.39 ms**（`< 5 ms` 目标） |
| 20 段落（1,350 字）单字符编辑增量重排（`ParagraphShapeCache`） | **0.11 ms**（59 命中 / 1 未命中） |
| 100,000+ 字长章节流式电子书分页（`paginate_text` / `MglPaginator`） | **~10 ms**（`< 50 ms` 目标） |
| 单架构 Release 动态库（`libmgl_ffi.dylib`，`opt-level="z"` + LTO + strip） | **1.03 MB 未压缩 / ~544 KB gzip** |
| 插件本体强制捆绑字体 | **0 KB**（零强制字体依赖） |
| 横排模式（`WritingMode.horizontalTb`）FFI 加载开销 | **0（未加载动态库）** |

## 架构文档

更多架构细节与测试语料请参见：
- [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md)
- [docs/ROADMAP.md](docs/ROADMAP.md)
- [docs/TEST_CORPUS.md](docs/TEST_CORPUS.md)
- [docs/RESOURCES.md](docs/RESOURCES.md)
