import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../tracking/tracker_platform.dart';
import '../tracking/trip.dart';
import 'fact.dart';
import 'trip_map_screen.dart';

String _km(Trip trip) => '${(trip.distanceM / 1000).toStringAsFixed(2)} km';

String _duration(Duration duration) {
  final minutes = (duration.inSeconds / 60).round();
  return minutes < 60 ? '$minutes min' : '${minutes ~/ 60} h ${minutes % 60} min';
}

/// The signed-in engineer's own trips, newest first.
class TripsScreen extends ConsumerStatefulWidget {
  const TripsScreen({super.key});

  @override
  ConsumerState<TripsScreen> createState() => _TripsScreenState();
}

class _TripsScreenState extends ConsumerState<TripsScreen> {
  List<Trip> _trips = const [];
  bool _more = false;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load(fromStart: true);
  }

  Future<void> _load({required bool fromStart}) async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final page = await ref
          .read(trackerPlatformProvider)
          .trips(offset: fromStart ? 0 : _trips.length);
      if (!mounted) return;
      setState(() {
        // A trip started meanwhile moves the pages along, so a trip can arrive twice.
        final known = {if (!fromStart) ..._trips.map((trip) => trip.id)};
        _trips = [
          if (!fromStart) ..._trips,
          ...page.trips.where((trip) => !known.contains(trip.id)),
        ];
        _more = page.more;
      });
    } on TrackerException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final pending = ref.watch(trackerStatusProvider).value?.pending ?? 0;
    return Scaffold(
      appBar: AppBar(
        title: const Text('My trips'),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            icon: const Icon(Icons.refresh),
            onPressed: _loading ? null : () => _load(fromStart: true),
          ),
        ],
      ),
      body: SafeArea(
        child: ListView(
          children: [
            if (pending > 0)
              const ListTile(
                leading: Icon(Icons.cloud_upload_outlined),
                title: Text(
                  'Some records are still on this phone. Trips are complete here once they upload.',
                ),
              ),
            for (final trip in _trips)
              ListTile(
                title: Text(trip.name),
                subtitle: Text(
                  trip.endedAt == null
                      ? '${_km(trip)}, in progress'
                      : '${_km(trip)}, ${_duration(trip.endedAt!.difference(trip.startedAt))}',
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(builder: (_) => TripScreen(trip: trip)),
                ),
              ),
            if (_loading)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (_error case final error?)
              Problem(error, onRetry: () => _load(fromStart: _trips.isEmpty))
            else if (_trips.isEmpty)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  'No trips yet. Each time you start tracking, a new trip is created.',
                  textAlign: TextAlign.center,
                ),
              )
            else if (_more)
              TextButton(
                onPressed: () => _load(fromStart: false),
                child: const Text('Show older trips'),
              ),
          ],
        ),
      ),
    );
  }
}

class TripScreen extends ConsumerStatefulWidget {
  const TripScreen({required this.trip, super.key});

  /// As the list showed it, so there is something to read while the details load.
  final Trip trip;

  @override
  ConsumerState<TripScreen> createState() => _TripScreenState();
}

class _TripScreenState extends ConsumerState<TripScreen> {
  late Trip _trip = widget.trip;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final trip = await ref.read(trackerPlatformProvider).trip(widget.trip.id);
      if (mounted) setState(() => _trip = trip);
    } on TrackerException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final trip = _trip;
    final ended = trip.endedAt;
    return Scaffold(
      appBar: AppBar(title: const Text('Trip details')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(trip.name, style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 12),
            Card(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
                child: Column(
                  children: [
                    Fact('Distance', _km(trip)),
                    if (trip.matching case final matching? when matching.matchedDistanceM > 0)
                      Fact(
                        'Along roads and paths',
                        '${(matching.distanceM / 1000).toStringAsFixed(2)} km',
                      ),
                    if (trip.travelMode case final mode?) Fact('Travelled by', mode.label),
                    Fact('Started', timeText(trip.startedAt)),
                    Fact('Ended', ended == null ? 'In progress' : timeText(ended)),
                    if (ended != null)
                      Fact('Duration', _duration(ended.difference(trip.startedAt))),
                    Fact('Records location', intervalText(trip.intervalSeconds)),
                    if (trip.pointsUsed case final used?) Fact('Locations used', '$used'),
                    if (trip.pointsNotUsed case final notUsed? when notUsed > 0)
                      Fact('Not used, for example poor GPS', '$notUsed'),
                    Fact('Phone', trip.phone),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
            FilledButton.icon(
              icon: const Icon(Icons.map_outlined),
              label: const Text('View map'),
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute<void>(builder: (_) => TripMapScreen(trip: trip)),
              ),
            ),
            if (_error case final error?) Problem(error, onRetry: _load),
          ],
        ),
      ),
    );
  }
}
