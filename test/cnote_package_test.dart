import 'package:custom_note_app/services/cnote_package_service.dart';
import 'package:flutter_test/flutter_test.dart';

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
  });
}
