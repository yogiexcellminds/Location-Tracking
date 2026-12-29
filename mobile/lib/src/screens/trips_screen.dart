import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../tracking/extra.dart';
import '../tracking/tracker_platform.dart';
import '../tracking/trip.dart';
import 'fact.dart';
import 'trip_map_screen.dart';
import 'trip_photos.dart';

String _km(Trip trip) => switch (trip.distanceM) {
  final metres? => '${(metres / 1000).toStringAsFixed(2)} km',
  null => 'Distance follows after upload',
};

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
  bool _offline = false;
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
        _offline = page.offline;
      });
    } on TrackerException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final status = ref.watch(trackerStatusProvider).value;
    final pending = status?.pending ?? 0;
    final known = {for (final trip in _trips) trip.id};
    // While loading they would come first and then move.
    final trips = [
      if (!_loading && status != null)
        ...status.recentTrips.where(
          (trip) =>
              !known.contains(trip.id) &&
              (_trips.isEmpty || trip.startedAt.isAfter(_trips.first.startedAt)),
        ),
      ..._trips,
    ];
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
            if (_offline)
              const ListTile(
                leading: Icon(Icons.cloud_off),
                title: Text('You are offline. These are the trips as last seen by this phone.'),
              ),
            if (pending > 0)
              const ListTile(
                leading: Icon(Icons.cloud_upload_outlined),
                title: Text(
                  'Some records are still on this phone. Trips are complete here once they upload.',
                ),
              ),
            for (final trip in trips)
              ListTile(
                title: Text(status?.nameOf(trip) ?? trip.name),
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
            else if (trips.isEmpty)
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

  /// Photos added while this screen is open stay visible from the upload until the next answer.
  final _added = <String>{};
  final _deleted = <String>{};
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (_error != null) setState(() => _error = null);
    try {
      final trip = await ref.read(trackerPlatformProvider).trip(widget.trip.id);
      if (mounted) setState(() => _trip = trip);
    } on TrackerException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  void _follow(List<Extra> before, List<Extra> now) {
    bool ofTrip(Extra e) => e.tripId == _trip.id || e.id == _trip.id;
    if (now.where(ofTrip).length < before.where(ofTrip).length) _load();
  }

  Future<void> _rename(String current) async {
    final name = await showDialog<String>(
      context: context,
      builder: (_) => _NameDialog(current: current),
    );
    if (name == null || !mounted) return;
    try {
      await ref.read(trackerPlatformProvider).renameTrip(_trip.id, name);
    } on TrackerException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final trip = _trip;
    ref.listen(
      trackerStatusProvider,
      (before, now) => _follow(before?.value?.extras ?? const [], now.value?.extras ?? const []),
    );
    final status = ref.watch(trackerStatusProvider).value;
    final extras = status?.extras ?? const <Extra>[];
    final name = status?.nameOf(trip) ?? trip.name;
    for (final extra in extras) {
      if (extra.kind == ExtraKind.tripPhoto && extra.tripId == trip.id) _added.add(extra.id);
      if (extra.kind == ExtraKind.photoDelete) _deleted.add(extra.id);
    }
    final photos = {...trip.photos, ..._added}.difference(_deleted).toList();
    final nameRefused = extras
        .where((e) => e.kind == ExtraKind.tripName && e.id == trip.id && e.error != null)
        .firstOrNull;
    final ended = trip.endedAt;
    return Scaffold(
      appBar: AppBar(title: const Text('Trip details')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Row(
              children: [
                Expanded(child: Text(name, style: Theme.of(context).textTheme.titleLarge)),
                IconButton(
                  tooltip: 'Change name',
                  icon: const Icon(Icons.edit_outlined),
                  onPressed: () => _rename(name),
                ),
              ],
            ),
            if (nameRefused != null)
              Text(
                'The new name was not accepted: ${nameRefused.error}',
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            if (trip.offline)
              const Text('You are offline. This is what the phone knew about the trip before.'),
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
                    if (trip.phone case final phone?) Fact('Phone', phone),
                  ],
                ),
              ),
            ),
            TripPhotos(tripId: trip.id, photos: photos),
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

class _NameDialog extends StatefulWidget {
  const _NameDialog({required this.current});

  final String current;

  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  late final _name = TextEditingController(text: widget.current)
    ..selection = TextSelection(baseOffset: 0, extentOffset: widget.current.length);
  String? _problem;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _save() {
    final name = _name.text.trim().replaceAll(RegExp(r'\s+'), ' ');
    final problem = tripNameProblem(name);
    if (problem != null) {
      setState(() => _problem = problem);
    } else {
      Navigator.pop(context, name == widget.current ? null : name);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Trip name'),
    content: TextField(
      controller: _name,
      autofocus: true,
      maxLength: maxTripName,
      textCapitalization: TextCapitalization.sentences,
      decoration: InputDecoration(errorText: _problem),
      onChanged: (_) {
        if (_problem != null) setState(() => _problem = null);
      },
      onSubmitted: (_) => _save(),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
      FilledButton(onPressed: _save, child: const Text('Save')),
    ],
  );
}
