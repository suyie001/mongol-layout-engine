import 'package:flutter/widgets.dart';

import 'writing_mode.dart';

/// Unified controller for [MglTextField] that preserves text, selection, and
/// composing state seamlessly across [WritingMode.horizontalTb] and
/// [WritingMode.verticalLr] transitions.
class MglTextEditingController extends TextEditingController {
  MglTextEditingController({super.text});

  MglTextEditingController.fromValue(super.value) : super.fromValue();

  /// Resolves [mode] against the current [text] without loading Rust FFI.
  WritingMode resolveMode(WritingMode mode) => resolveWritingMode(text, mode);
}
