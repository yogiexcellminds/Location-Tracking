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
  const TripRoute(this.lines, {required this.tileUrl, required this.attribution});

  factory TripRoute.fromJson(Map<String, Object?> json) {
    final map = json['map']! as Map<String, Object?>;
    return TripRoute(
      [
        for (final line in json['lines']! as List<Object?>)
          [
            for (final point in line! as List<Object?>)
              if (point case [final num latitude, final num longitude])
                LatLng(latitude.toDouble(), longitude.toDouble()),
          ],
      ],
      tileUrl: map['tile_url']! as String,
      attribution: map['attribution']! as String,
    );
  }

  /// Stretches without an interruption, in time order. Between them the route is not known.
  final List<List<LatLng>> lines;

  /// The organisation's map provider.
  final String tileUrl;
  final String attribution;
}
