import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../rendering/render_vertical_editable.dart';
import 'mgl_selection_overlay.dart';
import 'writing_mode.dart';

/// Dual-engine selectable text widget supporting [WritingMode.horizontalTb]
/// (zero-FFI native [SelectionArea] + [Text]) and [WritingMode.verticalLr]
/// (Rust TB-LR layout + touch/drag selection + left/right-anchored Copy menu).
class MglSelectableText extends StatefulWidget {
  const MglSelectableText(
    this.data, {
    super.key,
    this.writingMode = WritingMode.auto,
    this.style,
    this.lineHeightFactor = 1.2,
    this.selectionColor = const Color(0x663B82F6),
    this.handleColor = const Color(0xFF2563EB),
    this.textAlign,
    this.textDirection,
    this.maxLines,
    this.focusNode,
  });

  final String data;
  final WritingMode writingMode;
  final TextStyle? style;
  final double lineHeightFactor;
  final Color selectionColor;
  final Color handleColor;
  final TextAlign? textAlign;
  final TextDirection? textDirection;
  final int? maxLines;
  final FocusNode? focusNode;

  @override
  State<MglSelectableText> createState() => _MglSelectableTextState();
}

class _MglSelectableTextState extends State<MglSelectableText> {
  final GlobalKey _renderKey = GlobalKey();
  final ScrollController _scrollController = ScrollController();

  FocusNode? _internalFocusNode;
  FocusNode get _effectiveFocusNode =>
      widget.focusNode ?? (_internalFocusNode ??= FocusNode());

  late TextEditingValue _value;
  MglSelectionOverlay? _overlay;
  Offset? _lastDoubleTapLocal;
  int? _dragAnchorOffset;

  PointerDeviceKind _lastPointerKind = PointerDeviceKind.touch;
  bool _mouseDragActive = false;
  int _mouseDragAnchor = 0;
  DateTime? _lastMouseDownTime;
  Offset? _lastMouseDownPos;
  int _mouseClickCount = 0;
  TextRange _mouseAnchorRange = TextRange.empty;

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

  @override
  void initState() {
    super.initState();
    _value = TextEditingValue(text: widget.data);
  }

  @override
  void didUpdateWidget(covariant MglSelectableText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.data != widget.data) {
      _value = TextEditingValue(text: widget.data);
      _overlay?.hide();
    }
  }

  RenderVerticalEditable? get _renderEditable =>
      _renderKey.currentContext?.findRenderObject() as RenderVerticalEditable?;

  void _setSelection(TextSelection nextSelection, {bool showOverlay = true}) {
    setState(() {
      _value = _value.copyWith(selection: nextSelection);
    });
    final showTouchUI = showOverlay && _shouldShowTouchHandles;
    if (!showTouchUI || !nextSelection.isValid || nextSelection.isCollapsed) {
      _overlay?.hide();
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _ensureOverlay()?.update(
        selection: _value.selection,
        showHandles: true,
        showToolbar: true,
      );
    });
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
    _effectiveFocusNode.requestFocus();
    _overlay?.hide();

    final pos = ro.getPositionForOffset(ro.globalToLocal(event.position)).offset;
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

    if (HardwareKeyboard.instance.isShiftPressed && _value.selection.isValid) {
      final anchor = _value.selection.baseOffset.clamp(0, _value.text.length);
      _mouseDragActive = true;
      _mouseDragAnchor = anchor;
      _setSelection(
        TextSelection(baseOffset: anchor, extentOffset: pos),
        showOverlay: false,
      );
      return;
    }

    if (_mouseClickCount == 1) {
      _mouseDragActive = true;
      _mouseDragAnchor = pos;
      _setSelection(TextSelection.collapsed(offset: pos), showOverlay: false);
    } else if (_mouseClickCount == 2) {
      final word = ro.getWordBoundary(pos);
      _mouseDragActive = true;
      _mouseAnchorRange = word;
      _setSelection(
        TextSelection(baseOffset: word.start, extentOffset: word.end),
        showOverlay: false,
      );
    } else {
      final para = _paragraphRangeAt(_value.text, pos);
      _mouseDragActive = true;
      _mouseAnchorRange = para;
      _setSelection(
        TextSelection(baseOffset: para.start, extentOffset: para.end),
        showOverlay: false,
      );
    }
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
    if (_mouseClickCount == 2) {
      final word = ro.getWordBoundary(pos);
      final start = math.min(_mouseAnchorRange.start, word.start);
      final end = math.max(_mouseAnchorRange.end, word.end);
      _setSelection(
        pos < _mouseAnchorRange.start
            ? TextSelection(baseOffset: end, extentOffset: start)
            : TextSelection(baseOffset: start, extentOffset: end),
        showOverlay: false,
      );
    } else if (_mouseClickCount == 3) {
      final para = _paragraphRangeAt(_value.text, pos);
      final start = math.min(_mouseAnchorRange.start, para.start);
      final end = math.max(_mouseAnchorRange.end, para.end);
      _setSelection(
        pos < _mouseAnchorRange.start
            ? TextSelection(baseOffset: end, extentOffset: start)
            : TextSelection(baseOffset: start, extentOffset: end),
        showOverlay: false,
      );
    } else {
      _setSelection(
        TextSelection(baseOffset: _mouseDragAnchor, extentOffset: pos),
        showOverlay: false,
      );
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
      onCopy: _copySelection,
      onSelectAll: _selectAll,
    );
  }

  void _handleStartDrag(Offset globalPos) {
    final ro = _renderEditable;
    if (ro == null) return;
    final pos = ro.getPositionForOffset(ro.globalToLocal(globalPos)).offset;
    final currentEnd = _value.selection.end;
    if (pos < currentEnd) {
      _setSelection(TextSelection(baseOffset: pos, extentOffset: currentEnd));
    }
  }

  void _handleEndDrag(Offset globalPos) {
    final ro = _renderEditable;
    if (ro == null) return;
    final pos = ro.getPositionForOffset(ro.globalToLocal(globalPos)).offset;
    final currentStart = _value.selection.start;
    if (pos > currentStart) {
      _setSelection(TextSelection(baseOffset: currentStart, extentOffset: pos));
    }
  }

  void _copySelection() {
    final sel = _value.selection;
    if (!sel.isValid || sel.isCollapsed) return;
    final selected = sel.textInside(_value.text);
    Clipboard.setData(ClipboardData(text: selected));
    _overlay?.hide();
  }

  void _selectAll() {
    _setSelection(
      TextSelection(baseOffset: 0, extentOffset: _value.text.length),
    );
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final primaryShortcut =
        HardwareKeyboard.instance.isMetaPressed ||
        HardwareKeyboard.instance.isControlPressed;
    if (!primaryShortcut) return KeyEventResult.ignored;

    if (event.logicalKey == LogicalKeyboardKey.keyC) {
      _copySelection();
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.keyA) {
      _selectAll();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  void dispose() {
    _overlay?.dispose();
    _internalFocusNode?.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final mode = resolveWritingMode(widget.data, widget.writingMode);
    if (mode == WritingMode.horizontalTb) {
      return SelectableRegion(
        focusNode: _effectiveFocusNode,
        selectionControls: emptyTextSelectionControls,
        child: Text(
          widget.data,
          style: widget.style,
          textAlign: widget.textAlign,
          textDirection: widget.textDirection,
          maxLines: widget.maxLines,
        ),
      );
    }

    final effectiveStyle = DefaultTextStyle.of(context).style.merge(widget.style);

    return Focus(
      focusNode: _effectiveFocusNode,
      onKeyEvent: _handleKeyEvent,
      onFocusChange: (focused) {
        if (!focused) {
          _overlay?.hide();
        }
      },
      child: LayoutBuilder(
        builder: (context, viewportConstraints) {
          return MouseRegion(
            cursor: SystemMouseCursors.verticalText,
            child: Listener(
              behavior: HitTestBehavior.translucent,
              onPointerDown: _handlePointerDown,
              onPointerMove: _handlePointerMove,
              onPointerUp: (_) => _mouseDragActive = false,
              onPointerCancel: (_) => _mouseDragActive = false,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapUp: (_) {
                  if (_isMouseLike(_lastPointerKind)) return;
                  _effectiveFocusNode.requestFocus();
                  _setSelection(
                    const TextSelection.collapsed(offset: 0),
                    showOverlay: false,
                  );
                },
                onSecondaryTapUp: (d) {
                  _effectiveFocusNode.requestFocus();
                  _ensureOverlay()?.update(
                    selection: _value.selection,
                    showHandles:
                        !_value.selection.isCollapsed && _shouldShowTouchHandles,
                    showToolbar: true,
                    anchorGlobalPosition: d.globalPosition,
                  );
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
                  _effectiveFocusNode.requestFocus();
                  final pos = ro.getPositionForOffset(local).offset;
                  final word = ro.getWordBoundary(pos);
                  _setSelection(
                    TextSelection(baseOffset: word.start, extentOffset: word.end),
                  );
                },
                onLongPressStart: (d) {
                  if (_isMouseLike(_lastPointerKind)) return;
                  final ro = _renderEditable;
                  if (ro == null) return;
                  _effectiveFocusNode.requestFocus();
                  final pos = ro
                      .getPositionForOffset(ro.globalToLocal(d.globalPosition))
                      .offset;
                  final word = ro.getWordBoundary(pos);
                  _dragAnchorOffset = word.start;
                  _setSelection(
                    TextSelection(baseOffset: word.start, extentOffset: word.end),
                    showOverlay: false,
                  );
                },
                onLongPressMoveUpdate: (d) {
                  if (_isMouseLike(_lastPointerKind)) return;
                  final ro = _renderEditable;
                  final anchor = _dragAnchorOffset;
                  if (ro == null || anchor == null) return;
                  final pos = ro
                      .getPositionForOffset(ro.globalToLocal(d.globalPosition))
                      .offset;
                  _setSelection(
                    TextSelection(baseOffset: anchor, extentOffset: pos),
                    showOverlay: false,
                  );
                },
                onLongPressEnd: (_) {
                  if (_isMouseLike(_lastPointerKind)) return;
                  _dragAnchorOffset = null;
                  if (!_value.selection.isCollapsed) {
                    _setSelection(_value.selection);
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
                      child: MglVerticalEditableLeaf(
                        key: _renderKey,
                        value: _value,
                        style: effectiveStyle,
                        lineHeightFactor: widget.lineHeightFactor,
                        cursorColor: const Color(0x00000000),
                        cursorThickness: 2.0,
                        showCursor: false,
                        selectionColor: widget.selectionColor,
                        composingUnderlineColor: const Color(0x00000000),
                        readOnly: true,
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
