import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'tracker_status.dart';
import 'trip.dart';

/// A failure with a message that can be shown to the engineer.
class TrackerException implements Exception {
  const TrackerException(this.message);
  final String message;
}

/// Screens outside the app, and permission prompts. Names match PhoneSettings.kt
/// and TrackerChannel.swift.
enum SettingsTarget {
  location,
  backgroundLocation,
  notifications,
  gps,
  battery,
  manufacturer,
  app,
  privacyPolicy,
}

/// A finished picture as it was drawn: four bytes per pixel, red first.
typedef Pixels = ({Uint8List rgba, int width, int height});

/// Everything the UI can ask of the native tracker, which keeps working without the UI.
abstract interface class TrackerPlatform {
  Stream<TrackerStatus> get status;
  Future<void> signIn(String username, String password);
  Future<void> signOut();

  /// Records that this engineer agreed to the location notice.
  Future<void> acceptNotice();
  Future<void> startTracking(TravelMode mode);
  Future<void> stopTracking();

  /// Applies from the next trip. Null follows the organisation's interval.
  Future<void> chooseInterval(int? seconds);
  Future<void> sync();

  /// The engineer's own trips, newest first, of all dates or of those [from] a day such as
  /// 2026-12-23 up to and including another.
  Future<TripPage> trips({int offset = 0, String? from, String? to});
  Future<Trip> trip(String id);

  /// With a [version], the phone keeps the route and shows it again without the server, for as
  /// long as the version stays the same.
  Future<TripRoute> tripRoute(String id, {String? version});

  /// These four are stored on the phone at once and uploaded when it is online.
  Future<void> renameTrip(String id, String name);

  /// For a trip, or without [tripId] for the engineer's profile.
  Future<void> addPhoto(Pixels photo, {String? tripId});
  Future<void> deletePhoto(String id);
  Future<void> removeProfilePhoto();

  /// Sends everything again that waits or was refused.
  Future<void> retryExtras();

  /// The picture's file. A [small] one is enough for a thumbnail.
  Future<Uint8List> photo(String id, {required bool small});

  /// One request for the pages of administrators and managers. The server decides what is allowed.
  Future<Map<String, Object?>> portal(String method, String path, [Map<String, Object?>? body]);

  /// Somebody else's picture: [path] is where the server has it.
  Future<Uint8List> portalPhoto(String path, String id, {required bool small});

  /// Makes a report as a file called [name] and lets the user pick what to do with it.
  Future<void> export(Map<String, Object?> body, String name);

  /// Lets the user pick an app for a finished picture, which is a PNG file called [name].
  Future<void> sharePicture(Uint8List png, String name);

  /// Checks phone settings again and resumes tracking if the phone had stopped it.
  Future<void> refresh();
  Future<void> openSettings(SettingsTarget target);
  Future<void> logError(String code, String message);
}

class ChannelTrackerPlatform implements TrackerPlatform {
  const ChannelTrackerPlatform();

  static const _methods = MethodChannel('fieldtracker/tracker');
  static const _events = EventChannel('fieldtracker/status');

  @override
  Stream<TrackerStatus> get status => _events.receiveBroadcastStream().map(
    (event) => TrackerStatus.fromMap(event as Map<Object?, Object?>),
  );

  @override
  Future<void> signIn(String username, String password) =>
      _call('signIn', {'username': username, 'password': password});

  @override
  Future<void> signOut() => _call('signOut');

  @override
  Future<void> acceptNotice() => _call('acceptNotice');

  @override
  Future<void> startTracking(TravelMode mode) => _call('startTracking', {'travelMode': mode.code});

  @override
  Future<void> stopTracking() => _call('stopTracking');

  @override
  Future<void> chooseInterval(int? seconds) => _call('chooseInterval', {'seconds': seconds});

  @override
  Future<void> sync() => _call('sync');

  @override
  Future<TripPage> trips({int offset = 0, String? from, String? to}) async =>
      TripPage.fromJson(await _read('trips', {'offset': offset, 'from': from, 'to': to}));

  @override
  Future<Trip> trip(String id) async => Trip.fromJson(await _read('trip', {'id': id}));

  @override
  Future<TripRoute> tripRoute(String id, {String? version}) async =>
      TripRoute.fromJson(await _read('tripRoute', {'id': id, 'version': version}));

  @override
  Future<void> refresh() => _call('refresh');

  @override
  Future<void> openSettings(SettingsTarget target) =>
      _call('openSettings', {'target': target.name});

  @override
  Future<void> logError(String code, String message) =>
      _call('logError', {'code': code, 'message': message});

  @override
  Future<void> renameTrip(String id, String name) => _call('renameTrip', {'id': id, 'name': name});
  @override
  Future<void> addPhoto(Pixels photo, {String? tripId}) => _call('addPhoto', {
    'tripId': tripId,
    'rgba': photo.rgba,
    'width': photo.width,
    'height': photo.height,
  });
  @override
  Future<void> deletePhoto(String id) => _call('deletePhoto', {'id': id});
  @override
  Future<void> removeProfilePhoto() => _call('removeProfilePhoto');
  @override
  Future<void> retryExtras() => _call('retryExtras');
  @override
  Future<Uint8List> photo(String id, {required bool small}) async =>
      (await _call<Uint8List>('photo', {'id': id, 'small': small}))!;

  @override
  Future<Map<String, Object?>> portal(String method, String path, [Map<String, Object?>? body]) =>
      _read('portal', {
        'method': method,
        'path': path,
        'body': body == null ? null : jsonEncode(body),
      });
  @override
  Future<Uint8List> portalPhoto(String path, String id, {required bool small}) async =>
      (await _call<Uint8List>('portalPhoto', {'path': path, 'id': id, 'small': small}))!;
  @override
  Future<void> export(Map<String, Object?> body, String name) =>
      _call('export', {'body': jsonEncode(body), 'name': name});

  @override
  Future<void> sharePicture(Uint8List png, String name) =>
      _call('sharePicture', {'png': png, 'name': name});

  Future<Map<String, Object?>> _read(String method, Map<String, Object?> arguments) async =>
      jsonDecode((await _call<String>(method, arguments))!) as Map<String, Object?>;

  Future<T?> _call<T>(String method, [Map<String, Object?>? arguments]) async {
    try {
      return await _methods.invokeMethod<T>(method, arguments);
    } on PlatformException catch (e) {
      throw TrackerException(e.message ?? 'Something went wrong. Try again.');
    }
  }
}

final trackerPlatformProvider = Provider<TrackerPlatform>(
  (ref) => throw UnimplementedError('Overridden in main() and in tests'),
);

final trackerStatusProvider = StreamProvider<TrackerStatus>(
  (ref) => ref.watch(trackerPlatformProvider).status,
);
