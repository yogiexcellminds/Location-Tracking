import 'package:flutter_map/flutter_map.dart';
import 'package:intl/intl.dart';
import 'package:latlong2/latlong.dart';

/// Decides whether the server looks for footpaths or for roads that cars may use.
enum TravelMode {
  walking('WALKING', 'Walking'),
  running('RUNNING', 'Running'),
  driving('DRIVING', 'Driving');

  const TravelMode(this.code, this.label);

  static TravelMode? fromCode(String? code) =>
      values.where((mode) => mode.code == code).firstOrNull;

  final String code;
  final String label;

  bool get onFoot => this != driving;
}

/// How far the server is with placing a trip on roads and paths.
class Matching {
  const Matching({
    required this.status,
    required this.isFinal,
    required this.distanceM,
    required this.matchedDistanceM,
    this.matchedAt,
  });

  factory Matching.fromJson(Map<String, Object?> json) => Matching(
    status: json['status']! as String,
    isFinal: json['final']! as bool,
    distanceM: (json['distance_m']! as num).toDouble(),
    matchedDistanceM: (json['matched_distance_m']! as num).toDouble(),
    matchedAt: json['matched_at'] as String?,
  );

  /// PENDING, MATCHED, PARTLY_MATCHED, NOT_MATCHED or FAILED.
  final String status;

  /// The finished trip was matched as a whole.
  final bool isFinal;
  final double distanceM;
  final double matchedDistanceM;
  final String? matchedAt;
}

Matching? _matching(Object? json) => json is Map<String, Object?> ? Matching.fromJson(json) : null;

const maxTripName = 60;
const maxTripPhotos = 10;

/// As the server names a trip without a name of its own, in services/reports.py.
String defaultTripName(DateTime start) =>
    'Trip, ${DateFormat("d MMM y, h:mm a", 'en_US').format(start).replaceAll('\u202f', ' ')}';

/// Null for a good name. The server counts code points, not what looks like one character.
String? tripNameProblem(String name) {
  if (!name.contains(RegExp(r'[^\s\p{C}\p{Z}]', unicode: true))) return 'Enter a name.';
  if (name.trim().runes.length > maxTripName) return 'Use at most $maxTripName characters.';
  return null;
}

/// One Start and Stop of tracking, as the server knows it.
class Trip {
  const Trip({
    required this.id,
    required this.name,
    required this.startedAt,
    required this.endedAt,
    required this.distanceM,
    required this.intervalSeconds,
    required this.phone,
    this.pointsUsed,
    this.pointsNotUsed,
    this.area,
    this.map,
    this.travelMode,
    this.matching,
    this.photos = const [],
    this.offline = false,
  });

  /// A trip this phone recorded, before the server has told anything about it.
  factory Trip.fromPhone(Map<String, Object?> json) {
    DateTime? time(String key) => switch (json[key]) {
      final int millis => DateTime.fromMillisecondsSinceEpoch(millis),
      _ => null,
    };
    final startedAt = time('startedAt')!;
    return Trip(
      id: json['id']! as String,
      name: defaultTripName(startedAt),
      startedAt: startedAt,
      endedAt: time('endedAt'),
      distanceM: null,
      intervalSeconds: json['intervalSeconds']! as int,
      phone: null,
      travelMode: TravelMode.fromCode(json['travelMode'] as String?),
    );
  }

  factory Trip.fromJson(Map<String, Object?> json) => Trip(
    id: json['trip_id']! as String,
    name: json['name']! as String,
    startedAt: DateTime.parse(json['started_at']! as String).toLocal(),
    endedAt: switch (json['ended_at']) {
      final String time => DateTime.parse(time).toLocal(),
      _ => null,
    },
    distanceM: (json['distance_m']! as num).toDouble(),
    intervalSeconds: json['interval_seconds']! as int,
    phone: json['device']! as String,
    pointsUsed: json['points_used'] as int?,
    pointsNotUsed: json['points_not_used'] as int?,
    area: switch (json['area']) {
      [final List<Object?> southWest, final List<Object?> northEast] => LatLngBounds(
        _latLng(southWest),
        _latLng(northEast),
      ),
      _ => null,
    },
    map: switch (json['map']) {
      final Map<String, Object?> map => MapSource.fromJson(map),
      _ => null,
    },
    travelMode: TravelMode.fromCode(json['travel_mode'] as String?),
    matching: _matching(json['matching']),
    photos: [
      for (final photo in json['photos'] as List<Object?>? ?? const [])
        (photo! as Map<String, Object?>)['photo_id']! as String,
    ],
    offline: json['offline'] as bool? ?? false,
  );

  final String id;
  final String name;
  final DateTime startedAt;

  /// Null until the server has received the end of the trip.
  final DateTime? endedAt;

  /// Null until the server has told it.
  final double? distanceM;
  final int intervalSeconds;
  final String? phone;

  /// Only in the details of one trip.
  final int? pointsUsed;
  final int? pointsNotUsed;

  /// Where the route is. Null without locations, or if the server does not say.
  final LatLngBounds? area;
  final MapSource? map;

  /// Null if the app did not ask for it when the trip started.
  final TravelMode? travelMode;

  /// Null if the server does not match this trip to roads.
  final Matching? matching;

  /// IDs of the photos the server has, oldest first. Only in the details of one trip.
  final List<String> photos;

  /// This is what the server said earlier, because it cannot be reached now.
  final bool offline;

  /// Changes whenever the route might have changed. Null while the route cannot be kept on the
  /// phone: during the trip, before the details are known, or while roads are still looked for.
  String? get routeVersion => endedAt == null || pointsUsed == null || matching?.isFinal == false
      ? null
      : [
          endedAt!.toUtc().toIso8601String(),
          pointsUsed,
          pointsNotUsed,
          ?matching?.matchedAt,
        ].join(' ');
}

/// What follows from the distance and the two times of a finished trip.
extension TripFigures on Trip {
  Duration? get duration => endedAt?.difference(startedAt);

  /// Null unless the trip is long enough to say something about its speed.
  double? get averageKmh => switch ((distanceM, duration)) {
    (final metres?, final time?) when metres >= 10 && time.inSeconds > 0 =>
      metres / time.inSeconds * 3.6,
    _ => null,
  };

  /// The time for one kilometre.
  Duration? get pace => switch (averageKmh) {
    final speed? => Duration(seconds: (3600 / speed).round()),
    null => null,
  };
}

LatLng _latLng(List<Object?> point) =>
    LatLng((point[0]! as num).toDouble(), (point[1]! as num).toDouble());

/// The organisation's map provider.
class MapSource {
  const MapSource({required this.tileUrl, required this.attribution});

  factory MapSource.fromJson(Map<String, Object?> json) =>
      MapSource(tileUrl: json['tile_url']! as String, attribution: json['attribution']! as String);

  final String tileUrl;
  final String attribution;
}

class TripPage {
  const TripPage(this.trips, {required this.more, this.offline = false});

  factory TripPage.fromJson(Map<String, Object?> json) => TripPage(
    [
      for (final trip in json['items']! as List<Object?>)
        Trip.fromJson(trip! as Map<String, Object?>),
    ],
    more: json['more']! as bool,
    offline: json['offline'] as bool? ?? false,
  );

  final List<Trip> trips;
  final bool more;

  /// This is what the server said earlier, because it cannot be reached now.
  final bool offline;
}

class TripRoute {
  const TripRoute(this.lines, this.map, {this.onRoads = const [], this.matching});

  factory TripRoute.fromJson(Map<String, Object?> json) => TripRoute(
    [
      for (final line in json['lines']! as List<Object?>)
        [for (final point in line! as List<Object?>) _latLng(point! as List<Object?>)],
    ],
    MapSource.fromJson(json['map']! as Map<String, Object?>),
    onRoads: [for (final kind in json['kinds'] as List<Object?>? ?? const []) kind == 'MATCHED'],
    matching: _matching(json['matching']),
  );

  /// Stretches in time order. Between two that do not touch, the route is not known.
  final List<List<LatLng>> lines;
  final MapSource map;

  /// For each line, whether it follows roads and paths. The others connect recorded points.
  final List<bool> onRoads;
  final Matching? matching;

  bool isOnRoads(int line) => line < onRoads.length && onRoads[line];
}
