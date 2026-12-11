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
    if (!showOverlay || !nextSelection.isValid || nextSelection.isCollapsed) {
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
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapUp: (_) {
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
                showHandles: !_value.selection.isCollapsed,
                showToolbar: true,
                anchorGlobalPosition: _value.selection.isCollapsed
                    ? d.globalPosition
                    : null,
              );
            },
            onDoubleTapDown: (d) {
              final ro = _renderEditable;
              if (ro != null) {
                _lastDoubleTapLocal = ro.globalToLocal(d.globalPosition);
              }
            },
            onDoubleTap: () {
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
          );
        },
      ),
    );
  }
}
