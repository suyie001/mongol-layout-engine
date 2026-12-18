import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../layout/vertical_layout_coordinator.dart';
import '../rendering/render_vertical_editable.dart';

/// Manages vertical draggable selection handles and a left/right-anchored
/// floating action menu (`Cut`, `Copy`, `Paste`, `Select All`) inside the
/// nearest [Overlay].
final class MglSelectionOverlay {
  MglSelectionOverlay({
    required this.context,
    required this.renderEditable,
    required this.onStartHandleDrag,
    required this.onEndHandleDrag,
    this.onCopy,
    this.onCut,
    this.onPaste,
    this.onSelectAll,
    this.handleColor = const Color(0xFF2563EB),
  });

  final BuildContext context;
  final RenderVerticalEditable renderEditable;
  final ValueChanged<Offset> onStartHandleDrag;
  final ValueChanged<Offset> onEndHandleDrag;
  final VoidCallback? onCopy;
  final VoidCallback? onCut;
  final VoidCallback? onPaste;
  final VoidCallback? onSelectAll;
  final Color handleColor;

  OverlayEntry? _entry;
  TextSelection _selection = const TextSelection.collapsed(offset: 0);
  bool _showHandles = false;
  bool _showToolbar = false;
  Offset? _anchorGlobalPosition;

  bool get isVisible => _entry != null;

  void update({
    required TextSelection selection,
    required bool showHandles,
    required bool showToolbar,
    Offset? anchorGlobalPosition,
  }) {
    _selection = selection;
    _showHandles = showHandles && selection.isValid && !selection.isCollapsed;
    _showToolbar = showToolbar;
    _anchorGlobalPosition = anchorGlobalPosition;

    if (!_showHandles && !_showToolbar) {
      hide();
      return;
    }
    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    if (overlay == null) {
      return;
    }
    if (_entry == null) {
      _entry = OverlayEntry(builder: _buildOverlay);
      overlay.insert(_entry!);
    } else {
      _entry!.markNeedsBuild();
    }
  }

  void hide() {
    _entry?.remove();
    _entry?.dispose();
    _entry = null;
  }

  void dispose() {
    hide();
  }

  Widget _buildOverlay(BuildContext overlayContext) {
    if (!renderEditable.attached) {
      return const SizedBox.shrink();
    }

    final overlayRenderBox =
        Overlay.maybeOf(context, rootOverlay: true)?.context.findRenderObject()
            as RenderBox?;
    final overlaySize = overlayRenderBox?.size ?? MediaQuery.sizeOf(overlayContext);

    final boxes = _selection.isValid && !_selection.isCollapsed
        ? renderEditable.getSelectionBoxes(_selection)
        : <Rect>[renderEditable.getCaretRectForOffset(_selection.extentOffset.clamp(0, renderEditable.value.text.length))];

    if (boxes.isEmpty) {
      return const SizedBox.shrink();
    }

    final globalBoxes = boxes
        .map((localRect) {
          final tl = renderEditable.localToGlobal(
            localRect.topLeft,
            ancestor: overlayRenderBox,
          );
          final br = renderEditable.localToGlobal(
            localRect.bottomRight,
            ancestor: overlayRenderBox,
          );
          return Rect.fromPoints(tl, br);
        })
        .toList(growable: false);

    var union = globalBoxes.first;
    for (var i = 1; i < globalBoxes.length; i++) {
      union = union.expandToInclude(globalBoxes[i]);
    }

    final children = <Widget>[];

    // 1. Draggable vertical start/end handles.
    if (_showHandles) {
      final first = globalBoxes.first;
      final last = globalBoxes.last;
      children.add(
        Positioned(
          left: first.center.dx - 12,
          top: first.top - 22,
          width: 24,
          height: 24,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onPanUpdate: (d) => onStartHandleDrag(d.globalPosition),
            child: _VerticalSelectionHandle(
              key: const ValueKey('mgl-selection-handle-start'),
              color: handleColor,
              isStart: true,
            ),
          ),
        ),
      );
      children.add(
        Positioned(
          left: last.center.dx - 12,
          top: last.bottom - 2,
          width: 24,
          height: 24,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onPanUpdate: (d) => onEndHandleDrag(d.globalPosition),
            child: _VerticalSelectionHandle(
              key: const ValueKey('mgl-selection-handle-end'),
              color: handleColor,
              isStart: false,
            ),
          ),
        ),
      );
    }

    // 2. Left/right-anchored toolbar never overlapping vertical columns.
    if (_showToolbar) {
      final hasText = renderEditable.value.text.isNotEmpty;
      final items = <_MenuAction>[
        if (onCut != null && !_selection.isCollapsed)
          _MenuAction('Cut', onCut!),
        if (onCopy != null && !_selection.isCollapsed)
          _MenuAction('Copy', onCopy!),
        if (onPaste != null) _MenuAction('Paste', onPaste!),
        if (onSelectAll != null && hasText)
          _MenuAction('Select All', onSelectAll!),
      ];
      if (items.isNotEmpty) {
        final estimatedHeight = items.length * 36.0 + 12.0;
        const estimatedWidth = 96.0;
        const gap = 12.0;

        final anchorRect = _anchorGlobalPosition != null && _selection.isCollapsed
            ? Rect.fromCenter(
                center: _anchorGlobalPosition!,
                width: 8,
                height: 8,
              )
            : union;

        final canPlaceRight =
            anchorRect.right + gap + estimatedWidth <= overlaySize.width - 8.0;
        final canPlaceLeft = anchorRect.left - gap - estimatedWidth >= 8.0;

        final double left;
        if (canPlaceRight) {
          left = anchorRect.right + gap;
        } else if (canPlaceLeft) {
          left = anchorRect.left - gap - estimatedWidth;
        } else {
          left = (overlaySize.width - estimatedWidth - 8.0)
              .clamp(8.0, math.max(8.0, overlaySize.width - estimatedWidth))
              .toDouble();
        }

        final top = anchorRect.center.dy - estimatedHeight * 0.5;
        final clampedTop = top
            .clamp(
              8.0,
              math.max(8.0, overlaySize.height - estimatedHeight - 8.0),
            )
            .toDouble();

        children.add(
          Positioned(
            left: left,
            top: clampedTop,
            width: estimatedWidth,
            child: Container(
              padding: const EdgeInsets.symmetric(vertical: 6),
              decoration: BoxDecoration(
                color: const Color(0xFF1F2937),
                borderRadius: BorderRadius.circular(10),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x33000000),
                    blurRadius: 10,
                    offset: Offset(0, 4),
                  ),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: items
                    .map(
                      (item) => GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: item.onTap,
                        child: SizedBox(
                          height: 36,
                          child: Center(
                            child: Text(
                              item.label,
                              style: const TextStyle(
                                color: Color(0xFFFFFFFF),
                                fontSize: 13,
                                fontWeight: FontWeight.w500,
                                decoration: TextDecoration.none,
                              ),
                            ),
                          ),
                        ),
                      ),
                    )
                    .toList(growable: false),
              ),
            ),
          ),
        );
      }
    }

    return Stack(children: children);
  }
}

final class _MenuAction {
  const _MenuAction(this.label, this.onTap);

  final String label;
  final VoidCallback onTap;
}

final class _VerticalSelectionHandle extends StatelessWidget {
  const _VerticalSelectionHandle({
    super.key,
    required this.color,
    required this.isStart,
  });

  final Color color;
  final bool isStart;

  @override
  Widget build(BuildContext context) {
    final dot = Container(
      width: 12,
      height: 12,
      decoration: BoxDecoration(
        color: color,
        shape: BoxShape.circle,
        border: Border.all(color: const Color(0xFFFFFFFF), width: 1.5),
      ),
    );
    final stem = Container(width: 2, height: 8, color: color);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: isStart ? <Widget>[dot, stem] : <Widget>[stem, dot],
    );
  }
}

/// Shared [LeafRenderObjectWidget] wrapping [RenderVerticalEditable].
final class MglVerticalEditableLeaf extends LeafRenderObjectWidget {
  const MglVerticalEditableLeaf({
    super.key,
    required this.value,
    required this.style,
    this.richTextSpan,
    this.textAlign = VerticalTextAlign.start,
    required this.lineHeightFactor,
    required this.cursorColor,
    required this.cursorThickness,
    required this.showCursor,
    required this.selectionColor,
    required this.composingUnderlineColor,
    required this.readOnly,
    this.isFocused = false,
    this.onSemanticsSetSelection,
    this.onSemanticsSetText,
  });

  final TextEditingValue value;
  final TextStyle style;
  final TextSpan? richTextSpan;
  final VerticalTextAlign textAlign;
  final double lineHeightFactor;
  final Color cursorColor;
  final double cursorThickness;
  final bool showCursor;
  final Color selectionColor;
  final Color composingUnderlineColor;
  final bool readOnly;
  final bool isFocused;
  final ValueChanged<TextSelection>? onSemanticsSetSelection;
  final ValueChanged<String>? onSemanticsSetText;

  @override
  RenderVerticalEditable createRenderObject(BuildContext context) {
    return RenderVerticalEditable(
      value: value,
      style: style,
      richTextSpan: richTextSpan,
      textAlign: textAlign,
      lineHeightFactor: lineHeightFactor,
      cursorColor: cursorColor,
      cursorThickness: cursorThickness,
      showCursor: showCursor,
      selectionColor: selectionColor,
      composingUnderlineColor: composingUnderlineColor,
      readOnly: readOnly,
      isFocused: isFocused,
      onSemanticsSetSelection: onSemanticsSetSelection,
      onSemanticsSetText: onSemanticsSetText,
    );
  }

  @override
  void updateRenderObject(
    BuildContext context,
    RenderVerticalEditable renderObject,
  ) {
    renderObject
      ..value = value
      ..style = style
      ..richTextSpan = richTextSpan
      ..textAlign = textAlign
      ..lineHeightFactor = lineHeightFactor
      ..cursorColor = cursorColor
      ..cursorThickness = cursorThickness
      ..showCursor = showCursor
      ..selectionColor = selectionColor
      ..composingUnderlineColor = composingUnderlineColor
      ..readOnly = readOnly
      ..isFocused = isFocused
      ..onSemanticsSetSelection = onSemanticsSetSelection
      ..onSemanticsSetText = onSemanticsSetText;
  }
}
