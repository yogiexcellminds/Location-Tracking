/// What the native tracker reports. See Tracker.status() in Tracker.kt for the source of each key.
class TrackerStatus {
  const TrackerStatus({
    required this.signedIn,
    required this.serviceRunning,
    required this.online,
    required this.intervalSeconds,
    required this.pending,
    required this.health,
    required this.phone,
    this.displayName,
    this.employeeCode,
    this.sessionStartedAt,
    this.lastPointAt,
    this.lastSyncAt,
    this.rejected = 0,
    this.othersPending = 0,
    this.signInRequired = false,
    this.storageFailed = false,
  });

  factory TrackerStatus.fromMap(Map<Object?, Object?> map) {
    DateTime? time(String key) {
      final millis = map[key] as int?;
      return millis == null ? null : DateTime.fromMillisecondsSinceEpoch(millis);
    }

    return TrackerStatus(
      signedIn: map['signedIn']! as bool,
      displayName: map['displayName'] as String?,
      employeeCode: map['employeeCode'] as String?,
      sessionStartedAt: time('sessionStartedAt'),
      intervalSeconds: map['intervalSeconds']! as int,
      serviceRunning: map['serviceRunning']! as bool,
      online: map['online']! as bool,
      pending: map['pending']! as int,
      rejected: map['rejected']! as int,
      othersPending: map['othersPending']! as int,
      lastPointAt: time('lastPointAt'),
      lastSyncAt: time('lastSyncAt'),
      signInRequired: map['signInRequired']! as bool,
      storageFailed: map['storageFailed']! as bool,
      health: PhoneHealth.fromMap(map['health']! as Map<Object?, Object?>),
      phone: PhoneInfo(
        manufacturer: map['manufacturer']! as String,
        model: map['model']! as String,
        androidVersion: map['androidVersion']! as String,
        appVersion: map['appVersion']! as String,
        batteryPercent: map['batteryPercent'] as int?,
      ),
    );
  }

  final bool signedIn;
  final String? displayName;
  final String? employeeCode;
  final DateTime? sessionStartedAt;
  final int intervalSeconds;
  final bool serviceRunning;
  final bool online;
  final int pending;
  final int rejected;
  final int othersPending;
  final DateTime? lastPointAt;
  final DateTime? lastSyncAt;
  final bool signInRequired;
  final bool storageFailed;
  final PhoneHealth health;
  final PhoneInfo phone;

  bool get sessionActive => sessionStartedAt != null;

  /// The states of SRS section 5.1, except STOPPED, which is READY or SYNC_PENDING here.
  TrackingState stateAt(DateTime now) {
    if (sessionActive) {
      // Three missed intervals; a single miss is normal while the phone sleeps.
      final overdue = Duration(seconds: 3 * intervalSeconds);
      final lastSign = lastPointAt ?? sessionStartedAt!;
      if (!serviceRunning || !health.canTrack || now.difference(lastSign) > overdue) {
        return TrackingState.interrupted;
      }
      return online ? TrackingState.tracking : TrackingState.offlineTracking;
    }
    if (!health.canTrack) return TrackingState.notConfigured;
    return pending > 0 ? TrackingState.syncPending : TrackingState.ready;
  }
}

enum TrackingState { notConfigured, ready, tracking, offlineTracking, syncPending, interrupted }

class PhoneHealth {
  const PhoneHealth({
    this.gpsOn = true,
    this.batterySavingLocation = false,
    this.preciseLocation = true,
    this.anyLocation = true,
    this.backgroundLocation = true,
    this.notifications = true,
    this.batteryOptimised = false,
    this.backgroundRestricted = false,
  });

  factory PhoneHealth.fromMap(Map<Object?, Object?> map) => PhoneHealth(
    gpsOn: map['gpsOn']! as bool,
    batterySavingLocation: map['batterySavingLocation']! as bool,
    preciseLocation: map['preciseLocation']! as bool,
    anyLocation: map['anyLocation']! as bool,
    backgroundLocation: map['backgroundLocation']! as bool,
    notifications: map['notifications']! as bool,
    batteryOptimised: map['batteryOptimised']! as bool,
    backgroundRestricted: map['backgroundRestricted']! as bool,
  );

  final bool gpsOn;
  final bool batterySavingLocation;
  final bool preciseLocation;
  final bool anyLocation;
  final bool backgroundLocation;
  final bool notifications;
  final bool batteryOptimised;
  final bool backgroundRestricted;

  bool get canTrack => gpsOn && preciseLocation && backgroundLocation;
}

class PhoneInfo {
  const PhoneInfo({
    required this.manufacturer,
    required this.model,
    required this.androidVersion,
    required this.appVersion,
    this.batteryPercent,
  });

  final String manufacturer;
  final String model;
  final String androidVersion;
  final String appVersion;
  final int? batteryPercent;
}
