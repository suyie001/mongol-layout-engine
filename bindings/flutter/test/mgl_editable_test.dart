import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mongol_layout_engine/mongol_layout_engine.dart';
import 'package:mongol_layout_engine/src/widgets/mgl_selection_overlay.dart';

const _fontPath = '../../assets/fonts/NotoSansMongolian-Regular.ttf';

Widget _wrapWithOverlay(Widget child) {
  return Directionality(
    textDirection: TextDirection.ltr,
    child: Overlay(
      initialEntries: [
        OverlayEntry(builder: (_) => Align(alignment: Alignment.topLeft, child: child)),
      ],
    ),
  );
}

void main() {
  setUp(() {
    MglFontRegistry.clearAll();
    VerticalLayoutCoordinator.clearFallbackCache();
  });

  test('Utf8Utf16Mapper maps Mongolian, NNBSP, CJK, and surrogate pairs accurately', () {
    const sample = 'ᠮᠣᠩ\u{202F}ᠤᠨ 𠮷𰻞 👨‍👩‍👧‍👦 🎯';
    final mapper = Utf8Utf16Mapper(sample);
    final encoded = utf8.encode(sample);
    expect(mapper.utf8Length, encoded.length);

    // Every code-point boundary round-trips exactly.
    var u16 = 0;
    for (final rune in sample.runes) {
      final u8 = mapper.utf16ToUtf8(u16);
      expect(mapper.utf8ToUtf16(u8), u16);
      u16 += rune > 0xFFFF ? 2 : 1;
    }
    expect(mapper.utf16ToUtf8(sample.length), encoded.length);
    expect(mapper.utf8ToUtf16(encoded.length), sample.length);

    // Mid-surrogate offset snaps cleanly back to start of surrogate pair.
    final smileyIdx = sample.indexOf('🎯');
    expect(mapper.clampUtf16Boundary(smileyIdx + 1), smileyIdx);
    expect(mapper.nextCodePointOffset(smileyIdx), smileyIdx + 2);
    expect(mapper.previousCodePointOffset(smileyIdx + 2), smileyIdx);

    // Cluster step moves across full ZWJ emoji sequence 👨‍👩‍👧‍👦 in one step.
    final familyStart = sample.indexOf('👨‍👩‍👧‍👦');
    final familyEnd = familyStart + '👨‍👩‍👧‍👦'.length;
    expect(mapper.moveClusterStep(familyStart, 1), familyEnd);
    expect(mapper.moveClusterStep(familyEnd, -1), familyStart);
  });

  testWidgets(
    'MglTextField handles TextInputClient updates, actions, and IME geometry reporting',
    (tester) async {
      MglFontRegistry.registerBytes(
        family: 'NotoSansMongolian',
        bytes: File(_fontPath).readAsBytesSync(),
        isDefault: true,
      );

      final controller = MglTextEditingController(text: 'ᠮᠣᠩᠭᠣᠯ');
      final focusNode = FocusNode();
      String? lastChanged;
      String? lastSubmitted;
      addTearDown(() {
        controller.dispose();
        focusNode.dispose();
      });

      await tester.pumpWidget(
        _wrapWithOverlay(
          SizedBox(
            width: 320,
            height: 220,
            child: MglTextField(
              controller: controller,
              focusNode: focusNode,
              writingMode: WritingMode.verticalLr,
              style: const TextStyle(
                fontFamily: 'NotoSansMongolian',
                fontSize: 22,
                color: Color(0xFF111827),
              ),
              onChanged: (v) => lastChanged = v,
              onSubmitted: (v) => lastSubmitted = v,
            ),
          ),
        ),
      );

      focusNode.requestFocus();
      await tester.pump();
      await tester.pump();

      expect(tester.testTextInput.hasAnyClients, isTrue);

      // Simulate IME composition + commit.
      tester.testTextInput.updateEditingValue(
        const TextEditingValue(
          text: 'ᠮᠣᠩᠭᠣᠯ 中文 ab',
          selection: TextSelection.collapsed(offset: 12),
          composing: TextRange(start: 10, end: 12),
        ),
      );
      await tester.pump();
      await tester.pump();

      expect(controller.text, 'ᠮᠣᠩᠭᠣᠯ 中文 ab');
      expect(lastChanged, 'ᠮᠣᠩᠭᠣᠯ 中文 ab');

      final methodNames = tester.testTextInput.log.map((c) => c.method).toList();
      expect(methodNames, contains('TextInput.setEditableSizeAndTransform'));
      expect(methodNames, contains('TextInput.setCaretRect'));
      // TextInputConnection.setComposingRect dispatches 'TextInput.setMarkedTextRect'.
      expect(methodNames, contains('TextInput.setMarkedTextRect'));

      // Multiline Enter action inserts newline; Done action triggers onSubmitted.
      await tester.testTextInput.receiveAction(TextInputAction.newline);
      await tester.pump();
      expect(controller.text.contains('\n'), isTrue);

      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      expect(lastSubmitted, controller.text);

      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'Hardware arrow keys remap to vertical TB-LR navigation, shift-selection, Enter, Backspace',
    (tester) async {
      MglFontRegistry.registerBytes(
        family: 'NotoSansMongolian',
        bytes: File(_fontPath).readAsBytesSync(),
        isDefault: true,
      );

      final controller = MglTextEditingController(
        text: 'ᠨᠢᠭᠡ ᠬᠣᠶᠠᠷ ᠭᠤᠷᠪᠠ ᠳᠦᠷᠪᠡ ᠲᠠᠪᠤ',
      );
      final focusNode = FocusNode();
      addTearDown(() {
        controller.dispose();
        focusNode.dispose();
      });

      await tester.pumpWidget(
        _wrapWithOverlay(
          SizedBox(
            width: 300,
            height: 110,
            child: MglTextField(
              controller: controller,
              focusNode: focusNode,
              writingMode: WritingMode.verticalLr,
              style: const TextStyle(
                fontFamily: 'NotoSansMongolian',
                fontSize: 20,
                color: Color(0xFF000000),
              ),
            ),
          ),
        ),
      );

      focusNode.requestFocus();
      controller.selection = const TextSelection.collapsed(offset: 0);
      await tester.pump();

      final ro = tester.renderObject<RenderVerticalEditable>(
        find.byType(MglVerticalEditableLeaf),
      );
      expect(ro.layoutResult!.lines.length, greaterThanOrEqualTo(2));

      // ArrowDown advances along column (+Y).
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      expect(controller.selection.extentOffset, 1);

      // ArrowRight hops to the column on the right!
      final caretCol0 = ro.getCaretRectForOffset(controller.selection.extentOffset);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      final caretCol1 = ro.getCaretRectForOffset(controller.selection.extentOffset);
      expect(caretCol1.left, greaterThan(caretCol0.left));

      // ArrowLeft hops back left to column 0.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pump();
      final caretBack = ro.getCaretRectForOffset(controller.selection.extentOffset);
      expect(caretBack.left, closeTo(caretCol0.left, 0.5));

      // Shift + ArrowDown extends selection.
      final beforeSelOffset = controller.selection.extentOffset;
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pump();
      expect(controller.selection.isCollapsed, isFalse);
      expect(controller.selection.end, greaterThan(beforeSelOffset));

      // Backspace deletes selection.
      final prevLen = controller.text.length;
      await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
      await tester.pump();
      expect(controller.text.length, lessThan(prevLen));

      // Enter inserts '\n' at cursor and, at end of text, creates a new column to the right.
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(controller.text.contains('\n'), isTrue);

      final colsBeforeEndEnter = ro.layoutResult!.lines.length;
      controller.selection = TextSelection.collapsed(
        offset: controller.text.length,
      );
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(ro.layoutResult!.lines.length, colsBeforeEndEnter + 1);

      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'Tap positioning, double-tap NNBSP word selection, and cross-column MglSelectableText boxes',
    (tester) async {
      MglFontRegistry.registerBytes(
        family: 'NotoSansMongolian',
        bytes: File(_fontPath).readAsBytesSync(),
        isDefault: true,
      );

      const sample = 'ᠮᠣᠩᠭᠣᠯ\u{202F}ᠤᠨ ᠪᠢᠴᠢᠭ\u{202F}ᠲᠦ';
      await tester.pumpWidget(
        _wrapWithOverlay(
          const SizedBox(
            width: 300,
            height: 115,
            child: MglSelectableText(
              sample,
              writingMode: WritingMode.verticalLr,
              style: TextStyle(
                fontFamily: 'NotoSansMongolian',
                fontSize: 20,
                color: Color(0xFF000000),
              ),
            ),
          ),
        ),
      );

      final ro = tester.renderObject<RenderVerticalEditable>(
        find.byType(MglVerticalEditableLeaf),
      );
      expect(ro.layoutResult!.lines.length, greaterThanOrEqualTo(2));

      // Double-tap near suffix inside 'ᠮᠣᠩᠭᠣᠯ\u{202F}ᠤᠨ' keeps stem+NNBSP+suffix unbroken!
      final caretSuffix = ro.getCaretRectForOffset('ᠮᠣᠩᠭᠣᠯ\u{202F}ᠤ'.length);
      final globalSuffix = ro.localToGlobal(caretSuffix.center);
      await tester.tapAt(globalSuffix);
      await tester.pump(const Duration(milliseconds: 40));
      await tester.tapAt(globalSuffix);
      await tester.pumpAndSettle();

      expect(ro.value.selection.textInside(sample), 'ᠮᠣᠩᠭᠣᠯ\u{202F}ᠤᠨ');
      // Toolbar buttons appear anchored next to the selection.
      expect(find.text('Copy'), findsOneWidget);
      expect(find.text('Select All'), findsOneWidget);

      // Select All selects across all columns and produces non-overlapping column boxes.
      await tester.tap(find.text('Select All'));
      await tester.pump();
      final boxes = ro.getSelectionBoxes(ro.value.selection);
      expect(boxes.length, greaterThanOrEqualTo(2));
      for (var i = 0; i + 1 < boxes.length; i++) {
        expect(boxes[i + 1].left, greaterThan(boxes[i].left));
      }

      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'Long-press and right-click in empty area of MglTextField open Paste menu and paste text',
    (tester) async {
      MglFontRegistry.registerBytes(
        family: 'NotoSansMongolian',
        bytes: File(_fontPath).readAsBytesSync(),
        isDefault: true,
      );

      // Mock platform clipboard so Paste reads deterministic Mongolian text.
      const pastedSample = 'ᠮᠣᠩᠭᠣᠯ\u{202F}ᠤᠨ';
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.getData') {
            return <String, dynamic>{'text': pastedSample};
          }
          return null;
        },
      );
      addTearDown(() {
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        );
      });

      final controller = MglTextEditingController(text: '');
      final focusNode = FocusNode();
      addTearDown(() {
        controller.dispose();
        focusNode.dispose();
      });

      await tester.pumpWidget(
        _wrapWithOverlay(
          SizedBox(
            width: 360,
            height: 220,
            child: MglTextField(
              controller: controller,
              focusNode: focusNode,
              writingMode: WritingMode.verticalLr,
              style: const TextStyle(
                fontFamily: 'NotoSansMongolian',
                fontSize: 20,
                color: Color(0xFF000000),
              ),
            ),
          ),
        ),
      );

      // 1. Long-press far out in empty white space of an empty MglTextField.
      await tester.longPressAt(const Offset(240, 110));
      await tester.pump();
      await tester.pump();

      expect(find.text('Paste'), findsOneWidget);
      expect(find.text('Select All'), findsNothing);

      // Tap Paste -> clipboard text is inserted.
      await tester.tap(find.text('Paste'));
      await tester.pump();
      await tester.pump();
      expect(controller.text, pastedSample);

      // 2. Right-click in empty area to the right of existing text -> Paste & Select All appear.
      await tester.tapAt(const Offset(260, 120), buttons: kSecondaryButton);
      await tester.pump();
      await tester.pump();

      expect(find.text('Paste'), findsOneWidget);
      expect(find.text('Select All'), findsOneWidget);
      expect(controller.selection.isCollapsed, isTrue);

      // 3. Long-press in empty area BELOW a short second column -> Paste appears, NO text selected!
      controller.text = 'ᠮᠣᠩᠭᠣᠯ\u{202F}ᠤᠨ ᠪᠢᠴᠢᠭ\u{202F}ᠲᠦ\nᠠ';
      await tester.pump();
      final ro = tester.renderObject<RenderVerticalEditable>(
        find.byType(MglVerticalEditableLeaf),
      );
      expect(ro.layoutResult!.lines.length, greaterThanOrEqualTo(2));
      final shortCol = ro.layoutResult!.lines[1];
      final belowShortColGlobal = ro.localToGlobal(
        Offset(shortCol.centerBaselineX, shortCol.height + 40),
      );
      await tester.longPressAt(belowShortColGlobal);
      await tester.pump();
      await tester.pump();

      expect(controller.selection.isCollapsed, isTrue);
      expect(find.text('Paste'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'Desktop macOS mouse click-drag, double/triple-click, Shift+click work natively with zero touch handles',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() {
        debugDefaultTargetPlatformOverride = null;
      });

      MglFontRegistry.registerBytes(
        family: 'NotoSansMongolian',
        bytes: File(_fontPath).readAsBytesSync(),
        isDefault: true,
      );

      const sample = 'ᠮᠣᠩᠭᠣᠯ\u{202F}ᠤᠨ ᠪᠢᠴᠢᠭ\u{202F}ᠲᠦ\nᠬᠦᠮᠦᠨ ᠪᠦᠷ';
      final controller = MglTextEditingController(text: sample);
      final focusNode = FocusNode();
      addTearDown(() {
        controller.dispose();
        focusNode.dispose();
      });

      await tester.pumpWidget(
        _wrapWithOverlay(
          SizedBox(
            width: 340,
            height: 220,
            child: MglTextField(
              controller: controller,
              focusNode: focusNode,
              writingMode: WritingMode.verticalLr,
              style: const TextStyle(
                fontFamily: 'NotoSansMongolian',
                fontSize: 22,
                color: Color(0xFF111827),
              ),
            ),
          ),
        ),
      );

      // 1. Desktop horizontal I-beam cursor for vertical text is present.
      final mouseRegion = tester.widget<MouseRegion>(find.byType(MouseRegion).first);
      expect(mouseRegion.cursor, SystemMouseCursors.verticalText);

      final ro = tester.renderObject<RenderVerticalEditable>(
        find.byType(MglVerticalEditableLeaf),
      );
      final pStart = ro.localToGlobal(ro.getCaretRectForOffset(0).center);
      final pMid = ro.localToGlobal(
        ro.getCaretRectForOffset('ᠮᠣᠩᠭᠣᠯ\u{202F}ᠤᠨ'.length).center,
      );

      // 2. Instant mouse click-and-drag selects smoothly with NO long press, NO blue handles, NO auto popup.
      final drag = await tester.startGesture(
        pStart,
        kind: PointerDeviceKind.mouse,
        buttons: kPrimaryMouseButton,
      );
      await tester.pump();
      await drag.moveTo(pMid);
      await tester.pump();
      await drag.up();
      await tester.pumpAndSettle();

      expect(controller.selection.isCollapsed, isFalse);
      expect(controller.selection.start, 0);
      expect(controller.selection.end, greaterThanOrEqualTo(5));
      expect(find.text('Copy'), findsNothing); // No unsolicited mobile bubble on mouse drag.
      expect(find.byKey(const ValueKey('mgl-selection-handle-start')), findsNothing);
      expect(find.byKey(const ValueKey('mgl-selection-handle-end')), findsNothing);

      // 3. Double-click with mouse selects full NNBSP word without blue handles.
      final pWord = ro.localToGlobal(ro.getCaretRectForOffset(2).center);
      await tester.tapAt(pWord, kind: PointerDeviceKind.mouse);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tapAt(pWord, kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();
      expect(controller.selection.textInside(sample), 'ᠮᠣᠩᠭᠣᠯ\u{202F}ᠤᠨ');
      expect(find.text('Copy'), findsNothing);
      expect(find.byKey(const ValueKey('mgl-selection-handle-start')), findsNothing);
      expect(find.byKey(const ValueKey('mgl-selection-handle-end')), findsNothing);

      // 4. Triple-click with mouse selects the entire first paragraph.
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tapAt(pWord, kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();
      expect(controller.selection.textInside(sample), 'ᠮᠣᠩᠭᠣᠯ\u{202F}ᠤᠨ ᠪᠢᠴᠢᠭ\u{202F}ᠲᠦ');

      // 5. Right-click opens context menu while keeping blue handles hidden.
      await tester.tapAt(pWord, kind: PointerDeviceKind.mouse, buttons: kSecondaryMouseButton);
      await tester.pumpAndSettle();
      expect(find.text('Copy'), findsOneWidget);
      expect(find.byKey(const ValueKey('mgl-selection-handle-start')), findsNothing);
      expect(find.byKey(const ValueKey('mgl-selection-handle-end')), findsNothing);

      // 6. Cmd+Z undoes edits and Cmd+Shift+Z redoes them cleanly.
      controller.selection = TextSelection.collapsed(offset: controller.text.length);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      final afterEnter = controller.text;
      expect(afterEnter, '$sample\n');

      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pump();
      expect(controller.text, sample);

      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pump();
      expect(controller.text, afterEnter);

      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('Golden: vertical editable selection, composing underline, and caret', (
    tester,
  ) async {
    MglFontRegistry.registerBytes(
      family: 'NotoSansMongolian',
      bytes: File(_fontPath).readAsBytesSync(),
      isDefault: true,
    );

    const sample = 'ᠮᠣᠩᠭᠣᠯ\u{202F}ᠤᠨ ᠪᠢᠴᠢᠭ\u{202F}ᠲᠦ\nᠬᠦᠮᠦᠨ ᠪᠦᠷ';

    await tester.pumpWidget(
      const Directionality(
        textDirection: TextDirection.ltr,
        child: RepaintBoundary(
          child: ColoredBox(
            color: Color(0xFFFFFFFF),
            child: Padding(
              padding: EdgeInsets.all(16),
              child: SizedBox(
                width: 280,
                height: 220,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Pane 1: Cross-column selection highlight
                    Expanded(
                      child: MglVerticalEditableLeaf(
                        value: TextEditingValue(
                          text: sample,
                          selection: TextSelection(
                            baseOffset: 0,
                            extentOffset: 15,
                          ),
                        ),
                        style: TextStyle(
                          fontFamily: 'NotoSansMongolian',
                          fontSize: 20,
                          color: Color(0xFF111827),
                        ),
                        lineHeightFactor: 1.2,
                        cursorColor: Color(0xFF1D4ED8),
                        cursorThickness: 2.0,
                        showCursor: false,
                        selectionColor: Color(0x663B82F6),
                        composingUnderlineColor: Color(0xFF2563EB),
                        readOnly: true,
                      ),
                    ),
                    SizedBox(height: 12),
                    // Pane 2: Side composing underline + horizontal bar caret
                    Expanded(
                      child: MglVerticalEditableLeaf(
                        value: TextEditingValue(
                          text: 'ᠮᠣᠩᠭᠣᠯ ᠪᠢᠴᠢᠭ',
                          selection: TextSelection.collapsed(offset: 12),
                          composing: TextRange(start: 7, end: 12),
                        ),
                        style: TextStyle(
                          fontFamily: 'NotoSansMongolian',
                          fontSize: 20,
                          color: Color(0xFF111827),
                        ),
                        lineHeightFactor: 1.2,
                        cursorColor: Color(0xFFDC2626),
                        cursorThickness: 2.5,
                        showCursor: true,
                        selectionColor: Color(0x663B82F6),
                        composingUnderlineColor: Color(0xFF2563EB),
                        readOnly: false,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );

    await expectLater(
      find.byType(RepaintBoundary).first,
      matchesGoldenFile('goldens/vertical_editable_selection_composing.png'),
    );
  });
}
