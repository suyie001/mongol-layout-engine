import 'package:flutter/widgets.dart';

import 'writing_mode.dart';

class _MglUndoEntry {
  const _MglUndoEntry({
    required this.value,
    this.extraState,
  });

  final TextEditingValue value;
  final Object? extraState;
}

/// Unified controller for [MglTextField] that preserves text, selection,
/// composing state, and an Undo/Redo history stack seamlessly across
/// [WritingMode.horizontalTb] and [WritingMode.verticalLr] transitions.
class MglTextEditingController extends TextEditingController {
  MglTextEditingController({super.text, this.maxUndoHistory = 100})
      : _lastRecordedText = text ?? '';

  MglTextEditingController.fromValue(
    super.value, {
    this.maxUndoHistory = 100,
  }) : _lastRecordedText = value?.text ?? '',
       super.fromValue();

  final int maxUndoHistory;

  final List<_MglUndoEntry> _undoStack = <_MglUndoEntry>[];
  final List<_MglUndoEntry> _redoStack = <_MglUndoEntry>[];
  String _lastRecordedText;
  DateTime? _lastEditTime;
  bool _isApplyingHistory = false;

  /// Resolves [mode] against the current [text] without loading Rust FFI.
  WritingMode resolveMode(WritingMode mode) => resolveWritingMode(text, mode);

  /// Whether at least one Undo step is available.
  bool get canUndo => _undoStack.isNotEmpty;

  /// Whether at least one Redo step is available.
  bool get canRedo => _redoStack.isNotEmpty;

  /// Subclasses (e.g. rich text controllers) may override to attach extra
  /// immutable state (such as style spans) to each Undo/Redo snapshot.
  @protected
  Object? captureExtraUndoState() => null;

  /// Subclasses override to restore state returned by [captureExtraUndoState].
  @protected
  void restoreExtraUndoState(Object? state) {}

  /// Explicitly pushes the current state onto the Undo stack before a
  /// programmatic edit (such as applying formatting or inserting a block).
  void recordUndoSnapshot({bool force = true}) {
    if (_isApplyingHistory) return;
    final current = _MglUndoEntry(
      value: value.copyWith(composing: TextRange.empty),
      extraState: captureExtraUndoState(),
    );
    if (!force && _undoStack.isNotEmpty && _undoStack.last.value.text == current.value.text) {
      return;
    }
    _pushUndo(current);
    _redoStack.clear();
    _lastEditTime = DateTime.now();
  }

  /// Forces the next text edit to start a new Undo step instead of coalescing.
  void breakUndoCoalescing() {
    _lastEditTime = null;
  }

  /// Clears both Undo and Redo history (e.g. when loading a different document).
  void clearHistory() {
    _undoStack.clear();
    _redoStack.clear();
    _lastRecordedText = text;
    _lastEditTime = null;
  }

  void _pushUndo(_MglUndoEntry entry) {
    _undoStack.add(entry);
    if (_undoStack.length > maxUndoHistory) {
      _undoStack.removeAt(0);
    }
  }

  bool _shouldCoalesceEdit(String oldText, String newText, DateTime now) {
    if (_undoStack.isEmpty || _lastEditTime == null) return false;
    if (now.difference(_lastEditTime!) > const Duration(milliseconds: 650)) {
      return false;
    }
    final delta = (newText.length - oldText.length).abs();
    if (delta != 1) return false;
    // Always create a crisp undo boundary on newlines or whitespace.
    if (newText.length > oldText.length) {
      final inserted = _singleInsertedChar(oldText, newText);
      if (inserted == '\n' || inserted == ' ' || inserted == '\t') return false;
    }
    return true;
  }

  String? _singleInsertedChar(String oldText, String newText) {
    var i = 0;
    while (i < oldText.length && oldText.codeUnitAt(i) == newText.codeUnitAt(i)) {
      i++;
    }
    if (i < newText.length) return newText[i];
    return null;
  }

  @override
  set value(TextEditingValue newValue) {
    final oldValue = value;
    if (!_isApplyingHistory &&
        newValue.text != oldValue.text &&
        !newValue.composing.isValid) {
      final now = DateTime.now();
      if (!_shouldCoalesceEdit(oldValue.text, newValue.text, now)) {
        _pushUndo(
          _MglUndoEntry(
            value: oldValue.copyWith(composing: TextRange.empty),
            extraState: captureExtraUndoState(),
          ),
        );
      }
      _redoStack.clear();
      _lastEditTime = now;
    }
    _lastRecordedText = newValue.text;
    super.value = newValue;
  }

  /// Reverts to the previous state in the Undo stack. Returns `true` if undone.
  bool undo() {
    if (_undoStack.isEmpty) return false;
    final prev = _undoStack.removeLast();
    _redoStack.add(
      _MglUndoEntry(
        value: value.copyWith(composing: TextRange.empty),
        extraState: captureExtraUndoState(),
      ),
    );
    _isApplyingHistory = true;
    try {
      restoreExtraUndoState(prev.extraState);
      super.value = prev.value;
      _lastRecordedText = prev.value.text;
      _lastEditTime = null;
    } finally {
      _isApplyingHistory = false;
    }
    return true;
  }

  /// Re-applies the next state from the Redo stack. Returns `true` if redone.
  bool redo() {
    if (_redoStack.isEmpty) return false;
    final next = _redoStack.removeLast();
    _pushUndo(
      _MglUndoEntry(
        value: value.copyWith(composing: TextRange.empty),
        extraState: captureExtraUndoState(),
      ),
    );
    _isApplyingHistory = true;
    try {
      restoreExtraUndoState(next.extraState);
      super.value = next.value;
      _lastRecordedText = next.value.text;
      _lastEditTime = null;
    } finally {
      _isApplyingHistory = false;
    }
    return true;
  }

  /// Internal helper used by subclasses when replacing the active document without pushing undo.
  @protected
  void resetValueWithoutUndo(TextEditingValue newValue) {
    _isApplyingHistory = true;
    try {
      _undoStack.clear();
      _redoStack.clear();
      _lastRecordedText = newValue.text;
      _lastEditTime = null;
      super.value = newValue;
    } finally {
      _isApplyingHistory = false;
    }
  }

  // Keep lint happy if _lastRecordedText is inspected for debugging.
  String get lastRecordedText => _lastRecordedText;
}
