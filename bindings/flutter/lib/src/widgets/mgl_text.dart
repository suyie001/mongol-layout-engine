import 'package:flutter/widgets.dart';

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
    this.textDirection,
    this.softWrap,
    this.overflow,
    this.maxLines,
    this.lineHeightFactor = 1.2,
  }) : textSpan = null;

  /// Creates a dual-engine rich text widget displaying [textSpan] (supporting
  /// mixed fonts via [TextSpan] and embedded widgets via [WidgetSpan]).
  const MglText.rich(
    InlineSpan this.textSpan, {
    super.key,
    this.style,
    this.writingMode = WritingMode.auto,
    this.textAlign,
    this.textDirection,
    this.softWrap,
    this.overflow,
    this.maxLines,
    this.lineHeightFactor = 1.2,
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

  /// Forwarded to native [Text] / [Text.rich] when [WritingMode.horizontalTb].
  final TextDirection? textDirection;

  /// Forwarded to native [Text] / [Text.rich] when [WritingMode.horizontalTb].
  final bool? softWrap;

  /// Forwarded to native [Text] / [Text.rich] when [WritingMode.horizontalTb].
  final TextOverflow? overflow;

  /// Forwarded to native [Text] / [Text.rich] when [WritingMode.horizontalTb].
  final int? maxLines;

  /// Column width factor relative to `fontSize` for [WritingMode.verticalLr].
  final double lineHeightFactor;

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
    final rootSpan = textSpan ?? TextSpan(text: data);
    final widgetChildren = _extractWidgetSpanChildren(rootSpan);

    return _VerticalRichText(
      textSpan: rootSpan,
      defaultStyle: effectiveStyle,
      lineHeightFactor: lineHeightFactor,
      children: widgetChildren,
    );
  }
}

final class _VerticalRichText extends MultiChildRenderObjectWidget {
  const _VerticalRichText({
    required this.textSpan,
    required this.defaultStyle,
    required this.lineHeightFactor,
    required super.children,
  });

  final InlineSpan textSpan;
  final TextStyle defaultStyle;
  final double lineHeightFactor;

  @override
  RenderVerticalParagraph createRenderObject(BuildContext context) {
    return RenderVerticalParagraph(
      text: textSpan,
      defaultStyle: defaultStyle,
      lineHeightFactor: lineHeightFactor,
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
      ..lineHeightFactor = lineHeightFactor;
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
