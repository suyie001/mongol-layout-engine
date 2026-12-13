# `mgl-android` — Android 原生 SDK（Kotlin / View / Jetpack Compose）

基于 Rust 核心排版引擎（`harfrust` + `skrifa` + 紧凑 JNI `libmgl_jni.so`）与 Android `Canvas` / `StaticLayout` 的传统蒙古文（TB-LR / `vertical-lr`）原生排版、编辑与图片导出库，支持 **minSdk 24+**。

## 核心特性

- **极简包体**：Release AAR（含 `arm64-v8a` + `armeabi-v7a` + `x86_64` 三架构 `libmgl_jni.so`）总大小仅 **~1.9 MB**，零强制内置字体。
- **双引擎懒加载**：`WritingMode.HORIZONTAL_TB` 与非蒙文 `WritingMode.AUTO` 不触发 `System.loadLibrary("mgl_jni")`。
- **View + Jetpack Compose 双栈**：提供传统 `MglTextView`、`MglEditText`（完整 `BaseInputConnection` IME 组合态、双击不拆 `U+202F` 选词、TalkBack 无障碍）以及 Compose 组件。
- **IME 语法诊断与微信转图**：支持竖排侧边波浪线/虚线（`MglDiagnosticRange`）、纵中横（`TATE_CHU_YOKO`）、离屏高清卡片导出（`MglImageExporter` 输出 PNG / JPEG / WebP）以及 `onLowMemory` 缓存治理。

---

## 构建与接入

### 1. 编译三架构 JNI 动态库（`libmgl_jni.so`）

```bash
# 需要 cargo-ndk 及 Rust Android 目标（arm64 / armv7 / x86_64）
ANDROID_NDK_HOME="$ANDROID_HOME/ndk/<你的NDK版本>" bash scripts/build_android_jni.sh
```

生成的 `.so` 会自动输出到 `bindings/android/mgl-android/src/main/jniLibs/{arm64-v8a,armeabi-v7a,x86_64}/libmgl_jni.so`。

### 2. 运行单测与打包 Release AAR

```bash
cd bindings/android
./gradlew :mgl-android:testDebugUnitTest :mgl-android:assembleRelease
```

Release AAR 位于：`bindings/android/mgl-android/build/outputs/aar/mgl-android-release.aar`。

### 3. 在业务 Android 工程中引入

将 `mgl-android-release.aar` 放入 `app/libs/`，在 `app/build.gradle.kts` 中加入：

```kotlin
dependencies {
    implementation(files("libs/mgl-android-release.aar"))
}
```

（库内已附带 `consumer-rules.pro`，R8/ProGuard 会自动保留 `MglNativeBridge` 的 JNI 签名。）

---

## 使用案例

### 案例 1：动态注册蒙文字体（`Application.onCreate`）

```kotlin
import dev.mongollayout.engine.core.MglFontRegistry

MglFontRegistry.registerAsset(
    context = applicationContext,
    family = "NotoSansMongolian",
    assetPath = "fonts/NotoSansMongolian-Regular.ttf",
    isDefault = true,
)
```

### 案例 2：使用竖排文本视图与编辑器（View）

```kotlin
import android.graphics.Color
import dev.mongollayout.engine.core.MglTextStyle
import dev.mongollayout.engine.view.MglDiagnosticRange
import dev.mongollayout.engine.view.MglDiagnosticStyle
import dev.mongollayout.engine.view.MglEditText
import dev.mongollayout.engine.view.MglTextView

val style = MglTextStyle(
    fontFamily = "NotoSansMongolian",
    fontSizePx = 56f,
    color = Color.parseColor("#111827"),
)

// 1. 只读竖排文本（支持 TalkBack 朗读）
val label = MglTextView(context).apply {
    text = "ᠮᠣᠩᠭᠣᠯ\u202Fᠤᠨ ᠪᠢᠴᠢᠭ 传统蒙古文 🎯"
    textStyle = style
}

// 2. 竖排编辑器 + 侧边语法波浪线
val editor = MglEditText(context).apply {
    text = "ᠮᠣᠩᠭᠣᠯ\u202Fᠤᠨ ᠪᠢᠴᠢᠭ"
    textStyle = style
    diagnostics = listOf(
        MglDiagnosticRange(
            startUtf16 = 0,
            endUtf16 = 6,
            style = MglDiagnosticStyle.WAVY,
            color = Color.parseColor("#DC2626"),
        ),
    )
    onTextChanged = { updated -> /* 同步业务状态 */ }
}
```

### 案例 3：电子书流式分页（`VerticalLayoutCoordinator.paginate`）

```kotlin
import dev.mongollayout.engine.core.VerticalLayoutCoordinator

val pages = VerticalLayoutCoordinator.paginate(
    text = chapterText,
    style = style,
    pageWidth = 960f,
    pageHeight = 1440f,
    columnSpacing = 12f,
    paragraphSpacing = 28f,
)
// 每页返回精确连续 UTF-8 字节区间 (byteStart..byteEnd)，直接配合 ViewPager2 渲染
```

### 案例 4：微信 / IM「一键转高清图片发送」（`MglImageExporter`）

```kotlin
import android.graphics.Color
import dev.mongollayout.engine.view.MglImageExportOptions
import dev.mongollayout.engine.view.MglImageExporter
import dev.mongollayout.engine.view.MglImageFormat

val pngBytes: ByteArray = MglImageExporter.renderToBytes(
    text = "ᠮᠣᠩᠭᠣᠯ\u202Fᠤᠨ ᠪᠢᠴᠢᠭ 传统蒙古文 🎯",
    style = style,
    options = MglImageExportOptions(
        maxColumnHeightPx = 960f,
        paddingPx = 48f,
        backgroundColor = Color.WHITE,
        cornerRadiusPx = 32f,
        borderColor = Color.parseColor("#E2E8F0"),
        format = MglImageFormat.PNG, // 支持 PNG / JPEG / WEBP
    ),
)
```

### 案例 5：Android 输入法低内存回调治理

```kotlin
override fun onLowMemory() {
    super.onLowMemory()
    MglFontRegistry.handleLowMemory(shapeCacheLimit = 32, glyphCacheLimit = 0)
}
```
