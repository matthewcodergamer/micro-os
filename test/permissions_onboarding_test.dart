import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:micro_os/services/permissions_service.dart';
import 'package:micro_os/ui/permissions_onboarding.dart';

void main() {
  testWidgets('first-run setup fits a 360x800 phone and can be dismissed',
      (tester) async {
    tester.view.physicalSize = const Size(720, 1600);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);

    final service = PermissionsService.instance;
    await service.load();

    var done = false;
    await tester.pumpWidget(MaterialApp(
      home: PermissionsOnboarding(
        service: service,
        onDone: () => done = true,
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.text('Set up Android access'), findsOneWidget);
    expect(find.text('Allow all'), findsOneWidget);

    final dismiss = find.text('Continue without files');
    await tester.ensureVisible(dismiss);
    await tester.tap(dismiss);
    await tester.pump();
    expect(done, isTrue);
  });
}
