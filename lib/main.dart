import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'models/notebook_models.dart';
import 'perf/inkwell_perf_monitor.dart';
import 'persistence/notebook_repository.dart';
import 'screens/library_home_screen.dart';
import 'services/handwriting_ocr_service.dart';
import 'theme/inkwell_theme.dart';
import 'widgets/perf_overlay.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  InkwellPerfMonitor.instance.startFrameTracking();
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
    HardwareKeyboard.instance.addHandler(_onGlobalKey);
    _initApp();
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onGlobalKey);
    super.dispose();
  }

  bool _onGlobalKey(KeyEvent event) {
    if (event is KeyDownEvent &&
        HardwareKeyboard.instance.isControlPressed &&
        HardwareKeyboard.instance.isShiftPressed &&
        event.logicalKey == LogicalKeyboardKey.keyP) {
      InkwellPerfMonitor.instance.toggleOverlay();
      return true;
    }
    return false;
  }

  Future<void> _initApp() async {
    final sw = Stopwatch()..start();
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
    sw.stop();
    InkwellPerfMonitor.instance
        .recordMeasure('cold_start', sw.elapsedMicroseconds / 1000.0);
    if (!mounted) return;
    setState(() {
      _settings = settings;
      _ready = true;
    });
    // Defer ML Kit Digital Ink model check/warmup until after the first UI frame
    // so cold-start rendering is never delayed by 700+ MDD file group registrations.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      Future<void>.delayed(const Duration(milliseconds: 600), () async {
        final ok = await HandwritingOcrService.instance.ensureDigitalInkModel();
        if (ok) {
          await HandwritingOcrService.instance.warmupDigitalInk();
        }
      });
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
      builder: (context, child) {
        return Stack(
          children: [
            if (child != null) child,
            const InkwellPerfOverlay(),
          ],
        );
      },
      home: _ready
          ? LibraryHomeScreen(
              settings: _settings,
              onSettingsChanged: (next) async {
                setState(() => _settings = next);
                await _repo.saveSettings(next);
              },
            )
          : const Scaffold(
              body: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.edit_note_rounded,
                      size: 40,
                      color: Color(0xFF3D5AFE),
                    ),
                    SizedBox(height: 12),
                    Text(
                      'Inkwell',
                      style: TextStyle(
                        fontFamily: 'PlayfairDisplay',
                        fontSize: 22,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    SizedBox(height: 16),
                    SizedBox(
                      width: 24,
                      height: 24,
                      child: CircularProgressIndicator(strokeWidth: 2.5),
                    ),
                  ],
                ),
              ),
            ),
    );
  }
}
