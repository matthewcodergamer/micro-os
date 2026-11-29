import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:micro_os/core/desktop_cursor.dart';

/// A 100x100 target at (100, 100) that counts clicks, right-clicks and drags.
class _Target {
  int taps = 0;
  int secondaryTaps = 0;
  int doubleTaps = 0;
  Offset dragged = Offset.zero;
  double scrolled = 0;

  Widget build({bool doubleTap = false}) {
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Stack(
        children: [
          Positioned(
            left: 100,
            top: 100,
            width: 100,
            height: 100,
            // Opaque: an empty SizedBox is not hit-testable by itself, so a
            // deferToChild detector over it would never see the pointer.
            child: Listener(
              behavior: HitTestBehavior.opaque,
              onPointerSignal: (event) {
                if (event is PointerScrollEvent) scrolled += event.scrollDelta.dy;
              },
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => taps++,
                onSecondaryTap: () => secondaryTaps++,
                onDoubleTap: doubleTap ? () => doubleTaps++ : null,
                onPanUpdate: (details) => dragged += details.delta,
                child: const SizedBox.expand(),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

void main() {
  late DesktopCursor cursor;
  late TouchpadEngine engine;
  var now = Duration.zero;

  Duration tick([int ms = 16]) => now += Duration(milliseconds: ms);

  PointerDownEvent down(int pointer, Offset at) => PointerDownEvent(
        pointer: pointer,
        position: at,
        kind: PointerDeviceKind.touch,
        timeStamp: tick(),
      );
  PointerMoveEvent move(int pointer, Offset at, Offset delta) => PointerMoveEvent(
        pointer: pointer,
        position: at,
        delta: delta,
        kind: PointerDeviceKind.touch,
        timeStamp: tick(),
      );
  PointerUpEvent up(int pointer, Offset at) => PointerUpEvent(
        pointer: pointer,
        position: at,
        kind: PointerDeviceKind.touch,
        timeStamp: tick(),
      );

  void setUpEngine(WidgetTester tester) {
    // Haptics go to the platform channel; answer them like a device would.
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async => null,
    );
    addTearDown(() => tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null));
    now = const Duration(seconds: 10);
    cursor = DesktopCursor()
      ..enabled = true
      ..setBounds(const Size(800, 600))
      ..moveTo(const Offset(150, 150));
    engine = TouchpadEngine(
      cursor: cursor,
      // Events handed straight to handlePointerEvent count as "device" input,
      // which the test binding drops; synthetic pointer events must be
      // tagged as test input to reach the widgets.
      dispatch: (event) => tester.binding.handlePointerEventForSource(
        event,
        source: TestBindingEventSource.test,
      ),
    );
  }

  testWidgets('a tap clicks under the cursor, not under the finger', (tester) async {
    final target = _Target();
    await tester.pumpWidget(target.build());
    setUpEngine(tester);

    // The finger lands far away from the target; the cursor is over it.
    engine.handle(down(1, const Offset(600, 500)));
    engine.handle(up(1, const Offset(600, 500)));
    await tester.pump(const Duration(milliseconds: 600));

    expect(target.taps, 1);
    expect(target.secondaryTaps, 0);
  });

  testWidgets('dragging one finger moves the cursor and only hovers', (tester) async {
    final target = _Target();
    await tester.pumpWidget(target.build());
    setUpEngine(tester);

    engine.handle(down(1, const Offset(400, 400)));
    engine.handle(move(1, const Offset(430, 400), const Offset(30, 0)));
    engine.handle(move(1, const Offset(460, 410), const Offset(30, 10)));
    engine.handle(up(1, const Offset(460, 410)));
    await tester.pump(const Duration(milliseconds: 600));

    expect(cursor.position.dx, greaterThan(150));
    expect(cursor.position.dy, greaterThan(150));
    expect(target.taps, 0, reason: 'moving the pointer is not a click');
  });

  testWidgets('a two-finger tap is a right-click', (tester) async {
    final target = _Target();
    await tester.pumpWidget(target.build());
    setUpEngine(tester);

    engine.handle(down(1, const Offset(400, 400)));
    engine.handle(down(2, const Offset(440, 400)));
    engine.handle(up(1, const Offset(400, 400)));
    engine.handle(up(2, const Offset(440, 400)));
    await tester.pump(const Duration(milliseconds: 600));

    expect(target.secondaryTaps, 1);
    expect(target.taps, 0);
  });

  testWidgets('touch and hold, then lift, is a right-click', (tester) async {
    final target = _Target();
    await tester.pumpWidget(target.build());
    setUpEngine(tester);

    engine.handle(down(1, const Offset(400, 400)));
    await tester.pump(const Duration(milliseconds: 650));
    expect(cursor.held, isTrue);
    engine.handle(up(1, const Offset(400, 400)));
    await tester.pump(const Duration(milliseconds: 100));

    expect(target.secondaryTaps, 1);
    expect(cursor.held, isFalse);
  });

  testWidgets('tap then touch-and-move drags with the button held', (tester) async {
    final target = _Target();
    await tester.pumpWidget(target.build());
    setUpEngine(tester);

    engine.handle(down(1, const Offset(400, 400)));
    engine.handle(up(1, const Offset(400, 400)));
    engine.handle(down(1, const Offset(400, 400)));
    engine.handle(move(1, const Offset(420, 400), const Offset(20, 0)));
    engine.handle(move(1, const Offset(440, 400), const Offset(20, 0)));
    expect(cursor.pressed, isTrue);
    engine.handle(up(1, const Offset(440, 400)));
    await tester.pump(const Duration(milliseconds: 600));

    expect(target.dragged.dx, greaterThan(0));
    expect(cursor.pressed, isFalse);
  });

  testWidgets('two fingers scroll under the cursor', (tester) async {
    final target = _Target();
    await tester.pumpWidget(target.build());
    setUpEngine(tester);

    engine.handle(down(1, const Offset(400, 400)));
    engine.handle(down(2, const Offset(440, 400)));
    for (var i = 1; i <= 4; i++) {
      engine.handle(move(1, Offset(400, 400.0 - i * 12), const Offset(0, -12)));
      engine.handle(move(2, Offset(440, 400.0 - i * 12), const Offset(0, -12)));
    }
    engine.handle(up(1, const Offset(400, 352)));
    engine.handle(up(2, const Offset(440, 352)));
    await tester.pump(const Duration(milliseconds: 600));

    expect(target.scrolled, greaterThan(0), reason: 'fingers up scroll the content down');
    expect(target.secondaryTaps, 0);
  });

  testWidgets('touches pass straight through when the cursor is off', (tester) async {
    final target = _Target();
    await tester.pumpWidget(target.build());
    setUpEngine(tester);
    cursor.enabled = false;

    expect(engine.handles(down(1, const Offset(150, 150))), isFalse);
    expect(
      engine.handles(
        PointerDownEvent(pointer: 9, position: Offset.zero, kind: PointerDeviceKind.mouse),
      ),
      isFalse,
    );
  });

  test('the cursor stays inside the screen', () {
    final cursor = DesktopCursor()..setBounds(const Size(400, 300));
    expect(cursor.position, const Offset(200, 150));
    cursor.moveBy(const Offset(-900, 900));
    expect(cursor.position, const Offset(0, 299));
    cursor.setBounds(const Size(200, 200));
    expect(cursor.position.dy, lessThan(200));
  });
}
