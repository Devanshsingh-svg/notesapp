import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:file_picker/file_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../models/notebook_models.dart';
import 'notebook_search_service.dart';

class CnotePackageService {
  CnotePackageService._();
  static final CnotePackageService instance = CnotePackageService._();

  static bool isSafeArchivePath(String entryName) {
    if (entryName.isEmpty ||
        entryName.startsWith('/') ||
        entryName.startsWith('\\') ||
        entryName.contains(':')) {
      return false;
    }
    final segments = entryName.replaceAll('\\', '/').split('/');
    return !segments.any((s) => s == '..' || s == '.');
  }

  Future<File> exportAndShare(Notebook notebook) async {
    notebook.modificationDate = DateTime.now();
    final archive = Archive();
    final manifestMap = jsonDecode(jsonEncode(notebook.toJson()))
        as Map<String, dynamic>;

    // Bundle referenced image, PDF background, and audio assets under Assets/
    // using relative archive paths inside the manifest copy.
    var assetSeq = 0;
    Future<String?> bundleAsset(String? rawPath, String category) async {
      if (rawPath == null || rawPath.isEmpty) return rawPath;
      final file = File(rawPath);
      if (!await file.exists()) return rawPath;
      final ext = p.extension(rawPath).toLowerCase();
      final archiveName = 'Assets/$category/asset_${assetSeq++}$ext';
      final bytes = await file.readAsBytes();
      archive.addFile(ArchiveFile(archiveName, bytes.length, bytes));
      return archiveName;
    }

    final pages = (manifestMap['pages'] as List<dynamic>? ?? []);
    for (final rawPage in pages) {
      final page = rawPage as Map<String, dynamic>;
      final bg = page['backgroundImagePath'] as String?;
      if (bg != null && bg.isNotEmpty) {
        page['backgroundImagePath'] = await bundleAsset(bg, 'backgrounds');
      }
      final images = (page['images'] as List<dynamic>? ?? []);
      for (final rawImg in images) {
        final img = rawImg as Map<String, dynamic>;
        final path = img['filePath'] as String?;
        if (path != null && path.isNotEmpty) {
          img['filePath'] = await bundleAsset(path, 'images');
        }
      }
    }
    final audioList = (manifestMap['audioRecordings'] as List<dynamic>? ?? []);
    for (final rawAudio in audioList) {
      final audio = rawAudio as Map<String, dynamic>;
      final path = audio['filePath'] as String?;
      if (path != null && path.isNotEmpty) {
        audio['filePath'] = await bundleAsset(path, 'audio');
      }
    }

    final manifestBytes =
        utf8.encode(const JsonEncoder.withIndent('  ').convert(manifestMap));
    archive.addFile(
      ArchiveFile('manifest.json', manifestBytes.length, manifestBytes),
    );

    final readmeBytes = utf8.encode('CustomNote (.cnote) Vector Package v1.1');
    archive.addFile(
      ArchiveFile('Assets/README.txt', readmeBytes.length, readmeBytes),
    );

    final zipData = ZipEncoder().encode(archive);
    if (zipData == null) {
      throw StateError('Failed to encode .cnote archive');
    }

    final safeTitle = notebook.title
        .replaceAll(RegExp(r'[^a-zA-Z0-9_-]+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    final fileName = '${safeTitle.isEmpty ? 'Notebook' : safeTitle}.cnote';

    final docsDir = await getApplicationDocumentsDirectory();
    final outFile = File(p.join(docsDir.path, fileName));
    await outFile.writeAsBytes(zipData, flush: true);

    await Share.shareXFiles(
      [XFile(outFile.path)],
      subject: '${notebook.title} (.cnote)',
    );

    return outFile;
  }

  Future<Notebook> importFromFile(File file) async {
    final bytes = await file.readAsBytes();
    return importFromBytes(bytes);
  }

  Future<Notebook> importFromBytes(List<int> bytes, {String? assetRootDir}) async {
    final archive = ZipDecoder().decodeBytes(bytes);
    for (final entry in archive.files) {
      if (!isSafeArchivePath(entry.name)) {
        throw FormatException(
          'Invalid .cnote package: unsafe archive path "${entry.name}"',
        );
      }
    }
    final manifestEntry = archive.files.firstWhere(
      (f) => f.name == 'manifest.json' || f.name.endsWith('/manifest.json'),
      orElse: () =>
          throw const FormatException('Invalid .cnote package: missing manifest.json'),
    );

    final jsonMap = jsonDecode(
      utf8.decode(manifestEntry.content as List<int>),
    ) as Map<String, dynamic>;

    final entryByName = <String, ArchiveFile>{
      for (final f in archive.files)
        if (f.isFile) f.name.replaceAll('\\', '/'): f,
    };

    final nbId = (jsonMap['id'] as String?) ??
        'imported_${DateTime.now().millisecondsSinceEpoch}';
    final baseDir = assetRootDir ??
        p.join(
          (await getApplicationDocumentsDirectory()).path,
          'imported_assets',
          nbId.replaceAll(RegExp(r'[^a-zA-Z0-9_-]+'), '_'),
        );

    Future<String> restoreAsset(String refPath) async {
      final normalized = refPath.replaceAll('\\', '/');
      final fileEntry = entryByName[normalized];
      if (fileEntry == null) return refPath;
      final outPath = p.join(baseDir, normalized);
      final outFile = File(outPath);
      await outFile.parent.create(recursive: true);
      await outFile.writeAsBytes(fileEntry.content as List<int>, flush: true);
      return outPath;
    }

    final pages = (jsonMap['pages'] as List<dynamic>? ?? []);
    for (final rawPage in pages) {
      final page = rawPage as Map<String, dynamic>;
      final bg = page['backgroundImagePath'] as String?;
      if (bg != null && bg.startsWith('Assets/')) {
        page['backgroundImagePath'] = await restoreAsset(bg);
      }
      final images = (page['images'] as List<dynamic>? ?? []);
      for (final rawImg in images) {
        final img = rawImg as Map<String, dynamic>;
        final path = img['filePath'] as String?;
        if (path != null && path.startsWith('Assets/')) {
          img['filePath'] = await restoreAsset(path);
        }
      }
    }
    final audioList = (jsonMap['audioRecordings'] as List<dynamic>? ?? []);
    for (final rawAudio in audioList) {
      final audio = rawAudio as Map<String, dynamic>;
      final path = audio['filePath'] as String?;
      if (path != null && path.startsWith('Assets/')) {
        audio['filePath'] = await restoreAsset(path);
      }
    }

    final imported = Notebook.fromJson(jsonMap);
    await NotebookSearchService.instance.indexNotebook(imported);
    return imported;
  }

  Future<Notebook?> pickAndImport() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.any,
      withData: true,
    );
    if (result == null || result.files.isEmpty) return null;

    final picked = result.files.first;
    final bytes = picked.bytes ??
        (picked.path != null ? await File(picked.path!).readAsBytes() : null);
    if (bytes == null) return null;

    return importFromBytes(bytes);
  }
}
