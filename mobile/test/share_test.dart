import 'dart:io';
import 'dart:ui' as ui;

import 'package:fieldtracker/src/screens/add_photo.dart';
import 'package:fieldtracker/src/screens/trip_facts.dart';
import 'package:fieldtracker/src/share/route_shape.dart';
import 'package:fieldtracker/src/share/share_card.dart';
import 'package:fieldtracker/src/share/share_map.dart';
import 'package:fieldtracker/src/tracking/tracker_platform.dart';
import 'package:fieldtracker/src/tracking/trip.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_tracker.dart';

Trip activity({
  TravelMode? mode = TravelMode.running,
  double? distanceM = 8500,
  Duration? lasted = const Duration(minutes: 49, seconds: 30),
}) {
  final start = DateTime(2027, 1, 2, 7, 15);
  return Trip(
    id: 'A',
    name: 'Lake loop',
    startedAt: start,
    endedAt: lasted == null ? null : start.add(lasted),
    distanceM: distanceM,
    intervalSeconds: 5,
    phone: 'Samsung',
    pointsUsed: 88,
    travelMode: mode,
  );
}

const loop = [
  [LatLng(18.50, 73.85), LatLng(18.51, 73.86), LatLng(18.52, 73.85)],
  [LatLng(18.53, 73.84), LatLng(18.50, 73.85)],
];

void main() {
  FakeTracker sharing(Trip trip) => FakeTracker(status())
    ..history = [trip]
    ..lines = loop;

  Future<void> openTrip(WidgetTester tester, FakeTracker tracker, {PickPhoto? pick}) async {
    tester.view.physicalSize = const Size(412, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(testApp(tracker, pick: pick));
    await tester.pumpAndSettle();
    await tester.tap(find.text('My trips'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Lake loop'));
    await tester.pumpAndSettle();
  }

  Future<void> openShare(WidgetTester tester, FakeTracker tracker, {PickPhoto? pick}) async {
    await openTrip(tester, tracker, pick: pick);
    await tester.tap(find.text('Share activity'));
    await tester.pumpAndSettle();
  }

  /// Pictures are made outside the time that tests control.
  Future<void> share(WidgetTester tester, FakeTracker tracker) async {
    await tester.tap(find.text('Share'));
    for (var i = 0; i < 300 && !tracker.calls.last.startsWith('share'); i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.pumpAndSettle();
  }

  Future<Size> sizeOf(WidgetTester tester, List<int> png) async => (await tester.runAsync(() async {
    final codec = await ui.instantiateImageCodec(Uint8List.fromList(png));
    final image = (await codec.getNextFrame()).image;
    return Size(image.width.toDouble(), image.height.toDouble());
  }))!;

  void keepMaps(WidgetTester tester) {
    // Where the map keeps its background.
    final folder = Directory.systemTemp.createTempSync('share_test');
    addTearDown(() => folder.deleteSync(recursive: true));
    const paths = MethodChannel('plugins.flutter.io/path_provider');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(paths, (_) async => folder.path);
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(paths, null));
  }

  ShareCard preview(WidgetTester tester) => tester.widget(find.byType(ShareCard).first);

  test('speed and pace follow from distance and time', () {
    final run = activity();
    expect(speedText(run.averageKmh!), '10.3');
    expect(clockText(run.pace!), '5:49');
    expect(clockText(run.duration!), '49:30');
    expect(clockText(const Duration(hours: 1, minutes: 5, seconds: 2)), '1:05:02');
    expect(clockText(const Duration(seconds: 45)), '0:45');
  });

  test('a trip without distance, or without an end, has no speed', () {
    expect(activity(distanceM: null).averageKmh, isNull);
    expect(activity(distanceM: 0).pace, isNull);
    expect(activity(lasted: null).averageKmh, isNull);
    expect(activity(lasted: Duration.zero).pace, isNull);
  });

  test('the form of a route keeps its stretches, its proportions and its direction', () {
    final shape = RouteShape.of(loop)!;
    expect(shape.lines.length, 2, reason: 'the unknown part between them is not filled in');
    expect(shape.size.longestSide, closeTo(1, 1e-9));
    // North is up.
    expect(shape.lines.first.first.dy, greaterThan(shape.lines.first.last.dy));
    expect(RouteShape.of(const []), isNull);
    expect(
      RouteShape.of(const [
        [LatLng(18, 73), LatLng(18, 73)],
      ]),
      isNull,
    );
  });

  test('a very long route is thinned, with its ends kept', () {
    final line = [for (var i = 0; i < 200000; i++) LatLng(18 + i / 1e6, 73 + i / 1e6)];
    final shape = RouteShape.of([line])!;
    expect(shape.lines.single.length, lessThan(1200));
    expect(shape.lines.single.last.dy, closeTo(0, 1e-9));
  });

  testWidgets('every template fits every format', (tester) async {
    for (final trip in [
      activity(),
      activity(mode: TravelMode.walking, distanceM: 123456, lasted: const Duration(hours: 23)),
    ]) {
      for (final shape in [null, RouteShape.of(loop)]) {
        for (final template in ShareTemplate.values) {
          for (final format in ShareFormat.values) {
            await tester.pumpWidget(
              Directionality(
                textDirection: TextDirection.ltr,
                child: Center(
                  child: FittedBox(
                    child: ShareCard(
                      template: template,
                      format: format,
                      trip: trip,
                      shape: shape,
                      route: shape == null ? null : const TripRoute(loop, mapSource),
                    ),
                  ),
                ),
              ),
            );
            expect(tester.takeException(), isNull, reason: '$template $format');
            expect(tester.getSize(find.byType(ShareCard)), format.size);
          }
        }
      }
    }
  });

  testWidgets('the details and the picture show the same figures', (tester) async {
    final tracker = sharing(activity());
    await openTrip(tester, tracker);
    for (final text in ['8.50 km', '49:30', '10.3 km/h', '5:49 /km']) {
      expect(find.text(text), findsOneWidget);
    }
    await tester.tap(find.text('Share activity'));
    await tester.pumpAndSettle();
    final picture = find.byType(ShareCard).first;
    for (final text in ['8.50 km', '49:30', '10.3 km/h', '5:49 /km']) {
      expect(
        find.descendant(of: picture, matching: find.text(text, findRichText: true)),
        findsOneWidget,
        reason: text,
      );
    }
  });

  testWidgets('each format is shared in its size', (tester) async {
    final tracker = sharing(activity());
    await openShare(tester, tracker);
    for (final (name, size) in const [
      ('Square', Size(1080, 1080)),
      ('Portrait', Size(1080, 1350)),
      ('Story', Size(1080, 1920)),
    ]) {
      await tester.tap(find.text(name));
      await tester.pumpAndSettle();
      await share(tester, tracker);
      expect(tracker.calls.removeLast(), 'share track-sales-run-2027-01-02.png');
      expect(await sizeOf(tester, tracker.shared!), size);
    }
  });

  testWidgets('a walk is shared as a walk', (tester) async {
    final tracker = sharing(activity(mode: TravelMode.walking));
    await openShare(tester, tracker);
    expect(find.text('Morning walk'), findsWidgets);
    await share(tester, tracker);
    expect(tracker.calls.last, 'share track-sales-walk-2027-01-02.png');
  });

  testWidgets('the map shows the recorded route, and works without a background', (tester) async {
    final tracker = sharing(activity());
    keepMaps(tester);
    await openShare(tester, tracker);
    await tester.tap(find.text('Route map'));
    await tester.pump();
    expect(preview(tester).template, ShareTemplate.map);
    final drawn = tester.widget<PolylineLayer>(
      find.byWidgetPredicate((widget) => widget is PolylineLayer),
    );
    expect([for (final line in drawn.polylines) line.points], loop);
    // Tests have no connection.
    await share(tester, tracker);
    expect(tracker.calls.last, startsWith('share'));
    expect(find.byType(ShareMap), findsNothing);
    expect(find.textContaining('background could not be loaded'), findsOneWidget);
  });

  testWidgets('the picture waits for the background of the map, and has it', (tester) async {
    final before = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = before);
    final server = (await tester.runAsync(() => HttpServer.bind('127.0.0.1', 0)))!;
    addTearDown(() => server.close(force: true));
    var asked = 0;
    await tester.runAsync(() async {
      server.listen((request) async {
        asked++;
        await Future<void>.delayed(const Duration(milliseconds: 50));
        request.response.headers.contentType = ContentType('image', 'png');
        request.response.add(onePixel);
        await request.response.close();
      });
    });
    keepMaps(tester);
    final tracker = sharing(activity())
      ..source = MapSource(
        tileUrl: 'http://127.0.0.1:${server.port}/{z}/{x}/{y}.png',
        attribution: '© Test',
      );
    await openShare(tester, tracker);
    await tester.tap(find.text('Route map'));
    await tester.pump();
    await share(tester, tracker);
    expect(tracker.calls.last, startsWith('share'));
    expect(asked, greaterThan(0));
    expect(find.byType(ShareMap), findsOneWidget, reason: 'the background was not given up');
    // Connections are kept open for a while.
    await tester.pump(const Duration(seconds: 20));
  });

  testWidgets('without a route, the other templates remain', (tester) async {
    final tracker = sharing(activity())..lines = [];
    await openShare(tester, tracker);
    expect(find.text('Route map'), findsNothing);
    await tester.tap(find.text('Performance'));
    await tester.pumpAndSettle();
    expect(preview(tester).template, ShareTemplate.performance);
    await share(tester, tracker);
    expect(tracker.calls.last, startsWith('share'));
  });

  testWidgets('a route that cannot be loaded is explained and can be tried again', (tester) async {
    final tracker = sharing(activity());
    await openTrip(tester, tracker);
    tracker.failure = const TrackerException('Cannot reach the server.');
    await tester.tap(find.text('Share activity'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Cannot reach the server.'), findsOneWidget);
    tracker.failure = null;
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(find.text('Route map'), findsOneWidget);
  });

  testWidgets('sharing that fails is explained and can be tried again', (tester) async {
    final tracker = sharing(activity());
    await openShare(tester, tracker);
    tracker.failure = const TrackerException('The phone\'s storage is full.');
    await share(tester, tracker);
    expect(find.text('The phone\'s storage is full.'), findsOneWidget);
    expect(tester.widget<FilledButton>(find.byType(FilledButton)).onPressed, isNotNull);
  });

  testWidgets('a photo is asked for, and is then the background', (tester) async {
    final asked = <ImageSource>[];
    XFile? chosen;
    final tracker = sharing(activity());
    await openShare(
      tester,
      tracker,
      pick: (source) async {
        asked.add(source);
        return chosen;
      },
    );
    await tester.ensureVisible(find.text('Photo'));
    await tester.tap(find.text('Photo'));
    await tester.pumpAndSettle();
    expect(asked, [ImageSource.gallery]);
    expect(find.text('Share'), findsNothing, reason: 'nothing was chosen');
    chosen = XFile.fromData(onePixel, path: 'photo.png');
    await tester.tap(find.text('Choose photo'));
    for (var i = 0; i < 100 && find.text('Share').evaluate().isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump();
    }
    expect(preview(tester).photo, isNotNull);
    await share(tester, tracker);
    expect(tracker.calls.last, startsWith('share'));
  });

  testWidgets('only a finished walk or run can be shared', (tester) async {
    for (final trip in [activity(mode: TravelMode.driving), activity(lasted: null)]) {
      await openTrip(tester, sharing(trip));
      expect(find.text('View map'), findsOneWidget);
      expect(find.text('Share activity'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    }
    await openTrip(tester, sharing(activity(distanceM: 3)));
    expect(find.text('This trip is too short to share.'), findsOneWidget);
  });

  testWidgets('a run that was stopped shows its summary, and can be shared once uploaded', (
    tester,
  ) async {
    final started = DateTime.now().subtract(const Duration(minutes: 30));
    final tracker = FakeTracker(
      status(
        sessionId: 'A',
        sessionStartedAt: started,
        lastPointAt: DateTime.now(),
        travelMode: TravelMode.running,
        pending: 4,
      ),
    );
    tester.view.physicalSize = const Size(412, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(testApp(tracker));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Stop tracking'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Stop tracking').last);
    tracker.failure = null;
    tracker.history = [activity(lasted: null, distanceM: 10)];
    await tester.pumpAndSettle();
    expect(find.text('Trip details'), findsOneWidget);
    tracker.report(status(pending: 4));
    await tester.pumpAndSettle();
    expect(find.textContaining('waiting to be uploaded'), findsOneWidget);
    FilledButton button() => tester.widget(find.widgetWithText(FilledButton, 'Share activity'));
    expect(button().onPressed, isNull);

    tracker.history = [activity()];
    tracker.report(status());
    await tester.pumpAndSettle();
    expect(find.text('8.50 km'), findsOneWidget);
    expect(button().onPressed, isNotNull);
  });
}
