import 'package:flutter_test/flutter_test.dart';
import 'package:micro_os/core/linux_apps.dart';

void main() {
  test('a Linux app counts as installed only when its program exists', () {
    final blender = linuxAppById('blender')!;
    final chrome = linuxAppById('chrome')!;
    final present = <String>{'/r/usr/bin/blender', '/r/usr/local/bin/start-browser.sh'};
    String? host(String guest) => '/r$guest';
    bool exists(String path) => present.contains(path);
    expect(isLinuxAppInstalled(blender, host, exists: exists), isTrue);
    expect(isLinuxAppInstalled(chrome, host, exists: exists), isTrue);
    expect(isLinuxAppInstalled(linuxAppById('gimp')!, host, exists: exists), isFalse);
    expect(isLinuxAppInstalled(blender, (_) => null, exists: exists), isFalse);
  });

  test('install offers name the right Ubuntu package', () {
    expect(aptPackageFor(linuxAppById('writer')!), 'libreoffice-writer');
    expect(aptPackageFor(linuxAppById('gimp')!), 'gimp');
    expect(aptPackageFor(linuxAppById('gitcola')!), 'git-cola');
  });
}
