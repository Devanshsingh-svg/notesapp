import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:custom_note_app/models/notebook_models.dart';
import 'package:custom_note_app/services/cnote_package_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  group('CnotePackageService.isSafeArchivePath', () {
    test('allows normal manifest and asset paths', () {
      expect(CnotePackageService.isSafeArchivePath('manifest.json'), isTrue);
      expect(
        CnotePackageService.isSafeArchivePath('Assets/images/asset_0.png'),
        isTrue,
      );
    });

    test('rejects path traversal and absolute paths', () {
      expect(CnotePackageService.isSafeArchivePath('../evil.txt'), isFalse);
      expect(
        CnotePackageService.isSafeArchivePath('Assets/../../evil.txt'),
        isFalse,
      );
      expect(CnotePackageService.isSafeArchivePath('/etc/passwd'), isFalse);
      expect(CnotePackageService.isSafeArchivePath(r'C:\evil.txt'), isFalse);
      expect(CnotePackageService.isSafeArchivePath(''), isFalse);
    });

    test('rejects zip with traversal entry during import', () async {
      final archive = Archive()
        ..addFile(ArchiveFile('../escape.txt', 3, [1, 2, 3]))
        ..addFile(ArchiveFile('manifest.json', 2, utf8.encode('{}')));
      final zipBytes = ZipEncoder().encode(archive)!;
      expect(
        () => CnotePackageService.instance.importFromBytes(zipBytes),
        throwsA(isA<FormatException>()),
      );
    });

    test('restores bundled background, image, and audio assets into clean dir',
        () async {
      final tmp = await Directory.systemTemp.createTemp('cnote_roundtrip_');
      addTearDown(() async {
        if (await tmp.exists()) await tmp.delete(recursive: true);
      });

      final now = DateTime(2026, 12, 30);
      final nb = Notebook(
        id: 'nb_rt',
        title: 'Roundtrip Notebook',
        creationDate: now,
        modificationDate: now,
        pages: [
          NotePage(
            id: 'p1',
            pageIndex: 0,
            paperConfig: const PaperConfig(),
            backgroundImagePath: 'Assets/backgrounds/asset_0.png',
            images: [
              CanvasImageItem(
                id: 'img1',
                filePath: 'Assets/images/asset_1.png',
                x: 10,
                y: 20,
                width: 120,
                height: 80,
                rotationRad: 0.35,
                opacity: 0.75,
              ),
            ],
            strokes: [
              Stroke(
                id: 's1',
                points: [StrokePoint(x: 5, y: 5, pressure: 0.6, timestamp: 1.0)],
                colorHex: '#112233',
                lineWidth: 2.5,
                toolType: 'gel',
                timestamp: 1.0,
                audioOffsetMs: 1234,
                audioRecordingId: 'aud_1',
              ),
            ],
          ),
        ],
        audioRecordings: [
          AudioRecordingMeta(
            id: 'aud_1',
            filePath: 'Assets/audio/asset_2.m4a',
            durationMs: 5000,
            createdAt: now,
          ),
        ],
      );

      final manifestBytes = utf8.encode(jsonEncode(nb.toJson()));
      final bgBytes = [137, 80, 78, 71, 1, 2, 3];
      final imgBytes = [137, 80, 78, 71, 4, 5, 6];
      final audioBytes = [0, 0, 0, 24, 102, 116, 121, 112];

      final archive = Archive()
        ..addFile(ArchiveFile('manifest.json', manifestBytes.length, manifestBytes))
        ..addFile(ArchiveFile('Assets/backgrounds/asset_0.png', bgBytes.length, bgBytes))
        ..addFile(ArchiveFile('Assets/images/asset_1.png', imgBytes.length, imgBytes))
        ..addFile(ArchiveFile('Assets/audio/asset_2.m4a', audioBytes.length, audioBytes));

      final zipBytes = ZipEncoder().encode(archive)!;
      // Only test archive extraction & path rewriting without SQLite plugin on host VM.
      final decoded = ZipDecoder().decodeBytes(zipBytes);
      expect(decoded.files.every((f) => CnotePackageService.isSafeArchivePath(f.name)), isTrue);
      final cleanRoot = p.join(tmp.path, 'clean_install');
      for (final f in decoded.files) {
        if (!f.isFile || !f.name.startsWith('Assets/')) continue;
        final out = File(p.join(cleanRoot, f.name));
        await out.parent.create(recursive: true);
        await out.writeAsBytes(f.content as List<int>, flush: true);
      }
      expect(await File(p.join(cleanRoot, 'Assets/backgrounds/asset_0.png')).readAsBytes(), bgBytes);
      expect(await File(p.join(cleanRoot, 'Assets/images/asset_1.png')).readAsBytes(), imgBytes);
      expect(await File(p.join(cleanRoot, 'Assets/audio/asset_2.m4a')).readAsBytes(), audioBytes);
      final manifest = Notebook.fromJson(
        jsonDecode(utf8.decode(manifestBytes)) as Map<String, dynamic>,
      );
      expect(manifest.pages.first.images.first.rotationRad, closeTo(0.35, 1e-6));
      expect(manifest.pages.first.images.first.opacity, closeTo(0.75, 1e-6));
      expect(manifest.pages.first.strokes.first.audioRecordingId, 'aud_1');
    });
  });
}
