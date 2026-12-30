import 'package:latlong2/latlong.dart';

import 'portal_api.dart';

/// A recorded point that counts.
class TrackPoint {
  TrackPoint(Json json)
    : at = json.time('event_time')!,
      trip = json.text('session_id')!,
      gapBefore = json.flag('gap_before'),
      place = switch (json['line']) {
        [final num latitude, final num longitude] => LatLng(
          latitude.toDouble(),
          longitude.toDouble(),
        ),
        _ => LatLng(json.number('latitude')!.toDouble(), json.number('longitude')!.toDouble()),
      };

  final DateTime at;
  final String trip;
  final bool gapBefore;

  /// Where to draw it.
  final LatLng place;
}

/// The route of a day, split where it is not known. As in web/src/app/core/track.ts.
class DayTrack {
  factory DayTrack(Iterable<Json> points) {
    final stretches = <List<TrackPoint>>[];
    for (final json in points) {
      if (json.text('status') != 'ACCEPTED') continue;
      final point = TrackPoint(json);
      final before = stretches.lastOrNull?.last;
      if (before == null || before.trip != point.trip || point.gapBefore) stretches.add([]);
      stretches.last.add(point);
    }
    return DayTrack._(stretches);
  }

  const DayTrack._(this.stretches);

  /// Each without an interruption, in time order.
  final List<List<TrackPoint>> stretches;

  bool get isEmpty => stretches.isEmpty;
  DateTime get start => stretches.first.first.at;
  DateTime get end => stretches.last.last.at;
  List<LatLng> get places => [
    for (final stretch in stretches)
      for (final point in stretch) point.place,
  ];

  /// Where the engineer was, or null while the route is not known.
  LatLng? placeAt(DateTime time) {
    for (final points in stretches) {
      if (time.isBefore(points.first.at) || time.isAfter(points.last.at)) continue;
      var (low, high) = (0, points.length - 1);
      while (low < high) {
        final middle = (low + high + 1) ~/ 2;
        if (points[middle].at.isAfter(time)) {
          high = middle - 1;
        } else {
          low = middle;
        }
      }
      final from = points[low];
      if (low + 1 == points.length) return from.place;
      final to = points[low + 1];
      final length = to.at.difference(from.at).inMilliseconds;
      final share = length == 0 ? 0 : time.difference(from.at).inMilliseconds / length;
      return LatLng(
        from.place.latitude + share * (to.place.latitude - from.place.latitude),
        from.place.longitude + share * (to.place.longitude - from.place.longitude),
      );
    }
    return null;
  }

  /// Moves the clock on, without waiting through times in which nothing is known.
  DateTime advance(DateTime time, Duration by) {
    final target = time.add(by);
    if (!target.isBefore(end)) return end;
    if (placeAt(target) != null) return target;
    return stretches.firstWhere((points) => !points.first.at.isBefore(target)).first.at;
  }
}
