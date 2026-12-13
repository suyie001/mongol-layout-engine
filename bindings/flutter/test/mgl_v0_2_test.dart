import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mongol_layout_engine/mongol_layout_engine.dart';

void _registerTestFont() {
  final fontFile = File('../../assets/fonts/NotoSansMongolian-Regular.ttf');
  expect(fontFile.existsSync(), isTrue);
  MglFontRegistry.clearAll();
  final id = MglFontRegistry.registerBytes(
    family: 'NotoSansMongolian',
    bytes: fontFile.readAsBytesSync(),
    isDefault: true,
  );
  expect(id, greaterThan(0));
}

void main() {
  setUp(_registerTestFont);

  test('MglTextPainter measures, truncates with ellipsis, queries, paints, and disposes safely', () {
    const text =
        'ᠮᠣᠩᠭᠣᠯ\u{202F}ᠤᠨ ᠪᠢᠴᠢᠭ ᠲᠡᠦᠬᠡ ᠰᠣᠶᠣᠯ\u{202F}ᠤᠨ ᠦᠨᠡᠲᠦ ᠥᠪ ᠮᠥᠨ᠃';

    final painter = MglTextPainter(
      text: const TextSpan(text: text),
      defaultStyle: const TextStyle(
        fontFamily: 'NotoSansMongolian',
        fontSize: 20,
        color: Color(0xFF111111),
      ),
      maxLines: 2,
      ellipsis: '᠁',
      columnSpacing: 4.0,
    );

    painter.layout(maxHeight: 120.0);

    expect(painter.width, greaterThan(0));
    expect(painter.height, greaterThan(0));
    expect(painter.size, equals(Size(painter.width, painter.height)));
    expect(painter.lines.length, equals(2));
    expect(painter.didExceedMaxLines, isTrue);
    expect(painter.consumedUtf16End, greaterThan(0));
    expect(painter.consumedUtf16End, lessThan(text.length));

    // Interactive queries delegate to MglLayoutSession cleanly.
    final pos = painter.getPositionForOffset(const Offset(10, 10));
    expect(pos.offset, greaterThanOrEqualTo(0));
    final caret = painter.getCaretRectForPosition(const TextPosition(offset: 0));
    expect(caret.width, greaterThan(0));
    final word = painter.getWordBoundary(const TextPosition(offset: 2));
    expect(text.substring(word.start, word.end), equals('ᠮᠣᠩᠭᠣᠯ\u{202F}ᠤᠨ'));
    final boxes = painter.getBoxesForSelection(
      TextSelection(baseOffset: 0, extentOffset: painter.consumedUtf16End),
    );
    expect(boxes.length, greaterThanOrEqualTo(1));

    // Paint into an offscreen PictureRecorder (both full and sliced line range).
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    painter.paint(canvas, Offset.zero);
    painter.paint(canvas, const Offset(100, 0), startLine: 0, endLine: 1);
    final picture = recorder.endRecording();
    picture.dispose();

    // Double dispose is safe; post-dispose access throws StateError.
    painter.dispose();
    painter.dispose();
    expect(() => painter.size, throwsStateError);
  });

  testWidgets('RenderVerticalParagraph computes intrinsic dimensions and renders decorations Golden', (tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 260));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final key = GlobalKey();
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: ColoredBox(
          color: const Color(0xFFFFFFFF),
          child: Center(
            child: SizedBox(
              width: 300,
              height: 220,
              child: MglText.rich(
                const TextSpan(
                  children: [
                    TextSpan(
                      text: 'ᠮᠣᠩᠭᠣᠯ\u{202F}ᠤᠨ ',
                      style: TextStyle(
                        fontFamily: 'NotoSansMongolian',
                        fontSize: 22,
                        color: Color(0xFF1A237E),
                        backgroundColor: Color(0xFFFFF59D),
                        decoration: TextDecoration.underline,
                        decorationColor: Color(0xFFD32F2F),
                        decorationThickness: 2.0,
                      ),
                    ),
                    TextSpan(
                      text: 'ᠪᠢᠴᠢᠭ 汉字 ',
                      style: TextStyle(
                        fontFamily: 'NotoSansMongolian',
                        fontSize: 22,
                        color: Color(0xFF212121),
                        decoration: TextDecoration.lineThrough,
                        decorationColor: Color(0xFF388E3C),
                        decorationThickness: 1.5,
                      ),
                    ),
                    TextSpan(
                      text: 'ᠲᠡᠦᠬᠡ ᠰᠣᠶᠣᠯ᠃',
                      style: TextStyle(
                        fontFamily: 'NotoSansMongolian',
                        fontSize: 22,
                        color: Color(0xFF000000),
                      ),
                    ),
                  ],
                ),
                key: key,
                writingMode: WritingMode.verticalLr,
                columnSpacing: 8.0,
                verticalTextAlign: VerticalTextAlign.center,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final renderObj = tester.renderObject<RenderVerticalParagraph>(
      find.byKey(key),
    );
    final minW = renderObj.computeMinIntrinsicWidth(220);
    final maxW = renderObj.computeMaxIntrinsicWidth(220);
    final minH = renderObj.computeMinIntrinsicHeight(300);
    final maxH = renderObj.computeMaxIntrinsicHeight(300);
    expect(minW, greaterThan(0));
    expect(maxW, equals(minW));
    expect(minH, greaterThan(0));
    expect(maxH, equals(minH));

    await expectLater(
      find.byType(ColoredBox),
      matchesGoldenFile('goldens/mgl_v0_2_decorations_and_align.png'),
    );
  });

  testWidgets('MglPaginator + PageView.builder swipes across paginated Mongolian chapter', (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 260));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    const para =
        'ᠮᠣᠩᠭᠣᠯ\u{202F}ᠤᠨ ᠪᠢᠴᠢᠭ ᠲᠡᠦᠬᠡ ᠰᠣᠶᠣᠯ\u{202F}ᠤᠨ ᠦᠨᠡᠲᠦ ᠥᠪ ᠮᠥᠨ᠃ '
        '蒙古文电子书分页测试。\n';
    final chapter = List<String>.filled(20, para).join();
    const style = TextStyle(
      fontFamily: 'NotoSansMongolian',
      fontSize: 18,
      color: Color(0xFF000000),
    );

    final pages = MglPaginator.paginate(
      text: chapter,
      style: style,
      pageWidth: 280,
      pageHeight: 220,
      columnSpacing: 4.0,
    );

    expect(pages.length, greaterThan(2));
    expect(pages.first.utf16Start, equals(0));
    expect(pages.last.utf16End, equals(chapter.length));
    for (var i = 1; i < pages.length; i++) {
      expect(pages[i].utf16Start, equals(pages[i - 1].utf16End));
    }

    var activePage = 0;
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: PageView.builder(
          itemCount: pages.length,
          onPageChanged: (i) => activePage = i,
          itemBuilder: (context, index) {
            final slice = pages[index];
            return _TestReaderPage(
              key: ValueKey<int>(index),
              text: chapter.substring(slice.utf16Start, slice.utf16End),
              style: style,
            );
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(activePage, equals(0));
    expect(find.byKey(const ValueKey<int>(0)), findsOneWidget);

    // Swipe horizontally to page 1.
    await tester.drag(find.byType(PageView), const Offset(-260, 0));
    await tester.pumpAndSettle();
    expect(activePage, equals(1));
    expect(find.byKey(const ValueKey<int>(1)), findsOneWidget);
  });

  testWidgets('Golden: CJK vertical punctuation (brackets, dashes, ellipsis) mixed with Mongolian', (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 260));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      const Directionality(
        textDirection: TextDirection.ltr,
        child: ColoredBox(
          color: Color(0xFFFFFFFF),
          child: Center(
            child: SizedBox(
              width: 260,
              height: 220,
              child: MglText(
                '《蒙古秘史》（第一卷）——传统……\nᠮᠣᠩᠭᠣᠯ\u{202F}ᠤᠨ ᠪᠢᠴᠢᠭ，经典。',
                writingMode: WritingMode.verticalLr,
                columnSpacing: 8.0,
                style: TextStyle(
                  fontFamily: 'NotoSansMongolian',
                  fontSize: 20,
                  color: Color(0xFF111111),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await expectLater(
      find.byType(ColoredBox),
      matchesGoldenFile('goldens/mgl_v0_2_cjk_vertical_punctuation.png'),
    );
  });

  testWidgets(
    'v0.3 Tate-chu-yoko, indents, tab stops, language, and Semantics on MglText & MglTextField',
    (tester) async {
      final semantics = tester.ensureSemantics();
      final controller = MglTextEditingController(
        text: 'ᠮᠣᠩᠭᠣᠯ\u{202F}ᠤᠨ ᠪᠢᠴᠢᠭ',
      );
      addTearDown(controller.dispose);

      const sample = '2026年12月8日\tᠮᠣᠩᠭᠣᠯ\u{202F}ᠤᠨ ᠪᠢᠴᠢᠭ';
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Row(
            children: [
              SizedBox(
                width: 140,
                height: 220,
                child: MglText(
                  sample,
                  writingMode: WritingMode.verticalLr,
                  firstLineIndent: 32.0,
                  hangingIndent: 16.0,
                  tabSize: 80.0,
                  autoTateChuYokoDigits: 2,
                  language: 'MNG',
                  style: const TextStyle(
                    fontFamily: 'NotoSansMongolian',
                    fontSize: 20,
                    color: Color(0xFF111111),
                  ),
                ),
              ),
              SizedBox(
                width: 140,
                height: 220,
                child: MglTextField(
                  controller: controller,
                  writingMode: WritingMode.verticalLr,
                  style: const TextStyle(
                    fontFamily: 'NotoSansMongolian',
                    fontSize: 20,
                    color: Color(0xFF111111),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Verify MglText semantics label is exposed to VoiceOver/TalkBack.
      expect(find.bySemanticsLabel(sample), findsOneWidget);

      // Verify MglTextField semantics node reports textField + value.
      final editableLeafFinder = find.descendant(
        of: find.byType(MglTextField),
        matching: find.byWidgetPredicate(
          (w) => w.runtimeType.toString() == 'MglVerticalEditableLeaf',
        ),
      );
      final editableNode = tester.getSemantics(editableLeafFinder);
      expect(editableNode.value, controller.text);
      expect(editableNode.flagsCollection.isTextField, isTrue);

      // Verify MglTextPainter surfaces Tate-chu-yoko orientation & firstLineIndent.
      final painter = MglTextPainter(
        text: const TextSpan(
          text: '12月8日',
          style: TextStyle(fontFamily: 'NotoSansMongolian', fontSize: 20),
        ),
        defaultStyle: const TextStyle(
          fontFamily: 'NotoSansMongolian',
          fontSize: 20,
        ),
        firstLineIndent: 24.0,
        autoTateChuYokoDigits: 2,
      )..layout(maxHeight: 240);
      addTearDown(painter.dispose);
      expect(painter.lines.first.runs.first.y, closeTo(24.0, 0.01));
      expect(
        painter.lines.first.runs.any(
          (r) => r.orientation == MglRunOrientation.tateChuYoko,
        ),
        isTrue,
      );
      semantics.dispose();
    },
  );
}

class _TestReaderPage extends StatefulWidget {
  const _TestReaderPage({
    super.key,
    required this.text,
    required this.style,
  });

  final String text;
  final TextStyle style;

  @override
  State<_TestReaderPage> createState() => _TestReaderPageState();
}

class _TestReaderPageState extends State<_TestReaderPage> {
  late final MglTextPainter _painter;

  @override
  void initState() {
    super.initState();
    _painter = MglTextPainter(
      text: TextSpan(text: widget.text, style: widget.style),
      defaultStyle: widget.style,
      columnSpacing: 4.0,
    )..layout(maxHeight: 220, maxWidth: 280);
  }

  @override
  void dispose() {
    _painter.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: const Size(280, 220),
      painter: _TestPainter(_painter),
    );
  }
}

class _TestPainter extends CustomPainter {
  const _TestPainter(this.painter);
  final MglTextPainter painter;

  @override
  void paint(Canvas canvas, Size size) => painter.paint(canvas, Offset.zero);

  @override
  bool shouldRepaint(covariant _TestPainter oldDelegate) => false;
}
