# `MongolLayoutEngine` — Apple 原生 SDK（macOS / iOS）

基于 Rust 核心排版引擎（`harfrust` + `skrifa` + 精简 C-ABI `MglFfi.xcframework`）与 Apple CoreGraphics / CoreText 的传统蒙古文（TB-LR / `vertical-lr`）原生排版、编辑与图片导出库，支持 **macOS 13+**（AppKit / SwiftUI / InputMethodKit）与 **iOS 15+**（UIKit / SwiftUI / Keyboard Extension）。

## 核心特性

- **零强制捆绑字体**：SDK 本体不含任何字体文件，通过 `MglFontRegistry` 按需加载任意标准 Unicode OpenType 蒙文字体（`.ttf` / `.otf` / `.ttc`），支持可变字体 `wght` 轴与 OpenType 语言标签（`MNG`/`TOD`/`MCH`/`SIB`）。
- **双引擎 `WritingMode` 懒加载**：`WritingMode.horizontalTb` 及非蒙文 `WritingMode.auto` 零开销透传系统原生控件，**不触发 Rust FFI**。
- **出版级竖排与 IME 能力**：支持 `MglLayoutConfig`（对齐、截断省略号 `᠁`、纵中横、首行/悬挂缩进、Tab 制表位、动态 `centralSpineEm`）、竖排侧边波浪/虚线语法诊断装饰（`MglDiagnosticRange` + `diagnosticHitTest`）、非激活 `NSPanel` 透明毛玻璃兼容（`MglNSLabel`）与离屏 `@3x` 高清图片导出（`MglImageExporter`）。
- **iOS 键盘扩展低内存治理**：支持 `setShapeCacheCapacity`、`clearShapeCache` 与 `MglGlyphPathCache.shared.trim`，满足 iOS Extension 48 MB 内存红线。
- **原生无障碍**：`MglNSLabel` / `MglNSTextView` 完整实现 `NSAccessibility`；iOS `MglLabel` 支持 VoiceOver。

---

## 安装与构建

### 1. 构建 XCFramework

```bash
# 仅构建当前 macOS 架构（开发/单测快速模式）
bash scripts/build_xcframework.sh --macos-only

# 构建完整全端 XCFramework（macOS arm64+x86_64 + iOS arm64 + iOS Simulator arm64）
bash scripts/build_xcframework.sh
```

产物位于 `bindings/apple/Artifacts/MglFfi.xcframework`。

### 2. Swift Package Manager 接入

在宿主工程（如 macOS IMK 输入法或 iOS App）的 `Package.swift` 中添加本地依赖：

```swift
dependencies: [
    .package(path: "../mongol-layout-engine/bindings/apple")
],
targets: [
    .target(
        name: "YourApp",
        dependencies: [
            .product(name: "MongolLayoutEngine", package: "apple")
        ]
    )
]
```

---

## 使用案例

### 案例 1：注册蒙文字体

```swift
import MongolLayoutEngine

// 从 App Bundle 注册（推荐）
try MglFontRegistry.shared.registerBundleResource(
    family: "NotoSansMongolian",
    resource: "NotoSansMongolian-Regular",
    withExtension: "ttf",
    isDefault: true
)

// 或从本地文件 / 内存 Data 动态注册多字体
try MglFontRegistry.shared.registerFile(
    family: "MenkQagan",
    url: fontFileURL,
    weight: 400
)
```

### 案例 2：macOS `IMKInputController` 非激活悬浮候选窗（`NSPanel`）

`MglNSLabel` 默认 `acceptsFirstResponder = false` 且 `isOpaque = false`，可直接嵌入 `NSVisualEffectView`（毛玻璃 + Dark Mode）而不抢夺宿主应用焦点：

```swift
import AppKit
import MongolLayoutEngine

let candidate = "ᠮᠣᠩᠭᠣᠯ\u{202F}ᠤᠨ ᠪᠢᠴᠢᠭ ᠲᠡᠦᠬᠡ"
let style = MglTextStyle(
    fontFamily: "NotoSansMongolian",
    fontSize: 20,
    color: NSColor.labelColor.cgColor
)

// 1. 先用零字形物化的 measureSingleColumn 极速计算候选条宽高（< 0.1ms）
let size = MglLayoutCoordinator.measureSingleColumn(
    text: candidate,
    style: style,
    maxHeight: 180
)

// 2. 创建单列截断候选标签（超长自动显示蒙文省略号 '᠁'）
let label = MglNSLabel(
    text: candidate,
    style: style,
    layoutConfig: MglLayoutConfig(maxLines: 1, ellipsis: "᠁")
)
label.frame = NSRect(origin: .zero, size: size)
label.onTap = {
    // 选中当前候选词上屏，不会抢占 firstResponder
}
```

### 案例 3：竖排编辑器 + 语法纠错波浪线与 `QuickFix` 点击命中

```swift
import CoreGraphics
import MongolLayoutEngine

let editor = MglNSTextView(
    text: "ᠮᠣᠩᠭᠣᠯ\u{202F}ᠤᠨ ᠪᠢᠴᠢᠭ",
    style: MglTextStyle(fontFamily: "NotoSansMongolian", fontSize: 22),
    isEditable: true
)

// 同时展示：红色波浪线（语法错误）+ 蓝色虚线（用词建议）
editor.diagnostics = [
    MglDiagnosticRange(
        utf16Range: NSRange(location: 0, length: 6),
        style: .wavy,
        color: CGColor(red: 0.86, green: 0.15, blue: 0.15, alpha: 1.0)
    ),
    MglDiagnosticRange(
        utf16Range: NSRange(location: 7, length: 2),
        style: .dotted,
        color: CGColor(red: 0.15, green: 0.39, blue: 0.92, alpha: 1.0)
    ),
]

// 点击命中检测（用于弹出 QuickFix 气泡）
if let session = editor.session,
   let hit = session.diagnosticHitTest(point: clickedLocalPoint, in: editor.diagnostics) {
    print("Tapped diagnostic range:", hit.utf16Range)
}
```

### 案例 4：出版级排版（纵中横、首行缩进、Tab、语言标签）与电子书分页

```swift
let style = MglTextStyle(
    fontFamily: "NotoSansMongolian",
    fontSize: 20,
    weight: 700,           // 可变字体自动驱动 wght=700 轴
    language: "MNG"        // 支持 "MNG" / "TOD" / "MCH" / "SIB"
)

// 1. 纵中横（autoTateChuYokoDigits = 2 自动直立横置 "12"、"8"）+ 缩进 + Tab
let session = MglLayoutCoordinator.createSession(
    text: "2026年12月8日\tᠮᠣᠩᠭᠣᠯ\u{202F}ᠤᠨ ᠪᠢᠴᠢᠭ",
    style: style,
    maxHeight: 360,
    config: MglLayoutConfig(
        textAlign: .justify,
        columnSpacing: 6,
        paragraphSpacing: 14,
        firstLineIndent: 40,
        hangingIndent: 20,
        tabSize: 100,
        autoTateChuYokoDigits: 2
    )
)

// 2. 十万字级流式电子书分页（返回连续 UTF-8 字节区间切片）
let pages: [MglPageSlice] = MglLayoutCoordinator.paginate(
    text: longChapterText,
    style: style,
    pageWidth: 360,
    pageHeight: 560,
    columnSpacing: 6,
    paragraphSpacing: 14
)
```

### 案例 5：移动端「一键转高清图片卡片」（微信 / 社交分享）

```swift
let (pngData, pixelSize) = try MglImageExporter.renderToData(
    text: "ᠮᠣᠩᠭᠣᠯ\u{202F}ᠤᠨ ᠪᠢᠴᠢᠭ 传统蒙古文 🎯",
    style: MglTextStyle(fontFamily: "NotoSansMongolian", fontSize: 22),
    options: MglImageExportOptions(
        maxColumnHeight: 420,
        padding: .all(24),
        scale: 3.0, // @3x 超清防锯齿
        backgroundColor: CGColor(red: 1, green: 1, blue: 1, alpha: 1),
        cornerRadius: 16,
        borderColor: CGColor(red: 0.88, green: 0.90, blue: 0.94, alpha: 1),
        format: .png // 支持 .png / .jpeg(quality:) / .webp(quality:)
    )
)
// 将 pngData 写入剪贴板或 UIActivityViewController 分享
```

### 案例 6：iOS 键盘扩展低内存治理（48 MB 硬限）

```swift
// 启动时限制缓存上限
MglFontRegistry.shared.setShapeCacheCapacity(32)
MglGlyphPathCache.shared.trim(maxEntries: 512)

// 在 UIInputViewController.didReceiveMemoryWarning() 中一行释放
override func didReceiveMemoryWarning() {
    super.didReceiveMemoryWarning()
    MglFontRegistry.shared.handleMemoryWarning(shapeCacheLimit: 32, glyphCacheLimit: 0)
}
```

---

## 运行单元测试

```bash
cd bindings/apple
swift test
```
