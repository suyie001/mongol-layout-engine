import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import '../layout/vertical_layout_coordinator.dart';
import '../rendering/glyph_path_cache.dart';
import '../rendering/render_vertical_paragraph.dart';

/// Standalone TB-LR vertical Mongolian text measurement, painting, and hit-test
/// helper analogous to Flutter's [TextPainter].
///
/// Suitable for [CustomPainter], e-book paginators (`PageView.builder`), and
/// off-screen layout queries without requiring a widget tree.
///
/// Always call [dispose] when done to release the underlying Rust layout handle
/// and cached column [ui.Picture]s.
final class MglTextPainter {
  MglTextPainter({
    this._text,
    TextStyle? defaultStyle,
    this._textAlign = VerticalTextAlign.start,
    this._maxLines,
    this._ellipsis,
    this._lineHeightFactor = 1.2,
    this._columnSpacing = 0.0,
    this._paragraphSpacing = 0.0,
    this._letterSpacing = 0.0,
    this._wordSpacing = 0.0,
    this._firstLineIndent = 0.0,
    this._hangingIndent = 0.0,
    this._tabSize = 0.0,
    this._autoTateChuYokoDigits = 0,
    this._language,
    GlyphPathCache? pathCache,
  }) : _defaultStyle = defaultStyle ?? const TextStyle(fontSize: 16.0),
       _pathCache = pathCache ?? GlyphPathCache.shared;

  InlineSpan? _text;
  InlineSpan? get text => _text;
  set text(InlineSpan? value) {
    if (_text == value) return;
    _text = value;
    _markNeedsLayout();
  }

  TextStyle _defaultStyle;
  TextStyle get defaultStyle => _defaultStyle;
  set defaultStyle(TextStyle value) {
    if (_defaultStyle == value) return;
    _defaultStyle = value;
    _markNeedsLayout();
  }

  VerticalTextAlign _textAlign;
  VerticalTextAlign get textAlign => _textAlign;
  set textAlign(VerticalTextAlign value) {
    if (_textAlign == value) return;
    _textAlign = value;
    _markNeedsLayout();
  }

  int? _maxLines;
  int? get maxLines => _maxLines;
  set maxLines(int? value) {
    if (_maxLines == value) return;
    _maxLines = value;
    _markNeedsLayout();
  }

  String? _ellipsis;
  String? get ellipsis => _ellipsis;
  set ellipsis(String? value) {
    if (_ellipsis == value) return;
    _ellipsis = value;
    _markNeedsLayout();
  }

  double _lineHeightFactor;
  double get lineHeightFactor => _lineHeightFactor;
  set lineHeightFactor(double value) {
    if (_lineHeightFactor == value) return;
    _lineHeightFactor = value;
    _markNeedsLayout();
  }

  double _columnSpacing;
  double get columnSpacing => _columnSpacing;
  set columnSpacing(double value) {
    if (_columnSpacing == value) return;
    _columnSpacing = value;
    _markNeedsLayout();
  }

  double _paragraphSpacing;
  double get paragraphSpacing => _paragraphSpacing;
  set paragraphSpacing(double value) {
    if (_paragraphSpacing == value) return;
    _paragraphSpacing = value;
    _markNeedsLayout();
  }

  double _letterSpacing;
  double get letterSpacing => _letterSpacing;
  set letterSpacing(double value) {
    if (_letterSpacing == value) return;
    _letterSpacing = value;
    _markNeedsLayout();
  }

  double _wordSpacing;
  double get wordSpacing => _wordSpacing;
  set wordSpacing(double value) {
    if (_wordSpacing == value) return;
    _wordSpacing = value;
    _markNeedsLayout();
  }

  double _firstLineIndent;
  double get firstLineIndent => _firstLineIndent;
  set firstLineIndent(double value) {
    if (_firstLineIndent == value) return;
    _firstLineIndent = value;
    _markNeedsLayout();
  }

  double _hangingIndent;
  double get hangingIndent => _hangingIndent;
  set hangingIndent(double value) {
    if (_hangingIndent == value) return;
    _hangingIndent = value;
    _markNeedsLayout();
  }

  double _tabSize;
  double get tabSize => _tabSize;
  set tabSize(double value) {
    if (_tabSize == value) return;
    _tabSize = value;
    _markNeedsLayout();
  }

  int _autoTateChuYokoDigits;
  int get autoTateChuYokoDigits => _autoTateChuYokoDigits;
  set autoTateChuYokoDigits(int value) {
    if (_autoTateChuYokoDigits == value) return;
    _autoTateChuYokoDigits = value;
    _markNeedsLayout();
  }

  String? _language;
  String? get language => _language;
  set language(String? value) {
    if (_language == value) return;
    _language = value;
    _markNeedsLayout();
  }

  GlyphPathCache _pathCache;
  GlyphPathCache get pathCache => _pathCache;
  set pathCache(GlyphPathCache value) {
    if (identical(_pathCache, value)) return;
    _pathCache = value;
    _disposeLinePictures();
  }

  MglLayoutSession? _session;
  final List<ui.Picture?> _linePictures = <ui.Picture?>[];
  double? _lastMaxHeight;
  double? _lastMaxWidth;
  bool _disposed = false;

  void _markNeedsLayout() {
    _disposeLinePictures();
    _session?.dispose();
    _session = null;
    _lastMaxHeight = null;
    _lastMaxWidth = null;
  }

  void _disposeLinePictures() {
    for (final pic in _linePictures) {
      pic?.dispose();
    }
    _linePictures.clear();
  }

  MglLayoutSession _requireSession() {
    if (_disposed) {
      throw StateError('MglTextPainter has already been disposed.');
    }
    final s = _session;
    if (s == null) {
      throw StateError('MglTextPainter.layout() must be called before querying or painting.');
    }
    return s;
  }

  /// Executes TB-LR vertical layout bounded by [maxHeight] and optional [maxWidth].
  void layout({
    double maxHeight = double.infinity,
    double maxWidth = double.infinity,
  }) {
    if (_disposed) {
      throw StateError('MglTextPainter has already been disposed.');
    }
    if (_session != null &&
        _lastMaxHeight == maxHeight &&
        _lastMaxWidth == maxWidth) {
      return;
    }

    _markNeedsLayout();
    final span = _text ?? const TextSpan(text: '');
    final session = VerticalLayoutCoordinator.createSession(
      textSpan: span,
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
    );
    _session = session;
    _lastMaxHeight = maxHeight;
    _lastMaxWidth = maxWidth;
    _linePictures.addAll(
      List<ui.Picture?>.filled(session.result.lines.length, null, growable: false),
    );
  }

  /// Total laid-out size `(width, height)`.
  Size get size {
    final res = _requireSession().result;
    return Size(res.width, res.height);
  }

  /// Total laid-out width across columns.
  double get width => _requireSession().result.width;

  /// Maximum laid-out height among columns.
  double get height => _requireSession().result.height;

  /// `true` if layout stopped early due to [maxLines] or `maxWidth`.
  bool get didExceedMaxLines => _requireSession().result.didExceedMaxLines;

  /// Exclusive UTF-16 offset consumed by this layout (aligned with `consumed_byte_end`).
  int get consumedUtf16End {
    final s = _requireSession();
    return s.mapper.utf8ToUtf16(s.result.consumedByteEnd);
  }

  /// Laid-out vertical columns.
  List<MglLayoutLine> get lines => _requireSession().result.lines;

  /// Paints the laid-out vertical columns onto [canvas] at [offset].
  ///
  /// Optionally restricts painting to column indices `[startLine, endLine)`.
  void paint(Canvas canvas, Offset offset, {int? startLine, int? endLine}) {
    final session = _requireSession();
    final result = session.result;
    if (result.lines.isEmpty) {
      return;
    }

    final from = (startLine ?? 0).clamp(0, result.lines.length);
    final to = (endLine ?? result.lines.length).clamp(from, result.lines.length);
    if (from >= to) {
      return;
    }

    canvas.save();
    canvas.translate(offset.dx, offset.dy);

    final clipBounds = canvas.getLocalClipBounds();
    final hasFiniteClip = clipBounds.width.isFinite && clipBounds.left.isFinite;

    for (var i = from; i < to; i++) {
      final line = result.lines[i];
      if (hasFiniteClip &&
          (line.x + line.width < clipBounds.left || line.x > clipBounds.right)) {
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
  }

  /// Maps a local paragraph coordinate to the nearest UTF-16 [TextPosition].
  TextPosition getPositionForOffset(Offset offset) =>
      _requireSession().hitTest(offset);

  /// Returns the horizontal bar caret [Rect] for [position].
  Rect getCaretRectForPosition(TextPosition position) =>
      _requireSession().caretRectForOffset(position.offset);

  /// Returns one vertical selection [Rect] per column covered by [selection].
  List<Rect> getBoxesForSelection(TextSelection selection) {
    if (!selection.isValid || selection.isCollapsed) {
      return const <Rect>[];
    }
    return _requireSession().selectionBoxesForRange(
      selection.start,
      selection.end,
    );
  }

  /// Returns the Mongolian NNBSP-preserving word [TextRange] around [position].
  TextRange getWordBoundary(TextPosition position) =>
      _requireSession().wordBoundaryAt(position.offset);

  /// Releases the underlying Rust layout handle and cached column [ui.Picture]s.
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _disposeLinePictures();
    _session?.dispose();
    _session = null;
  }
}
