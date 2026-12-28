import 'package:flutter_map/flutter_map.dart';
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
  });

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
  );

  final String id;
  final String name;
  final DateTime startedAt;

  /// Null until the server has received the end of the trip.
  final DateTime? endedAt;
  final double distanceM;
  final int intervalSeconds;
  final String phone;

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
  const TripPage(this.trips, {required this.more});

  factory TripPage.fromJson(Map<String, Object?> json) => TripPage([
    for (final trip in json['items']! as List<Object?>)
      Trip.fromJson(trip! as Map<String, Object?>),
  ], more: json['more']! as bool);

  final List<Trip> trips;
  final bool more;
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
