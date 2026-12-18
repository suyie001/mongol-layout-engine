import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';

import '../encoding/mgl_encoding.dart';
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
    this._textAlign = VerticalTextAlign.start,
    this._maxLines,
    this._ellipsis,
    this._columnSpacing = 0.0,
    this._paragraphSpacing = 0.0,
    this._letterSpacing = 0.0,
    this._wordSpacing = 0.0,
    this._firstLineIndent = 0.0,
    this._hangingIndent = 0.0,
    this._tabSize = 0.0,
    this._autoTateChuYokoDigits = 0,
    this._language,
    this._encoding = MglEncoding.unicode,
    this._encodingMode = MglEncodingMode.transcodeToUnicode,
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

  VerticalTextAlign _textAlign;
  VerticalTextAlign get textAlign => _textAlign;
  set textAlign(VerticalTextAlign value) {
    if (_textAlign == value) return;
    _textAlign = value;
    _invalidateLayout();
  }

  int? _maxLines;
  int? get maxLines => _maxLines;
  set maxLines(int? value) {
    if (_maxLines == value) return;
    _maxLines = value;
    _invalidateLayout();
  }

  String? _ellipsis;
  String? get ellipsis => _ellipsis;
  set ellipsis(String? value) {
    if (_ellipsis == value) return;
    _ellipsis = value;
    _invalidateLayout();
  }

  double _columnSpacing;
  double get columnSpacing => _columnSpacing;
  set columnSpacing(double value) {
    if (_columnSpacing == value) return;
    _columnSpacing = value;
    _invalidateLayout();
  }

  double _paragraphSpacing;
  double get paragraphSpacing => _paragraphSpacing;
  set paragraphSpacing(double value) {
    if (_paragraphSpacing == value) return;
    _paragraphSpacing = value;
    _invalidateLayout();
  }

  double _letterSpacing;
  double get letterSpacing => _letterSpacing;
  set letterSpacing(double value) {
    if (_letterSpacing == value) return;
    _letterSpacing = value;
    _invalidateLayout();
  }

  double _wordSpacing;
  double get wordSpacing => _wordSpacing;
  set wordSpacing(double value) {
    if (_wordSpacing == value) return;
    _wordSpacing = value;
    _invalidateLayout();
  }

  double _firstLineIndent;
  double get firstLineIndent => _firstLineIndent;
  set firstLineIndent(double value) {
    if (_firstLineIndent == value) return;
    _firstLineIndent = value;
    _invalidateLayout();
  }

  double _hangingIndent;
  double get hangingIndent => _hangingIndent;
  set hangingIndent(double value) {
    if (_hangingIndent == value) return;
    _hangingIndent = value;
    _invalidateLayout();
  }

  double _tabSize;
  double get tabSize => _tabSize;
  set tabSize(double value) {
    if (_tabSize == value) return;
    _tabSize = value;
    _invalidateLayout();
  }

  int _autoTateChuYokoDigits;
  int get autoTateChuYokoDigits => _autoTateChuYokoDigits;
  set autoTateChuYokoDigits(int value) {
    if (_autoTateChuYokoDigits == value) return;
    _autoTateChuYokoDigits = value;
    _invalidateLayout();
  }

  String? _language;
  String? get language => _language;
  set language(String? value) {
    if (_language == value) return;
    _language = value;
    _invalidateLayout();
  }

  MglEncoding _encoding;
  MglEncoding get encoding => _encoding;
  set encoding(MglEncoding value) {
    if (_encoding == value) return;
    _encoding = value;
    _invalidateLayout();
  }

  MglEncodingMode _encodingMode;
  MglEncodingMode get encodingMode => _encodingMode;
  set encodingMode(MglEncodingMode value) {
    if (_encodingMode == value) return;
    _encodingMode = value;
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
      maxWidth: _ellipsis != null ? constraints.maxWidth : double.infinity,
      maxLines: _maxLines,
      ellipsis: _ellipsis,
      textAlign: _textAlign,
      lineHeightFactor: _lineHeightFactor,
      columnSpacing: _columnSpacing,
      paragraphSpacing: _paragraphSpacing,
      letterSpacing: _letterSpacing,
      wordSpacing: _wordSpacing,
      firstLineIndent: _firstLineIndent,
      hangingIndent: _hangingIndent,
      tabSize: _tabSize,
      autoTateChuYokoDigits: _autoTateChuYokoDigits,
      language: _language,
      encoding: _encoding,
      encodingMode: _encodingMode,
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

  Size _measureIntrinsic({
    required double maxHeight,
    double maxWidth = double.infinity,
  }) {
    final childSizes = <Size>[];
    var child = firstChild;
    while (child != null) {
      childSizes.add(
        Size(
          child.getMaxIntrinsicWidth(maxHeight),
          child.getMaxIntrinsicHeight(maxWidth),
        ),
      );
      child = (child.parentData! as VerticalParagraphParentData).nextSibling;
    }
    return VerticalLayoutCoordinator.measureSize(
      textSpan: _text,
      defaultStyle: _defaultStyle,
      maxHeight: maxHeight,
      maxWidth: maxWidth,
      maxLines: _maxLines,
      ellipsis: _ellipsis,
      textAlign: _textAlign,
      lineHeightFactor: _lineHeightFactor,
      columnSpacing: _columnSpacing,
      paragraphSpacing: _paragraphSpacing,
      letterSpacing: _letterSpacing,
      wordSpacing: _wordSpacing,
      firstLineIndent: _firstLineIndent,
      hangingIndent: _hangingIndent,
      tabSize: _tabSize,
      autoTateChuYokoDigits: _autoTateChuYokoDigits,
      language: _language,
      encoding: _encoding,
      encodingMode: _encodingMode,
      widgetSpanSizes: childSizes,
    );
  }

  @override
  double computeMinIntrinsicWidth(double height) {
    return _measureIntrinsic(
      maxHeight: height.isFinite ? height : double.infinity,
    ).width;
  }

  @override
  double computeMaxIntrinsicWidth(double height) {
    return _measureIntrinsic(
      maxHeight: height.isFinite ? height : double.infinity,
    ).width;
  }

  @override
  double computeMinIntrinsicHeight(double width) {
    return _measureIntrinsic(maxHeight: double.infinity).height;
  }

  @override
  double computeMaxIntrinsicHeight(double width) {
    return _measureIntrinsic(maxHeight: double.infinity).height;
  }

  @override
  bool hitTestSelf(Offset position) => size.contains(position);

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    return defaultHitTestChildren(result, position: position);
  }

  @override
  void describeSemanticsConfiguration(SemanticsConfiguration config) {
    super.describeSemanticsConfiguration(config);
    final plain = _text.toPlainText(includePlaceholders: false);
    if (plain.isNotEmpty) {
      config
        ..label = plain
        ..textDirection = TextDirection.ltr;
    }
  }

  @override
  void dispose() {
    _disposeLinePictures();
    super.dispose();
  }
}

/// Records one TB-LR vertical column's shaped glyphs, fallback paragraphs,
/// background highlights, and vertical text decorations into a [ui.Picture].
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
    final textColor =
        style.color ?? defaultStyle.color ?? const Color(0xFF000000);
    fillPaint.color = textColor;

    // 1. Optional vertical background highlight behind the run.
    final bgColor = style.backgroundColor ?? defaultStyle.backgroundColor;
    if (bgColor != null && run.height > 0.0) {
      canvas.drawRect(
        Rect.fromLTWH(line.x, run.y, line.width, run.height),
        Paint()..color = bgColor,
      );
    }

    // 2. Foreground glyphs / fallback / ellipsis.
    switch (run.kind) {
      case MglRunKind.glyphs:
        final fontSize = run.fontSize;
        final spineShift = run.centralSpineEm * fontSize;
        for (final g in run.glyphs) {
          final path = pathCache.getOrLoad(
            run.refId,
            g.glyphId,
            weight: run.weight,
          );
          if (path == null) {
            continue;
          }
          canvas.save();
          canvas.translate(g.x, g.y + g.xOffset);
          canvas.rotate(math.pi / 2);
          canvas.translate(0.0, spineShift - g.yOffset);
          final isItalic = (style.fontStyle ?? defaultStyle.fontStyle) == FontStyle.italic;
          if (isItalic) {
            canvas.skew(-0.22, 0.0);
          }
          canvas.scale(fontSize, fontSize);
          canvas.drawPath(path, fillPaint);
          final weightVal = (style.fontWeight ?? defaultStyle.fontWeight)?.value ?? 400;
          if (weightVal >= 600) {
            final boldPaint = Paint()
              ..color = textColor
              ..style = PaintingStyle.stroke
              ..strokeWidth = weightVal >= 700 ? 0.042 : 0.025
              ..strokeJoin = StrokeJoin.round
              ..isAntiAlias = true;
            canvas.drawPath(path, boldPaint);
          }
          canvas.restore();
        }
        break;

      case MglRunKind.fallback:
      case MglRunKind.ellipsis:
        final paragraph = run.fallbackParagraph;
        if (paragraph == null) {
          break;
        }
        if (run.orientation == MglRunOrientation.upright) {
          canvas.drawParagraph(paragraph, Offset(run.x, run.y));
        } else if (run.orientation == MglRunOrientation.tateChuYoko) {
          final naturalW = paragraph.maxIntrinsicWidth;
          final scaleX = (naturalW > run.width && naturalW > 0.0)
              ? (run.width / naturalW)
              : 1.0;
          final drawW = naturalW * scaleX;
          final dx = line.centerBaselineX - drawW * 0.5;
          canvas.save();
          canvas.translate(dx, run.y);
          if (scaleX < 1.0) {
            canvas.scale(scaleX, 1.0);
          }
          canvas.drawParagraph(paragraph, Offset.zero);
          canvas.restore();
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

    // 3. Vertical text decorations (underline on right edge of column, lineThrough on center spine).
    final decoration = style.decoration ?? defaultStyle.decoration;
    if (decoration != null &&
        decoration != TextDecoration.none &&
        run.kind != MglRunKind.inlineObject &&
        run.height > 0.0) {
      final strokeWidth =
          (style.decorationThickness ?? defaultStyle.decorationThickness ?? 1.0)
              .clamp(0.5, 6.0);
      final decoPaint = Paint()
        ..color =
            style.decorationColor ?? defaultStyle.decorationColor ?? textColor
        ..strokeWidth = strokeWidth
        ..style = PaintingStyle.stroke;

      if (decoration.contains(TextDecoration.underline)) {
        final ux = line.x + line.width - strokeWidth * 0.5;
        final decoStyle = style.decorationStyle ?? defaultStyle.decorationStyle;
        if (decoStyle == TextDecorationStyle.wavy) {
          final wavePath = Path()..moveTo(ux, run.y);
          const waveLen = 6.0;
          const amp = 1.8;
          double y = run.y;
          bool right = true;
          while (y < run.y + run.height) {
            final nextY = math.min(y + waveLen * 0.5, run.y + run.height);
            final midY = (y + nextY) * 0.5;
            wavePath.quadraticBezierTo(
              ux + (right ? amp : -amp),
              midY,
              ux,
              nextY,
            );
            y = nextY;
            right = !right;
          }
          canvas.drawPath(wavePath, decoPaint);
        } else {
          canvas.drawLine(
            Offset(ux, run.y),
            Offset(ux, run.y + run.height),
            decoPaint,
          );
        }
      }
      if (decoration.contains(TextDecoration.lineThrough)) {
        final sx = line.centerBaselineX;
        canvas.drawLine(
          Offset(sx, run.y),
          Offset(sx, run.y + run.height),
          decoPaint,
        );
      }
    }
  }

  return recorder.endRecording();
}
