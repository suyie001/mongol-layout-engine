# 传统蒙古文回归测试语料集（`TEST_CORPUS`）

本语料集同时驱动 **Rust `mgl_core` 单元测试** 与 **Flutter 集成/Golden 视觉回归测试**。Antigravity 需在 M0/M1 阶段分别生成 Rust 与 Dart 测试夹具。

---

## 1. 基础纯蒙文与多列 TB-LR 换行

- **短语（词形连写校验）**：
  `ᠮᠣᠩᠭᠣᠯ ᠪᠢᠴᠢᠭ`
- **数字 1–10（含 MVS `U+180E` 词尾元音分离）**：
  `ᠨᠢᠭᠡ ᠬᠣᠶᠠᠷ ᠭᠤᠷᠪᠠ ᠳᠦᠷᠪᠡ ᠲᠠᠪᠤ ᠵᠢᠷᠭᠤᠭ᠎ᠠ ᠳᠣᠯᠣᠭ᠎ᠠ ᠨᠠᠢᠮᠠ ᠶᠢᠰᠦ ᠠᠷᠪᠠ`
  - 验证点：第 1 列在最左侧，溢出 `maxHeight` 后第 2 列出现在第 1 列**右侧**（严禁出现 TB-RL 反向列序）。
- **标准长句（《世界人权宣言》首句节选）**：
  `ᠬᠦᠮᠦᠨ ᠪᠦᠷ ᠲᠥᠷᠥᠵᠦ ᠮᠡᠨᠳᠡᠯᠡᠬᠦ ᠡᠷᠬᠡ ᠴᠢᠯᠥᠭᠡ ᠲᠡᠢ᠂`

---

## 2. 粘连控制符与断行禁区（关键回归用例）

### 2.1 NNBSP（`U+202F`）词干 + 格后缀绑定
- 语料：`ᠮᠣᠩᠭᠣᠯ\u202Fᠤᠨ ᠪᠢᠴᠢᠭ\u202Fᠲᠦ`
- 临界列高测试：前置填充使 `ᠮᠣᠩᠭᠣᠯ` 刚好能放入当前列底部，但加上 `\u202Fᠤᠨ` 后超出 `maxHeight`。
- **预期断言**：整组 `ᠮᠣᠩᠭᠣᠯ\u202Fᠤᠨ` 一起推入下一列顶部，绝不拆开；双击选词保持词干与后缀连贯。

### 2.2 MVS（`U+180E`）与 FVS1–FVS4（`U+180B–U+180D`, `U+180F`）
- 语料：`ᠵᠢᠷᠭᠤᠭ\u180Eᠠ`、`ᠳᠣᠯᠣᠭ\u180Eᠠ`、`ᠠ\u180B`、`ᠣ\u180C`、`ᠥ\u180D`、`ᠮᠣᠩᠭᠣᠯ\u180A`
- **预期断言**：`Segmenter` 严禁在控制符前后拆分 Run；`harfrust` 输出正确变体字形且全端像素一致。

---

## 3. 中蒙英数 Emoji 混排与缺字动态回退（`.notdef` 核心用例）

- **标准混排**：
  `ᠮᠣᠩᠭᠣᠯ ᠪᠢᠴᠢᠭ 传统蒙古文 Flutter 2026 🎯 ᠮᠣᠩᠭᠣᠯ\u202Fᠤᠨ 排版引擎`
- **极端缺字触发用例**（故意在蒙文词间插入主字体不含有的生僻汉字、Emoji ZWJ 组合与特殊符号）：
  `ᠮᠣᠩᠭᠣᠯ 𠮷 𰻞 👨‍👩‍👧‍👦 café 100% ᠪᠢᠴᠢᠭ`
- **预期断言**：
  - `harfrust` 遇到 `glyph_id == 0` 时，自动将缺字 Cluster 切出为 `FallbackRun`，交由 Flutter 系统 `ui.Paragraph` 渲染，屏幕上**零豆腐块（tofu）**；
  - 组合 Emoji `👨‍👩‍👧‍👦` 与代理对生僻字 `𠮷` 不得被劈裂；
  - 蒙文与英文（旋转段）、汉字与 Emoji（直立段）沿每列 `centerBaselineX` 居中对齐。

---

## 4. 双引擎 `WritingMode` 自动分流与多字体注册用例

1. `MglText("Hello 中文 2026", writingMode: WritingMode.horizontalTb)`
   - **预期断言**：走 Flutter 原生 `Text`，不加载 Rust FFI 动态库。
2. `MglText("ᠮᠣᠩᠭᠣᠯ ᠪᠢᠴᠢᠭ", writingMode: WritingMode.verticalLr)`
   - **预期断言**：触发 Rust FFI 懒加载并走 `RenderVerticalParagraph`。
3. `MglText("ᠮᠣᠩᠭᠣᠯ 中文", writingMode: WritingMode.auto)` vs `MglText("中文 Hello", writingMode: WritingMode.auto)`
   - **预期断言**：前者自动路由至 `verticalLr`，后者自动路由至 `horizontalTb`。
4. **多蒙文字体注册与同段混排**：
   - 通过 `MglFontRegistry.registerAsset(...)` 注册两套不同蒙文字体（如 `FontA`、`FontB`），在同一 `TextSpan` 中交替指定 `fontFamily: 'FontA'` 与 `fontFamily: 'FontB'`；
   - **预期断言**：Rust 分别命中对应 `font_id` 完成 Shaping 与轮廓提取，无串字、无内存泄漏；调用 `unregister` 后正常回退至默认字体。

---

## 5. 极端边界与性能基准用例

1. **空串与纯换行**：`""`、`"\n"`、`"\n\n\n"` — 不崩溃，每个 `\n` 占一空列宽，光标可停靠。
2. **超长无空格单词**：连续 40 个蒙文字母超出 `maxHeight` — 列首按 Grapheme 强制折断，不死循环。
3. **跨列选区与点击反查**：列间隙/列底点击正确吸附；跨 3 列拖选返回 3 个互不重叠的垂直矩形。
4. **长文性能基线**：1,500+ 字中蒙英混排语料，Rust 单次 `itemize + shape + layout` < 5ms，Flutter 横滑 60fps。
