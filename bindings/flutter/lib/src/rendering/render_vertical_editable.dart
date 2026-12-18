import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart' show TextEditingValue;

import '../layout/vertical_layout_coordinator.dart';
import 'glyph_path_cache.dart';
import 'render_vertical_paragraph.dart';

/// Render object for editable and selectable TB-LR Mongolian vertical text.
///
/// Renders cross-column selection highlights, cached per-column glyph/fallback
/// pictures, side vertical composing underlines, and a horizontal short-bar caret,
/// while delegating exact hit-testing and coordinate math to [MglLayoutSession].
final class RenderVerticalEditable extends RenderBox {
  RenderVerticalEditable({
    required this._value,
    required this._style,
    this._richTextSpan,
    this._textAlign = VerticalTextAlign.start,
    this._lineHeightFactor = 1.2,
    this._cursorColor = const Color(0xFF1D4ED8),
    this._cursorThickness = 2.0,
    this._showCursor = true,
    this._selectionColor = const Color(0x663B82F6),
    this._composingUnderlineColor = const Color(0xFF2563EB),
    this._readOnly = false,
    this._isFocused = false,
    this.onSemanticsSetSelection,
    this.onSemanticsSetText,
    GlyphPathCache? pathCache,
  }) : _pathCache = pathCache ?? GlyphPathCache.shared;

  TextEditingValue _value;
  TextEditingValue get value => _value;
  set value(TextEditingValue next) {
    if (_value == next) return;
    final textChanged = _value.text != next.text;
    _value = next;
    if (textChanged) {
      _invalidateLayout();
    } else {
      markNeedsPaint();
    }
    markNeedsSemanticsUpdate();
  }

  TextStyle _style;
  TextStyle get style => _style;
  set style(TextStyle next) {
    if (_style == next) return;
    _style = next;
    _invalidateLayout();
  }

  TextSpan? _richTextSpan;
  TextSpan? get richTextSpan => _richTextSpan;
  set richTextSpan(TextSpan? next) {
    if (_richTextSpan == next) return;
    _richTextSpan = next;
    _invalidateLayout();
  }

  VerticalTextAlign _textAlign;
  VerticalTextAlign get textAlign => _textAlign;
  set textAlign(VerticalTextAlign next) {
    if (_textAlign == next) return;
    _textAlign = next;
    _invalidateLayout();
  }

  double _lineHeightFactor;
  double get lineHeightFactor => _lineHeightFactor;
  set lineHeightFactor(double next) {
    if (_lineHeightFactor == next) return;
    _lineHeightFactor = next;
    _invalidateLayout();
  }

  Color _cursorColor;
  Color get cursorColor => _cursorColor;
  set cursorColor(Color next) {
    if (_cursorColor == next) return;
    _cursorColor = next;
    markNeedsPaint();
  }

  double _cursorThickness;
  double get cursorThickness => _cursorThickness;
  set cursorThickness(double next) {
    if (_cursorThickness == next) return;
    _cursorThickness = next;
    _invalidateLayout();
  }

  bool _showCursor;
  bool get showCursor => _showCursor;
  set showCursor(bool next) {
    if (_showCursor == next) return;
    _showCursor = next;
    markNeedsPaint();
  }

  Color _selectionColor;
  Color get selectionColor => _selectionColor;
  set selectionColor(Color next) {
    if (_selectionColor == next) return;
    _selectionColor = next;
    markNeedsPaint();
  }

  Color _composingUnderlineColor;
  Color get composingUnderlineColor => _composingUnderlineColor;
  set composingUnderlineColor(Color next) {
    if (_composingUnderlineColor == next) return;
    _composingUnderlineColor = next;
    markNeedsPaint();
  }

  bool _readOnly;
  bool get readOnly => _readOnly;
  set readOnly(bool next) {
    if (_readOnly == next) return;
    _readOnly = next;
    markNeedsPaint();
    markNeedsSemanticsUpdate();
  }

  bool _isFocused;
  bool get isFocused => _isFocused;
  set isFocused(bool next) {
    if (_isFocused == next) return;
    _isFocused = next;
    markNeedsSemanticsUpdate();
  }

  /// Optional callback invoked when assistive technology (VoiceOver / TalkBack) updates selection.
  ValueChanged<TextSelection>? onSemanticsSetSelection;

  /// Optional callback invoked when assistive technology sets the text value.
  ValueChanged<String>? onSemanticsSetText;

  GlyphPathCache _pathCache;
  GlyphPathCache get pathCache => _pathCache;
  set pathCache(GlyphPathCache next) {
    if (identical(_pathCache, next)) return;
    _pathCache = next;
    _disposeLinePictures();
    markNeedsPaint();
  }

  MglLayoutSession? _session;
  final List<ui.Picture?> _linePictures = <ui.Picture?>[];

  String? _cachedText;
  TextStyle? _cachedStyle;
  TextSpan? _cachedRichTextSpan;
  VerticalTextAlign? _cachedTextAlign;
  double? _cachedLineHeightFactor;
  double? _cachedCursorThickness;
  double? _cachedMaxHeight;

  /// Latest laid-out vertical paragraph metrics, if [performLayout] has run.
  MglLayoutResult? get layoutResult => _session?.result;

  void _invalidateLayout() {
    _cachedText = null;
    markNeedsLayout();
  }

  void _disposeSession() {
    _session?.dispose();
    _session = null;
  }

  void _disposeLinePictures() {
    for (final pic in _linePictures) {
      pic?.dispose();
    }
    _linePictures.clear();
  }

  @override
  void performLayout() {
    final maxH = constraints.maxHeight;
    final canReuseSession =
        _session != null &&
        _cachedText == _value.text &&
        _cachedStyle == _style &&
        _cachedRichTextSpan == _richTextSpan &&
        _cachedTextAlign == _textAlign &&
        _cachedLineHeightFactor == _lineHeightFactor &&
        _cachedCursorThickness == _cursorThickness &&
        _cachedMaxHeight == maxH;

    if (!canReuseSession) {
      _disposeLinePictures();
      _disposeSession();

      final session = VerticalLayoutCoordinator.createSession(
        textSpan: _richTextSpan ?? TextSpan(text: _value.text, style: _style),
        defaultStyle: _style,
        maxHeight: maxH,
        textAlign: _textAlign,
        lineHeightFactor: _lineHeightFactor,
        caretThickness: _cursorThickness,
      );
      _session = session;
      _cachedText = _value.text;
      _cachedStyle = _style;
      _cachedRichTextSpan = _richTextSpan;
      _cachedTextAlign = _textAlign;
      _cachedLineHeightFactor = _lineHeightFactor;
      _cachedCursorThickness = _cursorThickness;
      _cachedMaxHeight = maxH;
      _linePictures.addAll(
        List<ui.Picture?>.filled(session.result.lines.length, null),
      );
    }

    final result = _session!.result;
    final fallbackColWidth =
        (_style.fontSize ?? 16.0) * _lineHeightFactor;
    final rawWidth = result.width > 0 ? result.width : fallbackColWidth;
    size = constraints.constrain(Size(rawWidth, result.height));
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final session = _session;
    if (session == null) return;
    final result = session.result;

    final canvas = context.canvas;
    canvas.save();
    canvas.translate(offset.dx, offset.dy);

    // 1. Selection highlights behind glyphs.
    final sel = _value.selection;
    if (sel.isValid && !sel.isCollapsed) {
      final selPaint = Paint()..color = _selectionColor;
      for (final rect in getSelectionBoxes(sel)) {
        canvas.drawRect(rect, selPaint);
      }
    }

    // 2. Visible vertical columns with horizontal clip culling.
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
        defaultStyle: _style,
        pathCache: _pathCache,
      );
      canvas.drawPicture(picture);
    }

    // 3. Side vertical IME composing underline along right edge of active composing columns.
    final composing = _value.composing;
    if (composing.isValid && !composing.isCollapsed) {
      final composingPaint = Paint()
        ..color = _composingUnderlineColor
        ..strokeWidth = 2.0
        ..style = PaintingStyle.stroke;
      final boxes = session.selectionBoxesForRange(composing.start, composing.end);
      for (final rect in boxes) {
        final lineX = rect.right - 1.5;
        canvas.drawLine(
          Offset(lineX, rect.top),
          Offset(lineX, rect.bottom),
          composingPaint,
        );
      }
    }

    // 4. Horizontal short-bar caret.
    if (_showCursor && !_readOnly && sel.isValid && sel.isCollapsed) {
      final caretRect = getCaretRectForOffset(sel.extentOffset);
      canvas.drawRect(caretRect, Paint()..color = _cursorColor);
    }

    canvas.restore();
  }

  /// Maps a local coordinate to the closest UTF-16 [TextPosition].
  TextPosition getPositionForOffset(Offset localOffset) {
    final session = _session;
    if (session == null) {
      return const TextPosition(offset: 0);
    }
    return session.hitTest(localOffset);
  }

  /// Returns the horizontal short-bar caret [Rect] in local coordinates.
  Rect getCaretRectForOffset(int utf16Offset) {
    final session = _session;
    if (session == null) {
      final colWidth = (_style.fontSize ?? 16.0) * _lineHeightFactor;
      return Rect.fromLTWH(0, 0, colWidth, _cursorThickness);
    }
    return session.caretRectForOffset(utf16Offset);
  }

  /// Returns one vertical selection [Rect] per column covered by [selection].
  List<Rect> getSelectionBoxes(TextSelection selection) {
    final session = _session;
    if (session == null || !selection.isValid || selection.isCollapsed) {
      return const <Rect>[];
    }
    return session.selectionBoxesForRange(selection.start, selection.end);
  }

  /// Returns the union bounding [Rect] covering [composing], or `null` if inactive.
  Rect? getComposingUnionRect(TextRange composing) {
    final session = _session;
    if (session == null || !composing.isValid || composing.isCollapsed) {
      return null;
    }
    final boxes = session.selectionBoxesForRange(composing.start, composing.end);
    if (boxes.isEmpty) {
      return getCaretRectForOffset(composing.start);
    }
    var union = boxes.first;
    for (var i = 1; i < boxes.length; i++) {
      union = union.expandToInclude(boxes[i]);
    }
    return union;
  }

  /// Returns the Mongolian NNBSP-preserving word [TextRange] at [utf16Offset].
  TextRange getWordBoundary(int utf16Offset) {
    final session = _session;
    if (session == null) {
      return TextRange.collapsed(utf16Offset);
    }
    return session.wordBoundaryAt(utf16Offset);
  }

  /// Moves caret vertically (`+1` down, `-1` up) by one grapheme/codepoint step.
  int moveCaretVertically(int utf16Offset, int delta) {
    final session = _session;
    if (session == null) return utf16Offset;
    return session.moveCaretVertically(utf16Offset, delta);
  }

  /// Moves caret horizontally (`+1` right, `-1` left) across vertical columns.
  int moveCaretHorizontally(int utf16Offset, int columnDelta) {
    final session = _session;
    if (session == null) return utf16Offset;
    return session.moveCaretHorizontally(utf16Offset, columnDelta);
  }

  @override
  void describeSemanticsConfiguration(SemanticsConfiguration config) {
    super.describeSemanticsConfiguration(config);
    config
      ..isSemanticBoundary = true
      ..isTextField = true
      ..isReadOnly = _readOnly
      ..isFocused = _isFocused
      ..value = _value.text
      ..textSelection = _value.selection
      ..textDirection = TextDirection.ltr;

    if (onSemanticsSetSelection != null) {
      config.onSetSelection = onSemanticsSetSelection;
    }
    if (!_readOnly && onSemanticsSetText != null) {
      config.onSetText = onSemanticsSetText;
    }
    if (onSemanticsSetSelection != null) {
      config.onMoveCursorForwardByCharacter = (bool extendSelection) {
        final base = _value.selection.isValid ? _value.selection.baseOffset : 0;
        final extent = _value.selection.isValid
            ? _value.selection.extentOffset
            : 0;
        final next = moveCaretVertically(extent, 1);
        onSemanticsSetSelection!(
          extendSelection
              ? TextSelection(baseOffset: base, extentOffset: next)
              : TextSelection.collapsed(offset: next),
        );
      };
      config.onMoveCursorBackwardByCharacter = (bool extendSelection) {
        final base = _value.selection.isValid ? _value.selection.baseOffset : 0;
        final extent = _value.selection.isValid
            ? _value.selection.extentOffset
            : 0;
        final next = moveCaretVertically(extent, -1);
        onSemanticsSetSelection!(
          extendSelection
              ? TextSelection(baseOffset: base, extentOffset: next)
              : TextSelection.collapsed(offset: next),
        );
      };
    }
  }

  @override
  bool hitTestSelf(Offset position) => size.contains(position);

  @override
  void dispose() {
    _disposeLinePictures();
    _disposeSession();
    super.dispose();
  }
}
