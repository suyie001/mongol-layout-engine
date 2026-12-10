# Antigravity Agent Handoff Guide (`mongol-layout-engine` / `mongol_layout_engine`)

本仓库旨在构建一套 **Rust 核心排版引擎（`harfrust` + `skrifa` + 精简 C-ABI `dart:ffi`）+ Flutter 渲染与交互外壳** 的传统蒙古文（TB-LR / `vertical-lr`）跨端排版与编辑库，并内置**双引擎 `WritingMode` 自动分流**、**极限包体控制**、**多蒙文字体动态注册（Flutter Assets / Bytes / File）**与**中蒙英 Emoji 缺字动态回退**能力。

## 开发前必读文档

1. `docs/ARCHITECTURE.md` — 双引擎分流机制、Rust+Flutter 混合架构、多蒙文字体加载体系（`MglFontRegistry`）、三级缺字动态回退管线、包体控制红线与坐标矩阵规范。
2. `docs/ROADMAP.md` — 分阶段里程碑（M0–M4）、Monorepo 目录结构、任务清单与验收标准。
3. `docs/RESOURCES.md` — 权威标准（W3C `mlreq`、Unicode UTN #57 / GB/T 25914-2023）、Rust Fontations 生态（`harfrust` / `skrifa`）与包体优化配置。
4. `docs/TEST_CORPUS.md` — 传统蒙文回归测试语料、缺字回退用例、多字体切换与双引擎分流用例。

## 硬性架构与包体约束（不可违反）

1. **严禁使用 `RotatedBox` 整体旋转横排文本**：会导致 TB-RL 列序反转、汉字/Emoji 横躺以及 IME/选区坐标失真。
2. **双引擎按 `WritingMode` 自动分流且懒加载 FFI**：
   - `WritingMode.horizontalTb` 必须零开销透传给 Flutter 原生 `Text` / `SelectableText` / `TextField`，**不得触发 Rust 动态库加载**。
   - `WritingMode.verticalLr` 才进入 Rust 排版引擎与 `RenderVerticalParagraph` / `RenderVerticalEditable`。
3. **严格控制包体（Package Size Redlines）**：
   - **禁止引入**：`flutter_rust_bridge`、C++ HarfBuzz、FreeType、ICU/ICU4X 全量数据、Rust 侧光栅化器（如 `zeno`/`vello_cpu`）、`tokio`/`serde` 等重型依赖。
   - **只用精简依赖栈**：`harfrust` + `skrifa`（共享 `read-fonts`）+ 轻量 C-ABI（`extern "C"` + `cbindgen` + `ffigen`）。
   - **严禁内置 CJK 或 Emoji 字体**：库本身不强制捆绑重字体，业务方通过 `MglFontRegistry.registerAsset(...)` / `registerBytes(...)` 按需注册任意标准 Unicode OpenType 蒙文字体（`.ttf` / `.otf` / `.ttc`）；缺字一律走动态回退到 Flutter/系统 `ui.Paragraph`。
   - `Cargo.toml` 必须配置 `opt-level = "z"`、`lto = true`、`codegen-units = 1`、`panic = "abort"`、`strip = true`，并用 `cargo-bloat` 监控单架构动态库体积。
4. **缺字（`.notdef` / `glyph_id == 0`）必须动态回退**：
   - 任何在 Rust Shaping 后返回 `glyph_id == 0` 的连续 Cluster，必须自动切出为 `FallbackRun`，交由 Flutter `ui.Paragraph` 使用系统回退字体渲染，同时由 Rust 统一纳入列高计算与中心基线对齐。
5. **强制处理蒙文粘连控制符**：
   - `U+202F`（NNBSP）严禁作为断行点，必须将词干与格后缀绑定在同一不可拆分单元。
   - `U+180E`（MVS）、`U+180B–U+180D` / `U+180F`（FVS1–FVS4）、`U+180A`（Nirugu）严禁与相邻字符切分。
6. **每个里程碑必须通过 Rust `cargo test` + Flutter `flutter test`（含 Golden 测试）**，未通过不得进入下一阶段。

## 推荐执行顺序

严格按 `docs/ROADMAP.md` 中的 **M0 → M1 → M2 → M3 → M4** 顺序推进。优先验证 **iOS / Android 移动端 + macOS 桌面端**，Web（WASM）列为后期可选目标。
