import 'dart:async';

import 'package:fieldtracker/src/app.dart';
import 'package:fieldtracker/src/tracking/tracker_platform.dart';
import 'package:fieldtracker/src/tracking/tracker_status.dart';
import 'package:fieldtracker/src/tracking/trip.dart';
import 'package:flutter/widgets.dart';
import 'package:latlong2/latlong.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

const mapSource = MapSource(tileUrl: 'https://tiles.test/{z}/{x}/{y}.png', attribution: '© Test');

class FakeTracker implements TrackerPlatform {
  FakeTracker(this.current);

  TrackerStatus current;
  final calls = <String>[];
  TrackerException? failure;
  List<Trip> history = [];
  int pageSize = 30;

  Future<void> _record(String call) async {
    calls.add(call);
    if (failure case final failure?) throw failure;
  }

  @override
  Stream<TrackerStatus> get status => Stream.value(current);
  @override
  Future<void> signIn(String username, String password) => _record('signIn $username');
  @override
  Future<void> signOut() => _record('signOut');
  @override
  Future<void> startTracking(TravelMode mode) => _record('start ${mode.code}');
  @override
  Future<void> stopTracking() => _record('stop');
  @override
  Future<void> chooseInterval(int? seconds) => _record('interval $seconds');
  @override
  Future<void> sync() => _record('sync');
  @override
  Future<void> refresh() async {}
  @override
  Future<TripPage> trips({int offset = 0}) async {
    await _record('trips $offset');
    final rest = history.skip(offset);
    return TripPage(rest.take(pageSize).toList(), more: rest.length > pageSize);
  }

  @override
  Future<Trip> trip(String id) async {
    await _record('trip $id');
    return history.firstWhere((trip) => trip.id == id);
  }

  List<List<LatLng>> lines = [];
  List<bool> onRoads = [];
  Matching? matching;
  String? routeVersion;

  /// Holds the route back until it is completed.
  Completer<void>? routeArrives;

  @override
  Future<TripRoute> tripRoute(String id, {String? version}) async {
    await _record('route $id');
    routeVersion = version;
    await routeArrives?.future;
    return TripRoute(lines, mapSource, onRoads: onRoads, matching: matching);
  }

  @override
  Future<void> openSettings(SettingsTarget target) => _record('open ${target.name}');
  @override
  Future<void> logError(String code, String message) async {}
}

Widget testApp(FakeTracker tracker) => ProviderScope(
  overrides: [trackerPlatformProvider.overrideWithValue(tracker)],
  child: const FieldTrackerApp(),
);

TrackerStatus status({
  bool iphone = false,
  bool signedIn = true,
  DateTime? sessionStartedAt,
  DateTime? lastPointAt,
  bool serviceRunning = true,
  bool online = true,
  int pending = 0,
  int intervalSeconds = 60,
  int? chosenIntervalSeconds,
  TravelMode? travelMode = TravelMode.walking,
  bool signInRequired = false,
  String manufacturer = 'Google',
  PhoneHealth health = const PhoneHealth(),
}) => TrackerStatus(
  iphone: iphone,
  signedIn: signedIn,
  displayName: 'Asha Patil',
  employeeCode: 'SE-104',
  sessionStartedAt: sessionStartedAt,
  lastPointAt: lastPointAt,
  serviceRunning: serviceRunning,
  online: online,
  pending: pending,
  intervalSeconds: intervalSeconds,
  organisationIntervalSeconds: 60,
  intervalOptions: const [5, 10, 30, 60, 120, 300],
  chosenIntervalSeconds: chosenIntervalSeconds,
  travelMode: travelMode,
  signInRequired: signInRequired,
  health: health,
  phone: PhoneInfo(
    manufacturer: manufacturer,
    model: 'SM-A546E',
    androidVersion: '15',
    appVersion: '0.1.0',
    batteryPercent: 76,
  ),
);
