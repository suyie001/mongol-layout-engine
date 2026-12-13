# `mongol_layout_engine` — Flutter SDK

基于 Rust 核心排版引擎（`harfrust` + `skrifa` + `@Native` Dart Build Hooks）与 Flutter 自绘渲染层（`RenderVerticalParagraph`、`RenderVerticalEditable`、`MglTextPainter`）的传统蒙古文（TB-LR / `vertical-lr`）跨端排版与编辑插件。

## 核心特性

- **Dart Build Hooks（`hook/build.dart` / Native Assets）**：`flutter run` / `flutter test` / `flutter build apk` 自动交叉编译并打包目标架构 `libmgl_ffi.{dylib,so,dll}`（Android 自动探测本地 NDK clang 链接器），无需 CocoaPods 脚本或手工拷贝动态库。
- **双引擎零开销分流**：`WritingMode.horizontalTb` 与非蒙文 `WritingMode.auto` 直接透传 Flutter 原生 `Text` / `SelectableRegion` / `EditableText`，**不加载 Rust 动态库**。
- **完整出版与阅读能力（v0.3）**：动态 `central_spine_em`、多蒙文字体动态注册与 `TextSpan`/`WidgetSpan` 混排、三级缺字回退、OpenType 语言标签（`MNG`/`TOD`/`MCH`/`SIB`）、可变字体 `wght` 轴、纵中横、首行/悬挂缩进、Tab 制表位、装饰线、十万字级电子书分页（`MglPaginator`）、独立 `MglTextPainter` 以及 VoiceOver / TalkBack `Semantics` 无障碍支持。

---

## 接入方式

```yaml
dependencies:
  mongol_layout_engine:
    path: ../mongol-layout-engine/bindings/flutter
```

---

## 使用案例

### 案例 1：注册蒙文字体

```dart
import 'package:mongol_layout_engine/mongol_layout_engine.dart';

await MglFontRegistry.registerAsset(
  family: 'MongolRegular',
  assetPath: 'assets/fonts/NotoSansMongolian-Regular.ttf',
  isDefault: true,
);
```

### 案例 2：出版级竖排文本（纵中横、首行缩进、Tab、语言标签、装饰线）

```dart
MglText(
  '2026年12月8日\tᠮᠣᠩᠭᠣᠯ\u{202F}ᠤᠨ ᠪᠢᠴᠢᠭ 《传统》',
  writingMode: WritingMode.verticalLr,
  verticalTextAlign: VerticalTextAlign.justify,
  firstLineIndent: 36,
  hangingIndent: 18,
  tabSize: 96,
  autoTateChuYokoDigits: 2,
  language: 'MNG',
  columnSpacing: 6,
  paragraphSpacing: 14,
  maxLines: 4,
  overflow: TextOverflow.ellipsis, // 自动使用蒙文省略号 '᠁'
  style: const TextStyle(
    fontFamily: 'MongolRegular',
    fontSize: 20,
    backgroundColor: Color(0xFFFEF3C7),
    decoration: TextDecoration.underline,
  ),
);
```

### 案例 3：十万字级电子书分页阅读器（`MglPaginator` + `MglTextPainter`）

```dart
final pages = MglPaginator.paginate(
  text: chapterText,
  style: const TextStyle(fontFamily: 'MongolRegular', fontSize: 20),
  pageSize: const Size(360, 560),
  columnSpacing: 6,
  paragraphSpacing: 14,
);

PageView.builder(
  itemCount: pages.length,
  itemBuilder: (context, index) {
    final slice = pages[index];
    final pageText = chapterText.substring(slice.utf16Start, slice.utf16End);
    return CustomPaint(
      size: const Size(360, 560),
      painter: _VerticalPagePainter(pageText),
    );
  },
);
```

### 案例 4：竖排编辑器（支持蒙文输入法、组合态下划线、长按粘贴与无障碍）

```dart
final controller = MglTextEditingController(
  text: 'ᠮᠣᠩᠭᠣᠯ\u{202F}ᠤᠨ ᠪᠢᠴᠢᠭ',
);

MglTextField(
  controller: controller,
  writingMode: WritingMode.verticalLr,
  hintText: 'ᠮᠣᠩᠭᠣᠯ ᠪᠢᠴᠢᠭ...',
  style: const TextStyle(fontFamily: 'MongolRegular', fontSize: 22),
);
```

---

## 开发与测试命令

```bash
# 静态分析 + 单元测试 + Golden 视觉回归测试
cd bindings/flutter
flutter analyze && flutter test

# 运行 macOS / 移动端示例工程
cd example
flutter run -d macos

# 编译真机 Android Release APK（自动交叉编译并内置 arm64-v8a + armeabi-v7a）
flutter build apk --release --target-platform android-arm64,android-arm
```
