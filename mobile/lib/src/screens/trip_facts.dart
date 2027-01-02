import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../theme.dart';
import '../tracking/trip.dart';
import 'fact.dart';
import 'pins.dart';

const _distanceFollows = 'Distance follows after upload';

/// Null until the server has told it.
String? _km(Trip trip) => switch (trip.distanceM) {
  final metres? => '${kmText(metres)} km',
  null => null,
};

// The details of a trip and the pictures made of it show the same figures.
String kmText(double metres) => (metres / 1000).toStringAsFixed(2);
String speedText(double kmh) => kmh.toStringAsFixed(1);

/// Such as 49:30 or 1:05:20.
String clockText(Duration duration) {
  String two(int number) => '$number'.padLeft(2, '0');
  final rest = '${two(duration.inMinutes % 60)}:${two(duration.inSeconds % 60)}';
  return duration.inHours > 0 ? '${duration.inHours}:$rest' : rest.replaceFirst(RegExp('^0'), '');
}

String durationText(Duration duration) {
  final minutes = (duration.inSeconds / 60).round();
  return minutes < 60 ? '$minutes min' : '${minutes ~/ 60} h ${minutes % 60} min';
}

/// The distance and duration of a trip on one line. During a trip both are still growing.
String tripSummary(Trip trip) => switch (trip.endedAt) {
  final ended? =>
    '${_km(trip) ?? _distanceFollows} • ${durationText(ended.difference(trip.startedAt))}',
  null => 'In progress',
};

class TripIcon extends StatelessWidget {
  const TripIcon({this.size = 52, this.mode, super.key});

  final double size;

  /// Shown instead of a route, if it is known.
  final TravelMode? mode;

  @override
  Widget build(BuildContext context) => RoundIcon(
    switch (mode) {
      final mode? => Icon(modeIcon(mode), size: size * 0.54),
      null => RouteIcon(size: size * 0.54),
    },
    tone: (
      strong: Brand.amber,
      soft: Theme.of(context).brightness == Brightness.light ? Brand.charcoal : Brand.charcoalSoft,
    ),
    size: size,
  );
}

/// One trip in a list.
class TripCard extends StatelessWidget {
  const TripCard({
    required this.trip,
    required this.name,
    required this.onTap,
    this.about,
    super.key,
  });

  final Trip trip;
  final String name;
  final VoidCallback onTap;

  /// Whose trip it is, and when, in the portal's list.
  final String? about;

  @override
  Widget build(BuildContext context) {
    final tones = Tones.of(context);
    final ended = trip.endedAt;
    return MergeSemantics(
      child: Card(
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                TripIcon(mode: trip.travelMode),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      for (final line in [?about, ?trip.travelMode?.label])
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Text(
                            line,
                            style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
                          ),
                        ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          Pill(
                            _km(trip) ?? _distanceFollows,
                            icon: const RouteIcon(size: 16),
                            tone: tones.accent,
                          ),
                          if (ended == null)
                            Pill('In progress', tone: tones.good)
                          else
                            Pill(
                              durationText(ended.difference(trip.startedAt)),
                              icon: const Icon(Icons.schedule),
                              tone: tones.accent,
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Icon(Icons.chevron_right, color: Theme.of(context).colorScheme.outline),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// What is known about one trip.
class TripFacts extends StatelessWidget {
  const TripFacts(this.trip, {super.key});

  final Trip trip;

  @override
  Widget build(BuildContext context) {
    final ended = trip.endedAt;
    final onFoot = trip.travelMode?.onFoot ?? false;
    return Column(
      children: [
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _Tile(const RouteIcon(size: 18), 'Distance', _km(trip) ?? '—'),
              const SizedBox(width: 8),
              _Tile(const Icon(Icons.timer_outlined), 'Duration', switch (trip.duration) {
                final duration? => onFoot ? clockText(duration) : durationText(duration),
                null => '—',
              }),
              const SizedBox(width: 8),
              _Tile(
                Icon(modeIcon(trip.travelMode ?? TravelMode.driving)),
                'Mode',
                trip.travelMode?.label ?? '—',
                dot: trip.travelMode != null,
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: FactList([
              if (trip.distanceM == null) const Fact('Distance', 'Follows after upload'),
              if (onFoot) ...[
                if (trip.averageKmh case final speed?)
                  Fact('Average speed', '${speedText(speed)} km/h'),
                if (trip.pace case final pace?) Fact('Average pace', '${clockText(pace)} /km'),
                Fact('Date', DateFormat.yMMMEd().format(trip.startedAt)),
              ],
              if (trip.matching case final matching? when matching.matchedDistanceM > 0)
                Fact('Along roads & paths', '${(matching.distanceM / 1000).toStringAsFixed(2)} km'),
              Fact('Started', timeText(trip.startedAt)),
              Fact('Ended', ended == null ? 'In progress' : timeText(ended)),
              Fact('Records location', intervalText(trip.intervalSeconds)),
              if (trip.pointsUsed case final used?) Fact('Locations used', '$used'),
              if (trip.pointsNotUsed case final notUsed? when notUsed > 0)
                Fact('Not used, for example poor GPS', '$notUsed'),
              if (trip.phone case final phone?) Fact('Phone', phone),
            ]),
          ),
        ),
      ],
    );
  }
}

IconData modeIcon(TravelMode mode) => switch (mode) {
  TravelMode.walking => Icons.directions_walk,
  TravelMode.running => Icons.directions_run,
  TravelMode.driving => Icons.directions_car_outlined,
};

/// One of the main figures of a trip.
class _Tile extends StatelessWidget {
  const _Tile(this.icon, this.label, this.value, {this.dot = false});

  final Widget icon;
  final String label;
  final String value;
  final bool dot;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Expanded(
      child: MergeSemantics(
        child: Card(
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Row(
                    children: [
                      IconTheme(
                        data: IconThemeData(size: 18, color: theme.colorScheme.primary),
                        child: icon,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        label,
                        style: TextStyle(color: theme.colorScheme.onSurfaceVariant, fontSize: 13),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Row(
                    children: [
                      Text(
                        value,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      if (dot) ...[
                        const SizedBox(width: 8),
                        const Icon(Icons.circle, size: 9, color: Brand.amber),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
