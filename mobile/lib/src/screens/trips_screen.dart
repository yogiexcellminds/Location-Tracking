import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../share/share_screen.dart';
import '../theme.dart';
import '../tracking/extra.dart';
import '../tracking/tracker_platform.dart';
import '../tracking/tracker_status.dart';
import '../tracking/trip.dart';
import '../tracking/trip_names.dart';
import 'date_filter.dart';
import 'fact.dart';
import 'trip_facts.dart';
import 'trip_map_screen.dart';
import 'trip_photos.dart';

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

  /// Null shows all.
  DaySpan? _days;

  /// Counts the requests, so that a slow answer for other dates is not shown.
  int _asked = 0;

  @override
  void initState() {
    super.initState();
    _load(fromStart: true);
  }

  Future<void> _load({required bool fromStart}) async {
    final request = ++_asked;
    final names = ref.read(tripNamesProvider.notifier);
    final askedAt = names.now;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final page = await ref
          .read(trackerPlatformProvider)
          .trips(offset: fromStart ? 0 : _trips.length, from: _days?.from, to: _days?.to);
      if (!mounted || request != _asked) return;
      if (!page.offline) names.loaded(page.trips, askedAt: askedAt);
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
      if (mounted && request == _asked) setState(() => _error = e.message);
    } finally {
      if (mounted && request == _asked) setState(() => _loading = false);
    }
  }

  void _chooseDays(DaySpan? days) {
    setState(() {
      _days = days;
      _trips = const [];
      _more = _offline = false;
    });
    _load(fromStart: true);
  }

  @override
  Widget build(BuildContext context) {
    final names = ref.watch(tripNamesProvider);
    final status = ref.watch(trackerStatusProvider).value;
    final pending = status?.pending ?? 0;
    final known = {for (final trip in _trips) trip.id};
    // While loading they would come first and then move.
    final all = [
      if (!_loading && status != null)
        ...status.recentTrips.where(
          (trip) =>
              !known.contains(trip.id) &&
              (_days?.contains(trip.startedAt) ?? true) &&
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
            Align(
              alignment: Alignment.centerLeft,
              child: Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: DateFilter(value: _days, onChanged: _chooseDays),
              ),
            ),
            if (all.isNotEmpty)
              _Summary(
                trips: trips,
                more: _more,
                only: _only,
                onChoose: (mode) => setState(() => _only = mode),
              ),
            for (final trip in trips)
              TripCard(
                trip: trip,
                name: names.of(trip),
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
              Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  _days == null
                      ? 'No trips yet. Each time you start tracking, a new trip is created.'
                      : 'No trips started on these dates.',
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
          FilterMenu<({TravelMode? mode})>(
            tooltip: 'Choose which trips to show',
            label: only?.label ?? 'All trips',
            selected: (mode: only),
            options: {
              const (mode: null): 'All trips',
              for (final mode in TravelMode.values) (mode: mode): mode.label,
            },
            onSelected: (choice) => onChoose(choice.mode),
          ),
        ],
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
    final names = ref.read(tripNamesProvider.notifier);
    final askedAt = names.now;
    try {
      final trip = await ref.read(trackerPlatformProvider).trip(widget.trip.id);
      if (!mounted) return;
      if (!trip.offline) names.loaded([trip], askedAt: askedAt);
      // The phone knows earlier than the server that the trip has ended.
      if (trip.endedAt == null && _trip.endedAt != null) return;
      setState(() => _trip = trip);
    } on TrackerException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  /// The trip has ended, and the server does not know all of it yet.
  bool get _unfinished => _trip.endedAt != null && _trip.distanceM == null;

  void _uploaded(TrackerStatus? before, TrackerStatus? now) {
    final ended = now != null && (!now.sessionActive || now.sessionId != _trip.id);
    final complete = _trip.endedAt != null && _trip.distanceM != null;
    if (ended && !complete && now.pending == 0 && before?.pending != 0) _load();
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
      if (mounted) ref.read(tripNamesProvider.notifier).renamed(_trip.id, name);
    } on TrackerException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final trip = _trip;
    ref.listen(trackerStatusProvider, (before, now) {
      _follow(before?.value?.extras ?? const [], now.value?.extras ?? const []);
      _uploaded(before?.value, now.value);
    });
    final status = ref.watch(trackerStatusProvider).value;
    final extras = status?.extras ?? const <Extra>[];
    final name = ref.watch(tripNamesProvider).of(trip);
    for (final extra in extras) {
      if (extra.kind == ExtraKind.tripPhoto && extra.tripId == trip.id) _added.add(extra.id);
      if (extra.kind == ExtraKind.photoDelete) _deleted.add(extra.id);
    }
    final photos = {...trip.photos, ..._added}.difference(_deleted).toList();
    final nameRefused = extras
        .where((e) => e.kind == ExtraKind.tripName && e.id == trip.id && e.error != null)
        .firstOrNull;
    return Scaffold(
      appBar: AppBar(title: const Text('Trip details')),
      bottomNavigationBar: DecoratedBox(
        decoration: BoxDecoration(
          color: Theme.of(context).scaffoldBackgroundColor,
          border: Border(top: BorderSide(color: Theme.of(context).colorScheme.outlineVariant)),
        ),
        child: SafeArea(
          top: false,
          minimum: const EdgeInsets.only(bottom: 12),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: _TripActions(trip),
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
            TripFacts(trip),
            TripPhotos(tripId: trip.id, photos: photos),
            if (_unfinished && (status?.pending ?? 0) > 0)
              Notice(
                Icons.cloud_upload_outlined,
                'This trip is waiting to be uploaded. Its distance follows after that.',
                tone: Tones.of(context).accent,
              )
            else if (_error case final error?)
              Problem(error, onRetry: _load),
          ],
        ),
      ),
    );
  }
}

/// A walk or run can be shared once it is complete.
class _TripActions extends StatelessWidget {
  const _TripActions(this.trip);

  final Trip trip;

  @override
  Widget build(BuildContext context) {
    void open(Widget page) =>
        Navigator.push(context, MaterialPageRoute<void>(builder: (_) => page));
    void openMap() => open(TripMapScreen(trip: trip));
    const mapIcon = Icon(Icons.map_outlined);
    if (trip.endedAt == null || trip.travelMode?.onFoot != true) {
      return FilledButton.icon(icon: mapIcon, label: const Text('View map'), onPressed: openMap);
    }
    final tooShort = trip.distanceM != null && trip.averageKmh == null;
    const size = Size(64, 52);
    const padding = EdgeInsets.symmetric(horizontal: 12);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (tooShort)
          const Padding(
            padding: EdgeInsets.only(bottom: 8),
            child: Text('This trip is too short to share.'),
          ),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(minimumSize: size, padding: padding),
                icon: mapIcon,
                label: const FittedBox(child: Text('View map')),
                onPressed: openMap,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: FilledButton.icon(
                style: FilledButton.styleFrom(minimumSize: size, padding: padding),
                icon: const Icon(Icons.ios_share),
                label: const FittedBox(child: Text('Share activity')),
                onPressed: trip.averageKmh == null ? null : () => open(ShareScreen(trip: trip)),
              ),
            ),
          ],
        ),
      ],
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
