import 'dart:io';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mongol_layout_engine/mongol_layout_engine.dart';

void main() {
  const fontFamily = 'EncodingTestMongol';

  setUpAll(() async {
    final fontFile = File('../../assets/fonts/NotoSansMongolian-Regular.ttf');
    final bytes = await fontFile.readAsBytes();
    MglFontRegistry.registerBytes(
      family: fontFamily,
      bytes: bytes,
      isDefault: true,
    );
  });

  test('MglEncodingConverter roundtrips Unicode <-> Menksoft <-> Z52 and detects Menksoft PUA', () {
    const unicode = 'ᠮᠣᠩᠭᠣᠯ\u{202F}ᠤᠨ ᠪᠢᠴᠢᠭ';

    expect(MglEncodingConverter.detect(unicode), MglEncoding.unicode);

    final menksoft = MglEncodingConverter.convert(
      unicode,
      from: MglEncoding.unicode,
      to: MglEncoding.menksoft,
    );
    expect(menksoft, isNot(unicode));
    expect(MglEncodingConverter.detect(menksoft), MglEncoding.menksoft);
    expect(resolveWritingMode(menksoft, WritingMode.auto), WritingMode.verticalLr);

    final restoredFromMenksoft = MglEncodingConverter.convert(
      menksoft,
      from: MglEncoding.menksoft,
      to: MglEncoding.unicode,
    );
    expect(restoredFromMenksoft, unicode);

    final z52 = MglEncodingConverter.convert(
      unicode,
      from: MglEncoding.unicode,
      to: MglEncoding.z52,
    );
    expect(z52, 'moNgol_un bicig');

    final restoredFromZ52 = MglEncodingConverter.convert(
      z52,
      from: MglEncoding.z52,
      to: MglEncoding.unicode,
    );
    expect(restoredFromZ52, unicode);
  });

  testWidgets('MglText supports both transcodeToUnicode and directRender modes', (tester) async {
    const unicode = 'ᠮᠣᠩᠭᠣᠯ\u{202F}ᠤᠨ ᠪᠢᠴᠢᠭ';
    final menksoft = MglEncodingConverter.convert(
      unicode,
      from: MglEncoding.unicode,
      to: MglEncoding.menksoft,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Row(
            children: [
              MglText(
                menksoft,
                writingMode: WritingMode.verticalLr,
                encoding: MglEncoding.menksoft,
                encodingMode: MglEncodingMode.transcodeToUnicode,
                style: const TextStyle(fontFamily: fontFamily, fontSize: 22),
              ),
              MglText(
                menksoft,
                writingMode: WritingMode.verticalLr,
                encoding: MglEncoding.menksoft,
                encodingMode: MglEncodingMode.directRender,
                style: const TextStyle(fontFamily: fontFamily, fontSize: 22),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(MglText), findsNWidgets(2));
  });
}
