import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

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

  /// Changes whenever the route might have changed. Null while the route cannot be kept on the
  /// phone: during the trip, or before the details are known.
  String? get routeVersion => endedAt == null || pointsUsed == null
      ? null
      : '${endedAt!.toUtc().toIso8601String()} $pointsUsed $pointsNotUsed';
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
  const TripRoute(this.lines, this.map);

  factory TripRoute.fromJson(Map<String, Object?> json) => TripRoute([
    for (final line in json['lines']! as List<Object?>)
      [for (final point in line! as List<Object?>) _latLng(point! as List<Object?>)],
  ], MapSource.fromJson(json['map']! as Map<String, Object?>));

  /// Stretches without an interruption, in time order. Between them the route is not known.
  final List<List<LatLng>> lines;
  final MapSource map;
}
