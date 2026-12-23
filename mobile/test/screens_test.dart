import 'package:fieldtracker/src/tracking/tracker_platform.dart';
import 'package:fieldtracker/src/tracking/tracker_status.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_tracker.dart';

void main() {
  Future<void> open(WidgetTester tester, FakeTracker tracker) async {
    tester.view.physicalSize = const Size(412, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(testApp(tracker));
    await tester.pump();
    await tester.pump();
  }

  testWidgets('sign-in shows the reason for a failure', (tester) async {
    final tracker = FakeTracker(status(signedIn: false))
      ..failure = const TrackerException('Username or password is incorrect.');
    await open(tester, tracker);

    await tester.tap(find.text('Sign in'));
    await tester.pump();
    expect(find.text('Required'), findsNWidgets(2));
    expect(tracker.calls, isEmpty);

    await tester.enterText(find.byType(TextFormField).first, 'asha');
    await tester.enterText(find.byType(TextFormField).last, 'secret');
    await tester.tap(find.text('Sign in'));
    await tester.pump();
    await tester.pump();
    expect(tracker.calls, ['signIn asha']);
    expect(find.text('Username or password is incorrect.'), findsOneWidget);
  });

  testWidgets('tracking starts only when the phone is ready', (tester) async {
    final blocked = FakeTracker(status(health: const PhoneHealth(gpsOn: false)));
    await open(tester, blocked);
    await tester.tap(find.text('Start tracking'));
    await tester.tap(find.text('Turn on GPS'));
    await tester.pump();
    expect(blocked.calls, ['open gps']);
  });

  testWidgets('start works when ready', (tester) async {
    final tracker = FakeTracker(status());
    await open(tester, tracker);
    await tester.tap(find.text('Start tracking'));
    await tester.pump();
    expect(tracker.calls, ['start']);
  });

  testWidgets('stop asks first', (tester) async {
    final now = DateTime.now();
    final tracker = FakeTracker(status(sessionStartedAt: now, lastPointAt: now, pending: 12));
    await open(tester, tracker);
    expect(find.text('Tracking is on'), findsOneWidget);
    expect(find.text('12 records'), findsOneWidget);

    await tester.tap(find.text('Stop tracking'));
    await tester.pumpAndSettle();
    expect(tracker.calls, isEmpty);
    await tester.tap(find.widgetWithText(FilledButton, 'Stop tracking'));
    await tester.pumpAndSettle();
    expect(tracker.calls, ['stop']);
  });

  testWidgets('an expired sign-in is explained', (tester) async {
    await open(tester, FakeTracker(status(signInRequired: true)));
    expect(find.textContaining('Your sign-in has expired'), findsOneWidget);
  });
}
