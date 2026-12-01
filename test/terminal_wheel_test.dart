import 'package:flutter_test/flutter_test.dart';
import 'package:micro_os/ui/apps/terminal_touch.dart';
import 'package:xterm/xterm.dart';

void main() {
  group('wheelReport', () {
    test('uses the standard SGR wheel codes TUIs expect', () {
      expect(
        wheelReport(mode: MouseReportMode.sgr, code: 64, x: 10, y: 5),
        '\x1b[<64;10;5M',
      );
      expect(
        wheelReport(mode: MouseReportMode.sgr, code: 65, x: 1, y: 24),
        '\x1b[<65;1;24M',
      );
    });

    test('uses 64/65 in the legacy encodings too', () {
      expect(
        wheelReport(mode: MouseReportMode.urxvt, code: 64, x: 10, y: 5),
        '\x1b[96;10;5M',
      );
      final normal =
          wheelReport(mode: MouseReportMode.normal, code: 64, x: 10, y: 5);
      expect(normal.codeUnits[0], 0x1b);
      expect(normal.codeUnits[1], 0x5b);
      expect(normal.codeUnits[2], 0x4d);
      // 32 + 64 for the button, 32 + x/y for the 1-based cell.
      expect(normal.codeUnits[3], 96);
      expect(normal.codeUnits[4], 42);
      expect(normal.codeUnits[5], 37);
    });

    test('reports the viewport cell under the finger', () {
      // x/y are already 1-based from the caller, so no extra offset appears.
      final report =
          wheelReport(mode: MouseReportMode.sgr, code: 65, x: 48, y: 30);
      expect(report, '\x1b[<65;48;30M');
    });
  });
}
