import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../layout/utf8_utf16_mapper.dart';
import '../layout/vertical_layout_coordinator.dart';
import '../rendering/render_vertical_editable.dart';
import 'mgl_selection_overlay.dart';
import 'mgl_text.dart';
import 'mgl_text_editing_controller.dart';
import 'writing_mode.dart';

/// Dual-engine text editor routing [WritingMode.horizontalTb] directly to
/// Flutter's native [EditableText] (zero FFI load) and [WritingMode.verticalLr]
/// to Rust's TB-LR layout engine with full [TextInputClient] IME reporting,
/// hardware arrow key remapping, horizontal auto-scroll, and left/right menus.
class MglTextField extends StatefulWidget {
  const MglTextField({
    super.key,
    this.controller,
    this.focusNode,
    this.writingMode = WritingMode.auto,
    this.style,
    this.verticalTextAlign = VerticalTextAlign.start,
    this.lineHeightFactor = 1.2,
    this.cursorColor = const Color(0xFF1D4ED8),
    this.cursorThickness = 2.0,
    this.selectionColor = const Color(0x663B82F6),
    this.composingUnderlineColor = const Color(0xFF2563EB),
    this.handleColor = const Color(0xFF2563EB),
    this.decoration,
    this.padding = const EdgeInsets.all(12),
    this.hintText,
    this.hintStyle,
    this.readOnly = false,
    this.maxLines,
    this.textInputAction = TextInputAction.newline,
    this.onChanged,
    this.onSubmitted,
  });

  final TextEditingController? controller;
  final FocusNode? focusNode;
  final WritingMode writingMode;
  final TextStyle? style;
  final VerticalTextAlign verticalTextAlign;
  final double lineHeightFactor;
  final Color cursorColor;
  final double cursorThickness;
  final Color selectionColor;
  final Color composingUnderlineColor;
  final Color handleColor;
  final BoxDecoration? decoration;
  final EdgeInsetsGeometry padding;
  final String? hintText;
  final TextStyle? hintStyle;
  final bool readOnly;
  final int? maxLines;
  final TextInputAction textInputAction;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;

  @override
  State<MglTextField> createState() => _MglTextFieldState();
}

class _MglTextFieldState extends State<MglTextField> {
  MglTextEditingController? _internalController;
  FocusNode? _internalFocusNode;

  TextEditingController get _effectiveController =>
      widget.controller ?? (_internalController ??= MglTextEditingController());

  FocusNode get _effectiveFocusNode =>
      widget.focusNode ?? (_internalFocusNode ??= FocusNode());

  String _lastText = '';

  @override
  void initState() {
    super.initState();
    _lastText = _effectiveController.text;
    _effectiveController.addListener(_onControllerChanged);
  }

  @override
  void didUpdateWidget(covariant MglTextField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      (oldWidget.controller ?? _internalController)
          ?.removeListener(_onControllerChanged);
      _lastText = _effectiveController.text;
      _effectiveController.addListener(_onControllerChanged);
    }
  }

  void _onControllerChanged() {
    if (!mounted) return;
    final curText = _effectiveController.text;
    if (widget.writingMode == WritingMode.auto && curText != _lastText) {
      final oldMode = resolveWritingMode(_lastText, widget.writingMode);
      final newMode = resolveWritingMode(curText, widget.writingMode);
      _lastText = curText;
      if (oldMode != newMode) {
        setState(() {});
      }
    } else {
      _lastText = curText;
    }
  }

  @override
  void dispose() {
    _effectiveController.removeListener(_onControllerChanged);
    _internalController?.dispose();
    _internalFocusNode?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final effectiveStyle = DefaultTextStyle.of(context).style.merge(widget.style);
    final mode = resolveWritingMode(
      _effectiveController.text,
      widget.writingMode,
    );

    if (mode == WritingMode.horizontalTb) {
      Widget nativeField = EditableText(
        controller: _effectiveController,
        focusNode: _effectiveFocusNode,
        style: effectiveStyle,
        cursorColor: widget.cursorColor,
        backgroundCursorColor: const Color(0xFF9CA3AF),
        selectionColor: widget.selectionColor,
        maxLines: widget.maxLines,
        readOnly: widget.readOnly,
        textInputAction: widget.textInputAction,
        onChanged: widget.onChanged,
        onSubmitted: widget.onSubmitted,
      );
      if (widget.hintText != null &&
          widget.hintText!.isNotEmpty &&
          _effectiveController.text.isEmpty) {
        nativeField = Stack(
          alignment: Alignment.topLeft,
          children: [
            IgnorePointer(
              child: Text(
                widget.hintText!,
                style:
                    widget.hintStyle ??
                    effectiveStyle.copyWith(color: const Color(0xFF9CA3AF)),
              ),
            ),
            nativeField,
          ],
        );
      }
      return Container(
        decoration: widget.decoration,
        padding: widget.padding,
        child: nativeField,
      );
    }

    return Container(
      decoration: widget.decoration,
      padding: widget.padding,
      child: _VerticalTextField(
        controller: _effectiveController,
        focusNode: _effectiveFocusNode,
        style: effectiveStyle,
        verticalTextAlign: widget.verticalTextAlign,
        lineHeightFactor: widget.lineHeightFactor,
        cursorColor: widget.cursorColor,
        cursorThickness: widget.cursorThickness,
        selectionColor: widget.selectionColor,
        composingUnderlineColor: widget.composingUnderlineColor,
        handleColor: widget.handleColor,
        hintText: widget.hintText,
        hintStyle: widget.hintStyle,
        readOnly: widget.readOnly,
        maxLines: widget.maxLines,
        textInputAction: widget.textInputAction,
        onChanged: widget.onChanged,
        onSubmitted: widget.onSubmitted,
      ),
    );
  }
}

class _VerticalTextField extends StatefulWidget {
  const _VerticalTextField({
    required this.controller,
    required this.focusNode,
    required this.style,
    required this.verticalTextAlign,
    required this.lineHeightFactor,
    required this.cursorColor,
    required this.cursorThickness,
    required this.selectionColor,
    required this.composingUnderlineColor,
    required this.handleColor,
    required this.hintText,
    required this.hintStyle,
    required this.readOnly,
    required this.maxLines,
    required this.textInputAction,
    required this.onChanged,
    required this.onSubmitted,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final TextStyle style;
  final VerticalTextAlign verticalTextAlign;
  final double lineHeightFactor;
  final Color cursorColor;
  final double cursorThickness;
  final Color selectionColor;
  final Color composingUnderlineColor;
  final Color handleColor;
  final String? hintText;
  final TextStyle? hintStyle;
  final bool readOnly;
  final int? maxLines;
  final TextInputAction textInputAction;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;

  @override
  State<_VerticalTextField> createState() => _VerticalTextFieldState();
}

enum _MouseDragMode { character, word, paragraph }

class _VerticalTextFieldState extends State<_VerticalTextField>
    with TextInputClient {
  final GlobalKey _renderKey = GlobalKey();
  final ScrollController _scrollController = ScrollController();

  TextInputConnection? _connection;
  Timer? _blinkTimer;
  bool _cursorVisible = true;
  bool _showToolbar = false;
  Offset? _toolbarAnchorGlobal;
  Offset? _lastDoubleTapLocal;
  int? _dragAnchorOffset;
  bool _longPressInEmptySpace = false;
  String _lastKnownText = '';
  MglSelectionOverlay? _overlay;

  // Desktop mouse click-drag / multi-click selection state
  PointerDeviceKind _lastPointerKind = PointerDeviceKind.touch;
  bool _mouseDragActive = false;
  _MouseDragMode _mouseDragMode = _MouseDragMode.character;
  int _mouseDragAnchor = 0;
  TextRange _mouseAnchorRange = TextRange.empty;
  DateTime? _lastMouseDownTime;
  Offset? _lastMouseDownPos;
  int _mouseClickCount = 0;

  bool get _isDesktopPlatform {
    switch (defaultTargetPlatform) {
      case TargetPlatform.macOS:
      case TargetPlatform.windows:
      case TargetPlatform.linux:
        return true;
      case TargetPlatform.android:
      case TargetPlatform.iOS:
      case TargetPlatform.fuchsia:
        return false;
    }
  }

  bool _isMouseLike(PointerDeviceKind kind) =>
      kind == PointerDeviceKind.mouse || kind == PointerDeviceKind.trackpad;

  bool get _shouldShowTouchHandles =>
      !_isDesktopPlatform && _lastPointerKind == PointerDeviceKind.touch;

  RenderVerticalEditable? get _renderEditable =>
      _renderKey.currentContext?.findRenderObject() as RenderVerticalEditable?;

  @override
  void initState() {
    super.initState();
    _lastKnownText = widget.controller.text;
    widget.controller.addListener(_onValueChanged);
    widget.focusNode.addListener(_onFocusChanged);
    if (widget.focusNode.hasFocus) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && widget.focusNode.hasFocus) {
          _openInputConnection();
          _startCursorBlink();
        }
      });
    }
  }

  @override
  void didUpdateWidget(covariant _VerticalTextField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onValueChanged);
      _lastKnownText = widget.controller.text;
      widget.controller.addListener(_onValueChanged);
      _connection?.setEditingState(widget.controller.value);
    }
    if (oldWidget.focusNode != widget.focusNode) {
      oldWidget.focusNode.removeListener(_onFocusChanged);
      widget.focusNode.addListener(_onFocusChanged);
    }
  }

  void _onFocusChanged() {
    if (!mounted) return;
    if (widget.focusNode.hasFocus) {
      if (!widget.readOnly) {
        _openInputConnection();
        _startCursorBlink();
      }
      _scheduleGeometryAndScrollSync();
    } else {
      _closeInputConnection();
      _stopCursorBlink();
      _showToolbar = false;
      _overlay?.hide();
    }
    setState(() {});
  }

  void _onValueChanged() {
    if (!mounted) return;
    final val = widget.controller.value;
    _connection?.setEditingState(val);
    if (val.text != _lastKnownText) {
      _lastKnownText = val.text;
      widget.onChanged?.call(val.text);
    }
    _resetCursorBlink();
    setState(() {});
    _scheduleGeometryAndScrollSync();
  }

  void _openInputConnection() {
    if (widget.readOnly) return;
    if (_connection != null && _connection!.attached) {
      _connection!.show();
      return;
    }
    _connection = TextInput.attach(
      this,
      TextInputConfiguration(
        inputType: widget.maxLines == 1
            ? TextInputType.text
            : TextInputType.multiline,
        inputAction: widget.textInputAction,
        enableSuggestions: true,
        autocorrect: true,
      ),
    );
    _connection!
      ..setEditingState(widget.controller.value)
      ..show();
  }

  void _closeInputConnection() {
    _connection?.close();
    _connection = null;
  }

  void _startCursorBlink() {
    _blinkTimer?.cancel();
    _cursorVisible = true;
    _renderEditable?.showCursor = widget.focusNode.hasFocus && !widget.readOnly;
    _blinkTimer = Timer.periodic(const Duration(milliseconds: 500), (_) {
      if (!mounted || !widget.focusNode.hasFocus || widget.readOnly) return;
      _cursorVisible = !_cursorVisible;
      _renderEditable?.showCursor = _cursorVisible;
    });
  }

  void _resetCursorBlink() {
    if (!widget.focusNode.hasFocus || widget.readOnly) return;
    _cursorVisible = true;
    _renderEditable?.showCursor = true;
  }

  void _stopCursorBlink() {
    _blinkTimer?.cancel();
    _blinkTimer = null;
    _cursorVisible = false;
    _renderEditable?.showCursor = false;
  }

  void _scheduleGeometryAndScrollSync() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _syncImeGeometry();
      _ensureCaretVisible();
      _syncOverlay();
    });
  }

  void _syncImeGeometry() {
    final conn = _connection;
    final ro = _renderEditable;
    if (conn == null || !conn.attached || ro == null || !ro.hasSize) return;

    final transform = ro.getTransformTo(null);
    conn.setEditableSizeAndTransform(ro.size, transform);

    final val = widget.controller.value;
    final offset = (val.selection.isValid ? val.selection.extentOffset : 0)
        .clamp(0, val.text.length);
    final caretRect = ro.getCaretRectForOffset(offset);
    conn.setCaretRect(caretRect);

    final composingRect = ro.getComposingUnionRect(val.composing);
    conn.setComposingRect(composingRect ?? caretRect);
  }

  void _ensureCaretVisible() {
    final ro = _renderEditable;
    if (ro == null || !ro.hasSize || !_scrollController.hasClients) return;
    final pos = _scrollController.position;
    final val = widget.controller.value;
    if (!val.selection.isValid) return;

    final caretRect = ro.getCaretRectForOffset(
      val.selection.extentOffset.clamp(0, val.text.length),
    );
    const margin = 12.0;
    final viewLeft = pos.pixels;
    final viewRight = viewLeft + pos.viewportDimension;

    double? target;
    if (caretRect.left - margin < viewLeft) {
      target = (caretRect.left - margin).clamp(0.0, pos.maxScrollExtent);
    } else if (caretRect.right + margin > viewRight) {
      target = (caretRect.right + margin - pos.viewportDimension).clamp(
        0.0,
        pos.maxScrollExtent,
      );
    }
    if (target != null && (target - pos.pixels).abs() > 0.5) {
      _scrollController.jumpTo(target);
    }
  }

  MglSelectionOverlay? _ensureOverlay() {
    final ro = _renderEditable;
    if (ro == null) return null;
    return _overlay ??= MglSelectionOverlay(
      context: context,
      renderEditable: ro,
      handleColor: widget.handleColor,
      onStartHandleDrag: _handleStartDrag,
      onEndHandleDrag: _handleEndDrag,
      onCut: widget.readOnly ? null : _cutSelection,
      onCopy: _copySelection,
      onPaste: widget.readOnly ? null : _pasteClipboard,
      onSelectAll: _selectAll,
    );
  }

  void _syncOverlay() {
    final sel = widget.controller.selection;
    final hasRange = sel.isValid && !sel.isCollapsed;
    final showHandles = hasRange && _shouldShowTouchHandles;
    final showToolbar = _showToolbar || (hasRange && _shouldShowTouchHandles);
    if (!widget.focusNode.hasFocus || (!showHandles && !showToolbar)) {
      _overlay?.hide();
      return;
    }
    _ensureOverlay()?.update(
      selection: sel,
      showHandles: showHandles,
      showToolbar: showToolbar,
      anchorGlobalPosition: _toolbarAnchorGlobal,
    );
  }

  TextRange _paragraphRangeAt(String text, int offset) {
    if (text.isEmpty) return const TextRange(start: 0, end: 0);
    final clamped = offset.clamp(0, text.length);
    var start = clamped;
    while (start > 0 && text.codeUnitAt(start - 1) != 0x0A) {
      start--;
    }
    var end = clamped;
    while (end < text.length && text.codeUnitAt(end) != 0x0A) {
      end++;
    }
    return TextRange(start: start, end: end);
  }

  void _handlePointerDown(PointerDownEvent event) {
    _lastPointerKind = event.kind;
    if (!_isMouseLike(event.kind)) return;
    if ((event.buttons & kPrimaryMouseButton) == 0) return;

    final ro = _renderEditable;
    if (ro == null) return;

    widget.focusNode.requestFocus();
    _openInputConnection();
    _showToolbar = false;
    _toolbarAnchorGlobal = null;
    _overlay?.hide();

    final localPos = ro.globalToLocal(event.position);
    final inText = _isInTextContent(ro, localPos);
    final pos = inText
        ? ro.getPositionForOffset(localPos).offset
        : _emptySpaceCaretOffset(ro, localPos);

    final now = DateTime.now();
    final sameSpot = _lastMouseDownPos != null &&
        (event.position - _lastMouseDownPos!).distance <= 18.0;
    final rapid = _lastMouseDownTime != null &&
        now.difference(_lastMouseDownTime!) <= const Duration(milliseconds: 400);
    if (sameSpot && rapid) {
      _mouseClickCount = (_mouseClickCount % 3) + 1;
    } else {
      _mouseClickCount = 1;
    }
    _lastMouseDownTime = now;
    _lastMouseDownPos = event.position;

    if (HardwareKeyboard.instance.isShiftPressed &&
        widget.controller.selection.isValid) {
      final anchor = widget.controller.selection.baseOffset
          .clamp(0, widget.controller.text.length);
      _mouseDragActive = true;
      _mouseDragMode = _MouseDragMode.character;
      _mouseDragAnchor = anchor;
      widget.controller.selection = TextSelection(
        baseOffset: anchor,
        extentOffset: pos,
      );
      _scheduleGeometryAndScrollSync();
      return;
    }

    if (_mouseClickCount == 1 || !inText) {
      _mouseDragActive = true;
      _mouseDragMode = _MouseDragMode.character;
      _mouseDragAnchor = pos;
      widget.controller.selection = TextSelection.collapsed(offset: pos);
    } else if (_mouseClickCount == 2) {
      final word = ro.getWordBoundary(pos);
      _mouseDragActive = true;
      _mouseDragMode = _MouseDragMode.word;
      _mouseAnchorRange = word;
      widget.controller.selection = TextSelection(
        baseOffset: word.start,
        extentOffset: word.end,
      );
    } else {
      final para = _paragraphRangeAt(widget.controller.text, pos);
      _mouseDragActive = true;
      _mouseDragMode = _MouseDragMode.paragraph;
      _mouseAnchorRange = para;
      widget.controller.selection = TextSelection(
        baseOffset: para.start,
        extentOffset: para.end,
      );
    }
    _scheduleGeometryAndScrollSync();
  }

  void _handlePointerMove(PointerMoveEvent event) {
    if (!_mouseDragActive || !_isMouseLike(event.kind)) return;
    if ((event.buttons & kPrimaryMouseButton) == 0) {
      _mouseDragActive = false;
      return;
    }
    final ro = _renderEditable;
    if (ro == null) return;
    final pos = ro.getPositionForOffset(ro.globalToLocal(event.position)).offset;

    switch (_mouseDragMode) {
      case _MouseDragMode.character:
        widget.controller.selection = TextSelection(
          baseOffset: _mouseDragAnchor,
          extentOffset: pos,
        );
      case _MouseDragMode.word:
        final word = ro.getWordBoundary(pos);
        final start = math.min(_mouseAnchorRange.start, word.start);
        final end = math.max(_mouseAnchorRange.end, word.end);
        widget.controller.selection = pos < _mouseAnchorRange.start
            ? TextSelection(baseOffset: end, extentOffset: start)
            : TextSelection(baseOffset: start, extentOffset: end);
      case _MouseDragMode.paragraph:
        final para = _paragraphRangeAt(widget.controller.text, pos);
        final start = math.min(_mouseAnchorRange.start, para.start);
        final end = math.max(_mouseAnchorRange.end, para.end);
        widget.controller.selection = pos < _mouseAnchorRange.start
            ? TextSelection(baseOffset: end, extentOffset: start)
            : TextSelection(baseOffset: start, extentOffset: end);
    }
    _ensureCaretVisible();
  }

  void _handlePointerUpOrCancel() {
    if (_mouseDragActive) {
      _mouseDragActive = false;
      _scheduleGeometryAndScrollSync();
    }
  }

  bool _isInTextContent(RenderVerticalEditable ro, Offset localPos) {
    final result = ro.layoutResult;
    if (result == null || widget.controller.text.isEmpty) {
      return false;
    }
    for (final line in result.lines) {
      if (localPos.dx >= line.x && localPos.dx <= line.x + line.width) {
        return line.runs.isNotEmpty &&
            localPos.dy >= 0 &&
            localPos.dy <= line.height;
      }
    }
    return false;
  }

  int _emptySpaceCaretOffset(RenderVerticalEditable ro, Offset localPos) {
    final result = ro.layoutResult;
    if (result == null || widget.controller.text.isEmpty) {
      return 0;
    }
    for (final line in result.lines) {
      if (localPos.dx >= line.x && localPos.dx <= line.x + line.width) {
        return ro.getPositionForOffset(localPos).offset;
      }
    }
    return widget.controller.text.length;
  }

  void _showContextMenuAt(Offset globalPosition) {
    widget.focusNode.requestFocus();
    _openInputConnection();
    final ro = _renderEditable;
    if (ro == null) return;
    final localPos = ro.globalToLocal(globalPosition);
    final sel = widget.controller.selection;
    final hasRange = sel.isValid && !sel.isCollapsed;
    if (!hasRange) {
      final pos = _isInTextContent(ro, localPos)
          ? ro.getPositionForOffset(localPos).offset
          : _emptySpaceCaretOffset(ro, localPos);
      widget.controller.selection = TextSelection.collapsed(offset: pos);
    }
    _showToolbar = true;
    _toolbarAnchorGlobal = globalPosition;
    if (widget.focusNode.hasFocus) {
      _syncOverlay();
    } else {
      setState(() {});
      _scheduleGeometryAndScrollSync();
    }
  }

  void _handleStartDrag(Offset globalPos) {
    final ro = _renderEditable;
    if (ro == null) return;
    final pos = ro.getPositionForOffset(ro.globalToLocal(globalPos)).offset;
    final cur = widget.controller.selection;
    if (pos < cur.end) {
      _showToolbar = true;
      widget.controller.selection = TextSelection(
        baseOffset: pos,
        extentOffset: cur.end,
      );
    }
  }

  void _handleEndDrag(Offset globalPos) {
    final ro = _renderEditable;
    if (ro == null) return;
    final pos = ro.getPositionForOffset(ro.globalToLocal(globalPos)).offset;
    final cur = widget.controller.selection;
    if (pos > cur.start) {
      _showToolbar = true;
      widget.controller.selection = TextSelection(
        baseOffset: cur.start,
        extentOffset: pos,
      );
    }
  }

  void _replaceSelection(String replacement) {
    if (widget.readOnly) return;
    final val = widget.controller.value;
    final sel = val.selection.isValid
        ? val.selection
        : TextSelection.collapsed(offset: val.text.length);
    final nextText = val.text.replaceRange(sel.start, sel.end, replacement);
    final nextOffset = sel.start + replacement.length;
    widget.controller.value = TextEditingValue(
      text: nextText,
      selection: TextSelection.collapsed(offset: nextOffset),
    );
  }

  void _copySelection() {
    final sel = widget.controller.selection;
    if (!sel.isValid || sel.isCollapsed) return;
    Clipboard.setData(ClipboardData(text: sel.textInside(widget.controller.text)));
    _showToolbar = false;
    _syncOverlay();
  }

  void _cutSelection() {
    final sel = widget.controller.selection;
    if (widget.readOnly || !sel.isValid || sel.isCollapsed) return;
    Clipboard.setData(ClipboardData(text: sel.textInside(widget.controller.text)));
    _showToolbar = false;
    _replaceSelection('');
  }

  Future<void> _pasteClipboard() async {
    if (widget.readOnly) return;
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final pasteText = data?.text;
    if (pasteText == null || pasteText.isEmpty || !mounted) return;
    _showToolbar = false;
    _replaceSelection(pasteText);
  }

  void _selectAll() {
    _showToolbar = _shouldShowTouchHandles;
    widget.controller.selection = TextSelection(
      baseOffset: 0,
      extentOffset: widget.controller.text.length,
    );
  }

  int _moveWordOffset(RenderVerticalEditable ro, String text, int offset, int direction) {
    final len = text.length;
    if (len == 0) return 0;
    final mapper = Utf8Utf16Mapper(text);
    var cur = offset.clamp(0, len);
    if (direction < 0) {
      if (cur == 0) return 0;
      cur = mapper.previousCodePointOffset(cur);
      while (cur > 0 && _isWhitespaceChar(text.codeUnitAt(cur))) {
        cur = mapper.previousCodePointOffset(cur);
      }
      final word = ro.getWordBoundary(cur);
      return word.start.clamp(0, len);
    } else {
      if (cur >= len) return len;
      while (cur < len && _isWhitespaceChar(text.codeUnitAt(cur))) {
        cur = mapper.nextCodePointOffset(cur);
      }
      if (cur >= len) return len;
      final word = ro.getWordBoundary(cur);
      return word.end.clamp(0, len);
    }
  }

  bool _isWhitespaceChar(int codeUnit) =>
      codeUnit == 0x20 || codeUnit == 0x09 || codeUnit == 0x0A || codeUnit == 0x0D;

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }

    final ro = _renderEditable;
    if (ro == null) return KeyEventResult.ignored;

    final val = widget.controller.value;
    final sel = val.selection.isValid
        ? val.selection
        : TextSelection.collapsed(offset: val.text.length);

    final isShortcut =
        HardwareKeyboard.instance.isMetaPressed ||
        HardwareKeyboard.instance.isControlPressed;
    final isAlt = HardwareKeyboard.instance.isAltPressed;
    final isShift = HardwareKeyboard.instance.isShiftPressed;

    if (isShortcut) {
      if (event.logicalKey == LogicalKeyboardKey.keyZ) {
        if (!widget.readOnly && widget.controller is MglTextEditingController) {
          final mglCtrl = widget.controller as MglTextEditingController;
          _showToolbar = false;
          if (isShift) {
            mglCtrl.redo();
          } else {
            mglCtrl.undo();
          }
          _scheduleGeometryAndScrollSync();
          return KeyEventResult.handled;
        }
      }
      if (event.logicalKey == LogicalKeyboardKey.keyY && !isShift) {
        if (!widget.readOnly && widget.controller is MglTextEditingController) {
          _showToolbar = false;
          (widget.controller as MglTextEditingController).redo();
          _scheduleGeometryAndScrollSync();
          return KeyEventResult.handled;
        }
      }
      if (event.logicalKey == LogicalKeyboardKey.keyA) {
        _selectAll();
        return KeyEventResult.handled;
      }
      if (event.logicalKey == LogicalKeyboardKey.keyC) {
        _copySelection();
        return KeyEventResult.handled;
      }
      if (event.logicalKey == LogicalKeyboardKey.keyX) {
        _cutSelection();
        return KeyEventResult.handled;
      }
      if (event.logicalKey == LogicalKeyboardKey.keyV) {
        unawaited(_pasteClipboard());
        return KeyEventResult.handled;
      }
    }

    int? nextOffset;
    if (event.logicalKey == LogicalKeyboardKey.home) {
      nextOffset = isShortcut ? 0 : _paragraphRangeAt(val.text, sel.extentOffset).start;
    } else if (event.logicalKey == LogicalKeyboardKey.end) {
      nextOffset = isShortcut
          ? val.text.length
          : _paragraphRangeAt(val.text, sel.extentOffset).end;
    } else if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
      if (isShortcut) {
        nextOffset = _paragraphRangeAt(val.text, sel.extentOffset).end;
      } else if (isAlt) {
        nextOffset = _moveWordOffset(ro, val.text, sel.extentOffset, 1);
      } else {
        nextOffset = ro.moveCaretVertically(sel.extentOffset, 1);
      }
    } else if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
      if (isShortcut) {
        nextOffset = _paragraphRangeAt(val.text, sel.extentOffset).start;
      } else if (isAlt) {
        nextOffset = _moveWordOffset(ro, val.text, sel.extentOffset, -1);
      } else {
        nextOffset = ro.moveCaretVertically(sel.extentOffset, -1);
      }
    } else if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
      nextOffset = isShortcut
          ? val.text.length
          : ro.moveCaretHorizontally(sel.extentOffset, 1);
    } else if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
      nextOffset = isShortcut
          ? 0
          : ro.moveCaretHorizontally(sel.extentOffset, -1);
    }

    if (nextOffset != null) {
      _showToolbar = false;
      if (isShift) {
        widget.controller.selection = TextSelection(
          baseOffset: sel.baseOffset,
          extentOffset: nextOffset,
        );
      } else if (!sel.isCollapsed && !isShift && !isShortcut && !isAlt) {
        // Collapse to direction side on plain arrow key when selection exists.
        final collapseTarget =
            (event.logicalKey == LogicalKeyboardKey.arrowUp ||
                event.logicalKey == LogicalKeyboardKey.arrowLeft)
            ? math.min(sel.start, sel.end)
            : math.max(sel.start, sel.end);
        widget.controller.selection = TextSelection.collapsed(
          offset: event.logicalKey == LogicalKeyboardKey.arrowDown ||
                  event.logicalKey == LogicalKeyboardKey.arrowRight
              ? collapseTarget
              : nextOffset,
        );
      } else {
        widget.controller.selection = TextSelection.collapsed(
          offset: nextOffset,
        );
      }
      return KeyEventResult.handled;
    }

    if (widget.readOnly) {
      return KeyEventResult.ignored;
    }

    if (event.logicalKey == LogicalKeyboardKey.enter ||
        event.logicalKey == LogicalKeyboardKey.numpadEnter) {
      _showToolbar = false;
      if (widget.maxLines == 1) {
        widget.onSubmitted?.call(val.text);
      } else {
        _replaceSelection('\n');
      }
      return KeyEventResult.handled;
    }

    if (event.logicalKey == LogicalKeyboardKey.backspace) {
      _showToolbar = false;
      if (!sel.isCollapsed) {
        _replaceSelection('');
      } else if (sel.start > 0) {
        int prev;
        if (isShortcut) {
          final pStart = _paragraphRangeAt(val.text, sel.start).start;
          prev = pStart < sel.start ? pStart : sel.start - 1;
        } else if (isAlt) {
          prev = _moveWordOffset(ro, val.text, sel.start, -1);
        } else {
          final mapper = Utf8Utf16Mapper(val.text);
          prev = mapper.previousCodePointOffset(sel.start);
        }
        final nextText = val.text.replaceRange(prev, sel.start, '');
        widget.controller.value = TextEditingValue(
          text: nextText,
          selection: TextSelection.collapsed(offset: prev),
        );
      }
      return KeyEventResult.handled;
    }

    if (event.logicalKey == LogicalKeyboardKey.delete) {
      _showToolbar = false;
      if (!sel.isCollapsed) {
        _replaceSelection('');
      } else if (sel.end < val.text.length) {
        int next;
        if (isAlt) {
          next = _moveWordOffset(ro, val.text, sel.end, 1);
        } else {
          final mapper = Utf8Utf16Mapper(val.text);
          next = mapper.nextCodePointOffset(sel.end);
        }
        final nextText = val.text.replaceRange(sel.end, next, '');
        widget.controller.value = TextEditingValue(
          text: nextText,
          selection: TextSelection.collapsed(offset: sel.end),
        );
      }
      return KeyEventResult.handled;
    }

    return KeyEventResult.ignored;
  }

  // --- TextInputClient implementation ---

  @override
  TextEditingValue? get currentTextEditingValue => widget.controller.value;

  @override
  AutofillScope? get currentAutofillScope => null;

  @override
  void updateEditingValue(TextEditingValue value) {
    if (widget.readOnly) return;
    widget.controller.value = value;
  }

  @override
  void performAction(TextInputAction action) {
    if (action == TextInputAction.newline &&
        widget.maxLines != 1 &&
        !widget.readOnly) {
      _replaceSelection('\n');
      return;
    }
    widget.onSubmitted?.call(widget.controller.text);
    if (widget.maxLines == 1) {
      widget.focusNode.unfocus();
    }
  }

  @override
  void updateFloatingCursor(RawFloatingCursorPoint point) {}

  @override
  void showAutocorrectionPromptRect(int start, int end) {}

  @override
  void performPrivateCommand(String action, Map<String, dynamic> data) {}

  @override
  void connectionClosed() {
    _connection = null;
  }

  @override
  void dispose() {
    _blinkTimer?.cancel();
    _closeInputConnection();
    _overlay?.dispose();
    widget.controller.removeListener(_onValueChanged);
    widget.focusNode.removeListener(_onFocusChanged);
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final val = widget.controller.value;
    final showHint =
        val.text.isEmpty && widget.hintText != null && widget.hintText!.isNotEmpty;

    return Focus(
      focusNode: widget.focusNode,
      onKeyEvent: _handleKeyEvent,
      child: LayoutBuilder(
        builder: (context, viewportConstraints) {
          return MouseRegion(
            cursor: SystemMouseCursors.verticalText,
            child: Listener(
              behavior: HitTestBehavior.translucent,
              onPointerDown: _handlePointerDown,
              onPointerMove: _handlePointerMove,
              onPointerUp: (_) => _handlePointerUpOrCancel(),
              onPointerCancel: (_) => _handlePointerUpOrCancel(),
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapUp: (d) {
                  if (_isMouseLike(_lastPointerKind)) return;
                  widget.focusNode.requestFocus();
                  _openInputConnection();
                  final ro = _renderEditable;
                  if (ro == null) return;
                  final localPos = ro.globalToLocal(d.globalPosition);
                  final pos = _isInTextContent(ro, localPos)
                      ? ro.getPositionForOffset(localPos).offset
                      : _emptySpaceCaretOffset(ro, localPos);
                  _showToolbar = false;
                  _toolbarAnchorGlobal = null;
                  widget.controller.selection = TextSelection.collapsed(
                    offset: pos,
                  );
                  _scheduleGeometryAndScrollSync();
                },
                onSecondaryTapUp: (d) {
                  _showContextMenuAt(d.globalPosition);
                },
                onDoubleTapDown: (d) {
                  if (_isMouseLike(_lastPointerKind)) return;
                  final ro = _renderEditable;
                  if (ro != null) {
                    _lastDoubleTapLocal = ro.globalToLocal(d.globalPosition);
                  }
                },
                onDoubleTap: () {
                  if (_isMouseLike(_lastPointerKind)) return;
                  final ro = _renderEditable;
                  final local = _lastDoubleTapLocal;
                  if (ro == null || local == null) return;
                  widget.focusNode.requestFocus();
                  _openInputConnection();
                  if (!_isInTextContent(ro, local)) {
                    _showToolbar = true;
                    _toolbarAnchorGlobal = ro.localToGlobal(local);
                    widget.controller.selection = TextSelection.collapsed(
                      offset: widget.controller.text.length,
                    );
                    _scheduleGeometryAndScrollSync();
                    return;
                  }
                  final pos = ro.getPositionForOffset(local).offset;
                  final word = ro.getWordBoundary(pos);
                  _showToolbar = _shouldShowTouchHandles;
                  _toolbarAnchorGlobal = null;
                  widget.controller.selection = TextSelection(
                    baseOffset: word.start,
                    extentOffset: word.end,
                  );
                  _scheduleGeometryAndScrollSync();
                },
                onLongPressStart: (d) {
                  if (_isMouseLike(_lastPointerKind)) return;
                  final ro = _renderEditable;
                  if (ro == null) return;
                  widget.focusNode.requestFocus();
                  _openInputConnection();
                  final localPos = ro.globalToLocal(d.globalPosition);
                  if (!_isInTextContent(ro, localPos)) {
                    _longPressInEmptySpace = true;
                    _dragAnchorOffset = null;
                    _showToolbar = true;
                    _toolbarAnchorGlobal = d.globalPosition;
                    widget.controller.selection = TextSelection.collapsed(
                      offset: _emptySpaceCaretOffset(ro, localPos),
                    );
                    if (widget.focusNode.hasFocus) {
                      _syncOverlay();
                    } else {
                      setState(() {});
                      _scheduleGeometryAndScrollSync();
                    }
                    return;
                  }
                  _longPressInEmptySpace = false;
                  final pos = ro.getPositionForOffset(localPos).offset;
                  final word = ro.getWordBoundary(pos);
                  _dragAnchorOffset = word.start;
                  _showToolbar = false;
                  _toolbarAnchorGlobal = null;
                  widget.controller.selection = TextSelection(
                    baseOffset: word.start,
                    extentOffset: word.end,
                  );
                },
                onLongPressMoveUpdate: (d) {
                  if (_isMouseLike(_lastPointerKind) || _longPressInEmptySpace) {
                    return;
                  }
                  final ro = _renderEditable;
                  final anchor = _dragAnchorOffset;
                  if (ro == null || anchor == null) return;
                  final pos = ro
                      .getPositionForOffset(ro.globalToLocal(d.globalPosition))
                      .offset;
                  widget.controller.selection = TextSelection(
                    baseOffset: anchor,
                    extentOffset: pos,
                  );
                },
                onLongPressEnd: (d) {
                  if (_isMouseLike(_lastPointerKind)) return;
                  _dragAnchorOffset = null;
                  if (_longPressInEmptySpace) {
                    _longPressInEmptySpace = false;
                    _toolbarAnchorGlobal = d.globalPosition;
                  }
                  _showToolbar = true;
                  if (widget.focusNode.hasFocus) {
                    _syncOverlay();
                  } else {
                    setState(() {});
                    _scheduleGeometryAndScrollSync();
                  }
                },
                child: SingleChildScrollView(
                  controller: _scrollController,
                  scrollDirection: Axis.horizontal,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      minWidth: viewportConstraints.hasBoundedWidth
                          ? viewportConstraints.maxWidth
                          : 0.0,
                      minHeight: viewportConstraints.hasBoundedHeight
                          ? viewportConstraints.maxHeight
                          : 0.0,
                    ),
                    child: Align(
                      alignment: Alignment.topLeft,
                      child: Stack(
                        alignment: Alignment.topLeft,
                        children: [
                          if (showHint)
                            IgnorePointer(
                              child: MglText(
                                widget.hintText!,
                                writingMode: WritingMode.verticalLr,
                                lineHeightFactor: widget.lineHeightFactor,
                                style:
                                    widget.hintStyle ??
                                    widget.style.copyWith(
                                      color: const Color(0xFF9CA3AF),
                                    ),
                              ),
                            ),
                          MglVerticalEditableLeaf(
                            key: _renderKey,
                            value: val,
                            style: widget.style,
                            richTextSpan: widget.controller.buildTextSpan(
                              context: context,
                              style: widget.style,
                              withComposing: false,
                            ),
                            textAlign: widget.verticalTextAlign,
                            lineHeightFactor: widget.lineHeightFactor,
                            cursorColor: widget.cursorColor,
                            cursorThickness: widget.cursorThickness,
                            showCursor:
                                widget.focusNode.hasFocus &&
                                !widget.readOnly &&
                                _cursorVisible,
                            selectionColor: widget.selectionColor,
                            composingUnderlineColor:
                                widget.composingUnderlineColor,
                            readOnly: widget.readOnly,
                            isFocused: widget.focusNode.hasFocus,
                            onSemanticsSetSelection: (selection) {
                              widget.controller.selection = selection;
                            },
                            onSemanticsSetText: widget.readOnly
                                ? null
                                : (nextText) {
                                    widget.controller.value = TextEditingValue(
                                      text: nextText,
                                      selection: TextSelection.collapsed(
                                        offset: nextText.length,
                                      ),
                                    );
                                    widget.onChanged?.call(nextText);
                                  },
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
