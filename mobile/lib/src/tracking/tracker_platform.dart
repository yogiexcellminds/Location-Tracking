import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'tracker_status.dart';

/// A failure with a message that can be shown to the engineer.
class TrackerException implements Exception {
  const TrackerException(this.message);
  final String message;
}

/// Native settings screens and permission prompts. Names match PhoneSettings.kt.
enum SettingsTarget { location, backgroundLocation, notifications, gps, battery, manufacturer, app }

/// Everything the UI can ask of the native tracker, which keeps working without the UI.
abstract interface class TrackerPlatform {
  Stream<TrackerStatus> get status;
  Future<void> signIn(String username, String password);
  Future<void> signOut();
  Future<void> startTracking();
  Future<void> stopTracking();

  /// Applies from the next trip. Null follows the organisation's interval.
  Future<void> chooseInterval(int? seconds);
  Future<void> sync();

  /// Checks phone settings again and resumes tracking if Android had stopped it.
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
  Future<void> startTracking() => _call('startTracking');

  @override
  Future<void> stopTracking() => _call('stopTracking');

  @override
  Future<void> chooseInterval(int? seconds) => _call('chooseInterval', {'seconds': seconds});

  @override
  Future<void> sync() => _call('sync');

  @override
  Future<void> refresh() => _call('refresh');

  @override
  Future<void> openSettings(SettingsTarget target) =>
      _call('openSettings', {'target': target.name});

  @override
  Future<void> logError(String code, String message) =>
      _call('logError', {'code': code, 'message': message});

  Future<void> _call(String method, [Map<String, Object?>? arguments]) async {
    try {
      await _methods.invokeMethod<void>(method, arguments);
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
