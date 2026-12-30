import 'package:fieldtracker/src/screens/setup_items.dart';
import 'package:fieldtracker/src/tracking/tracker_platform.dart';
import 'package:fieldtracker/src/tracking/tracker_status.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_tracker.dart';

void main() {
  final now = DateTime(2026, 12, 23, 10);
  final started = now.subtract(const Duration(hours: 1));
  final recent = now.subtract(const Duration(seconds: 50));

  test('state follows session, network and phone settings', () {
    TrackingState of(TrackerStatus s) => s.stateAt(now);
    const gpsOff = PhoneHealth(gpsOn: false);

    expect(of(status()), TrackingState.ready);
    expect(of(status(pending: 3)), TrackingState.syncPending);
    expect(of(status(health: gpsOff)), TrackingState.notConfigured);
    expect(of(status(sessionStartedAt: started, lastPointAt: recent)), TrackingState.tracking);
    expect(
      of(status(sessionStartedAt: started, lastPointAt: recent, online: false)),
      TrackingState.offlineTracking,
    );
    expect(
      of(status(sessionStartedAt: started, lastPointAt: recent, serviceRunning: false)),
      TrackingState.interrupted,
    );
    expect(
      of(status(sessionStartedAt: started, lastPointAt: recent, health: gpsOff)),
      TrackingState.interrupted,
    );
  });

  test('silence longer than three intervals counts as interrupted', () {
    final silent = status(
      sessionStartedAt: started,
      lastPointAt: now.subtract(const Duration(minutes: 4)),
    );
    expect(silent.stateAt(now), TrackingState.interrupted);
    final slower = status(
      sessionStartedAt: started,
      lastPointAt: now.subtract(const Duration(minutes: 4)),
      intervalSeconds: 300,
    );
    expect(slower.stateAt(now), TrackingState.tracking);
    final shortPause = status(
      sessionStartedAt: started,
      lastPointAt: now.subtract(const Duration(minutes: 1)),
      intervalSeconds: 5,
    );
    expect(shortPause.stateAt(now), TrackingState.tracking);
  });

  test('background location is asked only after precise location', () {
    final first = setupItems(
      const PhoneHealth(preciseLocation: false, anyLocation: false, backgroundLocation: false),
    );
    expect(first.map((i) => i.target), [SettingsTarget.location]);
    final second = setupItems(const PhoneHealth(backgroundLocation: false));
    expect(second.map((i) => i.target), [SettingsTarget.backgroundLocation]);
  });

  test('native map is understood', () {
    final parsed = TrackerStatus.fromMap({
      'signedIn': true,
      'displayName': 'Asha',
      'employeeCode': null,
      'sessionStartedAt': 1000,
      'intervalSeconds': 30,
      'organisationIntervalSeconds': 60,
      'intervalOptions': <Object?>[5, 10, 30, 60, 120, 300],
      'chosenIntervalSeconds': null,
      'footIntervalSeconds': 10,
      'serviceRunning': true,
      'online': false,
      'pending': 2,
      'rejected': 1,
      'othersPending': 0,
      'lastPointAt': null,
      'lastSyncAt': 2000,
      'signInRequired': false,
      'storageFailed': false,
      'noticeAccepted': true,
      'health': {
        'gpsOn': false,
        'batterySavingLocation': false,
        'preciseLocation': true,
        'anyLocation': true,
        'backgroundLocation': true,
        'notifications': true,
        'batteryOptimised': true,
        'backgroundRestricted': false,
      },
      'manufacturer': 'vivo',
      'model': 'V2302',
      'androidVersion': '14',
      'appVersion': '0.1.0',
      'batteryPercent': null,
    });
    expect(parsed.sessionStartedAt!.millisecondsSinceEpoch, 1000);
    expect(parsed.health.gpsOn, isFalse);
    expect(hasManufacturerSetting(parsed.phone), isTrue);
  });
}
