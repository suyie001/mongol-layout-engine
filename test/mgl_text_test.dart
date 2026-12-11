import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mongol_layout_engine/mongol_layout_engine.dart';

const _fontPath = 'example/assets/fonts/NotoSansMongolian-Regular.ttf';

void main() {
  setUp(() async {
    MglFontRegistry.clearAll();
    VerticalLayoutCoordinator.clearFallbackCache();
  });

  testWidgets(
    'multi-font TextSpan switching and unregister fallback work end-to-end',
    (tester) async {
      final fontIdA = await tester.runAsync(
        () => MglFontRegistry.registerFile(
          family: 'FontA',
          filePath: _fontPath,
          weight: FontWeight.w400,
          isDefault: true,
        ),
      );
      expect(fontIdA, isNotNull);
      final bytes = File(_fontPath).readAsBytesSync();
      final fontIdB = MglFontRegistry.registerBytes(
        family: 'FontB',
        bytes: bytes,
        weight: FontWeight.w700,
      );

      expect(MglFontRegistry.defaultFontId, fontIdA);
      expect(MglFontRegistry.isRegisteredFamily('FontA'), isTrue);
      expect(MglFontRegistry.isRegisteredFamily('FontB'), isTrue);
      expect(MglFontRegistry.isRegisteredFamily('SystemSans'), isFalse);

      await tester.pumpWidget(
        const Directionality(
          textDirection: TextDirection.ltr,
          child: SizedBox(
            width: 300,
            height: 220,
            child: MglText.rich(
              TextSpan(
                style: TextStyle(fontSize: 22, color: Color(0xFF111111)),
                children: [
                  TextSpan(
                    text: 'ᠮᠣᠩᠭᠣᠯ\u{202F}ᠤᠨ ',
                    style: TextStyle(fontFamily: 'FontA'),
                  ),
                  TextSpan(
                    text: 'ᠪᠢᠴᠢᠭ',
                    style: TextStyle(
                      fontFamily: 'FontB',
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
              writingMode: WritingMode.auto,
            ),
          ),
        ),
      );

      final renderObj = tester.renderObject<RenderVerticalParagraph>(
        find.byWidgetPredicate((w) => w.runtimeType.toString() == '_VerticalRichText'),
      );
      final result = renderObj.layoutResult!;
      final glyphFontIds = <int>{};
      for (final line in result.lines) {
        for (final run in line.runs) {
          if (run.kind == MglRunKind.glyphs) {
            glyphFontIds.add(run.refId);
            for (final g in run.glyphs) {
              expect(g.glyphId, isNonZero);
            }
          }
        }
      }
      expect(glyphFontIds, containsAll(<int>[fontIdA!, fontIdB]));
      expect(GlyphPathCache.shared.length, greaterThan(0));

      // Unregister FontB -> span requesting FontB falls back to default FontA.
      expect(MglFontRegistry.unregisterFamily('FontB'), 1);
      expect(MglFontRegistry.isRegisteredFamily('FontB'), isFalse);

      await tester.pumpWidget(
        const Directionality(
          textDirection: TextDirection.ltr,
          child: SizedBox(
            width: 300,
            height: 220,
            child: MglText.rich(
              TextSpan(
                style: TextStyle(fontSize: 22, color: Color(0xFF111111)),
                children: [
                  TextSpan(
                    text: 'ᠮᠣᠩᠭᠣᠯ ',
                    style: TextStyle(fontFamily: 'FontA'),
                  ),
                  TextSpan(
                    text: 'ᠪᠢᠴᠢᠭ',
                    style: TextStyle(fontFamily: 'FontB'),
                  ),
                ],
              ),
              writingMode: WritingMode.verticalLr,
            ),
          ),
        ),
      );

      final afterResult = renderObj.layoutResult!;
      for (final line in afterResult.lines) {
        for (final run in line.runs) {
          if (run.kind == MglRunKind.glyphs) {
            expect(run.refId, fontIdA);
          }
        }
      }
    },
  );

  testWidgets(
    'mixed Mongolian CJK Emoji WidgetSpan TB-LR columns and zero .notdef',
    (tester) async {
      MglFontRegistry.registerBytes(
        family: 'MongolMain',
        bytes: File(_fontPath).readAsBytesSync(),
        isDefault: true,
      );

      const badgeKey = Key('m2-badge');

      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 360,
              height: 150,
              child: MglText.rich(
                TextSpan(
                  style: const TextStyle(fontSize: 20, color: Color(0xFF000000)),
                  children: [
                    const TextSpan(
                      text:
                          'ᠮᠣᠩᠭᠣᠯ 𠮷 𰻞 👨‍👩‍👧‍👦 café 100% 🎯 ',
                    ),
                    WidgetSpan(
                      child: SizedBox(
                        key: badgeKey,
                        width: 28,
                        height: 28,
                      ),
                    ),
                    const TextSpan(
                      text:
                          ' ᠨᠢᠭᠡ ᠬᠣᠶᠠᠷ ᠭᠤᠷᠪᠠ ᠳᠦᠷᠪᠡ ᠲᠠᠪᠤ ᠵᠢᠷᠭᠤᠭ᠎ᠠ ᠳᠣᠯᠣᠭ᠎ᠠ',
                    ),
                  ],
                ),
                writingMode: WritingMode.verticalLr,
              ),
            ),
          ),
        ),
      );

      final renderObj = tester.renderObject<RenderVerticalParagraph>(
        find.byWidgetPredicate((w) => w.runtimeType.toString() == '_VerticalRichText'),
      );
      final result = renderObj.layoutResult!;
      expect(result.lines.length, greaterThanOrEqualTo(2));

      // Strict TB-LR left-to-right column progression.
      for (var i = 0; i + 1 < result.lines.length; i++) {
        expect(result.lines[i + 1].x, greaterThan(result.lines[i].x));
      }

      // Verify zero .notdef glyphs & centerBaselineX alignment across runs.
      var sawFallback = false;
      var sawInlineObject = false;
      for (final line in result.lines) {
        for (final run in line.runs) {
          expect(
            (run.x + run.width * 0.5 - line.centerBaselineX).abs(),
            lessThan(0.01),
          );
          if (run.kind == MglRunKind.glyphs) {
            for (final g in run.glyphs) {
              expect(g.glyphId, isNonZero);
            }
          } else if (run.kind == MglRunKind.fallback) {
            sawFallback = true;
            expect(run.fallbackParagraph, isNotNull);
          } else if (run.kind == MglRunKind.inlineObject) {
            sawInlineObject = true;
          }
        }
      }
      expect(sawFallback, isTrue);
      expect(sawInlineObject, isTrue);

      // Verify WidgetSpan child was positioned cleanly inside paragraph bounds.
      final badgeBox = tester.renderObject<RenderBox>(find.byKey(badgeKey));
      expect(badgeBox.size, const Size(28, 28));
      final pd = badgeBox.parentData! as VerticalParagraphParentData;
      expect(pd.offset.dx, greaterThanOrEqualTo(0.0));
      expect(pd.offset.dy, greaterThanOrEqualTo(0.0));
    },
  );

  testWidgets('Golden: mongolian ligatures, NNBSP, MVS, FVS and TB-LR columns', (
    tester,
  ) async {
    MglFontRegistry.registerBytes(
      family: 'NotoSansMongolian',
      bytes: File(_fontPath).readAsBytesSync(),
      isDefault: true,
    );

    const sample =
        'ᠮᠣᠩᠭᠣᠯ\u{202F}ᠤᠨ ᠪᠢᠴᠢᠭ\u{202F}ᠲᠦ '
        'ᠨᠢᠭᠡ ᠬᠣᠶᠠᠷ ᠭᠤᠷᠪᠠ ᠳᠦᠷᠪᠡ ᠲᠠᠪᠤ '
        'ᠵᠢᠷᠭᠤᠭ\u{180E}ᠠ ᠳᠣᠯᠣᠭ\u{180E}ᠠ '
        'ᠠ\u{180B} ᠣ\u{180C} ᠥ\u{180D} ᠮᠣᠩᠭᠣᠯ\u{180A}';

    await tester.pumpWidget(
      const Directionality(
        textDirection: TextDirection.ltr,
        child: RepaintBoundary(
          child: ColoredBox(
            color: Color(0xFFFFFFFF),
            child: Padding(
              padding: EdgeInsets.all(16),
              child: SizedBox(
                width: 320,
                height: 220,
                child: MglText(
                  sample,
                  writingMode: WritingMode.verticalLr,
                  style: TextStyle(
                    fontFamily: 'NotoSansMongolian',
                    fontSize: 22,
                    color: Color(0xFF1A1A2E),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    await expectLater(
      find.byType(RepaintBoundary).first,
      matchesGoldenFile('goldens/mongolian_ligatures_and_controls.png'),
    );
  });

  testWidgets('Golden: mixed script multifont and WidgetSpan', (tester) async {
    final bytes = File(_fontPath).readAsBytesSync();
    MglFontRegistry.registerBytes(
      family: 'FontA',
      bytes: bytes,
      isDefault: true,
    );
    MglFontRegistry.registerBytes(
      family: 'FontB',
      bytes: bytes,
      weight: FontWeight.w700,
    );

    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: RepaintBoundary(
          child: ColoredBox(
            color: const Color(0xFFFFFFFF),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: SizedBox(
                width: 360,
                height: 220,
                child: MglText.rich(
                  TextSpan(
                    style: const TextStyle(
                      fontSize: 20,
                      color: Color(0xFF111827),
                    ),
                    children: [
                      const TextSpan(
                        text: 'ᠮᠣᠩᠭᠣᠯ\u{202F}ᠤᠨ ',
                        style: TextStyle(
                          fontFamily: 'FontA',
                          color: Color(0xFF1E3A8A),
                        ),
                      ),
                      const TextSpan(
                        text: '传统 Flutter 2026 🎯 ',
                      ),
                      WidgetSpan(
                        child: Container(
                          width: 24,
                          height: 24,
                          decoration: const BoxDecoration(
                            color: Color(0xFF2563EB),
                            borderRadius: BorderRadius.all(Radius.circular(6)),
                          ),
                        ),
                      ),
                      const TextSpan(
                        text: ' ᠪᠢᠴᠢᠭ\u{202F}ᠲᠦ 𠮷 𰻞',
                        style: TextStyle(
                          fontFamily: 'FontB',
                          color: Color(0xFF065F46),
                        ),
                      ),
                    ],
                  ),
                  writingMode: WritingMode.verticalLr,
                ),
              ),
            ),
          ),
        ),
      ),
    );

    await expectLater(
      find.byType(RepaintBoundary).first,
      matchesGoldenFile('goldens/mixed_script_multifont_widgetspan.png'),
    );
  });
}
