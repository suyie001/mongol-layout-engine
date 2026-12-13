# `mongol-layout-engine` v0.2 增量演进规范（生产级排版 + `MglTextPainter` + 阅读器分页）

本规范面向 Antigravity 执行，基于当前 v0.1（commit `b0143fd`）已落地的 `mgl_core` / `mgl_ffi` / `bindings/flutter` 代码，补齐**生产级排版能力**、**Flutter `MglTextPainter` 测量与独立绘制 API**，以及**长篇电子书阅读器流式分页原语**。

> **硬性约束沿用 `AGENTS.md`**：保持纯 Rust 零重型依赖，严禁引入 ICU/FreeType/光栅化器；所有新增功能必须同时补齐 Rust `cargo test` 与 Flutter `flutter test`（含 Golden 视觉回归）。

---

## 阶段一：Rust 核心排版增强（`rust/mgl_core`）

### 1.1 扩展 `LayoutConfig`（`rust/mgl_core/src/line_breaker.rs`）

在保留向后兼容默认值的前提下，扩展 `LayoutConfig`：

```rust
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub enum VerticalTextAlign {
    #[default]
    Start,   // 列顶对齐（默认）
    Center,  // 列内垂直居中
    End,     // 列底对齐
    Justify, // 列内两端对齐（仅对非末列、非硬换行前结尾列生效，把剩余高度均匀分摊至词间空白）
}

#[derive(Debug, Clone, PartialEq)]
pub struct LayoutConfig {
    pub max_height: f32,
    pub max_width: f32,                 // 默认 f32::INFINITY；用于按页宽提前终止排版
    pub max_lines: Option<usize>,       // 最大列数限制（None = 不限）
    pub ellipsis: Option<String>,       // 超出 max_lines / max_width 时的截断符（如 "᠁" 或 "..."）
    pub text_align: VerticalTextAlign,  // 列内对齐方式
    pub column_spacing: f32,            // 相邻列之间的额外水平间距（默认 0.0）
    pub paragraph_spacing: f32,         // 遇到硬换行 `\n` 后的额外列间距（默认 0.0）
    pub letter_spacing: f32,            // 额外字距（注意：仅作用于非连写边界或显式词/字符间，避免劈裂蒙文连写笔画）
    pub word_spacing: f32,              // 额外词间距（叠加在空白符上）
    pub default_font_size: f32,
    pub default_line_height_factor: f32,
    pub caret_thickness: f32,
}
```

- **输出字段扩展（`VerticalLayout`）**：
  - `pub did_exceed_max_lines: bool` — 是否因 `max_lines` 或 `max_width` 触发截断；
  - `pub consumed_byte_end: usize` — 本次排版实际消耗到的 UTF-8 字节末尾位置（为分页提供精确游标）。
- **Justify 两端对齐规则**：
  - 当 `text_align == VerticalTextAlign::Justify` 且当前列**不是全文最后一列**、**不以硬换行 `\n` 结尾**、且列内存在至少 1 个可拉伸词间空白（普通空格 `U+0020`，**严禁拉伸 `U+202F` NNBSP**）时，将 `remaining = max_height - line.height` 均匀分配给列内词间空白，并同步更新后续 `PositionedRun.y` 与 `PositionedGlyph.y`，保证 `hit_test` / `caret_rect` / `selection_boxes` 与渲染坐标 100% 同步。

### 1.2 动态计算字体中轴偏移 `central_spine_em`（消除硬编码 `0.40`）

- **现状问题**：`bindings/flutter/lib/src/rendering/render_vertical_paragraph.dart` 硬编码了 `const double _kCentralSpineEm = 0.40;`。切换为 Mongolian Baiti、Almas 或其他蒙古文字体时，中蒙英混排会出现左右偏轴。
- **改造方案**：
  - 在 `rust/mgl_core/src/font_registry.rs` 注册字体创建 `FontRecord` 时，自动计算该字体的 `central_spine_em: f32`：
    1. 优先查询 `U+180A`（Mongolian Nirugu）字形轮廓，通过 `skrifa` 取其水平布局下轮廓垂直中心 `(y_min + y_max) * 0.5 / units_per_em`；
    2. 若字体无 `U+180A` 或轮廓为空，回退至 `OS/2` / `hhea` 表的 `(ascent + descent) * 0.5 / units_per_em`；
    3. 兜底默认值 `0.40`。
  - 在 `PositionedRunKind::Glyphs`（及 C-ABI `MglRunC`）中透出 `central_spine_em: f32`，各端渲染层（Flutter / Apple / Android / Web）直接使用该字段替换硬编码常量。

### 1.3 标点避头尾（禁则处理）

在 `rust/mgl_core/src/line_breaker.rs` 中完善 `can_break_after_cluster` 与 `build_tokens`：
- **行首禁则（不能出现在列顶）**：`᠂`（U+1802）、`᠃`（U+1803）、`᠄`（U+1804）、`᠅`（U+1805）、`，`、`。`、`、`、`；`、`：`、`？`、`！`、`》`、`」`、`』`、`）`、`”`、`)`、`]`、`,`、`.`、`?`、`!`。
- **行尾禁则（不能孤立留在列底）**：`《`、`「`、`『`、`（`、`“`、`(`、`[`。
- 实现策略：将行首禁则标点与前一个词绑定为同一 `BreakUnit`（或超长时允许轻微挤压/随前词整体折入下一列），将行尾禁则标点与后一个词绑定。

---

## 阶段二：电子书阅读器流式分页原语（`mgl_core` + `mgl_ffi`）

面向 10 万字级长章节阅读器，新增两套零冗余拷贝的分页能力（避免每次测量把全章 `MglLayoutGlyph` 拷贝到 Dart/Kotlin/Swift 堆）：

### 2.1 轻量纯索引分页（`paginate_text` / `mgl_paginate`）

```rust
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct PageSlice {
    pub page_index: usize,
    pub byte_start: usize,
    pub byte_end: usize,
    pub line_count: usize,
    pub width: f32,
    pub height: f32,
}
```

- **能力**：输入整章文本（或 `ShapedParagraph` + `ExternalMetrics`）、`page_width`、`page_height` 与 `LayoutConfig`，在 Rust 内一次扫描输出 `Vec<PageSlice>`。
- **性能要求**：不构建 `PositionedGlyph` 渲染数组、不提取 `skrifa` 轮廓，仅做列宽/列高累加与页边界切分；10 万字章节在 Release 模式下全章分页耗时目标 **< 50ms**。
- **翻页渲染配合**：UI 侧（如 Flutter `PageView.builder`）仅对当前可见页及左右预加载页（共 1–3 页）的 `text[slice.byte_start..slice.byte_end]` 调用正常排版与绘制，彻底解决长篇阅读器首屏卡顿与内存峰值问题。

### 2.2 单页按预算排版（`layout_page` / `mgl_layout_page`）

- 当 `LayoutConfig.max_width` 为有限值（如 `page_width`）时，`VerticalLineBreaker::layout` 在累加下一列将超出 `max_width` 时**立即提前终止循环**（无需继续排后续文本），并将 `consumed_byte_end` 设为本页最后一列的 `range_with_break.end`。
- 配合 `start_byte` 偏移切片，支持不依赖全章预分页的「实时流式往后翻页」。

### 2.3 C-ABI 扩展（`rust/mgl_ffi/src/lib.rs`）

- 升级 `mgl_layout_lines_v2(...)`（传入完整 `MglLayoutConfigC` 结构体，保留原 `mgl_layout_lines` 兼容不破坏现有绑定）。
- 新增 `mgl_measure_size(...) -> MglSizeC`（轻量纯尺寸测量，不物化 `MglLayoutGlyph`）。
- 新增 `mgl_paginate(...) -> *mut MglPageListHandle` 及 `mgl_page_list_len` / `mgl_page_list_ptr` / `mgl_page_list_free`。
- 同步运行 `cbindgen` 与 `ffigen` 更新 `mgl_ffi.h` 与 `bindings/flutter/lib/src/ffi/mgl_ffi_bindings.g.dart`。

---

## 阶段三：Flutter `MglTextPainter` 与渲染层补齐（`bindings/flutter`）

### 3.1 新增独立 `MglTextPainter`（对标 Flutter `TextPainter`）

新增文件：`bindings/flutter/lib/src/painting/mgl_text_painter.dart`，并在 `lib/mongol_layout_engine.dart` 对外导出。

```dart
class MglTextPainter {
  MglTextPainter({
    InlineSpan? text,
    TextStyle? defaultStyle,
    VerticalTextAlign textAlign = VerticalTextAlign.start,
    int? maxLines,
    String? ellipsis,
    double lineHeightFactor = 1.2,
    double columnSpacing = 0.0,
    double paragraphSpacing = 0.0,
    GlyphPathCache? pathCache,
  });

  /// 执行排版（支持指定 maxHeight 与可选 maxWidth）
  void layout({double maxHeight = double.infinity, double maxWidth = double.infinity});

  /// 尺寸与溢出查询
  Size get size;
  double get width;
  double get height;
  bool get didExceedMaxLines;
  int get consumedUtf16End;
  List<MglLayoutLine> get lines;

  /// 直接绘制到任意 Canvas（支持可选列范围切片，供阅读器/CustomPainter 使用）
  void paint(Canvas canvas, Offset offset, {int? startLine, int? endLine});

  /// 交互查询（委托底层 MglLayoutSession）
  TextPosition getPositionForOffset(Offset offset);
  Rect getCaretRectForPosition(TextPosition position);
  List<Rect> getBoxesForSelection(TextSelection selection);
  TextRange getWordBoundary(TextPosition position);

  void dispose();
}
```

### 3.2 `RenderVerticalParagraph` 与文本装饰补齐

- 透传 `maxLines`、`ellipsis`、`textAlign`、`columnSpacing`、`paragraphSpacing` 至 `MglText` / `RenderVerticalParagraph`。
- 在 `RenderVerticalParagraph` 中实现 `computeMinIntrinsicWidth`、`computeMaxIntrinsicWidth`、`computeMinIntrinsicHeight`、`computeMaxIntrinsicHeight`（使用轻量测量路径）。
- 在 `recordVerticalLinePicture` 中补齐基础文本装饰：
  - 替换硬编码 `_kCentralSpineEm = 0.40` 为 Rust 下发的 `run.centralSpineEm`；
  - 支持 `TextStyle.backgroundColor`（沿列宽/Run 高度绘制竖向色块）；
  - 支持 `TextDecoration.underline`（绘制在字列右侧的垂直线）与 `TextDecoration.lineThrough`（沿 `centerBaselineX` 的垂直贯穿线）。

### 3.3 阅读器分页 Demo 页（`bindings/flutter/example/`）

- 在 `example/` 中新增一个「**蒙文电子书阅读器（Pagination Demo）**」页面：
  - 内置 10,000+ 字传统蒙文+中英混排测试文本；
  - 调用 `MglPaginator.paginate(...)` 计算全章页码并展示分页耗时；
  - 使用横向 `PageView.builder` + `CustomPaint` + `MglTextPainter` 实现流畅左右翻页、动态调整字号/列间距重新分页，以及页码/进度条展示。

---

## 阶段四：包体瘦身审计与验收清单

- [ ] **包体审计**：运行 `cargo bloat --release --crates` 分析当前约 `1.04 MB` 的 `libmgl_ffi.dylib`，排查非必要格式化/调试符号或依赖 features，记录优化前后单架构体积（目标逼近 ≤ 800 KB）。
- [ ] **Rust 单元测试（`cargo test`）**：
  - `max_lines` + `ellipsis` 截断与 `did_exceed_max_lines` 断言；
  - `VerticalTextAlign::Justify` 列底对齐校验（且验证 `U+202F` 未被拉伸、末列与硬换行前不被拉伸）；
  - 标点避头尾测试（`᠂`、`᠃`、`。`、`，` 永不落列首）；
  - 动态 `central_spine_em` 单元测试；
  - 10 万字长文 `paginate_text` 性能与字节连续性断言（所有 `PageSlice` 首尾无缝拼接覆盖全文，零丢字、零重叠）。
- [ ] **Flutter 测试（`flutter test`）**：
  - `MglTextPainter` 测量尺寸、绘制、溢出截断与 `dispose` 内存安全测试；
  - `RenderVerticalParagraph` Intrinsic 尺寸与装饰线 Golden 测试；
  - 阅读器 `PageView` 翻页 Widget 测试。
