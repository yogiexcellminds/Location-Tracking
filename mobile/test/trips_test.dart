import 'dart:async';

import 'package:fieldtracker/src/tracking/extra.dart';
import 'package:fieldtracker/src/tracking/tracker_platform.dart';
import 'package:fieldtracker/src/tracking/tracker_status.dart';
import 'package:fieldtracker/src/tracking/trip.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_tracker.dart';

Matching matching(String status, {bool isFinal = true}) => Matching(
  status: status,
  isFinal: isFinal,
  distanceM: 12000,
  matchedDistanceM: status == 'MATCHED' ? 12000 : 0,
);

Trip trip(String id, {bool ended = true, bool area = false, bool? matched}) => Trip.fromJson({
  'trip_id': id,
  'name': '2026-12-25_07-10_Rahul$id',
  'started_at': '2026-12-25T01:40:00Z',
  'ended_at': ended ? '2026-12-25T03:10:00Z' : null,
  'distance_m': 12340,
  'interval_seconds': 60,
  'device': 'Samsung SM-A546E',
  'points_used': 88,
  'points_not_used': 2,
  'travel_mode': 'DRIVING',
  if (matched != null)
    'matching': {
      'status': matched ? 'MATCHED' : 'PENDING',
      'final': matched,
      'distance_m': 12000,
      'matched_distance_m': matched ? 12000 : 0,
      'matched_at': matched ? '2026-12-25T03:11:00Z' : null,
    },
  if (area) ...{
    'area': [
      [18.5, 73.85],
      [18.54, 73.86],
    ],
    'map': {'tile_url': mapSource.tileUrl, 'attribution': mapSource.attribution},
  },
});

void main() {
  Future<void> open(WidgetTester tester, FakeTracker tracker) async {
    tester.view.physicalSize = const Size(412, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(testApp(tracker));
    await tester.pumpAndSettle();
    await tester.tap(find.text('My trips'));
    await tester.pumpAndSettle();
  }

  testWidgets('a trip opens from the list with its details', (tester) async {
    final tracker = FakeTracker(status())..history = [trip('B', ended: false), trip('A')];
    await open(tester, tracker);
    expect(find.text('12.34 km'), findsNWidgets(2));
    expect(find.text('In progress'), findsOneWidget);
    expect(find.text('1 h 30 min'), findsOneWidget);
    expect(find.text('2 trips recorded • December 2026'), findsOneWidget);

    await tester.tap(find.text('2026-12-25_07-10_RahulA'));
    await tester.pumpAndSettle();
    expect(find.text('Trip details'), findsOneWidget);
    expect(find.text('88'), findsOneWidget);
    expect(find.text('Samsung SM-A546E'), findsOneWidget);
    expect(tracker.calls, ['trips 0', 'trip A']);
  });

  testWidgets('the trips of one way of travelling can be shown by themselves', (tester) async {
    final tracker = FakeTracker(status())
      ..pageSize = 1
      ..history = [trip('B'), trip('A')];
    await open(tester, tracker);
    expect(find.text('1 latest trip • December 2026'), findsOneWidget);
    Future<void> choose(String option) async {
      await tester.tap(find.byTooltip('Choose which trips to show'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(option).last);
      await tester.pumpAndSettle();
    }

    await choose('Walking');
    expect(find.text('2026-12-25_07-10_RahulB'), findsNothing);
    expect(find.text('None of the trips shown here is by walking.'), findsOneWidget);
    expect(find.text('Show older trips'), findsOneWidget, reason: 'an older one may fit');
    await choose('Driving');
    expect(find.text('2026-12-25_07-10_RahulB'), findsOneWidget);
    await choose('All trips');
    expect(find.text('2026-12-25_07-10_RahulB'), findsOneWidget);
  });

  testWidgets('the list says how each trip was made, if that is known', (tester) async {
    Trip by(String id, TravelMode? mode) => Trip(
      id: id,
      name: 'Trip $id',
      startedAt: DateTime(2026, 12, 25, 7),
      endedAt: DateTime(2026, 12, 25, 8),
      distanceM: 5000,
      intervalSeconds: 10,
      phone: null,
      travelMode: mode,
    );
    final tracker = FakeTracker(status())
      ..history = [for (final mode in TravelMode.values) by(mode.name, mode), by('old', null)];
    await open(tester, tracker);
    Finder within(String name, Finder what) => find.descendant(
      of: find.ancestor(of: find.text('Trip $name'), matching: find.byType(Card)),
      matching: what,
    );
    for (final (mode, icon) in [
      (TravelMode.walking, Icons.directions_walk),
      (TravelMode.running, Icons.directions_run),
      (TravelMode.driving, Icons.directions_car_outlined),
    ]) {
      expect(within(mode.name, find.text(mode.label)), findsOneWidget);
      expect(within(mode.name, find.byIcon(icon)), findsOneWidget);
      expect(within('old', find.text(mode.label)), findsNothing);
    }
    expect(within('old', find.text('5.00 km')), findsOneWidget);
  });

  testWidgets('older trips are added below', (tester) async {
    final tracker = FakeTracker(status())
      ..pageSize = 1
      ..history = [trip('B'), trip('A')];
    await open(tester, tracker);
    expect(find.text('2026-12-25_07-10_RahulA'), findsNothing);
    await tester.tap(find.text('Show older trips'));
    await tester.pumpAndSettle();
    expect(find.text('2026-12-25_07-10_RahulB'), findsOneWidget);
    expect(find.text('2026-12-25_07-10_RahulA'), findsOneWidget);
    expect(find.text('Show older trips'), findsNothing);
  });

  testWidgets('being offline is explained and can be retried', (tester) async {
    final tracker = FakeTracker(status(pending: 3))
      ..failure = const TrackerException('Cannot reach the server.');
    await open(tester, tracker);
    expect(find.text('Cannot reach the server.'), findsOneWidget);
    expect(find.textContaining('still on this phone'), findsOneWidget);
    tracker.failure = null;
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(find.textContaining('No trips yet'), findsOneWidget);
  });

  Future<void> openMap(WidgetTester tester, FakeTracker tracker) async {
    await open(tester, tracker);
    await tester.tap(find.text('2026-12-25_07-10_RahulA'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('View map'));
    await tester.pumpAndSettle();
  }

  testWidgets('a trip is drawn on the map, each known stretch by itself', (tester) async {
    final tracker = FakeTracker(status())
      ..history = [trip('A')]
      ..lines = const [
        [LatLng(18.50, 73.85), LatLng(18.51, 73.85)],
        [LatLng(18.53, 73.86), LatLng(18.54, 73.86)],
      ];
    await openMap(tester, tracker);
    expect(tracker.calls.last, 'route A');
    final drawn = tester.widget<PolylineLayer>(find.byType(PolylineLayer)).polylines;
    expect(drawn.map((line) => line.points), containsAll(tracker.lines));
    expect(find.text('Start'), findsOneWidget);
    expect(find.text('End'), findsOneWidget);
    expect(find.text('© Test'), findsOneWidget);
  });

  testWidgets('a trip with one point or none still opens', (tester) async {
    final tracker = FakeTracker(status())
      ..history = [trip('A')]
      ..lines = const [
        [LatLng(18.50, 73.85)],
      ];
    await openMap(tester, tracker);
    expect(find.byType(FlutterMap), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();

    tracker.lines = [];
    await tester.tap(find.text('View map'));
    await tester.pumpAndSettle();
    expect(find.textContaining('No locations'), findsOneWidget);
  });

  testWidgets('the map is shown before the route has arrived', (tester) async {
    final tracker = FakeTracker(status())
      ..history = [trip('A', area: true)]
      ..routeArrives = Completer()
      ..lines = const [
        [LatLng(18.50, 73.85), LatLng(18.54, 73.86)],
      ];
    await open(tester, tracker);
    await tester.tap(find.text('2026-12-25_07-10_RahulA'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('View map'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    final map = find.byType(FlutterMap);
    expect(map, findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(find.text('Start'), findsNothing);
    final before = tester.state(map);

    tracker.routeArrives!.complete();
    await tester.pumpAndSettle();
    expect(find.text('Start'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(tester.state(map), same(before), reason: 'the map stays where the engineer moved it');
  });

  List<Polyline> drawn(WidgetTester tester) =>
      tester.widget<PolylineLayer>(find.byType(PolylineLayer)).polylines;

  testWidgets('parts that are not on roads look different and are explained', (tester) async {
    final tracker = FakeTracker(status())
      ..history = [trip('A', matched: true)]
      ..matching = matching('PARTLY_MATCHED')
      ..onRoads = [true, false]
      ..lines = const [
        [LatLng(18.50, 73.85), LatLng(18.51, 73.85)],
        [LatLng(18.51, 73.85), LatLng(18.52, 73.86)],
      ];
    await openMap(tester, tracker);
    final lines = drawn(tester);
    expect(lines, hasLength(2), reason: 'no gap where the lines touch');
    expect(lines[0].color, isNot(lines[1].color));
    expect(find.textContaining('Orange connects recorded locations'), findsOneWidget);
  });

  testWidgets('recorded points are never shown as a matched route', (tester) async {
    for (final (state, words) in [
      ('PENDING', 'still being looked for'),
      ('FAILED', 'could not be looked for'),
      ('NOT_MATCHED', 'No road or path fits'),
    ]) {
      final tracker = FakeTracker(status())
        ..history = [trip('A')]
        ..matching = matching(state)
        ..onRoads = [false]
        ..lines = const [
          [LatLng(18.50, 73.85), LatLng(18.51, 73.85)],
        ];
      await openMap(tester, tracker);
      expect(find.textContaining(words), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    }
  });

  bool latestIsVisible(WidgetTester tester) {
    final map = tester.widget<FlutterMap>(find.byType(FlutterMap));
    final latest = drawn(tester).last.points.last;
    return map.mapController!.camera.visibleBounds.contains(latest);
  }

  testWidgets('a map the engineer has moved away is left there', (tester) async {
    final tracker = FakeTracker(status())
      ..history = [trip('A', ended: false)]
      ..matching = matching('MATCHED', isFinal: false)
      ..onRoads = [true]
      ..lines = const [
        [LatLng(18.50, 73.85), LatLng(18.51, 73.85)],
      ];
    await openMap(tester, tracker);
    final map = tester.widget<FlutterMap>(find.byType(FlutterMap)).mapController!;
    map.move(const LatLng(18.4, 73.7), 17);
    tracker.lines = const [
      [LatLng(18.50, 73.85), LatLng(18.53, 73.85)],
    ];
    await tester.pump(const Duration(seconds: 15));
    await tester.pump();
    expect(map.camera.center.latitude, closeTo(18.4, 0.001));
    expect(find.textContaining('Orange connects'), findsOneWidget);
  });

  testWidgets('during a trip the map follows by itself and stays where it is', (tester) async {
    final tracker = FakeTracker(status())
      ..history = [trip('A', ended: false)]
      ..matching = matching('PENDING', isFinal: false)
      ..onRoads = [false]
      ..lines = const [
        [LatLng(18.50, 73.85), LatLng(18.51, 73.85)],
      ];
    await openMap(tester, tracker);
    final before = tester.state(find.byType(FlutterMap));
    tracker.calls.clear();
    tracker
      ..matching = matching('MATCHED', isFinal: false)
      ..onRoads = [true]
      ..lines = const [
        [LatLng(18.50, 73.85), LatLng(18.53, 73.85)],
      ];
    await tester.pump(const Duration(seconds: 15));
    await tester.pump();
    expect(tracker.calls, ['sync', 'route A']);
    expect(drawn(tester).single.points.last, const LatLng(18.53, 73.85));
    expect(tester.state(find.byType(FlutterMap)), same(before));
    expect(latestIsVisible(tester), isTrue, reason: 'the map follows');

    tracker.failure = const TrackerException('Cannot reach the server.');
    await tester.pump(const Duration(seconds: 15));
    await tester.pump();
    expect(find.byType(FlutterMap), findsOneWidget, reason: 'offline keeps the last route');

    tracker.failure = null;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tracker.calls.clear();
    await tester.pump(const Duration(seconds: 60));
    expect(tracker.calls, isEmpty, reason: 'nobody is looking');
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  });

  testWidgets('a finished route is not fetched again', (tester) async {
    final tracker = FakeTracker(status())
      ..history = [trip('A', matched: true)]
      ..matching = matching('MATCHED')
      ..onRoads = [true]
      ..lines = const [
        [LatLng(18.50, 73.85), LatLng(18.51, 73.85)],
      ];
    await open(tester, tracker);
    await tester.tap(find.text('2026-12-25_07-10_RahulA'));
    await tester.pumpAndSettle();
    expect(find.text('12.34 km'), findsOneWidget, reason: 'the reported distance stays');
    expect(find.text('12.00 km'), findsOneWidget);
    expect(find.text('Driving'), findsOneWidget);
    await tester.tap(find.text('View map'));
    await tester.pumpAndSettle();
    tracker.calls.clear();
    await tester.pump(const Duration(minutes: 1));
    expect(tracker.calls, isEmpty);
  });

  testWidgets('the trips of chosen dates are asked for', (tester) async {
    final today = DateTime.now();
    Trip at(String id, DateTime start) => Trip(
      id: id,
      name: 'Trip $id',
      startedAt: start,
      endedAt: start.add(const Duration(minutes: 5)),
      distanceM: 100,
      intervalSeconds: 5,
      phone: 'Phone',
    );
    final yesterday = DateUtils.addDaysToDate(today, -1);
    final tracker = FakeTracker(
      // Recorded on this phone, and not known to the server yet.
      status(recentTrips: [at('N', DateUtils.dateOnly(today).add(const Duration(minutes: 1)))]),
    )..history = [at('Y', yesterday), at('O', DateUtils.addDaysToDate(today, -20))];
    await open(tester, tracker);
    Future<void> choose(String option) async {
      await tester.tap(find.byTooltip('Choose dates'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(option).last);
      await tester.pumpAndSettle();
    }

    expect(find.textContaining('Trip '), findsNWidgets(3));
    await choose('Yesterday');
    final day = yesterday.toIso8601String().substring(0, 10);
    expect(tracker.calls.last, 'trips 0 $day $day');
    expect(find.text('Trip Y'), findsOneWidget);
    expect(find.text('Trip N'), findsNothing, reason: 'it started today');
    await choose('Today');
    expect(find.text('Trip N'), findsOneWidget);
    expect(find.text('Trip Y'), findsNothing);
    await choose('Last 7 days');
    expect(find.text('Trip N'), findsOneWidget);
    expect(find.text('Trip Y'), findsOneWidget);
    expect(find.text('Trip O'), findsNothing);
    await choose('All dates');
    expect(tracker.calls.last, 'trips 0');
    expect(find.textContaining('Trip '), findsNWidgets(3));
  });

  group('a new trip name', () {
    const old = '2026-12-25_07-10_RahulA';

    Future<void> rename(WidgetTester tester, String name) async {
      await tester.tap(find.byTooltip('Change name'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), name);
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
    }

    testWidgets('is on every screen at once and stays after the upload', (tester) async {
      final tracker = FakeTracker(status())
        ..history = [trip('A', area: true)]
        ..lines = const [
          [LatLng(18.50, 73.85), LatLng(18.51, 73.85)],
        ];
      await open(tester, tracker);
      await tester.tap(find.text(old));
      await tester.pumpAndSettle();
      await rename(tester, 'Client visits');
      expect(find.text('Client visits'), findsOneWidget, reason: 'before the phone reports it');

      tracker.report(status(extras: const [Extra(ExtraKind.tripName, 'A', name: 'Client visits')]));
      await tester.pumpAndSettle();
      // Uploaded, but the answer to the next request is lost.
      tracker.failure = const TrackerException('Cannot reach the server.');
      tracker.report(status());
      await tester.pumpAndSettle();
      expect(find.text('Client visits'), findsOneWidget);
      expect(find.text(old), findsNothing);

      tracker.failure = null;
      await tester.tap(find.text('View map'));
      await tester.pumpAndSettle();
      expect(find.text('Client visits'), findsOneWidget, reason: 'the title of the map');
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('Client visits'), findsOneWidget, reason: 'the list, without a refresh');
      expect(find.text(old), findsNothing);
    });

    testWidgets('gives way to a later one from the server', (tester) async {
      final tracker = FakeTracker(status())..history = [trip('A')];
      await open(tester, tracker);
      await tester.tap(find.text(old));
      await tester.pumpAndSettle();
      await rename(tester, 'First');
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('First'), findsOneWidget);
      await tester.tap(find.byTooltip('Refresh'));
      await tester.pumpAndSettle();
      expect(find.text(old), findsOneWidget, reason: 'renamed again on another phone');
    });

    testWidgets('is not kept when the phone could not store it', (tester) async {
      final tracker = FakeTracker(status())..history = [trip('A')];
      await open(tester, tracker);
      await tester.tap(find.text(old));
      await tester.pumpAndSettle();
      tracker.failure = const TrackerException('The storage is full.');
      await rename(tester, 'Lost');
      expect(find.text(old), findsOneWidget);
      expect(find.text('Lost'), findsNothing);
    });
  });

  test('only the route of a finished trip is kept on the phone', () {
    expect(trip('A').routeVersion, '2026-12-25T03:10:00.000Z 88 2');
    expect(trip('A', ended: false).routeVersion, isNull);
    expect(trip('A', matched: false).routeVersion, isNull);
    expect(trip('A', matched: true).routeVersion, endsWith(' 88 2 2026-12-25T03:11:00Z'));
  });

  testWidgets('the home page shows the latest trip', (tester) async {
    tester.view.physicalSize = const Size(412, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final tracker = FakeTracker(status())
      ..history = [trip('B'), trip('A')]
      ..lines = [
        const [LatLng(18.5, 73.85), LatLng(18.54, 73.86)],
      ];
    await tester.pumpWidget(testApp(tracker, asksForLatest: true));
    await tester.pumpAndSettle();
    expect(find.text('2026-12-25_07-10_RahulB'), findsOneWidget);
    expect(find.text('12.34 km • 1 h 30 min'), findsOneWidget);
    expect(tracker.calls, ['trips 0']);

    // Records come and go during a trip. That is no reason to ask again.
    final started = DateTime.now();
    final running = Trip.fromPhone({
      'id': 'N',
      'startedAt': started.millisecondsSinceEpoch,
      'intervalSeconds': 60,
      'travelMode': 'WALKING',
    });
    TrackerStatus during(int pending) => status(
      sessionId: 'N',
      sessionStartedAt: started,
      lastPointAt: started,
      pending: pending,
      recentTrips: [running],
    );
    for (final pending in [0, 3, 0, 2]) {
      tracker.report(during(pending));
      await tester.pumpAndSettle();
    }
    expect(find.textContaining('In progress'), findsOneWidget);
    expect(find.text('2026-12-25_07-10_RahulB'), findsNothing);
    expect(tracker.calls, ['trips 0', 'trips 0'], reason: 'once more as the trip started');
  });

  testWidgets('without a connection the phone\'s own latest trip is shown', (tester) async {
    tester.view.physicalSize = const Size(412, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final own = Trip.fromPhone({
      'id': 'N',
      'startedAt': DateTime(2026, 12, 28, 9).millisecondsSinceEpoch,
      'endedAt': DateTime(2026, 12, 28, 10).millisecondsSinceEpoch,
      'intervalSeconds': 60,
    });
    final tracker = FakeTracker(status(recentTrips: [own], online: false))
      ..failure = const TrackerException('Cannot reach the server.');
    await tester.pumpWidget(testApp(tracker, asksForLatest: true));
    await tester.pumpAndSettle();
    expect(find.text('Distance follows after upload • 1 h 0 min'), findsOneWidget);
  });
}
