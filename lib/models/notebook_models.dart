import 'dart:math' as math;
import 'dart:ui';

enum PaperStyle {
  blank('Blank'),
  narrowLined('Narrow Lines'),
  lined('College Lined'),
  wideLined('Wide Lines'),
  grid('Grid (5mm)'),
  largeGrid('Large Grid'),
  dotted('Dot Grid'),
  isometricDots('Isometric Dots'),
  cornell('Cornell Notes'),
  meetingNotes('Meeting Notes'),
  todoChecklist('To-Do Checklist'),
  dailyPlanner('Daily Planner'),
  weeklyPlanner('Weekly Planner'),
  monthlyCalendar('Monthly Calendar'),
  musicStaff('Music Staff'),
  storyboard('Storyboard');

  final String label;
  const PaperStyle(this.label);
}

class PaperConfig {
  final PaperStyle style;
  final double spacing;
  final String lineColorHex;
  final String backgroundColorHex;

  const PaperConfig({
    this.style = PaperStyle.grid,
    this.spacing = 32.0,
    this.lineColorHex = '#D1D5DB',
    this.backgroundColorHex = '#FFFFFF',
  });

  PaperConfig copyWith({
    PaperStyle? style,
    double? spacing,
    String? lineColorHex,
    String? backgroundColorHex,
  }) {
    return PaperConfig(
      style: style ?? this.style,
      spacing: spacing ?? this.spacing,
      lineColorHex: lineColorHex ?? this.lineColorHex,
      backgroundColorHex: backgroundColorHex ?? this.backgroundColorHex,
    );
  }

  Map<String, dynamic> toJson() => {
        'style': style.name,
        'spacing': spacing,
        'lineColorHex': lineColorHex,
        'backgroundColorHex': backgroundColorHex,
      };

  factory PaperConfig.fromJson(Map<String, dynamic> json) => PaperConfig(
        style: PaperStyle.values.firstWhere(
          (e) => e.name == json['style'],
          orElse: () => PaperStyle.grid,
        ),
        spacing: (json['spacing'] as num?)?.toDouble() ?? 32.0,
        lineColorHex: json['lineColorHex'] as String? ?? '#D1D5DB',
        backgroundColorHex: json['backgroundColorHex'] as String? ?? '#FFFFFF',
      );
}

class StrokePoint {
  final double x;
  final double y;
  final double pressure;
  final double altitude;
  final double azimuth;
  final double timestamp;

  const StrokePoint({
    required this.x,
    required this.y,
    required this.pressure,
    this.altitude = math.pi / 2,
    this.azimuth = 0.0,
    required this.timestamp,
  });

  Offset get offset => Offset(x, y);

  Map<String, dynamic> toJson() => {
        'x': x,
        'y': y,
        'pressure': pressure,
        'altitude': altitude,
        'azimuth': azimuth,
        'timestamp': timestamp,
      };

  factory StrokePoint.fromJson(Map<String, dynamic> json) => StrokePoint(
        x: (json['x'] as num).toDouble(),
        y: (json['y'] as num).toDouble(),
        pressure: (json['pressure'] as num?)?.toDouble() ?? 1.0,
        altitude: (json['altitude'] as num?)?.toDouble() ?? (math.pi / 2),
        azimuth: (json['azimuth'] as num?)?.toDouble() ?? 0.0,
        timestamp: (json['timestamp'] as num?)?.toDouble() ?? 0.0,
      );
}

class Stroke {
  final String id;
  final List<StrokePoint> points;
  final String colorHex;
  final double lineWidth;
  final String toolType;
  final double timestamp;
  final int? audioOffsetMs;
  final String? audioRecordingId;
  final double opacity;
  final bool isFilled;
  late final Rect bounds;
  late final bool hasTiltShading;

  Stroke({
    required this.id,
    required this.points,
    required this.colorHex,
    required this.lineWidth,
    required this.toolType,
    required this.timestamp,
    this.audioOffsetMs,
    this.audioRecordingId,
    this.opacity = 1.0,
    this.isFilled = false,
  }) {
    bounds = _computeBounds();
    hasTiltShading =
        toolType != 'highlighter' && points.any((p) => p.altitude < 1.22);
  }

  Rect _computeBounds() {
    if (points.isEmpty) return Rect.zero;
    double minX = points.first.x;
    double minY = points.first.y;
    double maxX = points.first.x;
    double maxY = points.first.y;
    bool tilted = false;

    for (final p in points) {
      if (p.x < minX) minX = p.x;
      if (p.y < minY) minY = p.y;
      if (p.x > maxX) maxX = p.x;
      if (p.y > maxY) maxY = p.y;
      if (p.altitude < 1.22) tilted = true;
    }

    final maxExpansion = tilted ? 4.5 : 1.7;
    final padding = (lineWidth * 0.5 * maxExpansion) + 2.0;
    return Rect.fromLTRB(
      minX - padding,
      minY - padding,
      maxX + padding,
      maxY + padding,
    );
  }

  Stroke cloneWithNewId(String newId) => Stroke(
        id: newId,
        points: List<StrokePoint>.from(points),
        colorHex: colorHex,
        lineWidth: lineWidth,
        toolType: toolType,
        timestamp: timestamp,
        audioOffsetMs: audioOffsetMs,
        audioRecordingId: audioRecordingId,
        opacity: opacity,
        isFilled: isFilled,
      );

  Stroke translated(Offset delta, {String? newId}) => Stroke(
        id: newId ?? id,
        points: points
            .map((p) => StrokePoint(
                  x: p.x + delta.dx,
                  y: p.y + delta.dy,
                  pressure: p.pressure,
                  altitude: p.altitude,
                  azimuth: p.azimuth,
                  timestamp: p.timestamp,
                ))
            .toList(),
        colorHex: colorHex,
        lineWidth: lineWidth,
        toolType: toolType,
        timestamp: timestamp,
        audioOffsetMs: audioOffsetMs,
        audioRecordingId: audioRecordingId,
        opacity: opacity,
        isFilled: isFilled,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'points': points.map((p) => p.toJson()).toList(),
        'colorHex': colorHex,
        'lineWidth': lineWidth,
        'toolType': toolType,
        'timestamp': timestamp,
        if (audioOffsetMs != null) 'audioOffsetMs': audioOffsetMs,
        if (audioRecordingId != null) 'audioRecordingId': audioRecordingId,
        'opacity': opacity,
        'isFilled': isFilled,
      };

  factory Stroke.fromJson(Map<String, dynamic> json) => Stroke(
        id: json['id'] as String,
        points: (json['points'] as List<dynamic>)
            .map((e) => StrokePoint.fromJson(e as Map<String, dynamic>))
            .toList(),
        colorHex: json['colorHex'] as String? ?? '#000000',
        lineWidth: (json['lineWidth'] as num?)?.toDouble() ?? 3.0,
        toolType: json['toolType'] as String? ?? 'pen',
        timestamp: (json['timestamp'] as num?)?.toDouble() ?? 0.0,
        audioOffsetMs: (json['audioOffsetMs'] as num?)?.toInt(),
        audioRecordingId: json['audioRecordingId'] as String?,
        opacity: (json['opacity'] as num?)?.toDouble() ?? 1.0,
        isFilled: json['isFilled'] as bool? ?? false,
      );
}

class TextNoteBlock {
  final String id;
  String text;
  double x;
  double y;
  String fontFamily;
  double fontSize;
  String colorHex;
  String textAlign; // 'left', 'center', 'right'
  String listType; // 'none', 'bullet', 'checkbox'

  TextNoteBlock({
    required this.id,
    required this.text,
    required this.x,
    required this.y,
    this.fontFamily = 'Inter',
    this.fontSize = 20.0,
    this.colorHex = '#1F2328',
    this.textAlign = 'left',
    this.listType = 'none',
  });

  TextNoteBlock cloneWithNewId(String newId) => TextNoteBlock(
        id: newId,
        text: text,
        x: x,
        y: y,
        fontFamily: fontFamily,
        fontSize: fontSize,
        colorHex: colorHex,
        textAlign: textAlign,
        listType: listType,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'text': text,
        'x': x,
        'y': y,
        'fontFamily': fontFamily,
        'fontSize': fontSize,
        'colorHex': colorHex,
        'textAlign': textAlign,
        'listType': listType,
      };

  factory TextNoteBlock.fromJson(Map<String, dynamic> json) => TextNoteBlock(
        id: json['id'] as String,
        text: json['text'] as String? ?? '',
        x: (json['x'] as num?)?.toDouble() ?? 0.0,
        y: (json['y'] as num?)?.toDouble() ?? 0.0,
        fontFamily: json['fontFamily'] as String? ?? 'Inter',
        fontSize: (json['fontSize'] as num?)?.toDouble() ?? 20.0,
        colorHex: json['colorHex'] as String? ?? '#1F2328',
        textAlign: json['textAlign'] as String? ?? 'left',
        listType: json['listType'] as String? ?? 'none',
      );
}

class StickerItem {
  final String id;
  String content;
  double x;
  double y;
  double size;

  StickerItem({
    required this.id,
    required this.content,
    required this.x,
    required this.y,
    this.size = 44.0,
  });

  StickerItem cloneWithNewId(String newId) => StickerItem(
        id: newId,
        content: content,
        x: x,
        y: y,
        size: size,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'content': content,
        'x': x,
        'y': y,
        'size': size,
      };

  factory StickerItem.fromJson(Map<String, dynamic> json) => StickerItem(
        id: json['id'] as String,
        content: json['content'] as String? ?? '⭐',
        x: (json['x'] as num?)?.toDouble() ?? 0.0,
        y: (json['y'] as num?)?.toDouble() ?? 0.0,
        size: (json['size'] as num?)?.toDouble() ?? 44.0,
      );
}

class StickyNoteItem {
  final String id;
  String text;
  double x;
  double y;
  double width;
  double height;
  String colorHex;

  StickyNoteItem({
    required this.id,
    required this.text,
    required this.x,
    required this.y,
    this.width = 180.0,
    this.height = 150.0,
    this.colorHex = '#FEF08A',
  });

  StickyNoteItem cloneWithNewId(String newId) => StickyNoteItem(
        id: newId,
        text: text,
        x: x,
        y: y,
        width: width,
        height: height,
        colorHex: colorHex,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'text': text,
        'x': x,
        'y': y,
        'width': width,
        'height': height,
        'colorHex': colorHex,
      };

  factory StickyNoteItem.fromJson(Map<String, dynamic> json) => StickyNoteItem(
        id: json['id'] as String,
        text: json['text'] as String? ?? '',
        x: (json['x'] as num?)?.toDouble() ?? 0.0,
        y: (json['y'] as num?)?.toDouble() ?? 0.0,
        width: (json['width'] as num?)?.toDouble() ?? 180.0,
        height: (json['height'] as num?)?.toDouble() ?? 150.0,
        colorHex: json['colorHex'] as String? ?? '#FEF08A',
      );
}

class CanvasImageItem {
  final String id;
  String filePath;
  double x;
  double y;
  double width;
  double height;
  double rotationRad;
  double opacity;
  bool locked;

  CanvasImageItem({
    required this.id,
    required this.filePath,
    required this.x,
    required this.y,
    this.width = 240.0,
    this.height = 180.0,
    this.rotationRad = 0.0,
    this.opacity = 1.0,
    this.locked = false,
  });

  CanvasImageItem cloneWithNewId(String newId) => CanvasImageItem(
        id: newId,
        filePath: filePath,
        x: x,
        y: y,
        width: width,
        height: height,
        rotationRad: rotationRad,
        opacity: opacity,
        locked: locked,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'filePath': filePath,
        'x': x,
        'y': y,
        'width': width,
        'height': height,
        'rotationRad': rotationRad,
        'opacity': opacity,
        'locked': locked,
      };

  factory CanvasImageItem.fromJson(Map<String, dynamic> json) =>
      CanvasImageItem(
        id: json['id'] as String,
        filePath: json['filePath'] as String? ?? '',
        x: (json['x'] as num?)?.toDouble() ?? 0.0,
        y: (json['y'] as num?)?.toDouble() ?? 0.0,
        width: (json['width'] as num?)?.toDouble() ?? 240.0,
        height: (json['height'] as num?)?.toDouble() ?? 180.0,
        rotationRad: (json['rotationRad'] as num?)?.toDouble() ?? 0.0,
        opacity: (json['opacity'] as num?)?.toDouble() ?? 1.0,
        locked: json['locked'] as bool? ?? false,
      );
}

class AudioRecordingMeta {
  final String id;
  final String filePath;
  final int durationMs;
  final DateTime createdAt;

  AudioRecordingMeta({
    required this.id,
    required this.filePath,
    required this.durationMs,
    required this.createdAt,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'filePath': filePath,
        'durationMs': durationMs,
        'createdAt': createdAt.toIso8601String(),
      };

  factory AudioRecordingMeta.fromJson(Map<String, dynamic> json) =>
      AudioRecordingMeta(
        id: json['id'] as String,
        filePath: json['filePath'] as String? ?? '',
        durationMs: (json['durationMs'] as num?)?.toInt() ?? 0,
        createdAt: DateTime.tryParse(json['createdAt'] as String? ?? '') ??
            DateTime.now(),
      );
}

class FlashcardItem {
  final String id;
  String front;
  String back;
  int box;
  DateTime? lastReviewed;
  double easeFactor;
  int intervalDays;
  int repetitions;
  DateTime? nextReview;

  FlashcardItem({
    required this.id,
    required this.front,
    required this.back,
    this.box = 0,
    this.lastReviewed,
    this.easeFactor = 2.5,
    this.intervalDays = 0,
    this.repetitions = 0,
    this.nextReview,
  });

  bool get isDue => nextReview == null || !DateTime.now().isBefore(nextReview!);

  /// Applies SM-2 spaced-repetition update for rating:
  /// 0 = Again, 1 = Hard, 2 = Good, 3 = Easy.
  void applySm2Rating(int rating, {DateTime? now}) {
    final ts = now ?? DateTime.now();
    lastReviewed = ts;
    final q = switch (rating) {
      0 => 1,
      1 => 3,
      2 => 4,
      _ => 5,
    };

    if (q < 3) {
      repetitions = 0;
      intervalDays = 1;
      box = 0;
    } else {
      if (repetitions == 0) {
        intervalDays = rating == 3 ? 4 : 1;
      } else if (repetitions == 1) {
        intervalDays = rating == 3 ? 8 : 6;
      } else {
        final mult = rating == 1 ? 0.85 : (rating == 3 ? 1.3 : 1.0);
        intervalDays = (intervalDays * easeFactor * mult).round().clamp(1, 3650);
      }
      repetitions += 1;
      box = (repetitions).clamp(0, 5);
    }

    final nextEase = easeFactor + (0.1 - (5 - q) * (0.08 + (5 - q) * 0.02));
    easeFactor = nextEase.clamp(1.3, 3.0);
    nextReview = rating == 0
        ? ts.add(const Duration(minutes: 10))
        : ts.add(Duration(days: intervalDays));
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'front': front,
        'back': back,
        'box': box,
        if (lastReviewed != null)
          'lastReviewed': lastReviewed!.toIso8601String(),
        'easeFactor': easeFactor,
        'intervalDays': intervalDays,
        'repetitions': repetitions,
        if (nextReview != null) 'nextReview': nextReview!.toIso8601String(),
      };

  factory FlashcardItem.fromJson(Map<String, dynamic> json) => FlashcardItem(
        id: json['id'] as String,
        front: json['front'] as String? ?? '',
        back: json['back'] as String? ?? '',
        box: (json['box'] as num?)?.toInt() ?? 0,
        lastReviewed:
            DateTime.tryParse(json['lastReviewed'] as String? ?? ''),
        easeFactor: (json['easeFactor'] as num?)?.toDouble() ?? 2.5,
        intervalDays: (json['intervalDays'] as num?)?.toInt() ?? 0,
        repetitions: (json['repetitions'] as num?)?.toInt() ?? 0,
        nextReview: DateTime.tryParse(json['nextReview'] as String? ?? ''),
      );
}

class NoteFolder {
  final String id;
  String name;
  String colorHex;
  final DateTime createdAt;

  NoteFolder({
    required this.id,
    required this.name,
    this.colorHex = '#3D5AFE',
    required this.createdAt,
  });
}

class AppSettings {
  bool darkMode;
  String accentColorHex;
  String languageCode;
  PaperStyle quickNotePaperStyle;
  String quickNoteBgHex;
  bool pencilOnlyMode;
  bool doubleTapEraser;
  double stabilizerStrength;
  bool leftHanded;
  int palmRejectionLevel;
  bool horizontalPaging;
  bool writingSoundEnabled;
  double writingSoundVolume;
  List<String> favoritePenIds;
  List<String> recentColorHexes;
  int studyStreakDays;
  String? lastStudyDateIso;

  AppSettings({
    this.darkMode = false,
    this.accentColorHex = '#3D5AFE',
    this.languageCode = 'en',
    this.quickNotePaperStyle = PaperStyle.grid,
    this.quickNoteBgHex = '#FBF7EF',
    this.pencilOnlyMode = false,
    this.doubleTapEraser = true,
    this.stabilizerStrength = 0.35,
    this.leftHanded = false,
    this.palmRejectionLevel = 1,
    this.horizontalPaging = false,
    this.writingSoundEnabled = false,
    this.writingSoundVolume = 0.5,
    List<String>? favoritePenIds,
    List<String>? recentColorHexes,
    this.studyStreakDays = 0,
    this.lastStudyDateIso,
  })  : favoritePenIds = favoritePenIds ?? ['gel', 'fountain', 'pencil'],
        recentColorHexes = recentColorHexes ??
            ['#222222', '#3D5AFE', '#14A38B', '#F2674A'];
}

class NotePage {
  final String id;
  int pageIndex;
  PaperConfig paperConfig;
  List<Stroke> strokes;
  List<TextNoteBlock> textBlocks;
  List<StickerItem> stickers;
  List<StickyNoteItem> stickyNotes;
  List<CanvasImageItem> images;
  String? backgroundImagePath;
  String searchableText;

  NotePage({
    required this.id,
    required this.pageIndex,
    required this.paperConfig,
    required this.strokes,
    List<TextNoteBlock>? textBlocks,
    List<StickerItem>? stickers,
    List<StickyNoteItem>? stickyNotes,
    List<CanvasImageItem>? images,
    this.backgroundImagePath,
    this.searchableText = '',
  })  : textBlocks = textBlocks ?? [],
        stickers = stickers ?? [],
        stickyNotes = stickyNotes ?? [],
        images = images ?? [];

  Map<String, dynamic> toJson() => {
        'id': id,
        'pageIndex': pageIndex,
        'paperConfig': paperConfig.toJson(),
        'strokes': strokes.map((s) => s.toJson()).toList(),
        'textBlocks': textBlocks.map((b) => b.toJson()).toList(),
        'stickers': stickers.map((s) => s.toJson()).toList(),
        'stickyNotes': stickyNotes.map((n) => n.toJson()).toList(),
        'images': images.map((img) => img.toJson()).toList(),
        if (backgroundImagePath != null)
          'backgroundImagePath': backgroundImagePath,
        'searchableText': searchableText,
      };

  factory NotePage.fromJson(Map<String, dynamic> json) => NotePage(
        id: json['id'] as String,
        pageIndex: json['pageIndex'] as int? ?? 0,
        paperConfig: PaperConfig.fromJson(
          json['paperConfig'] as Map<String, dynamic>? ?? {},
        ),
        strokes: (json['strokes'] as List<dynamic>? ?? [])
            .map((e) => Stroke.fromJson(e as Map<String, dynamic>))
            .toList(),
        textBlocks: (json['textBlocks'] as List<dynamic>? ?? [])
            .map((e) => TextNoteBlock.fromJson(e as Map<String, dynamic>))
            .toList(),
        stickers: (json['stickers'] as List<dynamic>? ?? [])
            .map((e) => StickerItem.fromJson(e as Map<String, dynamic>))
            .toList(),
        stickyNotes: (json['stickyNotes'] as List<dynamic>? ?? [])
            .map((e) => StickyNoteItem.fromJson(e as Map<String, dynamic>))
            .toList(),
        images: (json['images'] as List<dynamic>? ?? [])
            .map((e) => CanvasImageItem.fromJson(e as Map<String, dynamic>))
            .toList(),
        backgroundImagePath: json['backgroundImagePath'] as String?,
        searchableText: json['searchableText'] as String? ?? '',
      );
}

class Notebook {
  final String id;
  String title;
  final DateTime creationDate;
  DateTime modificationDate;
  String? folderId;
  bool isTrashed;
  bool isFavorite;
  DateTime? trashedAt;
  String? passcode;
  String coverColorHex;
  String coverPattern;
  String pageSize;
  bool isLandscape;
  int sortOrder;
  List<NotePage> pages;
  List<AudioRecordingMeta> audioRecordings;
  List<FlashcardItem> flashcards;

  Notebook({
    required this.id,
    required this.title,
    required this.creationDate,
    required this.modificationDate,
    this.folderId,
    this.isTrashed = false,
    this.isFavorite = false,
    this.trashedAt,
    this.passcode,
    this.coverColorHex = '#3D5AFE',
    this.coverPattern = 'gradient',
    this.pageSize = 'A4',
    this.isLandscape = false,
    this.sortOrder = 0,
    required this.pages,
    List<AudioRecordingMeta>? audioRecordings,
    List<FlashcardItem>? flashcards,
  })  : audioRecordings = audioRecordings ?? [],
        flashcards = flashcards ?? [];

  bool get isLocked => passcode != null && passcode!.isNotEmpty;

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'creationDate': creationDate.toIso8601String(),
        'modificationDate': modificationDate.toIso8601String(),
        if (folderId != null) 'folderId': folderId,
        'isTrashed': isTrashed,
        'isFavorite': isFavorite,
        if (trashedAt != null) 'trashedAt': trashedAt!.toIso8601String(),
        if (passcode != null) 'passcode': passcode,
        'coverColorHex': coverColorHex,
        'coverPattern': coverPattern,
        'pageSize': pageSize,
        'isLandscape': isLandscape,
        'sortOrder': sortOrder,
        'pages': pages.map((p) => p.toJson()).toList(),
        'audioRecordings': audioRecordings.map((a) => a.toJson()).toList(),
        'flashcards': flashcards.map((f) => f.toJson()).toList(),
      };

  factory Notebook.fromJson(Map<String, dynamic> json) => Notebook(
        id: json['id'] as String,
        title: json['title'] as String? ?? 'Untitled Note',
        creationDate: DateTime.tryParse(json['creationDate'] as String? ?? '') ??
            DateTime.now(),
        modificationDate:
            DateTime.tryParse(json['modificationDate'] as String? ?? '') ??
                DateTime.now(),
        folderId: json['folderId'] as String?,
        isTrashed: json['isTrashed'] as bool? ?? false,
        isFavorite: json['isFavorite'] as bool? ?? false,
        trashedAt: DateTime.tryParse(json['trashedAt'] as String? ?? ''),
        passcode: json['passcode'] as String?,
        coverColorHex: json['coverColorHex'] as String? ?? '#3D5AFE',
        coverPattern: json['coverPattern'] as String? ?? 'gradient',
        pageSize: json['pageSize'] as String? ?? 'A4',
        isLandscape: json['isLandscape'] as bool? ?? false,
        sortOrder: (json['sortOrder'] as num?)?.toInt() ?? 0,
        pages: (json['pages'] as List<dynamic>? ?? [])
            .map((e) => NotePage.fromJson(e as Map<String, dynamic>))
            .toList(),
        audioRecordings: (json['audioRecordings'] as List<dynamic>? ?? [])
            .map((e) => AudioRecordingMeta.fromJson(e as Map<String, dynamic>))
            .toList(),
        flashcards: (json['flashcards'] as List<dynamic>? ?? [])
            .map((e) => FlashcardItem.fromJson(e as Map<String, dynamic>))
            .toList(),
      );
}
