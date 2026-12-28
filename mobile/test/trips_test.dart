import 'dart:async';

import 'package:fieldtracker/src/tracking/tracker_platform.dart';
import 'package:fieldtracker/src/tracking/trip.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_tracker.dart';

Trip trip(String id, {bool ended = true, bool area = false}) => Trip.fromJson({
  'trip_id': id,
  'name': '2026-12-25_07-10_Rahul$id',
  'started_at': '2026-12-25T01:40:00Z',
  'ended_at': ended ? '2026-12-25T03:10:00Z' : null,
  'distance_m': 12340,
  'interval_seconds': 60,
  'device': 'Samsung SM-A546E',
  'points_used': 88,
  'points_not_used': 2,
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
    expect(find.text('12.34 km, in progress'), findsOneWidget);
    expect(find.text('12.34 km, 1 h 30 min'), findsOneWidget);

    await tester.tap(find.text('2026-12-25_07-10_RahulA'));
    await tester.pumpAndSettle();
    expect(find.text('Trip details'), findsOneWidget);
    expect(find.text('88'), findsOneWidget);
    expect(find.text('Samsung SM-A546E'), findsOneWidget);
    expect(tracker.calls, ['trips 0', 'trip A']);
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

  test('only the route of a finished trip is kept on the phone', () {
    expect(trip('A').routeVersion, '2026-12-25T03:10:00.000Z 88 2');
    expect(trip('A', ended: false).routeVersion, isNull);
  });
}
