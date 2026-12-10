# 架构设计方案（`mongol-layout-engine` — Rust 核心双引擎版）

## 1. 平台优先级与包体预算

- **平台优先级**：
  - **P0 移动端（iOS `arm64` / Android `arm64-v8a`, `armeabi-v7a`）**：首期主验证端，重点打磨竖排触控选区、左右锚定工具栏、横滑视口与软键盘防遮挡。
  - **P1 macOS 桌面端（`arm64` / `x86_64`）**：开发期高频热重载调试端，同步验证硬件方向键重映射与系统 IME 候选框定位。
  - **P2 Windows / Linux / Web(WASM)**：延后适配，核心 Rust Crate 保持 `no_os_font_dependency` 纯计算设计，方便未来无痛编译至 WASM 或其他桌面端。
- **包体预算目标**：
  - 单架构 Release 动态库（`.so` / `.dylib` / `.a`）：目标 **≤ 800 KB**（开启 LTO + `opt-level = "z"` + `strip` 后，压缩进 APK/IPA 增量约 **300–500 KB**）。
  - 字体零强制捆绑：`mgl-ui` 插件本体不强制打包字体文件，由业务方按需通过 Flutter `assets` 或云端下载动态注册（`example/` 中内置 `NotoSansMongolian-Regular.ttf` ~382 KB 作为基准演示与测试字体），**绝不内置 CJK 或 Emoji 字体**。

---

## 2. 双引擎按 `WritingMode` 自动分流架构

对外提供统一组件接口（`MglText`、`MglSelectableText`、`MglTextField`），通过 `WritingMode` 决定执行引擎：

```dart
enum WritingMode {
  /// 标准横排（LTR / RTL）：直接透传 Flutter 原生引擎，零 FFI 开销
  horizontalTb,

  /// 传统蒙古文竖排（TB-LR）：走 Rust 核心排版引擎 + Flutter 自绘编辑层
  verticalLr,

  /// 自动探测：扫描首个非空白/非标点字符，若包含蒙古文区块 (U+1800–U+18AF) 则走 verticalLr，否则走 horizontalTb
  auto,
}
```

- **懒加载机制（Lazy FFI Load）**：Rust 动态库通过 `late final` 单例懒加载；若业务页面全部为 `horizontalTb`，进程根本不会加载 Rust 动态库或初始化字体表，零内存与启动开销。
- **行为一致性**：统一封装 `MglTextEditingController`，在横竖排切换时保持文本值、选区状态与主题样式平滑衔接。

---

## 3. Rust + Flutter 混合四层架构

```text
┌─────────────────────────────────────────────────────────────────────┐
│ Layer 4: 双引擎统一 Widgets (lib/src/widgets/)                       │
│ MglText / MglSelectableText / MglTextField + MglFontRegistry        │
│   ├── WritingMode.horizontalTb ──▶ 原生 Text / EditableText (零FFI)  │
│   └── WritingMode.verticalLr   ──▶ VerticalRender + 快捷键/左右菜单  │
├─────────────────────────────────────────────────────────────────────┤
│ Layer 3: Flutter 渲染与编辑外壳 (lib/src/rendering/)                 │
│ RenderVerticalParagraph / RenderVerticalEditable + TextInputClient  │
│   ├── 蒙文 Run: PathCache (skrifa 矢量轮廓 -> ui.Path) 直接 Canvas   │
│   └── 缺字/CJK/Emoji Run: 系统 ui.Paragraph 动态回退绘制             │
├─────────────────────────────────────────────────────────────────────┤
│ Layer 2: 精简 C-ABI FFI 桥接层 (rust/mgl_ffi + lib/src/ffi/)         │
│ 扁平结构体 / 紧凑字节缓冲传递 (cbindgen -> ffigen，无 FRB 膨胀)      │
├─────────────────────────────────────────────────────────────────────┤
│ Layer 1: Rust 核心排版引擎 (rust/mgl_core)                           │
│ harfrust (OpenType Shaping) + skrifa (Outline 轮廓提取)             │
│ + FontRegistry + VerticalLineBreaker + 坐标反查/光标/选区计算        │
└─────────────────────────────────────────────────────────────────────┘
```

### 为什么选 `skrifa` 矢量轮廓（`ui.Path`）而不是 Rust 光栅化？
1. **省包体**：`harfrust` 底层已经依赖 `read-fonts`，`skrifa` 复用同一份 `read-fonts`，几乎不增加重复代码；免去了在 Rust 中引入光栅化器（`zeno` / `vello_cpu` / `freetype`）及管理位图图集内存的复杂度。
2. **高清晰度 + 极速缓存**：传统蒙文字体的常用字形总量很少（例如 Noto Sans Mongolian 共 1,563 个字形）。Dart 层按 `(fontId, glyphId)` 缓存归一化 `ui.Path`（单位 Em），绘制时通过 `Canvas.save/translate/scale/rotate` 直接交给 Flutter Skia/Impeller GPU 渲染，任意 DPR 缩放绝对锐利、天然支持任意文字颜色与描边。

---

## 4. 多蒙文字体动态加载体系（`MglFontRegistry`）

**完全支持通过 Flutter `assets`、内存字节流或本地文件引入任意标准 Unicode OpenType 传统蒙文字体（`.ttf` / `.otf` / `.ttc`）**，并支持同一段 `TextSpan` 内混排不同风格的蒙文字体（正文字体、书法标题体、不同字重）。

```dart
// 1. 从 Flutter assets 加载（需在 pubspec.yaml 的 assets: 中声明）
await MglFontRegistry.registerAsset(
  family: 'MongolWhite',
  assetPath: 'assets/fonts/NotoSansMongolian-Regular.ttf',
  weight: FontWeight.w400,
  isDefault: true,
);

// 2. 从云端下载的内存字节动态注册（进一步压缩 App 首包包体）
await MglFontRegistry.registerBytes(
  family: 'MongolCalligraphy',
  bytes: downloadedFontBytes,
);

// 3. 业务直接使用标准 TextStyle.fontFamily 切换
MglText(
  'ᠮᠣᠩᠭᠣᠯ ᠪᠢᠴᠢᠭ',
  writingMode: WritingMode.verticalLr,
  style: TextStyle(fontFamily: 'MongolCalligraphy', fontSize: 22),
);
```

- **Rust 侧管理机制**：Dart 通过 `rootBundle.load(assetPath)` 读取 `Uint8List` 后一次性传入 Rust `FontRegistry`，Rust 分配稳定的 `font_id: u32` 并持久化持有字体字节（`Arc<Vec<u8>>`），支持按 `(family, weight, style)` 匹配与 `unregister(family)` 释放内存。
- **字体格式边界说明**：原生支持所有**标准 Unicode OpenType 蒙文字体**（Noto Sans Mongolian、Mongolian Baiti、Almas、奥云、蒙科立 Unicode 版等）。若业务需兼容老式 Menksoft PUA 私用区编码字体，可在上层接入类似 `mongol_code` 的编码转换前置钩子，不污染核心排版引擎。

---

## 5. 蒙文与中英文混排的「三级缺字动态回退」管线

为同时做到 **全端 100% 一致的蒙文变形**、**零 CJK/Emoji 字体包体** 和 **生僻字/彩色 Emoji 绝不出现豆腐块（tofu）**，设计三级回退链：

1. **Tier 1 — Rust 指定/默认蒙文字体**：`harfrust` 用当前 `TextStyle.fontFamily` 对应的 `font_id`（或默认蒙文字体）执行 Shaping。
2. **Tier 2 — Rust 可选字体回退链（`fontFamilyFallback`）**：业务可为 `MglFontRegistry` 注册轻量辅助字体（如另一套蒙文字体或几十 KB 的拉丁字体），缺字时优先在 Rust 内部按顺序探测 `cmap`。
3. **Tier 3 — 动态平台回退（Flutter 系统 `ui.Paragraph`）**：自动承接汉字、彩色 Emoji、拉丁/西里尔及所有 Rust 字体缺失字形。

### 两阶段联合排版流程（Rust 始终是唯一布局真源）

1. **阶段 A — 预分段与缺字检测（Rust `itemize_and_shape`）**：
   - 将输入文本与 `InlineSpan`（含 `WidgetSpan` 占位）切分为连续 Run：
     - **直立脚本**（CJK 汉字、全角标点、Emoji 组合序列）直接标记为 `FallbackRun(upright)`；
     - **旋转脚本**（蒙文 `U+1800–U+18AF`、`U+11660–U+1167F`、拉丁、半角）进入 `harfrust` Shaping。
   - **`.notdef` 二次扫描（动态缺字捕获）**：遍历 `harfrust` 输出的 `GlyphInfo`，一旦发现 `glyph_id == 0`（字体缺字），先查 Tier 2 回退字体，仍缺字则按 Cluster 边界切出并降级为 `FallbackRun`（交由系统字体绘制，并避开 `Noto Sans Mongolian` 直立拉丁/数字步进塌陷问题）。
2. **阶段 B — 回退段测量与联合折行（Dart 测宽 -> Rust `layout_lines`）**：
   - Dart 层仅对 `FallbackRun`（及 `WidgetSpan`）用原生 `ui.Paragraph` 测量出 `(width, height)`（带 LRU 缓存），连同 `maxHeight` 一并传回 Rust。
   - Rust 的 `VerticalLineBreaker` 统一执行多列 TB-LR 折行、强制绑定 `U+202F`（NNBSP）和 `U+180E`（MVS）、计算每列的 `centerBaselineX`（中心基线 X 坐标），输出最终的列度量与绘制指令列表。
   - 点击反查（`getPositionForOffset`）、横向光标（`getCaretRectForPosition`）和跨列选区（`getBoxesForSelection`）全部由 Rust 精确计算并返回。

---

## 6. 包体极致优化清单（Rust + Flutter 构建红线）

### 6.1 `Cargo.toml` Release 瘦身配置
```toml
[profile.release]
opt-level = "z"       # 优先压缩体积（可对比 "s" 的性能与体积平衡）
lto = true            # 跨 Crate 链接时死代码消除
codegen-units = 1     # 单编译单元最大化优化
panic = "abort"       # 移除栈展开表（省 ~10–15% 体积）
strip = true          # 剥离调试符号与符号表
```

### 6.2 依赖与构建规范
- **零重型依赖**：禁用不需要的默认 features（`default-features = false`），严禁引入 `regex`、`serde`、`tokio`、`icu`、`flutter_rust_bridge`。
- **紧凑 C-ABI**：使用扁平 `#[repr(C)]` 结构体与批量缓冲跨 FFI 传递布局结果，减少高频小对象跨界调用与序列化代码体积。
- **按 ABI 分发**：Android 发布严格启用 `--split-per-abi` 或 AAB；iOS 仅打包 `arm64` 真机切片；本地使用 `cargo bloat --release --crates` 在每个里程碑末尾检查体积回归。

---

## 7. 坐标系转换与编辑闭环（Layer 3）

- **局部坐标系**：原点左上角，列内字符沿 `+Y` 向下增长，新列沿 `+X` 向右增长（TB-LR）。
- **IME 上报**：`RenderVerticalEditable` 实现 `TextInputClient`，上报 `setEditableSizeAndTransform(size, transform)`、`setCaretRect(rect)`、`setComposingRect(rect)`；组合态（Composing）下划线绘制在字列一侧的垂直线。
- **方向键重映射**：`↓/↑` 单列内前后移字，`→/←` 跨列切换，`Enter` 向右新起一列，`Shift + 方向键` 扩选。
- **手势与菜单**：横向滚动（`Axis.horizontal`），左右锚定复制/粘贴浮层菜单，双击选词不劈开 `U+202F` 词缀。
