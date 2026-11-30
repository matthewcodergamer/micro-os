import 'package:flutter_test/flutter_test.dart';
import 'package:micro_os/services/misty_show.dart';

void main() {
  test('parses a misty-show request', () {
    final request = parseMistyShowRequest(
      'misty-show 1\n'
      'term=abc-1\n'
      'title=\n'
      'source=playwright\n'
      'file=/root/Pictures/Screenshots/page one.png\n'
      'file=/root/Pictures/Screenshots/ci=green.png\n',
    );
    expect(request, isNotNull);
    expect(request!.terminalId, 'abc-1');
    expect(request.title, '');
    expect(request.source, 'playwright');
    expect(request.files, <String>[
      '/root/Pictures/Screenshots/page one.png',
      '/root/Pictures/Screenshots/ci=green.png',
    ]);
  });

  test('ignores files that are not requests', () {
    expect(parseMistyShowRequest(''), isNull);
    expect(parseMistyShowRequest('hello\nfile=/x.png'), isNull);
  });

  test('ignores relative paths', () {
    final request = parseMistyShowRequest('misty-show 1\nfile=page.png\n');
    expect(request!.files, isEmpty);
  });

  test('labels say where the pictures came from', () {
    ShownImages batch(String source, {String title = '', int count = 1}) => ShownImages(
          id: 'x',
          terminalId: '',
          title: title,
          source: source,
          images: List<ShownImage>.generate(
            count,
            (i) => ShownImage(hostPath: '/h/$i.png', guestPath: '/g/$i.png'),
          ),
          time: DateTime(2026),
        );
    expect(batch('playwright').label, 'Browser');
    expect(batch('misty-shot').label, 'Web page');
    expect(batch('').label, 'Screenshot');
    expect(batch('', count: 3).label, 'Screenshots');
    expect(batch('gh').label, 'Gh');
    expect(batch('playwright', title: 'CI run').label, 'CI run');
  });
}
