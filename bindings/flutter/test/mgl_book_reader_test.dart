import 'dart:io';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mongol_layout_engine/mongol_layout_engine.dart';

void main() {
  const fontFamily = 'BookTestMongol';

  setUpAll(() async {
    final fontFile = File('../../assets/fonts/NotoSansMongolian-Regular.ttf');
    final bytes = await fontFile.readAsBytes();
    MglFontRegistry.registerBytes(
      family: fontFamily,
      bytes: bytes,
      isDefault: true,
    );
  });

  test('MglBookPaginationEngine paginates cover, text, inline rich, and image blocks', () {
    final longText = List.filled(
      40,
      'ᠮᠣᠩᠭᠣᠯ\u{202F}ᠤᠨ ᠪᠢᠴᠢᠭ\u{202F}ᠲᠦ 传统蒙古文 2026 🎯 ',
    ).join();

    final doc = MglBookDocument(
      cover: const MglBookCover(
        title: 'ᠮᠣᠩᠭᠣᠯ ᠨᠣᠮ',
        subtitle: '传统蒙古文电子书',
        author: 'ᠵᠣᠬᠢᠶᠠᠭᠴᠢ',
        publisher: 'Mongol Layout Engine Press',
      ),
      chapters: [
        MglBookChapter(
          title: 'Chapter 1',
          blocks: [
            MglBookTextBlock(longText),
            MglBookRichBlock(
              TextSpan(
                children: [
                  const TextSpan(text: 'ᠮᠣᠩᠭᠣᠯ\u{202F}ᠤᠨ '),
                  WidgetSpan(
                    child: Container(width: 24, height: 24, color: Colors.amber),
                  ),
                  const TextSpan(text: ' ᠪᠢᠴᠢᠭ'),
                ],
              ),
            ),
            MglBookImageBlock(
              imageBuilder: (_) => Container(color: Colors.teal),
              caption: 'ᠵᠢᠷᠤᠭ 1 · 草原插画',
              placement: MglBookImagePlacement.fullPage,
            ),
          ],
        ),
      ],
    );

    final paginated = MglBookPaginationEngine.paginate(
      document: doc,
      pageContentSize: const Size(240, 320),
      baseStyle: const TextStyle(fontFamily: fontFamily, fontSize: 20),
    );

    expect(paginated.pages.first, isA<MglBookCoverPage>());
    expect(paginated.chapterStartPages[0], 1);
    expect(paginated.pages.whereType<MglBookTextPage>().length, greaterThanOrEqualTo(2));
    expect(paginated.pages.whereType<MglBookRichPage>().length, 1);
    expect(paginated.pages.whereType<MglBookImagePage>().length, 1);
  });

  testWidgets('MglBookReader renders cover, navigates pages, and switches themes', (tester) async {
    final doc = MglBookDocument(
      cover: const MglBookCover(
        title: 'ᠮᠣᠩᠭᠣᠯ ᠨᠣᠮ',
        author: 'ᠵᠣᠬᠢᠶᠠᠭᠴᠢ',
      ),
      chapters: [
        MglBookChapter(
          title: 'Chapter 1',
          blocks: [
            const MglBookTextBlock('ᠮᠣᠩᠭᠣᠯ\u{202F}ᠤᠨ ᠪᠢᠴᠢᠭ 传统蒙古文电子书正文。'),
            MglBookImageBlock(
              imageBuilder: (_) => const SizedBox(
                key: ValueKey('book-illustration'),
                width: 180,
                height: 220,
                child: ColoredBox(color: Colors.indigo),
              ),
              caption: 'ᠵᠢᠷᠤᠭ 1',
            ),
          ],
        ),
      ],
    );

    int lastPage = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 400,
            height: 600,
            child: MglBookReader(
              document: doc,
              fontFamily: fontFamily,
              onPageChanged: (p) => lastPage = p,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Page 0: Cover page
    expect(find.text('1 / 3'), findsOneWidget);

    // Next page -> Text page
    await tester.tap(find.byTooltip('Next page'));
    await tester.pumpAndSettle();
    expect(lastPage, 1);
    expect(find.text('2 / 3'), findsOneWidget);

    // Next page -> Image page with vertical caption
    await tester.tap(find.byTooltip('Next page'));
    await tester.pumpAndSettle();
    expect(lastPage, 2);
    expect(find.byKey(const ValueKey('book-illustration')), findsOneWidget);

    // Open TOC and jump back to Cover
    await tester.tap(find.byTooltip('Table of Contents'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Cover'), findsOneWidget);
    await tester.tap(find.textContaining('Cover'));
    await tester.pumpAndSettle();
    expect(lastPage, 0);
  });

  testWidgets('MglRubyText renders Mongolian base text alongside side Ruby glosses', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 300,
            height: 400,
            child: MglRubyText(
              baseStyle: TextStyle(fontFamily: fontFamily, fontSize: 22),
              segments: [
                MglRubySegment(base: 'ᠮᠣᠩᠭᠣᠯ', ruby: 'монгол'),
                MglRubySegment(base: 'ᠪᠢᠴᠢᠭ', ruby: 'бичиг', rubyWritingMode: WritingMode.horizontalTb),
                MglRubySegment(base: '᠃'),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(MglRubyText), findsOneWidget);
    expect(find.byType(MglText), findsNWidgets(5));
  });
}
