import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../theme.dart';
import '../tracking/extra.dart';
import '../tracking/tracker_platform.dart';
import '../tracking/trip.dart';
import 'fact.dart';
import 'pins.dart';
import 'trip_map_screen.dart';
import 'trip_photos.dart';

const _distanceFollows = 'Distance follows after upload';

/// Null until the server has told it.
String? _km(Trip trip) => switch (trip.distanceM) {
  final metres? => '${(metres / 1000).toStringAsFixed(2)} km',
  null => null,
};

String _duration(Duration duration) {
  final minutes = (duration.inSeconds / 60).round();
  return minutes < 60 ? '$minutes min' : '${minutes ~/ 60} h ${minutes % 60} min';
}

/// The signed-in engineer's own trips, newest first.
class TripsScreen extends ConsumerStatefulWidget {
  const TripsScreen({required this.onBack, super.key});

  /// It is one of the main pages, so there is no page below it to return to.
  final VoidCallback onBack;

  @override
  ConsumerState<TripsScreen> createState() => _TripsScreenState();
}

class _TripsScreenState extends ConsumerState<TripsScreen> {
  List<Trip> _trips = const [];
  bool _more = false;
  bool _offline = false;
  bool _loading = true;
  String? _error;

  /// Null shows all.
  TravelMode? _only;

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
    final all = [
      if (!_loading && status != null)
        ...status.recentTrips.where(
          (trip) =>
              !known.contains(trip.id) &&
              (_trips.isEmpty || trip.startedAt.isAfter(_trips.first.startedAt)),
        ),
      ..._trips,
    ];
    final trips = [
      for (final trip in all)
        if (_only == null || trip.travelMode == _only) trip,
    ];
    final tones = Tones.of(context);
    return Scaffold(
      appBar: AppBar(
        leading: BackButton(onPressed: widget.onBack),
        title: const Column(
          children: [
            Text('My trips'),
            Text(
              appName,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w400,
                color: Color(0xFFA9B8D0),
              ),
            ),
          ],
        ),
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
          padding: const EdgeInsets.all(16),
          children: [
            if (_offline)
              Notice(
                Icons.cloud_off,
                'You are offline. These are the trips as last seen by this phone.',
                tone: tones.warn,
              ),
            if (pending > 0)
              Notice(
                Icons.cloud_upload_outlined,
                'Some records are still on this phone. Trips are complete here once they upload.',
                tone: tones.off,
              ),
            if (all.isNotEmpty)
              _Summary(
                trips: trips,
                more: _more,
                only: _only,
                onChoose: (mode) => setState(() => _only = mode),
              ),
            for (final trip in trips)
              _TripCard(
                trip: trip,
                name: status?.nameOf(trip) ?? trip.name,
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
            else if (all.isEmpty)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  'No trips yet. Each time you start tracking, a new trip is created.',
                  textAlign: TextAlign.center,
                ),
              )
            else ...[
              if (trips.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(
                    'None of the trips shown here is by ${_only!.label.toLowerCase()}.',
                    textAlign: TextAlign.center,
                  ),
                ),
              if (_more)
                TextButton(
                  onPressed: () => _load(fromStart: false),
                  child: const Text('Show older trips'),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

/// How many trips are listed and from when, and a choice of which.
class _Summary extends StatelessWidget {
  const _Summary({
    required this.trips,
    required this.more,
    required this.only,
    required this.onChoose,
  });

  final List<Trip> trips;

  /// The server has older ones, so the number is not that of all trips.
  final bool more;
  final TravelMode? only;
  final void Function(TravelMode?) onChoose;

  String get _text {
    final count = more
        ? '${trips.length} latest ${trips.length == 1 ? 'trip' : 'trips'}'
        : '${trips.length} ${trips.length == 1 ? 'trip' : 'trips'} recorded';
    if (trips.isEmpty) return count;
    final month = DateFormat.yMMMM();
    final first = month.format(trips.last.startedAt);
    final last = month.format(trips.first.startedAt);
    return first == last ? '$count • $last' : '$count • $first to $last';
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        children: [
          Expanded(
            child: Text(_text, style: TextStyle(color: colors.onSurfaceVariant)),
          ),
          const SizedBox(width: 12),
          // A null value would count as closing the menu.
          PopupMenuButton<({TravelMode? mode})>(
            tooltip: 'Choose which trips to show',
            initialValue: (mode: only),
            onSelected: (choice) => onChoose(choice.mode),
            itemBuilder: (_) => [
              const PopupMenuItem(value: (mode: null), child: Text('All trips')),
              for (final mode in TravelMode.values)
                PopupMenuItem(value: (mode: mode), child: Text(mode.label)),
            ],
            child: Container(
              constraints: const BoxConstraints(minHeight: 44),
              padding: const EdgeInsets.only(left: 14, right: 8),
              decoration: BoxDecoration(
                color: colors.primary.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(99),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    only?.label ?? 'All trips',
                    style: TextStyle(fontWeight: FontWeight.w500, color: colors.primary),
                  ),
                  Icon(Icons.arrow_drop_down, color: colors.primary),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _TripCard extends StatelessWidget {
  const _TripCard({required this.trip, required this.name, required this.onTap});

  final Trip trip;
  final String name;
  final VoidCallback onTap;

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
                RoundIcon(
                  const RouteIcon(size: 28, color: Color(0xFF06B6D4)),
                  tone: tones.cyan,
                  size: 52,
                ),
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
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          Pill(
                            _km(trip) ?? _distanceFollows,
                            icon: const RouteIcon(size: 16),
                            tone: tones.cyan,
                          ),
                          if (ended == null)
                            Pill('In progress', tone: tones.good)
                          else
                            Pill(
                              _duration(ended.difference(trip.startedAt)),
                              icon: const Icon(Icons.schedule),
                              tone: tones.cyan,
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
      bottomNavigationBar: DecoratedBox(
        decoration: BoxDecoration(
          color: Theme.of(context).cardTheme.color,
          border: Border(top: BorderSide(color: Theme.of(context).colorScheme.outlineVariant)),
        ),
        child: SafeArea(
          top: false,
          minimum: const EdgeInsets.only(bottom: 12),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: FilledButton.icon(
              icon: const Icon(Icons.map_outlined),
              label: const Text('View map'),
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute<void>(builder: (_) => TripMapScreen(trip: trip)),
              ),
            ),
          ),
        ),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Row(
              children: [
                Expanded(child: Text(name, style: Theme.of(context).textTheme.headlineSmall)),
                const SizedBox(width: 8),
                IconButton.outlined(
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
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Notice(
                  Icons.cloud_off,
                  'You are offline. This is what the phone knew about the trip before.',
                  tone: Tones.of(context).warn,
                ),
              ),
            const SizedBox(height: 12),
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _Tile(const RouteIcon(size: 18), 'Distance', _km(trip) ?? '—'),
                  const SizedBox(width: 8),
                  _Tile(
                    const Icon(Icons.timer_outlined),
                    'Duration',
                    ended == null ? '—' : _duration(ended.difference(trip.startedAt)),
                  ),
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
                  if (trip.matching case final matching? when matching.matchedDistanceM > 0)
                    Fact(
                      'Along roads & paths',
                      '${(matching.distanceM / 1000).toStringAsFixed(2)} km',
                    ),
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
            TripPhotos(tripId: trip.id, photos: photos),
            if (_error case final error?) Problem(error, onRetry: _load),
          ],
        ),
      ),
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
                        const Icon(Icons.circle, size: 9, color: Brand.cyan),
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
