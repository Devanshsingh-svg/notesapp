import 'package:flutter/material.dart';

import 'models/notebook_models.dart';
import 'persistence/notebook_repository.dart';
import 'screens/library_home_screen.dart';
import 'services/handwriting_ocr_service.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const CustomNoteApp());
}

class CustomNoteApp extends StatefulWidget {
  const CustomNoteApp({super.key});

  @override
  State<CustomNoteApp> createState() => _CustomNoteAppState();
}

class _CustomNoteAppState extends State<CustomNoteApp> {
  final NotebookRepository _repo = NotebookRepository.instance;
  AppSettings _settings = AppSettings();
  bool _ready = false;

  @override
  void initState() {
    super.initState();
    _initApp();
  }

  Future<void> _initApp() async {
    final settings = await _repo.loadSettings();
    final existing = await _repo.listNotebooks(includeTrashed: true);
    if (existing.isEmpty) {
      await _repo.saveNotebook(
        Notebook(
          id: 'nb_${DateTime.now().millisecondsSinceEpoch}',
          title: 'Lecture & Study Notes',
          creationDate: DateTime.now(),
          modificationDate: DateTime.now(),
          pages: [
            NotePage(
              id: 'page_${DateTime.now().microsecondsSinceEpoch}',
              pageIndex: 0,
              paperConfig: const PaperConfig(
                style: PaperStyle.grid,
                spacing: 28.0,
                backgroundColorHex: '#FFFDF9',
              ),
              strokes: [],
            ),
          ],
        ),
      );
    }
    HandwritingOcrService.instance.ensureDigitalInkModel();
    if (!mounted) return;
    setState(() {
      _settings = settings;
      _ready = true;
    });
  }

  Color _colorFromHex(String hex) {
    final clean = hex.replaceAll('#', '').trim();
    return Color(int.parse('FF$clean', radix: 16));
  }

  @override
  Widget build(BuildContext context) {
    final seed = _colorFromHex(_settings.accentColorHex);
    return MaterialApp(
      title: 'CollaNote Studio (.cnote)',
      debugShowCheckedModeBanner: false,
      themeMode: _settings.darkMode ? ThemeMode.dark : ThemeMode.light,
      theme: ThemeData(
        colorSchemeSeed: seed,
        brightness: Brightness.light,
        useMaterial3: true,
        fontFamily: 'Inter',
      ),
      darkTheme: ThemeData(
        colorSchemeSeed: seed,
        brightness: Brightness.dark,
        useMaterial3: true,
        fontFamily: 'Inter',
      ),
      home: _ready
          ? LibraryHomeScreen(
              settings: _settings,
              onSettingsChanged: (next) async {
                setState(() => _settings = next);
                await _repo.saveSettings(next);
              },
            )
          : const Scaffold(
              body: Center(child: CircularProgressIndicator()),
            ),
    );
  }
}
