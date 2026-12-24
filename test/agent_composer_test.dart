import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:micro_os/ui/apps/agent_composer.dart';

void main() {
  Widget host(List<String> sent, {Future<void> Function()? ready, Future<void> Function()? taken}) => MaterialApp(
    home: Scaffold(
      body: AgentComposer(
        agent: 'OpenCode',
        focusNode: FocusNode(),
        onSend: (message) async {
          sent.add(message);
          await taken?.call();
        },
        ready: ready,
      ),
    ),
  );

  testWidgets('a message goes in one piece, with quotes that code understands', (tester) async {
    final sent = <String>[];
    await tester.pumpWidget(host(sent));
    expect(find.text('Message OpenCode'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'Print \u201Chello\u201D\nand it\u2019s done \n');
    await tester.tap(find.bySemanticsLabel('Send'));
    await tester.pump();
    expect(sent, <String>['Print "hello"\nand it\'s done']);
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, isEmpty);
    // Return sends as well, and the keyboard stays.
    await tester.enterText(find.byType(TextField), 'next');
    await tester.testTextInput.receiveAction(TextInputAction.send);
    await tester.pump();
    expect(sent.last, 'next');
    expect(tester.testTextInput.isVisible, isTrue);
    // Nothing written: Return alone, to confirm a choice on the screen.
    await tester.tap(find.bySemanticsLabel('Send'));
    await tester.pump();
    expect(sent.last, isEmpty);
  });

  testWidgets('a line break typed with Return is not part of the text, a pasted one is', (tester) async {
    final sent = <String>[];
    await tester.pumpWidget(host(sent));
    String text() => tester.widget<TextField>(find.byType(TextField)).controller!.text;
    await tester.enterText(find.byType(TextField), 'one\ntwo');
    expect(text(), 'one\ntwo');
    // The browser says "send" and still puts the line break in.
    await tester.testTextInput.receiveAction(TextInputAction.send);
    await tester.enterText(find.byType(TextField), '\n');
    await tester.pump();
    expect(sent, <String>['one\ntwo']);
    expect(text(), isEmpty);
    // A keyboard that only puts it in sends as well.
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 450)));
    await tester.enterText(find.byType(TextField), 'three');
    await tester.enterText(find.byType(TextField), 'three\n');
    await tester.pump();
    expect(sent.last, 'three');
    expect(sent.length, 2);
    expect(text(), isEmpty);
  });

  testWidgets('says that a message is on its way until the agent shows it', (tester) async {
    final sent = <String>[];
    final taken = Completer<void>();
    await tester.pumpWidget(host(sent, taken: () => taken.future));
    await tester.enterText(find.byType(TextField), 'hello');
    await tester.tap(find.bySemanticsLabel('Send'));
    await tester.pump();
    expect(find.text('Sent. OpenCode is reading it…'), findsOneWidget);
    taken.complete();
    await tester.pump();
    await tester.pump();
    expect(find.text('Message OpenCode'), findsOneWidget);
  });

  testWidgets('the agent hears that a message is being written', (tester) async {
    var writing = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AgentComposer(agent: 'OpenCode', focusNode: FocusNode(), onSend: (_) async {}, onWriting: () => writing++),
        ),
      ),
    );
    expect(writing, 0);
    await tester.tap(find.byType(TextField));
    await tester.pump();
    expect(writing, 1);
    await tester.enterText(find.byType(TextField), 'h');
    expect(writing, greaterThan(1));
  });

  testWidgets('a message written while the machine wakes is sent when it is ready', (tester) async {
    final sent = <String>[];
    final awake = Completer<void>();
    await tester.pumpWidget(host(sent, ready: () => awake.future));
    await tester.enterText(find.byType(TextField), 'fix the test');
    await tester.tap(find.bySemanticsLabel('Send'));
    await tester.pump();
    await tester.tap(find.bySemanticsLabel('Send'));
    await tester.pump();
    expect(sent, isEmpty);
    expect(find.text('fix the test'), findsOneWidget);
    awake.complete();
    await tester.pumpAndSettle();
    expect(sent, <String>['fix the test']);
  });
}
