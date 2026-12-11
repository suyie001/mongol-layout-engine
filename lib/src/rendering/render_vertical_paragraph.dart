import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';

import '../layout/vertical_layout_coordinator.dart';
import 'glyph_path_cache.dart';

/// Parent data attached to each `WidgetSpan` child inside [RenderVerticalParagraph].
final class VerticalParagraphParentData
    extends ContainerBoxParentData<RenderBox> {
  /// 0-based child index matching `run.refId - 1` for inline objects.
  int? widgetSpanIndex;
}

/// Renders TB-LR vertical Mongolian text mixed with upright CJK/Emoji and [WidgetSpan]
/// children, using cached `ui.Path` outlines and per-column `ui.Picture` layers.
final class RenderVerticalParagraph extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, VerticalParagraphParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, VerticalParagraphParentData> {
  RenderVerticalParagraph({
    required this._text,
    required this._defaultStyle,
    this._lineHeightFactor = 1.2,
    GlyphPathCache? pathCache,
  }) : _pathCache = pathCache ?? GlyphPathCache.shared;

  InlineSpan _text;
  InlineSpan get text => _text;
  set text(InlineSpan value) {
    if (_text == value) return;
    _text = value;
    _invalidateLayout();
  }

  TextStyle _defaultStyle;
  TextStyle get defaultStyle => _defaultStyle;
  set defaultStyle(TextStyle value) {
    if (_defaultStyle == value) return;
    _defaultStyle = value;
    _invalidateLayout();
  }

  double _lineHeightFactor;
  double get lineHeightFactor => _lineHeightFactor;
  set lineHeightFactor(double value) {
    if (_lineHeightFactor == value) return;
    _lineHeightFactor = value;
    _invalidateLayout();
  }

  GlyphPathCache _pathCache;
  GlyphPathCache get pathCache => _pathCache;
  set pathCache(GlyphPathCache value) {
    if (identical(_pathCache, value)) return;
    _pathCache = value;
    _disposeLinePictures();
    markNeedsPaint();
  }

  MglLayoutResult? _layoutResult;

  /// Most recent layout snapshot produced during [performLayout].
  MglLayoutResult? get layoutResult => _layoutResult;

  final List<ui.Picture?> _linePictures = <ui.Picture?>[];

  void _invalidateLayout() {
    _disposeLinePictures();
    _layoutResult = null;
    markNeedsLayout();
  }

  void _disposeLinePictures() {
    for (final picture in _linePictures) {
      picture?.dispose();
    }
    _linePictures.clear();
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! VerticalParagraphParentData) {
      child.parentData = VerticalParagraphParentData();
    }
  }

  @override
  void performLayout() {
    _disposeLinePictures();

    final childSizes = <Size>[];
    final childrenInOrder = <RenderBox>[];
    final childConstraints = constraints.loosen();

    var child = firstChild;
    var index = 0;
    while (child != null) {
      final parentData = child.parentData! as VerticalParagraphParentData;
      parentData.widgetSpanIndex = index;
      child.layout(childConstraints, parentUsesSize: true);
      childSizes.add(child.size);
      childrenInOrder.add(child);
      index++;
      child = parentData.nextSibling;
    }

    final result = VerticalLayoutCoordinator.layout(
      textSpan: _text,
      defaultStyle: _defaultStyle,
      maxHeight: constraints.maxHeight,
      lineHeightFactor: _lineHeightFactor,
      widgetSpanSizes: childSizes,
    );
    _layoutResult = result;

    // Position WidgetSpan child boxes according to Rust layout coordinates.
    for (final line in result.lines) {
      for (final run in line.runs) {
        if (run.kind == MglRunKind.inlineObject && run.refId > 0) {
          final childIndex = run.refId - 1;
          if (childIndex < childrenInOrder.length) {
            final box = childrenInOrder[childIndex];
            final pd = box.parentData! as VerticalParagraphParentData;
            pd.offset = Offset(run.x, run.y);
          }
        }
      }
    }

    _linePictures.addAll(
      List<ui.Picture?>.filled(result.lines.length, null, growable: false),
    );
    size = constraints.constrain(Size(result.width, result.height));
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final result = _layoutResult;
    if (result == null) {
      return;
    }

    final canvas = context.canvas;
    canvas.save();
    canvas.translate(offset.dx, offset.dy);

    final clipBounds = canvas.getLocalClipBounds();
    final hasFiniteClip =
        clipBounds.width.isFinite && clipBounds.left.isFinite;

    for (var i = 0; i < result.lines.length; i++) {
      final line = result.lines[i];
      if (hasFiniteClip &&
          (line.x + line.width < clipBounds.left ||
              line.x > clipBounds.right)) {
        continue;
      }
      final picture = _linePictures[i] ??= recordVerticalLinePicture(
        line: line,
        result: result,
        defaultStyle: _defaultStyle,
        pathCache: _pathCache,
      );
      canvas.drawPicture(picture);
    }

    canvas.restore();

    // Paint WidgetSpan children after text runs.
    defaultPaint(context, offset);
  }

  @override
  bool hitTestSelf(Offset position) => size.contains(position);

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    return defaultHitTestChildren(result, position: position);
  }

  @override
  void dispose() {
    _disposeLinePictures();
    super.dispose();
  }
}

/// Horizontal baseline shift (in em units) aligning Noto Sans Mongolian's
/// Nirugu central spine (`~0.40 em` above horizontal baseline) to column center.
const double _kCentralSpineEm = 0.40;

/// Records one TB-LR vertical column's shaped glyphs and fallback paragraphs into a [ui.Picture].
ui.Picture recordVerticalLinePicture({
  required MglLayoutLine line,
  required MglLayoutResult result,
  required TextStyle defaultStyle,
  required GlyphPathCache pathCache,
}) {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  final fillPaint = Paint()
    ..style = PaintingStyle.fill
    ..isAntiAlias = true;

  for (final run in line.runs) {
    final style = run.spanIndex < result.spanStyles.length
        ? result.spanStyles[run.spanIndex]
        : defaultStyle;
    fillPaint.color = style.color ?? defaultStyle.color ?? const Color(0xFF000000);

    switch (run.kind) {
      case MglRunKind.glyphs:
        final fontSize = run.fontSize;
        final spineShift = _kCentralSpineEm * fontSize;
        for (final g in run.glyphs) {
          final path = pathCache.getOrLoad(run.refId, g.glyphId);
          if (path == null) {
            continue;
          }
          canvas.save();
          canvas.translate(g.x, g.y + g.xOffset);
          canvas.rotate(math.pi / 2);
          canvas.translate(0.0, spineShift - g.yOffset);
          canvas.scale(fontSize, fontSize);
          canvas.drawPath(path, fillPaint);
          canvas.restore();
        }
        break;

      case MglRunKind.fallback:
        final paragraph = run.fallbackParagraph;
        if (paragraph == null) {
          break;
        }
        if (run.orientation == MglRunOrientation.upright) {
          canvas.drawParagraph(paragraph, Offset(run.x, run.y));
        } else {
          canvas.save();
          canvas.translate(run.x + run.width, run.y);
          canvas.rotate(math.pi / 2);
          canvas.drawParagraph(paragraph, Offset.zero);
          canvas.restore();
        }
        break;

      case MglRunKind.inlineObject:
        // Painted by defaultPaint via RenderObject child tree.
        break;
    }
  }

  return recorder.endRecording();
}
