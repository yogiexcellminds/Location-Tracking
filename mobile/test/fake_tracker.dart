import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:fieldtracker/src/app.dart';
import 'package:fieldtracker/src/screens/add_photo.dart';
import 'package:fieldtracker/src/tracking/extra.dart';
import 'package:fieldtracker/src/tracking/latest_trip.dart';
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

  final _news = StreamController<TrackerStatus>.broadcast();

  void report(TrackerStatus status) => _news.add(current = status);

  @override
  Stream<TrackerStatus> get status async* {
    yield current;
    yield* _news.stream;
  }

  Pixels? added;
  bool offline = false;

  @override
  Future<void> renameTrip(String id, String name) => _record('rename $id $name');
  @override
  Future<void> addPhoto(Pixels photo, {String? tripId}) {
    added = photo;
    return _record('photo $tripId');
  }

  @override
  Future<void> deletePhoto(String id) => _record('delete $id');
  @override
  Future<void> removeProfilePhoto() => _record('remove picture');
  @override
  Future<void> retryExtras() => _record('retry');
  @override
  Future<Uint8List> photo(String id, {required bool small}) async => onePixel;

  @override
  Future<void> signIn(String username, String password) => _record('signIn $username');
  @override
  Future<void> signOut() => _record('signOut');
  @override
  Future<void> acceptNotice() => _record('accept');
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
  Future<TripPage> trips({int offset = 0, String? from, String? to}) async {
    await _record(['trips $offset', ?from, ?to].join(' '));
    final rest = history
        .where((trip) {
          final day = trip.startedAt.toIso8601String().substring(0, 10);
          return (from == null || day.compareTo(from) >= 0) &&
              (to == null || day.compareTo(to) <= 0);
        })
        .skip(offset);
    return TripPage(rest.take(pageSize).toList(), more: rest.length > pageSize, offline: offline);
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
  MapSource source = mapSource;

  /// Holds the route back until it is completed.
  Completer<void>? routeArrives;

  @override
  Future<TripRoute> tripRoute(String id, {String? version}) async {
    await _record('route $id');
    routeVersion = version;
    await routeArrives?.future;
    return TripRoute(lines, source, onRoads: onRoads, matching: matching);
  }

  /// Answers for administrators and managers by method and path, without what follows a "?".
  final answers =
      <String, Object? Function(Map<String, String> query, Map<String, Object?>? body)>{};

  @override
  Future<Map<String, Object?>> portal(
    String method,
    String path, [
    Map<String, Object?>? body,
  ]) async {
    await _record('$method $path${body == null ? '' : ' ${jsonEncode(body)}'}');
    final uri = Uri.parse(path);
    final answer = answers['$method ${uri.path}'];
    if (answer == null) throw TrackerException('No answer for $method ${uri.path}');
    return jsonDecode(jsonEncode(answer(uri.queryParameters, body))) as Map<String, Object?>;
  }

  @override
  Future<Uint8List> portalPhoto(String path, String id, {required bool small}) async {
    calls.add('picture $path');
    return onePixel;
  }

  @override
  Future<void> export(Map<String, Object?> body, String name) =>
      _record('export $name ${jsonEncode(body)}');

  Uint8List? shared;
  @override
  Future<void> sharePicture(Uint8List png, String name) {
    shared = png;
    return _record('share $name');
  }

  @override
  Future<void> openSettings(SettingsTarget target) => _record('open ${target.name}');
  @override
  Future<void> logError(String code, String message) async {}
}

final onePixel = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
);

/// The home page asks for the latest trip by itself. Only with [asksForLatest] is that recorded in
/// the calls.
Widget testApp(FakeTracker tracker, {PickPhoto? pick, bool asksForLatest = false}) => ProviderScope(
  overrides: [
    trackerPlatformProvider.overrideWithValue(tracker),
    if (!asksForLatest)
      serverLatestTripProvider.overrideWith((_) async => tracker.history.firstOrNull),
    if (pick != null) pickPhotoProvider.overrideWithValue(pick),
  ],
  child: const FieldTrackerApp(),
);

TrackerStatus status({
  bool iphone = false,
  bool signedIn = true,
  String? role,
  DateTime? sessionStartedAt,
  DateTime? lastPointAt,
  bool serviceRunning = true,
  bool online = true,
  int pending = 0,
  int intervalSeconds = 60,
  int? chosenIntervalSeconds,
  int? footIntervalSeconds,
  TravelMode? travelMode = TravelMode.walking,
  bool signInRequired = false,
  bool noticeAccepted = true,
  String manufacturer = 'Google',
  PhoneHealth health = const PhoneHealth(),
  String? photoId,
  List<Extra> extras = const [],
  List<Trip> recentTrips = const [],
  String? sessionId,
}) => TrackerStatus(
  iphone: iphone,
  signedIn: signedIn,
  displayName: 'Asha Patil',
  employeeCode: role == null ? 'SE-104' : null,
  role: role ?? 'ENGINEER',
  photoId: photoId,
  extras: extras,
  recentTrips: recentTrips,
  sessionId: sessionId,
  sessionStartedAt: sessionStartedAt,
  lastPointAt: lastPointAt,
  serviceRunning: serviceRunning,
  online: online,
  pending: pending,
  intervalSeconds: intervalSeconds,
  organisationIntervalSeconds: 60,
  intervalOptions: const [5, 10, 30, 60, 120, 300],
  chosenIntervalSeconds: chosenIntervalSeconds,
  footIntervalSeconds: footIntervalSeconds,
  travelMode: travelMode,
  signInRequired: signInRequired,
  noticeAccepted: noticeAccepted,
  health: health,
  phone: PhoneInfo(
    manufacturer: manufacturer,
    model: 'SM-A546E',
    androidVersion: '15',
    appVersion: '0.1.0',
    batteryPercent: 76,
  ),
);
