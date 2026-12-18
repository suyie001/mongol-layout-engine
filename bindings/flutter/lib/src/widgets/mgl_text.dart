import 'package:flutter/widgets.dart';

import '../encoding/mgl_encoding.dart';
import '../layout/vertical_layout_coordinator.dart';
import '../rendering/render_vertical_paragraph.dart';
import 'writing_mode.dart';

/// Dual-engine text widget that routes automatically between Flutter's native
/// horizontal engine ([WritingMode.horizontalTb]) and Rust's TB-LR Mongolian
/// layout engine ([WritingMode.verticalLr]).
///
/// When routed to [WritingMode.horizontalTb], no Rust FFI symbols are loaded.
class MglText extends StatelessWidget {
  /// Creates a dual-engine text widget displaying [data].
  const MglText(
    String this.data, {
    super.key,
    this.style,
    this.writingMode = WritingMode.auto,
    this.textAlign,
    this.verticalTextAlign = VerticalTextAlign.start,
    this.textDirection,
    this.softWrap,
    this.overflow,
    this.maxLines,
    this.ellipsis,
    this.lineHeightFactor = 1.2,
    this.columnSpacing = 0.0,
    this.paragraphSpacing = 0.0,
    this.letterSpacing = 0.0,
    this.wordSpacing = 0.0,
    this.firstLineIndent = 0.0,
    this.hangingIndent = 0.0,
    this.tabSize = 0.0,
    this.autoTateChuYokoDigits = 0,
    this.language,
    this.encoding = MglEncoding.unicode,
    this.encodingMode = MglEncodingMode.transcodeToUnicode,
  }) : textSpan = null;

  /// Creates a dual-engine rich text widget displaying [textSpan] (supporting
  /// mixed fonts via [TextSpan] and embedded widgets via [WidgetSpan]).
  const MglText.rich(
    InlineSpan this.textSpan, {
    super.key,
    this.style,
    this.writingMode = WritingMode.auto,
    this.textAlign,
    this.verticalTextAlign = VerticalTextAlign.start,
    this.textDirection,
    this.softWrap,
    this.overflow,
    this.maxLines,
    this.ellipsis,
    this.lineHeightFactor = 1.2,
    this.columnSpacing = 0.0,
    this.paragraphSpacing = 0.0,
    this.letterSpacing = 0.0,
    this.wordSpacing = 0.0,
    this.firstLineIndent = 0.0,
    this.hangingIndent = 0.0,
    this.tabSize = 0.0,
    this.autoTateChuYokoDigits = 0,
    this.language,
    this.encoding = MglEncoding.unicode,
    this.encodingMode = MglEncodingMode.transcodeToUnicode,
  }) : data = null;

  /// Plain string content when constructed via [MglText].
  final String? data;

  /// Rich inline span content when constructed via [MglText.rich].
  final InlineSpan? textSpan;

  /// Optional text style merged with [DefaultTextStyle].
  final TextStyle? style;

  /// Controls whether horizontal native Flutter or vertical Rust layout runs.
  final WritingMode writingMode;

  /// Forwarded to native [Text] / [Text.rich] when [WritingMode.horizontalTb].
  final TextAlign? textAlign;

  /// Column vertical alignment for [WritingMode.verticalLr].
  final VerticalTextAlign verticalTextAlign;

  /// Forwarded to native [Text] / [Text.rich] when [WritingMode.horizontalTb].
  final TextDirection? textDirection;

  /// Forwarded to native [Text] / [Text.rich] when [WritingMode.horizontalTb].
  final bool? softWrap;

  /// Forwarded to native [Text] / [Text.rich] when [WritingMode.horizontalTb].
  final TextOverflow? overflow;

  /// Maximum lines/columns.
  final int? maxLines;

  /// Optional truncation ellipsis string (e.g. `'᠁'` or `'...'`) for [WritingMode.verticalLr].
  final String? ellipsis;

  /// Column width factor relative to `fontSize` for [WritingMode.verticalLr].
  final double lineHeightFactor;

  /// Extra horizontal spacing between adjacent columns for [WritingMode.verticalLr].
  final double columnSpacing;

  /// Extra horizontal spacing after hard breaks `\n` for [WritingMode.verticalLr].
  final double paragraphSpacing;

  /// Extra tracking between non-joining characters for [WritingMode.verticalLr].
  final double letterSpacing;

  /// Extra spacing added to inter-word ASCII spaces for [WritingMode.verticalLr].
  final double wordSpacing;

  /// Top indent applied to the first column of each paragraph.
  final double firstLineIndent;

  /// Top indent applied to soft-wrapped continuation columns.
  final double hangingIndent;

  /// Vertical tab-stop interval in logical pixels (`0` defaults to `4 * fontSize`).
  final double tabSize;

  /// When `> 0` (typically `2`), automatically renders short standalone ASCII digit runs
  /// horizontally upright inside a single column (纵中横 / Tate-chu-yoko).
  final int autoTateChuYokoDigits;

  /// Optional OpenType/BCP-47 language tag (`'MNG'`, `'TOD'`, `'MCH'`, `'SIB'`, etc.).
  final String? language;

  /// Character encoding of the input text (`unicode`, `menksoft`, or `z52`).
  final MglEncoding encoding;

  /// Rendering mode for non-Unicode encodings (`transcodeToUnicode` or `directRender`).
  final MglEncodingMode encodingMode;

  @override
  Widget build(BuildContext context) {
    final plainText = data ?? _extractPlainText(textSpan!);
    final effectiveMode = resolveWritingMode(plainText, writingMode);

    if (effectiveMode == WritingMode.horizontalTb) {
      if (textSpan != null) {
        return Text.rich(
          textSpan!,
          style: style,
          textAlign: textAlign,
          textDirection: textDirection,
          softWrap: softWrap,
          overflow: overflow,
          maxLines: maxLines,
        );
      }
      return Text(
        data!,
        style: style,
        textAlign: textAlign,
        textDirection: textDirection,
        softWrap: softWrap,
        overflow: overflow,
        maxLines: maxLines,
      );
    }

    final defaultTextStyle = DefaultTextStyle.of(context).style;
    final effectiveStyle = style != null
        ? defaultTextStyle.merge(style)
        : defaultTextStyle;
    final shouldTranscode = encoding != MglEncoding.unicode &&
        encodingMode == MglEncodingMode.transcodeToUnicode;
    final effectiveData = (data != null && shouldTranscode)
        ? MglEncodingConverter.convert(
            data!,
            from: encoding,
            to: MglEncoding.unicode,
          )
        : data;
    final rootSpan = textSpan ?? TextSpan(text: effectiveData);
    final widgetChildren = _extractWidgetSpanChildren(rootSpan);

    final effectiveEllipsis =
        ellipsis ?? (overflow == TextOverflow.ellipsis ? '᠁' : null);

    return _VerticalRichText(
      textSpan: rootSpan,
      defaultStyle: effectiveStyle,
      lineHeightFactor: lineHeightFactor,
      textAlign: verticalTextAlign,
      maxLines: maxLines,
      ellipsis: effectiveEllipsis,
      columnSpacing: columnSpacing,
      paragraphSpacing: paragraphSpacing,
      letterSpacing: letterSpacing,
      wordSpacing: wordSpacing,
      firstLineIndent: firstLineIndent,
      hangingIndent: hangingIndent,
      tabSize: tabSize,
      autoTateChuYokoDigits: autoTateChuYokoDigits,
      language: language,
      encoding: shouldTranscode ? MglEncoding.unicode : encoding,
      encodingMode: encodingMode,
      children: widgetChildren,
    );
  }
}

final class _VerticalRichText extends MultiChildRenderObjectWidget {
  const _VerticalRichText({
    required this.textSpan,
    required this.defaultStyle,
    required this.lineHeightFactor,
    required this.textAlign,
    required this.maxLines,
    required this.ellipsis,
    required this.columnSpacing,
    required this.paragraphSpacing,
    required this.letterSpacing,
    required this.wordSpacing,
    required this.firstLineIndent,
    required this.hangingIndent,
    required this.tabSize,
    required this.autoTateChuYokoDigits,
    required this.language,
    required this.encoding,
    required this.encodingMode,
    required super.children,
  });

  final InlineSpan textSpan;
  final TextStyle defaultStyle;
  final double lineHeightFactor;
  final VerticalTextAlign textAlign;
  final int? maxLines;
  final String? ellipsis;
  final double columnSpacing;
  final double paragraphSpacing;
  final double letterSpacing;
  final double wordSpacing;
  final double firstLineIndent;
  final double hangingIndent;
  final double tabSize;
  final int autoTateChuYokoDigits;
  final String? language;
  final MglEncoding encoding;
  final MglEncodingMode encodingMode;

  @override
  RenderVerticalParagraph createRenderObject(BuildContext context) {
    return RenderVerticalParagraph(
      text: textSpan,
      defaultStyle: defaultStyle,
      lineHeightFactor: lineHeightFactor,
      textAlign: textAlign,
      maxLines: maxLines,
      ellipsis: ellipsis,
      columnSpacing: columnSpacing,
      paragraphSpacing: paragraphSpacing,
      letterSpacing: letterSpacing,
      wordSpacing: wordSpacing,
      firstLineIndent: firstLineIndent,
      hangingIndent: hangingIndent,
      tabSize: tabSize,
      autoTateChuYokoDigits: autoTateChuYokoDigits,
      language: language,
      encoding: encoding,
      encodingMode: encodingMode,
    );
  }

  @override
  void updateRenderObject(
    BuildContext context,
    RenderVerticalParagraph renderObject,
  ) {
    renderObject
      ..text = textSpan
      ..defaultStyle = defaultStyle
      ..lineHeightFactor = lineHeightFactor
      ..textAlign = textAlign
      ..maxLines = maxLines
      ..ellipsis = ellipsis
      ..columnSpacing = columnSpacing
      ..paragraphSpacing = paragraphSpacing
      ..letterSpacing = letterSpacing
      ..wordSpacing = wordSpacing
      ..firstLineIndent = firstLineIndent
      ..hangingIndent = hangingIndent
      ..tabSize = tabSize
      ..autoTateChuYokoDigits = autoTateChuYokoDigits
      ..language = language
      ..encoding = encoding
      ..encodingMode = encodingMode;
  }
}

String _extractPlainText(InlineSpan root) {
  final buffer = StringBuffer();
  void visit(InlineSpan span) {
    if (span is TextSpan) {
      if (span.text != null) {
        buffer.write(span.text);
      }
      final children = span.children;
      if (children != null) {
        for (final child in children) {
          visit(child);
        }
      }
    } else if (span is WidgetSpan) {
      buffer.writeCharCode(0xFFFC);
    }
  }

  visit(root);
  return buffer.toString();
}

List<Widget> _extractWidgetSpanChildren(InlineSpan root) {
  final children = <Widget>[];
  void visit(InlineSpan span) {
    if (span is WidgetSpan) {
      children.add(span.child);
    } else if (span is TextSpan && span.children != null) {
      for (final child in span.children!) {
        visit(child);
      }
    }
  }

  visit(root);
  return children;
}
