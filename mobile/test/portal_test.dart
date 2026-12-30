import 'package:fieldtracker/src/portal/day_track.dart';
import 'package:fieldtracker/src/portal/portal_api.dart';
import 'package:fieldtracker/src/tracking/tracker_platform.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_tracker.dart';

const person = {
  'engineer_id': 'e1',
  'engineer': 'Asha Patil',
  'employee_code': 'SE-104',
  'region': 'West',
};
const tripRow = {
  ...person,
  'trip_id': 't1',
  'name': 'Client visits',
  'device': 'Samsung SM-A546E',
  'started_at': '2026-12-25T01:40:00Z',
  'ended_at': '2026-12-25T03:10:00Z',
  'status': 'ENDED',
  'interval_seconds': 5,
  'travel_mode': 'WALKING',
  'distance_m': 12340,
};
const map = {'tile_url': 'https://tiles.test/{z}/{x}/{y}.png', 'attribution': '© Test'};
const policy = {
  'interval_seconds': 60,
  'max_accuracy_m': 50.0,
  'stationary_radius_m': 25.0,
  'max_speed_mps': 55.0,
  'gap_threshold_seconds': 900,
  'foot_interval_seconds': 10,
  'walking_max_speed_mps': 11 / 3.6,
  'running_max_speed_mps': 25 / 3.6,
  'foot_gap_threshold_seconds': 90,
  'heartbeat_timeout_seconds': 1200,
  'max_future_skew_seconds': 300,
  'stop_radius_m': 100.0,
  'stop_seconds': 600,
  'long_stop_seconds': 3600,
  'low_coverage_percent': 80,
  'repeated_route_percent': 80,
};

Map<String, Object?> point(String time, double latitude, {bool gap = false, String trip = 't1'}) =>
    {
      'session_id': trip,
      'event_time': '2026-12-25T$time:00Z',
      'latitude': latitude,
      'longitude': 73.85,
      'status': 'ACCEPTED',
      'gap_before': gap,
    };

FakeTracker server({String role = 'ADMIN'}) {
  final tracker = FakeTracker(status(role: role));
  final live = {
    ...person,
    'status': 'MOVING',
    'live': true,
    'recorded_at': DateTime.now().toUtc().toIso8601String(),
    'latitude': 18.5,
    'longitude': 73.85,
    'speed_mps': 10,
    'battery_percent': 70,
    'today_distance_m': 4200,
    'photo_id': null,
    'trip_id': 't1',
    'trip_name': 'Client visits',
    'trip_started_at': '2026-12-25T01:40:00Z',
  };
  Object? Function(Map<String, String>, Map<String, Object?>?) say(Object? answer) =>
      (_, _) => answer;
  Object? Function(Map<String, String>, Map<String, Object?>?) page(List<Object?> items) =>
      say({'items': items, 'total': items.length});
  tracker.answers.addAll({
    'GET /me': say({
      'username': 'boss',
      'display_name': 'Boss',
      'role': role,
      'map': map,
      'regions': [
        {'region_id': 'r1', 'region_name': 'West'},
        {'region_id': 'r2', 'region_name': 'South'},
      ],
      'engineers': [
        {'engineer_id': 'e1', 'display_name': 'Asha Patil', 'employee_code': 'SE-104'},
      ],
      'alert_types': ['GPS_DISABLED'],
      'event_labels': {'GPS_DISABLED': 'GPS turned off'},
    }),
    'GET /engineer-photos': say({
      'items': [
        {'engineer_id': 'e1', 'photo_id': 'p1'},
      ],
    }),
    'GET /live': say({
      'items': [live],
    }),
    'GET /trips': page([tripRow]),
    'GET /trips/t1': say({
      ...tripRow,
      'points_used': 88,
      'points_not_used': 2,
      'area': null,
      'map': map,
      'matching': null,
      'photos': [
        {'photo_id': 'f1'},
      ],
    }),
    'GET /trips/t1/route': say({
      'lines': [
        [
          [18.5, 73.85],
          [18.51, 73.85],
        ],
      ],
      'kinds': ['GPS'],
      'matching': null,
    }),
    'GET /alerts': page([
      {
        ...person,
        'alert_id': 'a1',
        'occurred_at': '2026-12-25T02:00:00Z',
        'received_at': '2026-12-25T02:00:00Z',
        'device': 'Samsung',
        'alert_type': 'GPS_DISABLED',
        'severity': 'HIGH',
        'source_type': 'CONFIRMED',
        'delayed': false,
        'status': 'OPEN',
      },
    ]),
    'PATCH /alerts/a1': say({
      'status': 'ACKNOWLEDGED',
      'acknowledged_at': '2026-12-25T04:00:00Z',
      'acknowledged_by': 'Boss',
    }),
    'GET /routes': say({
      'distance_m': 2500,
      'trips': [tripRow],
      'points': [point('02:00', 18.5), point('02:10', 18.51), point('02:30', 18.53, gap: true)],
      'stops': <Object?>[],
    }),
    'GET /devices': say({
      'items': [
        {
          ...person,
          'status': 'TRACKING',
          'device_id': 'd1',
          'manufacturer': 'Samsung',
          'model': 'A54',
          'android_version': '15',
          'app_version': '0.11.0',
          'battery_percent': 70,
          'today_distance_m': 4200,
          'open_alerts': 1,
        },
      ],
    }),
    for (final report in ['daily-distance', 'tracking-health', 'daily-activity'])
      'GET /reports/$report': page([
        {
          ...person,
          'date': '2026-12-25',
          'distance_m': 12340,
          'success_rate': 91.5,
          'device': 'Samsung',
          'stop_count': 2,
          'long_stop': true,
        },
      ]),
    'GET /reports/monthly-region-distance': page([
      {'region': 'West', 'engineers': 3, 'distance_m': 500000},
    ]),
    'GET /reports/engineer-activity': page([
      {...person, 'period': '2026-12-21', 'days': 4, 'distance_m': 5000, 'long_stop_days': 2},
    ]),
    'GET /logs': page([
      {
        ...person,
        'code': 'GPS_DISABLED',
        'occurred_at': '2026-12-25T02:00:00Z',
        'received_at': '2026-12-25T02:00:00Z',
        'details': {'reason': 'USER'},
        'device': 'Samsung',
      },
    ]),
    'GET /admin/users': say({
      'items': [
        {
          'user_id': 'u1',
          'username': 'asha',
          'display_name': 'Asha Patil',
          'role': 'ENGINEER',
          'status': 'ACTIVE',
          'employee_code': 'SE-104',
          'engineer_type': 'SALES',
          'region_id': 'r1',
          'region_ids': <Object?>[],
        },
        {
          'user_id': 'u2',
          'username': 'boss',
          'display_name': 'Boss',
          'role': 'ADMIN',
          'status': 'ACTIVE',
          'region_ids': <Object?>[],
        },
      ],
    }),
    'POST /admin/users': say(const <String, Object?>{}),
    'PATCH /admin/users/u1': say(const <String, Object?>{}),
    'GET /admin/regions': say({
      'items': [
        {'region_id': 'r1', 'region_name': 'West', 'region_code': 'W', 'parent_region_id': 'r2'},
      ],
    }),
    'PUT /admin/regions/r1': say(const <String, Object?>{}),
    'GET /admin/devices': say({
      'items': [
        {
          'device_id': 'd1',
          'engineer': 'Asha Patil',
          'employee_code': 'SE-104',
          'manufacturer': 'Samsung',
          'model': 'A54',
          'android_version': '15',
          'app_version': '0.11.0',
          'registered_at': '2026-12-20T02:00:00Z',
          'status': 'ACTIVE',
        },
      ],
    }),
    'PATCH /admin/devices/d1': say({'status': 'REVOKED'}),
    'GET /admin/tracking-policy': say(policy),
    'PUT /admin/tracking-policy': (_, body) => body,
  });
  return tracker;
}

void main() {
  Future<void> open(WidgetTester tester, FakeTracker tracker, [String? page]) async {
    tester.view.physicalSize = const Size(412, 2600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(testApp(tracker));
    await tester.pumpAndSettle();
    if (page == null) return;
    await tester.tap(find.text('More'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, page));
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, Finder what) async {
    await tester.ensureVisible(what);
    await tester.tap(what);
    await tester.pumpAndSettle();
  }

  Future<void> choose(WidgetTester tester, String menu, String option) async {
    await tap(tester, find.byTooltip(menu));
    await tap(tester, find.text(option).last);
  }

  testWidgets('an administrator sees everyone live and is not tracked', (tester) async {
    final tracker = server();
    await open(tester, tracker);
    expect(find.text('Live map'), findsOneWidget);
    expect(find.text('Start tracking'), findsNothing);
    await tap(tester, find.text('Asha Patil'));
    expect(find.text('Client visits'), findsOneWidget);
    expect(find.text('36 km/h'), findsOneWidget);
    expect(find.text('4.20 km'), findsOneWidget);

    tracker.calls.clear();
    await tester.pump(const Duration(seconds: 5));
    await tester.pump();
    expect(tracker.calls, ['GET /live?tracking=true']);
    await tap(tester, find.text('Trips'));
    tracker.calls.clear();
    await tester.pump(const Duration(seconds: 30));
    expect(tracker.calls, isEmpty, reason: 'nobody looks at the live map');
  });

  testWidgets('a lost connection is told above the last positions', (tester) async {
    final tracker = server();
    await open(tester, tracker);
    expect(find.textContaining('Live, '), findsOneWidget);
    tracker.failure = const TrackerException('Cannot reach the server.');
    await tester.pump(const Duration(seconds: 5));
    await tester.pump();
    expect(find.textContaining('last known positions'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a manager has no administration', (tester) async {
    await open(tester, server(role: 'MANAGER'));
    await tap(tester, find.text('More'));
    expect(find.text('Manager'), findsOneWidget);
    expect(find.text('Reports'), findsOneWidget);
    for (final page in ['Users', 'Phones', 'Regions', 'Tracking settings']) {
      expect(find.text(page), findsNothing);
    }
  });

  testWidgets('signing out asks first', (tester) async {
    final tracker = server();
    await open(tester, tracker);
    await tap(tester, find.text('More'));
    await tap(tester, find.text('Sign out'));
    await tap(tester, find.text('Cancel'));
    expect(tracker.calls, isNot(contains('signOut')));
    await tap(tester, find.text('Sign out'));
    await tap(tester, find.widgetWithText(FilledButton, 'Sign out'));
    expect(tracker.calls, contains('signOut'));
  });

  testWidgets('without a connection it can be tried again or left', (tester) async {
    final tracker = server()..failure = const TrackerException('Cannot reach the server.');
    await open(tester, tracker);
    expect(find.text('Cannot reach the server.'), findsOneWidget);
    expect(find.byTooltip('Sign out'), findsOneWidget);
    tracker.failure = null;
    await tap(tester, find.text('Try again'));
    expect(find.text('Live map'), findsOneWidget);
  });

  testWidgets('trips of everyone are filtered by date, region and engineer', (tester) async {
    final tracker = server();
    await open(tester, tracker);
    await tap(tester, find.text('Trips'));
    expect(find.text('Client visits'), findsOneWidget);
    expect(find.textContaining('Asha Patil • '), findsOneWidget);
    await choose(tester, 'Choose dates', 'Today');
    await choose(tester, 'Choose a region', 'West');
    await tap(tester, find.text('All engineers'));
    await tap(tester, find.text('Asha Patil'));
    final day = DateTime.now().toIso8601String().substring(0, 10);
    expect(
      tracker.calls.last,
      'GET /trips?engineer_id=e1&region_id=r1&from_date=$day&to_date=$day&limit=50',
    );
  });

  testWidgets('a trip of somebody else can be looked at but not changed', (tester) async {
    final tracker = server();
    await open(tester, tracker);
    await tap(tester, find.text('Trips'));
    await tap(tester, find.text('Client visits'));
    expect(find.text('88'), findsOneWidget);
    expect(find.byTooltip('Change name'), findsNothing);
    expect(find.text('Add photo'), findsNothing);
    expect(tracker.calls, contains('picture /trips/t1/photos/f1'));
    await tap(tester, find.byType(Image).last);
    expect(find.text('Photo 1 of 1'), findsOneWidget);
    expect(find.byTooltip('Delete photo'), findsNothing);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tap(tester, find.text('View map'));
    expect(find.byType(FlutterMap), findsOneWidget);
    expect(find.text('Start'), findsOneWidget);
    expect(tracker.calls, isNot(contains('sync')));
  });

  testWidgets('an alert is acknowledged once and stays in place', (tester) async {
    final tracker = server();
    await open(tester, tracker);
    await tap(tester, find.text('Alerts'));
    expect(find.text('GPS turned off'), findsOneWidget);
    await tap(tester, find.text('Acknowledge'));
    expect(tracker.calls, contains('PATCH /alerts/a1 {"status":"ACKNOWLEDGED"}'));
    expect(find.text('Acknowledge'), findsNothing);
    expect(find.textContaining('Boss, '), findsOneWidget);
  });

  testWidgets('a day is played and jumps over what is not known', (tester) async {
    final tracker = server();
    await open(tester, tracker, 'Engineers');
    expect(find.text('Samsung A54'), findsOneWidget);
    await tap(tester, find.text('Asha Patil'));
    expect(find.textContaining('2.50 km'), findsOneWidget);
    await tester.tap(find.byTooltip('Play'));
    // Two seconds are ten minutes of the day, then the gap follows.
    await tester.pump(const Duration(milliseconds: 2500));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byTooltip('Play'), findsOneWidget, reason: 'the last point has been reached');
  });

  testWidgets('each report and insight can be read and exported', (tester) async {
    final tracker = server();
    await open(tester, tracker, 'Reports');
    expect(find.text('12.34 km'), findsOneWidget);
    await choose(tester, 'Choose a report', 'Tracking health');
    expect(find.text('91.5%'), findsOneWidget);
    await choose(tester, 'Choose a report', 'Monthly by region');
    final month = DateTime.now().toIso8601String().substring(0, 7);
    expect(tracker.calls.last, 'GET /reports/monthly-region-distance?month=$month&limit=50');
    expect(find.text('500.00 km'), findsOneWidget);
    await choose(tester, 'Export', 'Export as Excel');
    expect(
      tracker.calls.last,
      'export monthly-region-distance_$month.xlsx '
      '{"month":"$month","report":"monthly-region-distance","format":"xlsx"}',
    );
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tap(tester, find.text('Insights'));
    expect(find.text('Long stop'), findsOneWidget);
    await choose(tester, 'Choose a report', 'Compare engineers');
    expect(find.text('Long stop: 2 days'), findsOneWidget);
    expect(tracker.calls, contains(contains('/engineer-activity?')));
    expect(tracker.calls, contains(contains('period=week')));
  });

  testWidgets('logs show what was reported', (tester) async {
    await open(tester, server(), 'Logs');
    expect(find.text('GPS turned off'), findsOneWidget);
    expect(find.text('USER'), findsOneWidget);
  });

  testWidgets('a user is added with what their role needs', (tester) async {
    final tracker = server();
    await open(tester, tracker, 'Users');
    await tap(tester, find.text('Add user'));
    await tap(tester, find.text('Save'));
    expect(find.text('Fill in this field.'), findsNWidgets(3));
    expect(find.text('Use at least 10 characters.'), findsOneWidget);
    Future<void> fill(String label, String text) =>
        tester.enterText(find.widgetWithText(TextFormField, label), text);
    await fill('Username', 'ravi');
    await fill('Full name', 'Ravi Rao');
    await fill('Employee code', 'SE-9');
    await fill('Password', 'long enough');
    await tap(tester, find.text('Save'));
    expect(
      tracker.calls,
      contains(
        'POST /admin/users {"display_name":"Ravi Rao","password":"long enough",'
        '"employee_code":"SE-9","engineer_type":"SERVICE","region_id":null,'
        '"username":"ravi","role":"ENGINEER"}',
      ),
    );
    expect(find.text('Saved.'), findsOneWidget);
  });

  testWidgets('what the server refuses is told in the form', (tester) async {
    final tracker = server();
    await open(tester, tracker, 'Users');
    await tap(tester, find.text('Asha Patil'));
    tracker.failure = const TrackerException('Another engineer already has this employee code.');
    await tap(tester, find.text('Save'));
    expect(find.text('Another engineer already has this employee code.'), findsOneWidget);
    expect(
      tracker.calls.last,
      'PATCH /admin/users/u1 {"display_name":"Asha Patil","employee_code":"SE-104",'
      '"engineer_type":"SALES","region_id":"r1","status":"ACTIVE"}',
    );
  });

  testWidgets('administrators cannot disable themselves', (tester) async {
    await open(tester, server(), 'Users');
    await tap(tester, find.text('Boss'));
    expect(find.text('Status'), findsNothing);
  });

  testWidgets('a phone is deactivated after a question', (tester) async {
    final tracker = server();
    await open(tester, tracker, 'Phones');
    await tap(tester, find.text('Deactivate'));
    expect(find.text('Deactivate this phone?'), findsOneWidget);
    await tap(tester, find.widgetWithText(FilledButton, 'Deactivate'));
    expect(tracker.calls.last, 'PATCH /admin/devices/d1 {"status":"REVOKED"}');
    expect(find.text('No phones found.'), findsOneWidget, reason: 'only active ones are listed');
  });

  testWidgets('a region is changed', (tester) async {
    final tracker = server();
    await open(tester, tracker, 'Regions');
    expect(find.text('W • part of South'), findsOneWidget);
    await tap(tester, find.text('West'));
    await tester.enterText(find.widgetWithText(TextFormField, 'Name'), 'West India');
    await tap(tester, find.text('Save'));
    expect(
      tracker.calls,
      contains(
        'PUT /admin/regions/r1 '
        '{"region_name":"West India","region_code":"W","parent_region_id":"r2"}',
      ),
    );
  });

  testWidgets('only changed tracking settings are sent differently', (tester) async {
    final tracker = server();
    Map<String, Object?>? sent;
    tracker.answers['PUT /admin/tracking-policy'] = (_, body) => sent = body;
    await open(tester, tracker, 'Tracking settings');
    Finder field(String label) => find.widgetWithText(TextFormField, label);
    await tester.enterText(field('Shortest stop (minutes)'), '1');
    await tap(tester, find.text('Save'));
    expect(find.text('Enter a number from 2 to 240.'), findsOneWidget);
    expect(sent, isNull);
    await tester.enterText(field('Shortest stop (minutes)'), '15');
    await tap(tester, find.text('Save'));
    expect(sent, {...policy, 'stop_seconds': 900});
  });

  test('the route of a day is split where it is not known', () {
    final track = DayTrack(<Json>[
      point('02:00', 18.0),
      point('02:10', 19.0),
      {...point('02:15', 40), 'status': 'REJECTED'},
      point('02:30', 20.0, gap: true),
      point('02:40', 21.0, trip: 't2'),
    ]);
    DateTime at(String time) => DateTime.parse('2026-12-25T$time:00Z').toLocal();
    expect(track.stretches.map((s) => s.length), [2, 1, 1]);
    expect(track.placeAt(at('02:05'))!.latitude, closeTo(18.5, 1e-9));
    expect(track.placeAt(at('02:20')), isNull);
    expect(track.advance(at('02:05'), const Duration(minutes: 10)), at('02:30'));
    expect(track.advance(at('02:35'), const Duration(hours: 1)), at('02:40'));
    expect(track.placeAt(at('02:40')), const LatLng(21, 73.85));
  });
}
