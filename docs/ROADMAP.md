# 分阶段开发路线图（Rust 引擎 + Flutter 双引擎版）

## 建议 Monorepo 目录结构

```text
mongol-layout-engine/
├── pubspec.yaml                            # Flutter FFI Plugin 配置（本体零强制字体包体）
├── AGENTS.md
├── docs/
│   ├── ARCHITECTURE.md
│   ├── ROADMAP.md
│   ├── RESOURCES.md
│   └── TEST_CORPUS.md
├── rust/
│   ├── Cargo.toml                          # Workspace + [profile.release] 瘦身配置
│   ├── mgl_core/                           # 纯 Rust 排版内核（零平台依赖，可独立 cargo test）
│   │   └── src/
│   │       ├── font_registry.rs            # 动态多字体注册、cmap 查表与 Tier 1/2 回退链
│   │       ├── segmenter.rs                # 脚本/方向分段 + U+202F/U+180E/FVS 粘连
│   │       ├── shaper.rs                   # harfrust Shaping + .notdef (gid==0) 动态回退切分
│   │       ├── outline.rs                  # skrifa 矢量轮廓提取 (Move/Line/Quad/Cubic/Close)
│   │       ├── line_breaker.rs             # TB-LR 多列折行 + 中心基线对齐
│   │       └── layout.rs                   # Hit-test、CaretRect、SelectionBoxes 精确计算
│   └── mgl_ffi/                            # 极简 extern "C" ABI 导出层 + cbindgen 生成头文件
├── lib/
│   ├── mongol_layout_engine.dart           # 对外统一导出（WritingMode / MglFontRegistry / MglText / MglTextField）
│   └── src/
│       ├── ffi/                            # ffigen 生成绑定 + 懒加载 NativeLoader + 内存安全包装
│       ├── fonts/                          # MglFontRegistry (registerAsset / registerBytes / registerFile)
│       ├── layout/                         # 两阶段联合排版协调器（Rust 核心 + Dart FallbackRun 测量）
│       ├── rendering/                      # PathCache、RenderVerticalParagraph、RenderVerticalEditable
│       └── widgets/                        # 双引擎分流器、MglText、MglSelectableText、MglTextField
├── test/                                   # Dart 单测、FFI 集成测试、Golden 视觉回归测试
└── example/                                # iOS / Android / macOS 联调 Demo App（含 assets 基准字体）
    └── assets/fonts/
        └── NotoSansMongolian-Regular.ttf
```

---

## Milestone 0：Flutter FFI 插件骨架、Rust 瘦身基线与字体加载链路（预计 1 天）

**目标**：打通 Flutter ↔ Rust `dart:ffi` 编译、懒加载与 `assets` 字体注入链路，锁定包体基线。

- [ ] 创建 Flutter FFI Plugin 骨架（`flutter create --template=plugin_ffi .`，启用 iOS、Android、macOS）与 `example/` 演示工程。
- [ ] 在 `rust/` 下建立 `mgl_core` 与 `mgl_ffi` Workspace，配置 `harfrust`、`skrifa` 及 `[profile.release]` 极限瘦身参数（`opt-level = "z"`, `lto = true`, `codegen-units = 1`, `panic = "abort"`, `strip = true`）。
- [ ] 配置 `cbindgen`（Rust → C header）与 `ffigen`（C header → Dart FFI），跑通首个 `mgl_version()` 懒加载调用。
- [ ] 在 `example/assets/fonts/` 引入 `NotoSansMongolian-Regular.ttf`（对比 v3.002 与 v3.103 后锁定稳定版），实现基础版 `MglFontRegistry.registerAsset(...)` 将字节传入 Rust。
- [ ] 记录首次 Release 编译后的单架构动态库体积（`cargo bloat --release --crates`），建立包体基线。

**验收标准**：`cargo test` 与 `flutter test` 跑通；macOS 及 iOS/Android 模拟器可成功懒加载 Rust FFI 并注册 Flutter Asset 字体；空引擎动态库体积在预算内。

---

## Milestone 1：Rust 核心引擎 `mgl_core`（多字体 Shaping + 缺字回退 + TB-LR 排版）（预计 3–4 天）

**目标**：在纯 Rust 层把多字体注册、蒙文变形、`.notdef` 动态缺字回退、断行规则与坐标反查全部做扎实并单测覆盖。

- [ ] 完善 `FontRegistry`：支持同时注册多套蒙文字体（按 `family` / `weight` / `style` 分配 `font_id`）、字体回退链（Tier 1 → Tier 2）与字体卸载释放。
- [ ] 实现 `Segmenter`：按脚本区分旋转段（蒙文/拉丁）与直立段（CJK/全角/Emoji），严禁在 `U+202F`、`U+180E`、`FVS1–FVS4`、`U+180A` 处劈裂。
- [ ] 实现 `Shaper`（`harfrust`）：按 Span 指定的 `font_id` 执行 OpenType Shaping，对输出做 `glyph_id == 0`（`.notdef`）二次扫描，命中缺字时先查 Tier 2 字体，仍缺字则按 Cluster 切出为 `FallbackRun`。
- [ ] 实现 `OutlineExtractor`（`skrifa`）：按 `(font_id, glyph_id)` 输出归一化矢量轮廓指令数组（MoveTo/LineTo/QuadTo/CurveTo/Close）。
- [ ] 实现 `VerticalLineBreaker` 与 `VerticalLayout`：
  - 支持接入外部 `FallbackRun` / `WidgetSpan` 的预测量宽高；
  - 强制 `U+202F` 词干与格后缀同列绑定；
  - 输出每列的 `VerticalLineMetrics`（含 `centerBaselineX`）；
  - 实现 `hit_test(x, y)`、`caret_rect(index)`、`selection_boxes(start, end)`。
- [ ] 用 `docs/TEST_CORPUS.md` 编写全量 Rust 单元测试（含 1,500+ 字性能基准与多字体切换测试）。

**验收标准**：`cargo test` 100% 通过；1,500 字混合语料在 Rust 层单次 Shaping + Layout 耗时 < 5ms；缺字 `.notdef` 准确切分零漏网。

---

## Milestone 2：紧凑 C-ABI 桥接、双引擎分流与两阶段联合渲染（预计 2–3 天）

**目标**：打通 Rust ↔ Dart 紧凑数据传递，在 Flutter Canvas 上高质量绘制多蒙文字体、中蒙英 Emoji 混排与 `WidgetSpan`。

- [ ] 设计 `mgl_ffi` 紧凑 C-ABI（批量返回布局结果、字形位置列表与按需拉取 `ui.Path` 轮廓指令，避免逐字形跨 FFI 调用）。
- [ ] 在 Dart 层实现完整 `MglFontRegistry`（`registerAsset` / `registerBytes` / `registerFile` / `unregister`）与 `GlyphPathCache`（按 `(fontId, glyphId)` 缓存 `ui.Path`）。
- [ ] 实现 `VerticalLayoutCoordinator`（两阶段联合排版）：
  1. 调用 Rust `itemize_and_shape` 获取蒙文 Shaping 结果与 `FallbackRun` 列表；
  2. Dart 对 `FallbackRun` 使用系统字体 `ui.Paragraph` 测量（带 LRU 缓存），直立非蒙文绝不走蒙文字体；
  3. 回传外部尺寸给 Rust 完成最终 TB-LR 折行与中心基线计算。
- [ ] 实现 `RenderVerticalParagraph`（支持 `WidgetSpan` 子节点与列级绘制缓存）。
- [ ] 实现 **双引擎分流层**：`WritingMode`（`horizontalTb` / `verticalLr` / `auto`）与 `MglText` 组件，确保 `horizontalTb` 零 FFI 加载。
- [ ] 编写 Flutter 集成测试与 Golden 视觉回归测试（锁定蒙文连写、FVS、多蒙文字体混排、中蒙英 Emoji 缺字回退效果）。

**验收标准**：`example/` 中千字中蒙英 Emoji 长文横滑稳定 60fps；多蒙文字体可实时切换；无豆腐块；横排模式确认未加载 Rust 动态库。

---

## Milestone 3：竖排编辑闭环与跨端交互打磨（预计 4–5 天）

**目标**：基于 Rust 精确度量打造原生跟手感的竖排编辑器 `MglTextField` / `MglSelectableText`。

- [ ] 实现 `RenderVerticalEditable`：
  - 基于 Rust `caret_rect` / `selection_boxes` 绘制横向短线闪烁光标、跨列选区高亮、侧边竖排 Composing 拼写线。
- [ ] 接管 `TextInputClient`：
  - 完整实现 `updateEditingValue`、`performAction`、`connectionClosed`；
  - 精确转换局部坐标矩阵并上报 `setEditableSizeAndTransform`、`setCaretRect`、`setComposingRect`。
- [ ] 移动端与桌面端交互闭环：
  - 触摸单击定位、双击选词（不劈开 `U+202F` 词缀）、长按拖拽选区；
  - 左右锚定复制/粘贴/全选菜单与竖排选区手柄；
  - 硬件方向键重映射（`↓/↑` 移字、`→/←` 换列、`Enter` 向右新列、`Shift+方向键` 扩选）与光标越界自动滚屏。
- [ ] 封装统一双引擎编辑组件 `MglSelectableText` 与 `MglTextField`（`horizontalTb` 透传原生，`verticalLr` 走自研引擎）。

**验收标准**：在 iOS/Android 与 macOS 端完成真实蒙文输入法录入、中蒙英混输、跨列复制粘贴与长文编辑，无候选框错位或工具栏遮挡。

---

## Milestone 4：包体极限压测、增量重排与发布准备（预计 2 天）

**目标**：守住包体红线、压测长文高频编辑性能并输出完整文档与示例。

- [ ] 增量重排优化：编辑态按段落/列缓存 Shaping 结果，避免单字符输入触发全篇 `harfrust` 重排。
- [ ] 包体审计：使用 `cargo bloat --release --crates` 与 `flutter build apk --split-per-abi --analyze-size` 检查最终体积；验证插件本体零强制字体依赖。
- [ ] 完善 `README.md`、Dartdoc 与 `example/` 全套展示页（双引擎切换对比、多套蒙文字体实时切换、混排缺字回退演示、长文横滑阅读器、可编辑表单）。
