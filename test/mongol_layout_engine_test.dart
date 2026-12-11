import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mongol_layout_engine/mongol_layout_engine.dart';

void main() {
  // Ordered first so the process-wide lazy loader starts unloaded.
  testWidgets(
    'lazy FFI loader stays unloaded for horizontalTb and non-Mongolian auto',
    (tester) async {
      expect(MglNativeLoader.isLoaded, isFalse);

      expect(
        resolveWritingMode('Hello 中文', WritingMode.auto),
        WritingMode.horizontalTb,
      );
      expect(
        resolveWritingMode('ᠮᠣᠩᠭᠣᠯ', WritingMode.horizontalTb),
        WritingMode.horizontalTb,
      );
      expect(
        resolveWritingMode('  "ᠮᠣᠩᠭᠣᠯ 中文', WritingMode.auto),
        WritingMode.verticalLr,
      );

      final controller = MglTextEditingController(text: 'Hello 中文');
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Overlay(
            initialEntries: [
              OverlayEntry(
                builder: (_) => Column(
                  children: [
                    const MglText(
                      'Hello 中文 2026',
                      writingMode: WritingMode.horizontalTb,
                    ),
                    const MglText('中文 Hello', writingMode: WritingMode.auto),
                    const MglText(
                      'ᠮᠣᠩᠭᠣᠯ forced horizontal',
                      writingMode: WritingMode.horizontalTb,
                    ),
                    const MglSelectableText(
                      'Selectable 中文 Hello',
                      writingMode: WritingMode.auto,
                    ),
                    MglTextField(
                      controller: controller,
                      writingMode: WritingMode.auto,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );

      expect(find.byType(Text), findsNWidgets(4));
      expect(find.byType(SelectableRegion), findsOneWidget);
      expect(find.byType(EditableText), findsOneWidget);
      expect(MglNativeLoader.isLoaded, isFalse);

      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  test('mglVersion lazily loads Rust library and returns version', () {
    expect(mglVersion(), '0.1.0');
    expect(MglNativeLoader.isLoaded, isTrue);
  });

  test('MglFontRegistry registers and unregisters NotoSansMongolian bytes', () {
    MglFontRegistry.clearAll();
    final fontFile = File('example/assets/fonts/NotoSansMongolian-Regular.ttf');
    expect(fontFile.existsSync(), isTrue);

    final bytes = fontFile.readAsBytesSync();
    final fontId = MglFontRegistry.registerBytes(
      family: 'NotoSansMongolian',
      bytes: bytes,
      isDefault: true,
    );

    expect(fontId, greaterThan(0));
    expect(MglFontRegistry.glyphCount(fontId), greaterThan(1500));
    expect(MglFontRegistry.fontCount, 1);

    expect(MglFontRegistry.unregister(fontId), isTrue);
    expect(MglFontRegistry.fontCount, 0);
    expect(MglFontRegistry.unregister(fontId), isFalse);
  });

  test('MglFontRegistry rejects invalid font bytes', () {
    expect(
      () => MglFontRegistry.registerBytes(
        family: 'InvalidFont',
        bytes: Uint8List.fromList([1, 2, 3, 4]),
      ),
      throwsStateError,
    );
  });
}
