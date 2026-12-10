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
  String? _version;
  int? _fontId;
  int? _glyphCount;
  int? _fontCount;
  String? _error;

  Future<void> _loadEngineAndFont() async {
    try {
      final version = mglVersion();
      final fontId = await MglFontRegistry.registerAsset(
        family: 'NotoSansMongolian',
        assetPath: 'assets/fonts/NotoSansMongolian-Regular.ttf',
        isDefault: true,
      );
      setState(() {
        _version = version;
        _fontId = fontId;
        _glyphCount = MglFontRegistry.glyphCount(fontId);
        _fontCount = MglFontRegistry.fontCount;
        _error = null;
      });
    } catch (error) {
      setState(() {
        _error = error.toString();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final loaded = MglNativeLoader.isLoaded;
    return MaterialApp(
      home: Scaffold(
        appBar: AppBar(title: const Text('mongol_layout_engine M0 Diagnostic')),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Rust FFI loaded: $loaded',
                  style: const TextStyle(fontSize: 18),
                ),
                const SizedBox(height: 12),
                if (_version != null) Text('mgl_version: $_version'),
                if (_fontId != null)
                  Text(
                    'Registered NotoSansMongolian: fontId=$_fontId, '
                    'glyphCount=$_glyphCount, fontCount=$_fontCount',
                  ),
                if (_error != null)
                  Text(
                    'Error: $_error',
                    style: const TextStyle(color: Colors.red),
                  ),
                const SizedBox(height: 20),
                ElevatedButton(
                  onPressed: _loadEngineAndFont,
                  child: const Text('Load Rust FFI & Register Font'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
