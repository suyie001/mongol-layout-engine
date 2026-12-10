# 权威参考资料与开源资源汇总

## 1. 核心排版与编码标准

1. **W3C Mongolian Layout Requirements (`mlreq`)**
   - 编辑器草稿（最新）：https://www.w3.org/International/mlreq/
   - 正式发布版：https://www.w3.org/TR/mlreq/
   - 蒙古文脚本资源索引与 Gap Analysis：https://www.w3.org/International/mlreq/mong/
   - 仓库：https://github.com/w3c/mlreq
   - **用途**：TB-LR 列流向、中心基线对齐、中蒙英混排方向、标点排版、选区与表单交互的权威设计依据。

2. **Unicode Technical Note #57 (`UTN #57`: Representing Mongolian in Unicode) & GB/T 25914—2023**
   - 官方页面：https://www.unicode.org/notes/tn57/
   - Unicode 2025 进展报告（含 GB/T 25914—2023 与 Unicode 16.0 对齐细节）：https://www.unicode.org/L2/L2025/25140-report-utn57.pdf
   - Unicode 17.0 核心规范 Chapter 13（Mongolian）：https://unicode.org/versions/Unicode17.0.0/core-spec/chapter-13/#G27803
   - Unicode 码表 PDF（`U+1800–U+18AF`）：https://unicode.org/charts/PDF/U1800.pdf
   - **用途**：核对 FVS1–FVS4 变体规则、NNBSP（`U+202F`）与 MVS（`U+180E`）粘连及变形规则。

---

## 2. 开源基准字体（开发期锁定）

1. **Noto Sans Mongolian（SIL OFL-1.1 开源协议）**
   - 源码与 Releases（含最新 v3.103）：https://github.com/notofonts/mongolian
   - Fontsource 详情与 OpenType 特性列表（v3.002）：https://fontsource.org/fonts/noto-sans-mongolian/about
   - **已知踩坑点（务必在代码里规避）**：
     - `Noto Sans Mongolian` 的拉丁字母与数字字形缺少垂直步进（vertical advance），**直立绘制拉丁/数字/汉字时必须切到独立回退字体**（如系统无衬线字体 / `Inter` / 思源黑体），否则字符会叠在同一位置。
     - `notofonts/mongolian` 的 v3.103 存在已知 Issue（如 `#57` 混排偏左、`#56` Google Fonts 构建回归），接入前务必在 `example/` 中用 `docs/TEST_CORPUS.md` 逐项肉眼校验，必要时对比 `v3.002` 与 `v3.103` 的实际渲染表现后锁定稳定 TTF。

---

## 3. 开源参考项目（避坑与设计借鉴）

1. **`suragch/mongol`（Flutter 现有最知名蒙文库）**
   - 仓库：https://github.com/suragch/mongol
   - **参考价值**：查看其 `MongolText`、`MongolTextField`、`MongolOutlineInputBorder` 等 API 设计与已有 TODO（如尚未支持 `WidgetSpan`、缺少 `MongolSelectableText`、`maxLines: null` 问题），明确我们要超越的痛点。

2. **`suragch/mongol_code`（Dart 蒙文编码转换库）**
   - 仓库：https://github.com/suragch/mongol_code
   - **参考价值**：已按 `GB/T 25914-2023` 重写，若未来需要兼容老旧不支持 OpenType 变形的设备或 Menksoft 编码，可作为参考。

3. **`AltangerelG/react-mongol`（React 传统蒙文排版工具库）**
   - 仓库：https://github.com/AltangerelG/react-mongol
   - **参考价值**：其在混排 Run 分段（区分蒙文旋转、汉字/数字直立）、处理 `U+202F`（避免正则 `\s` 误劈词缀）、`U+180E` / `FVS1–4` / `Nirugu` 绑定以及 `Noto Sans Mongolian` 直立字体回退上的工程实践非常值得直接借鉴。

---

## 4. Flutter 底层 API 与 Rust 核心引擎生态

1. **Flutter IME 与光标上报 API**
   - `TextInputConnection.setEditableSizeAndTransform`：https://api.flutter.dev/flutter/services/TextInputConnection/setEditableSizeAndTransform.html
   - `TextInputConnection.setCaretRect`：https://api.flutter.dev/flutter/services/TextInputConnection/setCaretRect.html
   - Flutter 源码参考（开发时直接查阅本地 Flutter SDK）：
     - `packages/flutter/lib/src/rendering/editable.dart`（`RenderEditable`）
     - `packages/flutter/lib/src/widgets/editable_text.dart`（`EditableText`、`TextInputClient` 实现）
     - `packages/flutter/lib/src/widgets/default_text_editing_shortcuts.dart`（快捷键映射）

2. **Rust 核心排版与包体优化生态（当前主路线）**
   - **`harfbuzz/harfrust`**（主选 Shaping 引擎，基于 `read-fonts`，匹配 HarfBuzz 15.2.0）：https://github.com/harfbuzz/harfrust
   - **`skrifa` + `read-fonts`**（Fontations 生态）：解析通过 Flutter `assets` 传入的任意 `.ttf`/`.otf`/`.ttc` 字体并提取归一化矢量轮廓，供 Flutter `Canvas.drawPath` 缓存渲染，零光栅化器包体膨胀。
   - **架构参考**：`linebender/parley`（https://github.com/linebender/parley）展示了 `harfrust` + `skrifa` 的协作模式（注意：不直接引入全量 `parley` 和 `icu4x`）。
   - **包体优化**：`Cargo.toml` 使用 `opt-level = "z"`, `lto = true`, `codegen-units = 1`, `panic = "abort"`, `strip = true`，并用 `cargo-bloat` 守卫单架构体积。
   - **自定义蒙文字体边界**：`MglFontRegistry.registerAsset(...)` 原生支持所有标准 Unicode OpenType 传统蒙文字体；若未来需兼容老式 Menksoft PUA 字体，可在文本进入 Rust 前挂接 `suragch/mongol_code` 映射层。
