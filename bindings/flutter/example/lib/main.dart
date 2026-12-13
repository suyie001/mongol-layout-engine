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
  late final FocusNode _editorFocusNode;
  bool _isEditorFocused = false;
  late final String _longDocument;
  double _logoSize = 60;

  @override
  void initState() {
    super.initState();
    _editorController = MglTextEditingController(
      text: 'ᠮᠣᠩᠭᠣᠯ\u{202F}ᠤᠨ ᠪᠢᠴᠢᠭ 传统编辑 Flutter 🎯\nᠬᠦᠮᠦᠨ ᠪᠦᠷ ᠲᠥᠷᠥᠵᠦ',
    );
    _editorFocusNode = FocusNode()..addListener(_handleEditorFocusChange);
    _longDocument = _buildLongDocument();
    _initFonts();
  }

  void _handleEditorFocusChange() {
    final focused = _editorFocusNode.hasFocus;
    if (focused != _isEditorFocused && mounted) {
      setState(() => _isEditorFocused = focused);
    }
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
    _editorFocusNode.removeListener(_handleEditorFocusChange);
    _editorFocusNode.dispose();
    _editorController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final hideChrome = _isEditorFocused;
    return MaterialApp(
      scrollBehavior: const _MglScrollBehavior(),
      theme: ThemeData(useMaterial3: true, colorSchemeSeed: Colors.indigo),
      home: DefaultTabController(
        length: 5,
        child: Scaffold(
          appBar: hideChrome
              ? null
              : AppBar(
                  title: const Text('mongol_layout_engine Showcase'),
                  bottom: const TabBar(
                    isScrollable: true,
                    tabs: [
                      Tab(text: '混排与多字体'),
                      Tab(text: '千字长文横滑'),
                      Tab(text: '可选文本'),
                      Tab(text: '竖排编辑器'),
                      Tab(text: '电子书分页'),
                    ],
                  ),
                ),
          body: SafeArea(
            top: hideChrome,
            bottom: false,
            child: Padding(
              padding: EdgeInsets.all(hideChrome ? 8 : 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (!hideChrome) ...[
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
                  ],
                  if (_error != null)
                    Text(
                      'Font error: $_error',
                      style: const TextStyle(color: Colors.red),
                    )
                  else if (!_fontsReady && _mode != WritingMode.horizontalTb)
                    const Center(child: CircularProgressIndicator())
                  else
                    Expanded(
                      key: const ValueKey<String>('main_tab_view'),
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
                                      child: FlutterLogo(size: _logoSize),
                                    ),
                                  ),
                                  const TextSpan(
                                    text: ' ᠨᠢᠭᠡ ᠬᠣᠶᠠᠷ ᠭᠤᠷᠪᠠ ᠳᠦᠷᠪᠡ ᠲᠠᠪᠤ ᠵᠢᠷᠭᠤᠭ\u{180E}ᠠ ᠳᠣᠯᠣᠭ\u{180E}ᠠ 𠮷 𰻞 👨‍👩‍👧‍👦',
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
                        Container(
                          padding: hideChrome
                              ? EdgeInsets.zero
                              : const EdgeInsets.all(16),
                          decoration: hideChrome
                              ? null
                              : BoxDecoration(
                                  color: Colors.grey.shade50,
                                  border: Border.all(
                                    color: Colors.grey.shade300,
                                  ),
                                  borderRadius: BorderRadius.circular(12),
                                ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              if (!hideChrome) ...[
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
                              ],
                              Expanded(
                                key: const ValueKey<String>('editor_field_slot'),
                                child: Stack(
                                  children: [
                                    Positioned.fill(
                                      child: MglTextField(
                                        key: const ValueKey<String>(
                                          'mgl_example_text_field',
                                        ),
                                        controller: _editorController,
                                        focusNode: _editorFocusNode,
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
                                    if (hideChrome)
                                      Positioned(
                                        top: 8,
                                        right: 8,
                                        child: FilledButton.tonalIcon(
                                          onPressed: _editorFocusNode.unfocus,
                                          icon: const Icon(
                                            Icons.keyboard_hide,
                                            size: 16,
                                          ),
                                          label: const Text('完成'),
                                          style: FilledButton.styleFrom(
                                            visualDensity:
                                                VisualDensity.compact,
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 10,
                                              vertical: 6,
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
                        // Tab 5: 10,000+ char E-book Paginator Demo
                        _ShowcaseCard(
                          child: _EbookPaginationDemo(
                            fontFamily: _activeFamily,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (!hideChrome)
                    Slider(
                      value: _logoSize,
                      min: 20,
                      max: 200,
                      onChanged: (value) {
                        setState(() {
                          _logoSize = value.clamp(20, 200);
                        });
                      },
                    ),
                ],
              ),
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

class _EbookPaginationDemo extends StatefulWidget {
  const _EbookPaginationDemo({required this.fontFamily});

  final String fontFamily;

  @override
  State<_EbookPaginationDemo> createState() => _EbookPaginationDemoState();
}

class _EbookPaginationDemoState extends State<_EbookPaginationDemo> {
  static final String _chapterText = _buildChapter();

  static String _buildChapter() {
    const para =
        'ᠮᠣᠩᠭᠣᠯ\u{202F}ᠤᠨ ᠪᠢᠴᠢᠭ ᠲᠡᠦᠬᠡ ᠰᠣᠶᠣᠯ\u{202F}ᠤᠨ ᠦᠨᠡᠲᠦ ᠥᠪ ᠮᠥᠨ᠃ '
        '传统蒙古文电子书流式分页演示，支持标点避头尾与列内两端对齐。 '
        'ᠬᠦᠮᠦᠨ ᠪᠦᠷ ᠲᠥᠷᠥᠵᠦ ᠮᠡᠨᠳᠡᠯᠡᠬᠦ ᠡᠷᠬᠡ ᠴᠢᠯᠥᠭᠡ ᠲᠡᠢ᠂ '
        'Flutter 2026 Reading Engine.\n';
    return List<String>.filled(90, para).join();
  }

  final PageController _pageController = PageController();
  double _fontSize = 20.0;
  double _columnSpacing = 6.0;
  int _currentPage = 0;

  Size _lastViewport = Size.zero;
  double _lastFontSize = -1;
  double _lastColSpacing = -1;
  String _lastFamily = '';
  List<MglPageSlice> _pages = const <MglPageSlice>[];
  double _paginateMs = 0.0;

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  void _ensurePaginated(Size viewport) {
    if (viewport.width < 40 || viewport.height < 40) return;
    if ((_lastViewport.width - viewport.width).abs() < 1 &&
        (_lastViewport.height - viewport.height).abs() < 1 &&
        _lastFontSize == _fontSize &&
        _lastColSpacing == _columnSpacing &&
        _lastFamily == widget.fontFamily) {
      return;
    }

    final sw = Stopwatch()..start();
    final slices = MglPaginator.paginate(
      text: _chapterText,
      style: TextStyle(
        fontFamily: widget.fontFamily,
        fontSize: _fontSize,
        color: Colors.black87,
      ),
      pageWidth: viewport.width,
      pageHeight: viewport.height,
      columnSpacing: _columnSpacing,
      paragraphSpacing: 10.0,
    );
    sw.stop();

    _lastViewport = viewport;
    _lastFontSize = _fontSize;
    _lastColSpacing = _columnSpacing;
    _lastFamily = widget.fontFamily;
    _pages = slices;
    _paginateMs = sw.elapsedMicroseconds / 1000.0;
    if (_currentPage >= _pages.length && _pages.isNotEmpty) {
      _currentPage = _pages.length - 1;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              '字数: ${_chapterText.length} | 页数: ${_pages.length} | 分页耗时: ${_paginateMs.toStringAsFixed(2)} ms',
              style: TextStyle(fontSize: 12, color: Colors.grey.shade800),
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('字号', style: TextStyle(fontSize: 12)),
                SizedBox(
                  width: 110,
                  child: Slider(
                    value: _fontSize,
                    min: 14,
                    max: 28,
                    divisions: 7,
                    onChanged: (v) => setState(() => _fontSize = v),
                  ),
                ),
              ],
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('列距', style: TextStyle(fontSize: 12)),
                SizedBox(
                  width: 100,
                  child: Slider(
                    value: _columnSpacing,
                    min: 0,
                    max: 16,
                    divisions: 8,
                    onChanged: (v) => setState(() => _columnSpacing = v),
                  ),
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 8),
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final pageSize = Size(
                constraints.maxWidth,
                constraints.maxHeight,
              );
              _ensurePaginated(pageSize);
              if (_pages.isEmpty) {
                return const SizedBox.shrink();
              }
              return PageView.builder(
                controller: _pageController,
                itemCount: _pages.length,
                onPageChanged: (index) => setState(() => _currentPage = index),
                itemBuilder: (context, index) {
                  final slice = _pages[index];
                  final pageText = _chapterText.substring(
                    slice.utf16Start,
                    slice.utf16End,
                  );
                  return _MongolReaderPage(
                    text: pageText,
                    style: TextStyle(
                      fontFamily: widget.fontFamily,
                      fontSize: _fontSize,
                      color: Colors.black87,
                    ),
                    columnSpacing: _columnSpacing,
                    paragraphSpacing: 10.0,
                    viewport: pageSize,
                  );
                },
              );
            },
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Text(
              '第 ${_pages.isEmpty ? 0 : _currentPage + 1} / ${_pages.length} 页',
              style: const TextStyle(fontSize: 12),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Slider(
                value: _pages.length <= 1
                    ? 0
                    : _currentPage.clamp(0, _pages.length - 1).toDouble(),
                min: 0,
                max: _pages.length <= 1 ? 1 : (_pages.length - 1).toDouble(),
                onChanged: _pages.length <= 1
                    ? null
                    : (v) {
                        final target = v.round();
                        setState(() => _currentPage = target);
                        _pageController.jumpToPage(target);
                      },
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _MongolReaderPage extends StatefulWidget {
  const _MongolReaderPage({
    required this.text,
    required this.style,
    required this.columnSpacing,
    required this.paragraphSpacing,
    required this.viewport,
  });

  final String text;
  final TextStyle style;
  final double columnSpacing;
  final double paragraphSpacing;
  final Size viewport;

  @override
  State<_MongolReaderPage> createState() => _MongolReaderPageState();
}

class _MongolReaderPageState extends State<_MongolReaderPage> {
  MglTextPainter? _painter;

  @override
  void initState() {
    super.initState();
    _rebuildPainter();
  }

  @override
  void didUpdateWidget(covariant _MongolReaderPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text != widget.text ||
        oldWidget.style != widget.style ||
        oldWidget.columnSpacing != widget.columnSpacing ||
        oldWidget.paragraphSpacing != widget.paragraphSpacing ||
        oldWidget.viewport != widget.viewport) {
      _rebuildPainter();
    }
  }

  void _rebuildPainter() {
    _painter?.dispose();
    final p = MglTextPainter(
      text: TextSpan(text: widget.text, style: widget.style),
      defaultStyle: widget.style,
      textAlign: VerticalTextAlign.justify,
      columnSpacing: widget.columnSpacing,
      paragraphSpacing: widget.paragraphSpacing,
    );
    p.layout(maxHeight: widget.viewport.height, maxWidth: widget.viewport.width);
    _painter = p;
  }

  @override
  void dispose() {
    _painter?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final painter = _painter;
    if (painter == null) return const SizedBox.shrink();
    return CustomPaint(
      size: widget.viewport,
      painter: _MglPageCanvasPainter(painter),
    );
  }
}

class _MglPageCanvasPainter extends CustomPainter {
  const _MglPageCanvasPainter(this.textPainter);

  final MglTextPainter textPainter;

  @override
  void paint(Canvas canvas, Size size) {
    textPainter.paint(canvas, Offset.zero);
  }

  @override
  bool shouldRepaint(covariant _MglPageCanvasPainter oldDelegate) =>
      !identical(oldDelegate.textPainter, textPainter);
}
