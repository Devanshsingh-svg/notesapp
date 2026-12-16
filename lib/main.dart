import 'package:flutter/material.dart';

import 'models/notebook_models.dart';
import 'persistence/notebook_repository.dart';
import 'screens/library_home_screen.dart';
import 'services/handwriting_ocr_service.dart';
import 'theme/inkwell_theme.dart';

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
          title: 'Quiet Study Journal',
          creationDate: DateTime.now(),
          modificationDate: DateTime.now(),
          coverColorHex: '#3D5AFE',
          coverPattern: 'gradient',
          pages: [
            NotePage(
              id: 'page_${DateTime.now().microsecondsSinceEpoch}',
              pageIndex: 0,
              paperConfig: const PaperConfig(
                style: PaperStyle.grid,
                spacing: 28.0,
                lineColorHex: '#D7CFC2',
                backgroundColorHex: '#FBF7EF',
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

  ThemeData _buildTheme(Brightness brightness) {
    final tokens = (brightness == Brightness.dark
            ? InkwellColors.dark
            : InkwellColors.light)
        .withAccent(colorFromHex(_settings.accentColorHex));
    final scheme = ColorScheme.fromSeed(
      seedColor: tokens.accent,
      brightness: brightness,
      primary: tokens.accent,
      surface: tokens.bgSurface,
      error: tokens.danger,
      outline: tokens.border,
    );
    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
      fontFamily: 'Inter',
      scaffoldBackgroundColor: tokens.bgApp,
      dividerColor: tokens.border,
      cardTheme: CardThemeData(
        color: tokens.bgSurface,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: tokens.border),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: tokens.bgSurface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: tokens.textPrimary,
        contentTextStyle: TextStyle(color: tokens.bgSurface),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Inkwell — Study & Handwriting Studio',
      debugShowCheckedModeBanner: false,
      themeMode: _settings.darkMode ? ThemeMode.dark : ThemeMode.light,
      theme: _buildTheme(Brightness.light),
      darkTheme: _buildTheme(Brightness.dark),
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
