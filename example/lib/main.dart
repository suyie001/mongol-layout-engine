import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/gestures.dart' show PointerScrollEvent;
import 'package:material_ui/material_ui.dart';
import 'package:mongol_layout_engine/mongol_layout_engine.dart';

void main() {
  runApp(const MglUiExampleApp());
}

class MglUiExampleApp extends StatefulWidget {
  const MglUiExampleApp({super.key});

  @override
  State<MglUiExampleApp> createState() => _MglUiExampleAppState();
}

class _MglUiExampleAppState extends State<MglUiExampleApp> {
  bool _fontsReady = false;
  WritingMode _mode = WritingMode.verticalLr;
  String _activeFamily = 'MongolRegular';
  String? _error;

  late final MglTextEditingController _editorController;
  late final String _longDocument;

  @override
  void initState() {
    super.initState();
    _editorController = MglTextEditingController(
      text: 'ᠮᠣᠩᠭᠣᠯ\u{202F}ᠤᠨ ᠪᠢᠴᠢᠭ 传统编辑 Flutter 🎯\nᠬᠦᠮᠦᠨ ᠪᠦᠷ ᠲᠥᠷᠥᠵᠦ',
    );
    _longDocument = _buildLongDocument();
    _initFonts();
  }

  static String _buildLongDocument() {
    const paragraph =
        'ᠮᠣᠩᠭᠣᠯ\u{202F}ᠤᠨ ᠪᠢᠴᠢᠭ\u{202F}ᠲᠦ 传统蒙古文 Flutter 2026 🎯 '
        'ᠬᠦᠮᠦᠨ ᠪᠦᠷ ᠲᠥᠷᠥᠵᠦ ᠮᠡᠨᠳᠡᠯᠡᠬᠦ ᠡᠷᠬᠡ ᠴᠢᠯᠥᠭᠡ ᠲᠡᠢ᠂ '
        'ᠨᠢᠭᠡ ᠬᠣᠶᠠᠷ ᠭᠤᠷᠪᠠ ᠳᠦᠷᠪᠡ ᠲᠠᠪᠤ ᠵᠢᠷᠭᠤᠭ\u{180E}ᠠ ᠳᠣᠯᠣᠭ\u{180E}ᠠ 𠮷 𰻞 👨‍👩‍👧‍👦';
    return List<String>.filled(16, paragraph).join('\n');
  }

  Future<void> _initFonts() async {
    try {
      await MglFontRegistry.registerAsset(
        family: 'MongolRegular',
        assetPath: 'assets/fonts/NotoSansMongolian-Regular.ttf',
        weight: FontWeight.w400,
        isDefault: true,
      );
      await MglFontRegistry.registerAsset(
        family: 'MongolTitle',
        assetPath: 'assets/fonts/NotoSansMongolian-Regular.ttf',
        weight: FontWeight.w700,
      );
      if (mounted) {
        setState(() {
          _fontsReady = true;
          _error = null;
        });
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = error.toString();
        });
      }
    }
  }

  @override
  void dispose() {
    _editorController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      scrollBehavior: const _MglScrollBehavior(),
      theme: ThemeData(useMaterial3: true, colorSchemeSeed: Colors.indigo),
      home: DefaultTabController(
        length: 4,
        child: Scaffold(
          appBar: AppBar(
            title: const Text('mongol_layout_engine Showcase'),
            bottom: const TabBar(
              isScrollable: true,
              tabs: [
                Tab(text: '混排与多字体'),
                Tab(text: '千字长文横滑'),
                Tab(text: '可选文本'),
                Tab(text: '竖排编辑器'),
              ],
            ),
          ),
          body: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    SegmentedButton<WritingMode>(
                      segments: const [
                        ButtonSegment(
                          value: WritingMode.verticalLr,
                          label: Text('TB-LR Vertical'),
                        ),
                        ButtonSegment(
                          value: WritingMode.horizontalTb,
                          label: Text('Horizontal'),
                        ),
                        ButtonSegment(
                          value: WritingMode.auto,
                          label: Text('Auto'),
                        ),
                      ],
                      selected: <WritingMode>{_mode},
                      onSelectionChanged: (selection) {
                        setState(() => _mode = selection.first);
                      },
                    ),
                    ActionChip(
                      label: Text('Font: $_activeFamily'),
                      onPressed: () {
                        setState(() {
                          _activeFamily = _activeFamily == 'MongolRegular'
                              ? 'MongolTitle'
                              : 'MongolRegular';
                        });
                      },
                    ),
                    Text('FFI loaded: ${MglNativeLoader.isLoaded}'),
                  ],
                ),
                const SizedBox(height: 16),
                if (_error != null)
                  Text(
                    'Font error: $_error',
                    style: const TextStyle(color: Colors.red),
                  )
                else if (!_fontsReady && _mode != WritingMode.horizontalTb)
                  const Center(child: CircularProgressIndicator())
                else
                  Expanded(
                    child: TabBarView(
                      physics: const NeverScrollableScrollPhysics(),
                      children: [
                        // Tab 1: Dual-engine, multi-font, mixed fallback & WidgetSpan
                        _ShowcaseCard(
                          child: _HorizontalReaderView(
                            child: MglText.rich(
                              TextSpan(
                                children: [
                                  TextSpan(
                                    text: 'ᠮᠣᠩᠭᠣᠯ\u{202F}ᠤᠨ ᠪᠢᠴᠢᠭ ',
                                    style: TextStyle(
                                      fontFamily: _activeFamily,
                                      fontSize: 24,
                                      fontWeight: _activeFamily == 'MongolTitle'
                                          ? FontWeight.w700
                                          : FontWeight.w400,
                                      color: Colors.indigo.shade900,
                                    ),
                                  ),
                                  const TextSpan(
                                    text: '传统蒙古文 Flutter 2026 🎯 ',
                                    style: TextStyle(
                                      fontSize: 20,
                                      color: Colors.black87,
                                    ),
                                  ),
                                  WidgetSpan(
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 6,
                                        vertical: 4,
                                      ),
                                      decoration: BoxDecoration(
                                        color: Colors.indigo.shade100,
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: const Text(
                                        'M4',
                                        style: TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                    ),
                                  ),
                                  const TextSpan(
                                    text:
                                        ' ᠨᠢᠭᠡ ᠬᠣᠶᠠᠷ ᠭᠤᠷᠪᠠ ᠳᠦᠷᠪᠡ ᠲᠠᠪᠤ ᠵᠢᠷᠭᠤᠭ\u{180E}ᠠ ᠳᠣᠯᠣᠭ\u{180E}ᠠ 𠮷 𰻞 👨‍👩‍👧‍👦',
                                    style: TextStyle(fontSize: 22),
                                  ),
                                ],
                              ),
                              writingMode: _mode,
                            ),
                          ),
                        ),
                        // Tab 2: 1,500+ char horizontal reader
                        _ShowcaseCard(
                          child: _HorizontalReaderView(
                            child: MglText(
                              _longDocument,
                              writingMode: _mode,
                              style: TextStyle(
                                fontFamily: _activeFamily,
                                fontSize: 20,
                                color: Colors.black87,
                              ),
                            ),
                          ),
                        ),
                        // Tab 3: MglSelectableText
                        _ShowcaseCard(
                          child: MglSelectableText(
                            'ᠮᠣᠩᠭᠣᠯ\u{202F}ᠤᠨ ᠪᠢᠴᠢᠭ\u{202F}ᠲᠦ\n'
                            '双击选词不拆开格后缀 · 支持跨列复制\n'
                            'Traditional Mongolian Selection 🎯',
                            writingMode: _mode,
                            style: TextStyle(
                              fontFamily: _activeFamily,
                              fontSize: 22,
                              color: Colors.black87,
                            ),
                          ),
                        ),
                        // Tab 4: MglTextField editable form
                        _ShowcaseCard(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              ValueListenableBuilder<TextEditingValue>(
                                valueListenable: _editorController,
                                builder: (_, value, _) => Text(
                                  '字符数: ${value.text.characters.length} | '
                                  '选区: ${value.selection.start}..${value.selection.end}',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: Colors.grey.shade700,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 8),
                              Expanded(
                                child: MglTextField(
                                  controller: _editorController,
                                  writingMode: _mode,
                                  hintText: 'ᠮᠣᠩᠭᠣᠯ ᠪᠢᠴᠢᠭ...',
                                  style: TextStyle(
                                    fontFamily: _activeFamily,
                                    fontSize: 22,
                                    color: Colors.black87,
                                  ),
                                  decoration: BoxDecoration(
                                    color: Colors.white,
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(
                                      color: Colors.indigo.shade200,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _MglScrollBehavior extends MaterialScrollBehavior {
  const _MglScrollBehavior();

  @override
  Set<PointerDeviceKind> get dragDevices => const <PointerDeviceKind>{
    PointerDeviceKind.touch,
    PointerDeviceKind.mouse,
    PointerDeviceKind.trackpad,
    PointerDeviceKind.stylus,
    PointerDeviceKind.unknown,
  };
}

class _HorizontalReaderView extends StatefulWidget {
  const _HorizontalReaderView({required this.child});

  final Widget child;

  @override
  State<_HorizontalReaderView> createState() => _HorizontalReaderViewState();
}

class _HorizontalReaderViewState extends State<_HorizontalReaderView> {
  final ScrollController _controller = ScrollController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerSignal: (event) {
        if (event is PointerScrollEvent && _controller.hasClients) {
          final delta = event.scrollDelta.dx != 0
              ? event.scrollDelta.dx
              : event.scrollDelta.dy;
          if (delta != 0) {
            final target = (_controller.offset + delta).clamp(
              0.0,
              _controller.position.maxScrollExtent,
            );
            _controller.jumpTo(target);
          }
        }
      },
      child: Scrollbar(
        controller: _controller,
        thumbVisibility: true,
        child: SingleChildScrollView(
          controller: _controller,
          scrollDirection: Axis.horizontal,
          child: widget.child,
        ),
      ),
    );
  }
}

class _ShowcaseCard extends StatelessWidget {
  const _ShowcaseCard({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.grey.shade50,
        border: Border.all(color: Colors.grey.shade300),
        borderRadius: BorderRadius.circular(12),
      ),
      child: child,
    );
  }
}
