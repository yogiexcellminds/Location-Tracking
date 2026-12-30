import 'dart:async';

import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import '../screens/date_filter.dart';
import '../screens/fact.dart';
import '../tracking/tracker_platform.dart';
import '../theme.dart';
import 'day_track.dart';
import 'map_parts.dart';
import 'portal_api.dart';
import 'widgets.dart';

const _routeColor = Color(0xFF1B64BE);

/// The route of one engineer on one day, or of one of its trips, which can be played.
class DayRoutePage extends ConsumerStatefulWidget {
  const DayRoutePage({this.engineer, this.day, super.key});

  final String? engineer;

  /// Today without one.
  final DateTime? day;

  @override
  ConsumerState<DayRoutePage> createState() => _DayRoutePageState();
}

class _DayRoutePageState extends ConsumerState<DayRoutePage> {
  static const _frame = Duration(milliseconds: 50);

  /// Seconds of the day that pass in one second.
  static const _speeds = {60: '1 min/s', 300: '5 min/s', 900: '15 min/s'};

  late String? _engineer = widget.engineer;
  late DaySpan _day = switch (widget.day) {
    final day? => DaySpan(DateUtils.dateOnly(day), DateUtils.dateOnly(day)),
    null => DaySpan.latest(1),
  };
  String? _trip;
  Json? _route;
  DayTrack? _track;
  String? _error;
  DateTime? _clock;
  Timer? _player;
  int _speed = 300;
  int _asked = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _player?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    final request = ++_asked;
    _pause();
    setState(() {
      _route = _track = _clock = _trip = _error = null;
    });
    final engineer = _engineer;
    if (engineer == null) return;
    try {
      final route = await ref.read(portalProvider).get('/routes', {
        'engineer_id': engineer,
        'day': _day.from,
      });
      if (!mounted || request != _asked) return;
      _route = route;
      _show(null);
    } on TrackerException catch (e) {
      if (mounted && request == _asked) setState(() => _error = e.message);
    }
  }

  /// A null [trip] shows the whole day.
  void _show(String? trip) {
    _pause();
    setState(() {
      _trip = trip;
      _track = DayTrack(
        _route!.rows('points').where((p) => trip == null || p.text('session_id') == trip),
      );
      _clock = _track!.isEmpty ? null : _track!.start;
    });
  }

  void _pause() {
    _player?.cancel();
    _player = null;
  }

  void _play() {
    final track = _track!;
    if (_player != null) {
      setState(_pause);
      return;
    }
    setState(() {
      if (!_clock!.isBefore(track.end)) _clock = track.start;
      _player = Timer.periodic(_frame, (_) {
        setState(() {
          _clock = track.advance(_clock!, _frame * _speed);
          if (!_clock!.isBefore(track.end)) _pause();
        });
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    final me = ref.watch(meProvider).value;
    final track = _track;
    final engineer = me?.engineers.where((r) => r.text('engineer_id') == _engineer).firstOrNull;
    final trips = _route?.rows('trips') ?? const <Json>[];
    return Scaffold(
      appBar: AppBar(title: const Text('Route playback')),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  PickerButton(
                    label: engineer?.text('display_name') ?? 'Choose an engineer',
                    onTap: me == null
                        ? null
                        : () async {
                            final choice = await pickEngineer(context, me);
                            if (choice == null) return;
                            _engineer = choice.id;
                            await _load();
                          },
                  ),
                  DateFilter(
                    value: _day,
                    allowAll: false,
                    onlyDay: true,
                    onChanged: (day) {
                      _day = day!;
                      _load();
                    },
                  ),
                  if (trips.length > 1)
                    FilterMenu<String>(
                      tooltip: 'Choose a trip',
                      label:
                          trips
                              .where((trip) => trip.text('trip_id') == _trip)
                              .firstOrNull
                              ?.text('name') ??
                          'All ${trips.length} trips',
                      selected: _trip ?? '',
                      options: {
                        '': 'All ${trips.length} trips',
                        for (final trip in trips) trip.text('trip_id')!: trip.text('name')!,
                      },
                      onSelected: (id) => _show(id.isEmpty ? null : id),
                    ),
                ],
              ),
            ),
            Expanded(child: _content(me, track, trips)),
          ],
        ),
      ),
    );
  }

  Widget _content(Me? me, DayTrack? track, List<Json> trips) {
    if (_error case final error?) return Center(child: Problem(error, onRetry: _load));
    if (_engineer == null) return const Center(child: Text('Choose an engineer to see a route.'));
    if (me == null || track == null) return const Center(child: CircularProgressIndicator());
    if (track.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text('No route was recorded.', textAlign: TextAlign.center),
        ),
      );
    }
    final clock = _clock!;
    final length = track.end.difference(track.start).inMilliseconds;
    final distance = _trip == null
        ? _route!.number('distance_m')
        : trips.firstWhere((trip) => trip.text('trip_id') == _trip).number('distance_m');
    final stops = _route!
        .rows('stops')
        .where((s) => _trip == null || s.text('session_id') == _trip);
    return Column(
      children: [
        Expanded(
          child: PortalMap(
            // Another route is shown from its own place.
            key: ValueKey((_engineer, _day, _trip)),
            source: me.map,
            fit: fitPlaces(track.places),
            children: [
              PolylineLayer(
                polylines: [
                  for (var i = 1; i < track.stretches.length; i++)
                    Polyline(
                      points: [track.stretches[i - 1].last.place, track.stretches[i].first.place],
                      color: const Color(0xFF5A6775),
                      strokeWidth: 2,
                      pattern: StrokePattern.dashed(segments: const [6, 8]),
                    ),
                  for (final stretch in track.stretches)
                    Polyline(
                      points: [for (final point in stretch) point.place],
                      color: _routeColor,
                      strokeWidth: 5,
                      borderColor: Colors.white,
                      borderStrokeWidth: 1.5,
                    ),
                ],
              ),
              MarkerLayer(
                markers: [
                  for (final stop in stops)
                    Marker(
                      point: LatLng(
                        stop.number('latitude')!.toDouble(),
                        stop.number('longitude')!.toDouble(),
                      ),
                      width: 30,
                      height: 30,
                      child: Tooltip(
                        triggerMode: TooltipTriggerMode.tap,
                        message:
                            'Stopped ${clockText(stop.time('started_at'))} – '
                            '${clockText(stop.time('ended_at'))}',
                        child: const _Dot(Icons.pause, Color(0xFFB45309)),
                      ),
                    ),
                  if (track.placeAt(clock) case final place?)
                    Marker(
                      point: place,
                      width: 34,
                      height: 34,
                      child: const _Dot(Icons.navigation, Brand.charcoal),
                    ),
                ],
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 8, 16, 8),
          child: Column(
            children: [
              Row(
                children: [
                  IconButton.filled(
                    tooltip: _player == null ? 'Play' : 'Pause',
                    icon: Icon(_player == null ? Icons.play_arrow : Icons.pause),
                    onPressed: length == 0 ? null : _play,
                  ),
                  Expanded(
                    child: Slider(
                      label: clockText(clock),
                      semanticFormatterCallback: (_) => clockText(clock),
                      max: length == 0 ? 1 : length.toDouble(),
                      value: clock.difference(track.start).inMilliseconds.toDouble(),
                      onChanged: length == 0
                          ? null
                          : (value) => setState(() {
                              _pause();
                              _clock = track.start.add(Duration(milliseconds: value.round()));
                            }),
                    ),
                  ),
                  FilterMenu<int>(
                    tooltip: 'Speed',
                    label: _speeds[_speed]!,
                    selected: _speed,
                    options: _speeds,
                    onSelected: (speed) => setState(() => _speed = speed),
                  ),
                ],
              ),
              Padding(
                padding: const EdgeInsets.only(left: 8, top: 4),
                child: Text(
                  '${clockText(clock)}'
                  '${track.placeAt(clock) == null ? ' • route not known' : ''}'
                  ' • ${kmText(distance)}'
                  ' • ${stops.length} ${stops.length == 1 ? 'stop' : 'stops'}',
                ),
              ),
              const Text(
                'Stops are worked out from locations. They do not prove a visit.',
                style: TextStyle(fontSize: 12),
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _Dot extends StatelessWidget {
  const _Dot(this.icon, this.color);

  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: color,
      shape: BoxShape.circle,
      border: Border.all(color: Colors.white, width: 2),
    ),
    child: Icon(icon, size: 16, color: Colors.white),
  );
}
