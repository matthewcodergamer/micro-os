import 'package:flutter_test/flutter_test.dart';
import 'package:micro_os/services/android_import.dart';

void main() {
  test('import sizes are formatted for the progress sheet', () {
    expect(formatImportBytes(0), '0 B');
    expect(formatImportBytes(1023), '1023 B');
    expect(formatImportBytes(2048), '2 KB');
    expect(formatImportBytes(5 * 1024 * 1024), '5.0 MB');
    expect(formatImportBytes(3 * 1024 * 1024 * 1024), '3.00 GB');
  });

  test('an import summary counts files and folders together', () {
    const summary = ImportSummary(
      names: <String>['a.txt', 'Photos'],
      files: 12,
      folders: 3,
      bytes: 2048,
    );
    expect(summary.total, 15);
  });
}
