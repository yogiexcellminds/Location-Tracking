import 'dart:convert';
import 'dart:math';

import 'extra.dart';
import 'trip.dart';

/// What the native tracker reports. See status() in Tracker.kt and Tracker.swift for each key.
class TrackerStatus {
  const TrackerStatus({
    required this.signedIn,
    required this.serviceRunning,
    required this.online,
    required this.intervalSeconds,
    required this.organisationIntervalSeconds,
    required this.intervalOptions,
    required this.pending,
    required this.health,
    required this.phone,
    this.iphone = false,
    this.chosenIntervalSeconds,
    this.footIntervalSeconds,
    this.travelMode,
    this.displayName,
    this.employeeCode,
    this.role,
    this.photoId,
    this.extras = const [],
    this.recentTrips = const [],
    this.sessionId,
    this.sessionStartedAt,
    this.lastPointAt,
    this.lastSyncAt,
    this.rejected = 0,
    this.othersPending = 0,
    this.signInRequired = false,
    this.storageFailed = false,
    this.noticeAccepted = false,
  });

  factory TrackerStatus.fromMap(Map<Object?, Object?> map) {
    DateTime? time(String key) {
      final millis = map[key] as int?;
      return millis == null ? null : DateTime.fromMillisecondsSinceEpoch(millis);
    }

    return TrackerStatus(
      iphone: map['iphone'] as bool? ?? false,
      signedIn: map['signedIn']! as bool,
      displayName: map['displayName'] as String?,
      employeeCode: map['employeeCode'] as String?,
      role: map['role'] as String?,
      photoId: map['photoId'] as String?,
      extras: [
        for (final extra in map['extras'] as List<Object?>? ?? const [])
          Extra.fromMap(extra! as Map<Object?, Object?>),
      ],
      recentTrips: [
        for (final trip in jsonDecode(map['recentTrips'] as String? ?? '[]') as List<Object?>)
          Trip.fromPhone(trip! as Map<String, Object?>),
      ],
      sessionId: map['sessionId'] as String?,
      sessionStartedAt: time('sessionStartedAt'),
      intervalSeconds: map['intervalSeconds']! as int,
      organisationIntervalSeconds: map['organisationIntervalSeconds']! as int,
      intervalOptions: (map['intervalOptions']! as List<Object?>).cast<int>(),
      chosenIntervalSeconds: map['chosenIntervalSeconds'] as int?,
      footIntervalSeconds: map['footIntervalSeconds'] as int?,
      travelMode: TravelMode.fromCode(map['travelMode'] as String?),
      serviceRunning: map['serviceRunning']! as bool,
      online: map['online']! as bool,
      pending: map['pending']! as int,
      rejected: map['rejected']! as int,
      othersPending: map['othersPending']! as int,
      lastPointAt: time('lastPointAt'),
      lastSyncAt: time('lastSyncAt'),
      signInRequired: map['signInRequired']! as bool,
      storageFailed: map['storageFailed']! as bool,
      noticeAccepted: map['noticeAccepted']! as bool,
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

  /// Settings and their names differ between Android and iPhone.
  final bool iphone;
  final bool signedIn;
  final String? displayName;
  final String? employeeCode;

  /// ADMIN, MANAGER or ENGINEER. Null if the server or an earlier version did not tell it.
  final String? role;

  /// Looks after engineers and records no trips.
  bool get isPortal => signedIn && employeeCode == null && (isAdmin || role == 'MANAGER');
  bool get isAdmin => role == 'ADMIN';

  /// The profile picture the server has.
  final String? photoId;

  /// In the order in which they were made.
  final List<Extra> extras;

  /// The latest trips this phone recorded, which the server may not know yet.
  final List<Trip> recentTrips;
  final String? sessionId;
  final DateTime? sessionStartedAt;

  /// Of the current trip, or of the next one while tracking is off.
  final int intervalSeconds;
  final int organisationIntervalSeconds;

  /// The intervals the server accepts.
  final List<int> intervalOptions;

  /// The engineer's own choice, or null to follow the organisation.
  final int? chosenIntervalSeconds;

  /// Always used for walking and running, where a longer one could not follow the route. Null
  /// while the server has not sent one.
  final int? footIntervalSeconds;

  /// Of the current trip, or of the last one while tracking is off.
  final TravelMode? travelMode;
  final bool serviceRunning;
  final bool online;
  final int pending;
  final int rejected;
  final int othersPending;
  final DateTime? lastPointAt;
  final DateTime? lastSyncAt;
  final bool signInRequired;
  final bool storageFailed;

  /// This engineer has agreed to the location notice on this phone.
  final bool noticeAccepted;
  final PhoneHealth health;
  final PhoneInfo phone;

  int nextIntervalSeconds(TravelMode? mode) =>
      (mode?.onFoot ?? false ? footIntervalSeconds : null) ??
      chosenIntervalSeconds ??
      organisationIntervalSeconds;

  /// With what the engineer changed on this phone and the server does not know yet.
  String? get currentPhotoId {
    for (final extra in extras.reversed) {
      if (extra.kind == ExtraKind.profilePhoto) return extra.id;
      if (extra.kind == ExtraKind.profileRemove) return null;
    }
    return photoId;
  }

  bool get sessionActive => sessionStartedAt != null;

  /// The states of SRS section 5.1, except STOPPED, which is READY or SYNC_PENDING here.
  TrackingState stateAt(DateTime now) {
    if (sessionActive) {
      // Three missed intervals; a single miss is normal while the phone sleeps.
      // At short intervals GPS itself can pause for longer, for example under a bridge.
      final overdue = Duration(seconds: max(3 * intervalSeconds, 90));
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

  /// Of iOS on an iPhone.
  final String androidVersion;
  final String appVersion;
  final int? batteryPercent;
}
