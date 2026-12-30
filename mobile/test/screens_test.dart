import 'package:fieldtracker/src/screens/home_screen.dart';
import 'package:fieldtracker/src/screens/pill_bar.dart';
import 'package:fieldtracker/src/tracking/tracker_platform.dart';
import 'package:fieldtracker/src/tracking/tracker_status.dart';
import 'package:fieldtracker/src/tracking/trip.dart';
import 'package:flutter/rendering.dart';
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

  testWidgets('a forgotten password is explained', (tester) async {
    await open(tester, FakeTracker(status(signedIn: false)));
    expect(find.text('Track Sales'), findsOneWidget);
    await tester.tap(find.text('Forgot password?'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Ask your Track Sales administrator'), findsOneWidget);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    expect(find.text('Forgot your password?'), findsNothing);
  });

  test('the battery colour changes at 50 and 20 percent', () {
    expect({
      for (final p in [100, 50]) batteryColour(p),
    }, hasLength(1));
    expect({
      for (final p in [49, 20]) batteryColour(p),
    }, hasLength(1));
    expect({
      for (final p in [19, 0]) batteryColour(p),
    }, hasLength(1));
    expect({
      for (final p in [50, 49, 19]) batteryColour(p),
    }, hasLength(3));
  });

  testWidgets('the eye shows and hides the password', (tester) async {
    await open(tester, FakeTracker(status(signedIn: false)));
    bool hidden() => tester.widget<EditableText>(find.byType(EditableText).last).obscureText;
    await tester.enterText(find.byType(TextFormField).last, 'secret');
    expect(hidden(), isTrue);
    await tester.tap(find.byTooltip('Show password'));
    await tester.pump();
    expect(hidden(), isFalse);
    await tester.tap(find.byTooltip('Hide password'));
    await tester.pump();
    expect(hidden(), isTrue);
    expect(find.text('secret'), findsOneWidget);
  });

  testWidgets('each way of travelling stays on one line on a small phone with large text', (
    tester,
  ) async {
    await open(tester, FakeTracker(status(iphone: true)));
    tester.view.physicalSize = const Size(320, 1400);
    tester.platformDispatcher.textScaleFactorTestValue = 1.35;
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    await tester.pump();
    for (final word in ['Walking', 'Running', 'Driving']) {
      final text = tester.renderObject<RenderParagraph>(find.text(word));
      expect(text.size.width, greaterThanOrEqualTo(text.getMinIntrinsicWidth(double.infinity)));
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('tracking starts only when the phone is ready', (tester) async {
    final blocked = FakeTracker(status(health: const PhoneHealth(gpsOn: false)));
    await open(tester, blocked);
    await tester.tap(find.text('Start tracking'));
    await tester.tap(find.text('Turn on GPS'));
    await tester.pump();
    expect(blocked.calls, ['open gps']);
  });

  testWidgets('start asks first, and shows how the trip will be recorded', (tester) async {
    final tracker = FakeTracker(status(iphone: true, chosenIntervalSeconds: 300));
    await open(tester, tracker);
    tester.view.physicalSize = const Size(320, 1400);
    tester.platformDispatcher.textScaleFactorTestValue = 1.35;
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    await tester.pump();

    await tester.tap(find.text('Start tracking'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Travelling by: Walking'), findsOneWidget);
    expect(find.textContaining('Records location: Every 5 minutes'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(tracker.calls, isEmpty);

    await tester.tap(find.text('Start tracking'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Start tracking').last);
    await tester.pumpAndSettle();
    expect(tracker.calls, ['start WALKING']);
  });

  for (final iphone in [false, true]) {
    testWidgets('the notice comes before the first trip, iPhone: $iphone', (tester) async {
      final tracker = FakeTracker(status(iphone: iphone, noticeAccepted: false));
      await open(tester, tracker);
      tester.view.physicalSize = const Size(320, 700);
      await tester.pump();
      await tester.tap(find.text('Start tracking'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Track Sales collects location data'), findsOneWidget);
      expect(find.textContaining('closed or not in use'), findsOneWidget);
      expect(find.textContaining('notification is shown'), iphone ? findsNothing : findsOneWidget);
      await tester.tap(find.text('Not now'));
      await tester.pumpAndSettle();
      expect(tracker.calls, isEmpty);

      await tester.tap(find.text('Start tracking'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('I agree'));
      await tester.pumpAndSettle();
      expect(tracker.calls, ['accept'], reason: 'the way of travelling is still confirmed');
      await tester.tap(find.widgetWithText(FilledButton, 'Start tracking').last);
      await tester.pumpAndSettle();
      expect(tracker.calls, ['accept', 'start WALKING']);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('the notice comes before any question for the location permission', (tester) async {
    final tracker = FakeTracker(
      status(health: const PhoneHealth(preciseLocation: false), noticeAccepted: false),
    );
    await open(tester, tracker);
    await tester.tap(find.text('Allow precise location'));
    await tester.pumpAndSettle();
    expect(tracker.calls, isEmpty);
    await tester.tap(find.text('I agree'));
    await tester.pumpAndSettle();
    expect(tracker.calls, ['accept', 'open location']);
  });

  testWidgets('an iPhone asks for the location from other settings too', (tester) async {
    final tracker = FakeTracker(
      status(iphone: true, health: const PhoneHealth(gpsOn: false), noticeAccepted: false),
    );
    await open(tester, tracker);
    await tester.tap(find.text('Turn on Location Services'));
    await tester.pumpAndSettle();
    expect(find.text('I agree'), findsOneWidget);
    expect(tracker.calls, isEmpty);
  });

  testWidgets('the privacy policy opens before and after signing in', (tester) async {
    final outside = FakeTracker(status(signedIn: false));
    await open(tester, outside);
    await tester.tap(find.text('Privacy policy'));
    await tester.pump();
    expect(outside.calls, ['open privacyPolicy']);
    await tester.pumpWidget(const SizedBox());

    final inside = FakeTracker(status());
    await open(tester, inside);
    await tester.tap(find.text('Profile'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Location and privacy'));
    await tester.pumpAndSettle();
    expect(find.text('I agree'), findsNothing);
    await tester.tap(find.text('Privacy policy'));
    await tester.pump();
    expect(inside.calls, ['open privacyPolicy']);
  });

  testWidgets('the first trip needs a way of travelling, and later ones offer the last', (
    tester,
  ) async {
    final tracker = FakeTracker(status(travelMode: null));
    await open(tester, tracker);
    await tester.tap(find.text('Start tracking'));
    await tester.pump();
    expect(tracker.calls, isEmpty);
    expect(find.text('Choose how you will travel'), findsOneWidget);
    await tester.tap(find.text('Driving'));
    await tester.pump();
    expect(find.text('Choose how you will travel'), findsNothing);
    await tester.tap(find.text('Driving'));
    await tester.pump();
    await tester.tap(find.text('Start tracking'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Start tracking').last);
    await tester.pumpAndSettle();
    expect(tracker.calls, ['start DRIVING']);
  });

  testWidgets('the way of travelling cannot change during a trip', (tester) async {
    final now = DateTime.now();
    await open(
      tester,
      FakeTracker(status(sessionStartedAt: now, lastPointAt: now, travelMode: TravelMode.running)),
    );
    expect(find.text('Running'), findsOneWidget);
    expect(find.text('Driving'), findsNothing);
  });

  testWidgets('stop asks first', (tester) async {
    final now = DateTime.now();
    final tracker = FakeTracker(status(sessionStartedAt: now, lastPointAt: now, pending: 12));
    await open(tester, tracker);
    expect(find.text('Tracking is active'), findsOneWidget);
    expect(find.text('12 pending'), findsOneWidget);

    await tester.tap(find.text('Stop tracking'));
    await tester.pumpAndSettle();
    expect(tracker.calls, isEmpty);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(tracker.calls, isEmpty);
    await tester.tap(find.text('Stop tracking'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Stop tracking').last);
    await tester.pumpAndSettle();
    expect(tracker.calls, ['stop']);
  });

  testWidgets('the engineer chooses how often to record', (tester) async {
    final tracker = FakeTracker(status());
    await open(tester, tracker);
    await tester.tap(find.bySemanticsLabel(RegExp('Change how often')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(tracker.calls, isEmpty);

    for (final option in ['Every 5 seconds', 'Every 5 minutes', 'Set by your organisation']) {
      await tester.tap(find.bySemanticsLabel(RegExp('Change how often')));
      await tester.pumpAndSettle();
      await tester.tap(find.text(option));
      await tester.pumpAndSettle();
    }
    expect(tracker.calls, ['interval 5', 'interval 300', 'interval null']);
  });

  testWidgets('a choice made during a trip is shown for the next one', (tester) async {
    final now = DateTime.now();
    await open(
      tester,
      FakeTracker(status(sessionStartedAt: now, lastPointAt: now, chosenIntervalSeconds: 300)),
    );
    expect(find.text('Every 1 min'), findsOneWidget);
    expect(find.text('From your next trip'), findsOneWidget);
    expect(find.text('Every 5 minutes'), findsOneWidget);
  });

  testWidgets('walking and running have the interval of the organisation', (tester) async {
    final tracker = FakeTracker(status(chosenIntervalSeconds: 300, footIntervalSeconds: 10));
    await open(tester, tracker);
    expect(find.text('Every 10s'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('Change how often')), findsNothing);
    await tester.tap(find.text('Driving'));
    await tester.pumpAndSettle();
    expect(find.text('Every 5 min'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel(RegExp('Change how often')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Walking and running are recorded every 10 seconds'), findsOne);
  });

  testWidgets('an expired sign-in is explained', (tester) async {
    await open(tester, FakeTracker(status(signInRequired: true)));
    expect(find.textContaining('Your sign-in has expired'), findsOneWidget);
    await tester.tap(find.text('Sync'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Your sign-in has expired'), findsOneWidget);
  });

  testWidgets('an iPhone records trips and names its own settings', (tester) async {
    final blocked = FakeTracker(
      status(
        iphone: true,
        health: const PhoneHealth(backgroundLocation: false, backgroundRestricted: true),
      ),
    );
    await open(tester, blocked);
    expect(find.text('Turn on Background App Refresh'), findsOneWidget);
    await tester.tap(find.text('Start tracking'));
    await tester.tap(find.text('Always allow location'));
    await tester.pump();
    expect(blocked.calls, ['open backgroundLocation']);
  });

  testWidgets('the tabs lead to trips, sync and profile, and back leads home', (tester) async {
    final tracker = FakeTracker(status(iphone: true, pending: 1));
    await open(tester, tracker);
    Future<void> tab(String name) async {
      await tester.tap(find.descendant(of: find.byType(PillBar), matching: find.text(name)));
      await tester.pumpAndSettle();
    }

    await tester.tap(find.text('Sync: Online'));
    await tester.pumpAndSettle();
    expect(find.text('1 record pending'), findsOneWidget);
    await tester.tap(find.text('Upload now'));
    await tester.pumpAndSettle();
    expect(tracker.calls, ['sync']);
    await tab('Home');
    await tab('Sync');
    expect(find.text('1 record pending'), findsOneWidget);

    await tab('Profile');
    expect(find.text('iOS version'), findsOneWidget);
    await tester.tap(find.text('Record location'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Every 5 seconds'));
    await tester.pumpAndSettle();
    expect(tracker.calls, ['sync', 'interval 5']);
    await tester.tap(find.text('Sign out'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(tracker.calls, hasLength(2));

    await tab('Trips');
    expect(find.textContaining('No trips yet'), findsOneWidget);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.text('Tracking is off'), findsOneWidget);

    await tab('Profile');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Tracking is off'), findsOneWidget, reason: 'the app stays open');
  });

  testWidgets('an iPhone engineer is told not to swipe the app away', (tester) async {
    final now = DateTime.now();
    await open(tester, FakeTracker(status(iphone: true, sessionStartedAt: now, lastPointAt: now)));
    expect(find.textContaining('Do not swipe this app away'), findsOneWidget);
    expect(find.text('Upload now'), findsOneWidget);
  });

  testWidgets('the dial shows how long the trip has been running', (tester) async {
    final now = DateTime.now();
    await open(tester, FakeTracker(status()));
    expect(find.text('00:00'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    final start = now.subtract(const Duration(hours: 2, minutes: 5, seconds: 10));
    await open(tester, FakeTracker(status(sessionStartedAt: start, lastPointAt: now)));
    expect(find.text('02:05'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('Tracking for 2 hours and 5 minutes')), findsOneWidget);
  });

  testWidgets('the main pages fit a small phone with large text, in both looks', (tester) async {
    final now = DateTime.now();
    for (final look in Brightness.values) {
      for (final started in [null, now]) {
        final tracker = FakeTracker(
          status(sessionStartedAt: started, lastPointAt: started, sessionId: 'a', pending: 1234),
        );
        await open(tester, tracker);
        tester.view.physicalSize = const Size(320, 640);
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        tester.platformDispatcher.platformBrightnessTestValue = look;
        addTearDown(tester.platformDispatcher.clearAllTestValues);
        for (final name in ['Home', 'Trips', 'Sync', 'Profile']) {
          await tester.tap(find.descendant(of: find.byType(PillBar), matching: find.text(name)));
          await tester.pumpAndSettle();
          await tester.drag(find.byType(ListView).first, const Offset(0, -900));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: '$name, $look');
        }
        await tester.pumpWidget(const SizedBox());
      }
    }
  });
}
