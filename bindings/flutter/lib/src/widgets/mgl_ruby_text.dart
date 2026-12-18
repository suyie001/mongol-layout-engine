import 'package:flutter/widgets.dart';

import 'mgl_text.dart';
import 'writing_mode.dart';

/// Which side of a TB-LR vertical Mongolian column the Ruby annotation is placed on.
enum MglRubySide {
  /// Right side of the base column (standard Mongolian textbook & dictionary convention).
  right,

  /// Left side of the base column.
  left,
}

/// A single base-text + optional Ruby gloss pair for [MglRubyText].
@immutable
class MglRubySegment {
  const MglRubySegment({
    required this.base,
    this.ruby,
    this.rubyWritingMode = WritingMode.verticalLr,
  });

  /// Primary Traditional Mongolian base text.
  final String base;

  /// Optional pronunciation, Cyrillic, Latin, or Chinese gloss shown alongside [base].
  final String? ruby;

  /// Writing mode for [ruby] (defaults to [WritingMode.verticalLr]; set to
  /// [WritingMode.horizontalTb] for upright compact horizontal glosses).
  final WritingMode rubyWritingMode;
}

/// Renders Traditional Mongolian TB-LR base segments paired with side Ruby annotations.
class MglRubyText extends StatelessWidget {
  const MglRubyText({
    super.key,
    required this.segments,
    required this.baseStyle,
    this.rubyStyle,
    this.rubySide = MglRubySide.right,
    this.rubyGap = 3.0,
    this.segmentSpacing = 8.0,
    this.columnSpacing = 8.0,
  });

  final List<MglRubySegment> segments;
  final TextStyle baseStyle;
  final TextStyle? rubyStyle;
  final MglRubySide rubySide;
  final double rubyGap;
  final double segmentSpacing;
  final double columnSpacing;

  @override
  Widget build(BuildContext context) {
    final effectiveRubyStyle = rubyStyle ??
        baseStyle.copyWith(
          fontSize: ((baseStyle.fontSize ?? 22.0) * 0.52).clamp(9.0, 18.0),
          color: (baseStyle.color ?? const Color(0xFF111827)).withAlpha(180),
        );

    return Wrap(
      direction: Axis.vertical,
      spacing: segmentSpacing,
      runSpacing: columnSpacing,
      children: [
        for (final seg in segments)
          _MglRubySegmentView(
            segment: seg,
            baseStyle: baseStyle,
            rubyStyle: effectiveRubyStyle,
            rubySide: rubySide,
            rubyGap: rubyGap,
          ),
      ],
    );
  }
}

class _MglRubySegmentView extends StatelessWidget {
  const _MglRubySegmentView({
    required this.segment,
    required this.baseStyle,
    required this.rubyStyle,
    required this.rubySide,
    required this.rubyGap,
  });

  final MglRubySegment segment;
  final TextStyle baseStyle;
  final TextStyle rubyStyle;
  final MglRubySide rubySide;
  final double rubyGap;

  @override
  Widget build(BuildContext context) {
    final baseWidget = MglText(
      segment.base,
      writingMode: WritingMode.verticalLr,
      style: baseStyle,
    );

    if (segment.ruby == null || segment.ruby!.isEmpty) {
      return baseWidget;
    }

    final rubyWidget = MglText(
      segment.ruby!,
      writingMode: segment.rubyWritingMode,
      style: rubyStyle,
    );

    final children = rubySide == MglRubySide.right
        ? <Widget>[baseWidget, SizedBox(width: rubyGap), rubyWidget]
        : <Widget>[rubyWidget, SizedBox(width: rubyGap), baseWidget];

    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: children,
    );
  }
}
