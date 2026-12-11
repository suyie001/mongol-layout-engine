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

  @override
  void initState() {
    super.initState();
    _initFonts();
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
  Widget build(BuildContext context) {
    return MaterialApp(
      theme: ThemeData(useMaterial3: true, colorSchemeSeed: Colors.indigo),
      home: Scaffold(
        appBar: AppBar(
          title: const Text('mongol_layout_engine M2 Showcase'),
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
                Text('Font error: $_error', style: const TextStyle(color: Colors.red))
              else if (!_fontsReady && _mode != WritingMode.horizontalTb)
                const Center(child: CircularProgressIndicator())
              else
                Expanded(
                  child: Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: Colors.grey.shade50,
                      border: Border.all(color: Colors.grey.shade300),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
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
                              style: TextStyle(fontSize: 20, color: Colors.black87),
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
                                  'M2',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ),
                            ),
                            const TextSpan(
                              text:
                                  ' ᠨᠢᠭᠡ ᠬᠣᠶᠠᠷ ᠭᠤᠷᠪᠠ ᠳᠦᠷᠪᠡ ᠲᠠᠪᠤ ᠵᠢᠷᠭᠤᠭ᠎ᠠ ᠳᠣᠯᠣᠭ᠎ᠠ ᠨᠠᠢᠮᠠ ᠶᠢᠰᠦ ᠠᠷᠪᠠ 𠮷 𰻞 👨‍👩‍👧‍👦',
                              style: TextStyle(fontSize: 22),
                            ),
                          ],
                        ),
                        writingMode: _mode,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
