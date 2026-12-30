import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../screens/fact.dart';
import '../screens/trip_facts.dart';
import '../screens/trip_map_screen.dart';
import '../screens/trip_photos.dart';
import '../tracking/tracker_platform.dart';
import '../tracking/trip.dart';
import 'day_route_page.dart';
import 'portal_api.dart';
import 'widgets.dart';

/// The trips of all engineers the user may see.
class PortalTripsPage extends StatefulWidget {
  const PortalTripsPage({super.key});

  @override
  State<PortalTripsPage> createState() => _PortalTripsPageState();
}

class _PortalTripsPageState extends State<PortalTripsPage> {
  Scope _scope = const Scope();

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Trips')),
    body: SafeArea(
      child: ServerList(
        path: '/trips',
        query: _scope.query,
        header: [ScopeBar(scope: _scope, onChanged: (scope) => setState(() => _scope = scope))],
        summary: (page) => Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Text('${page.count('total')} ${page.count('total') == 1 ? 'trip' : 'trips'}'),
        ),
        empty: _scope.days == null ? 'No trips yet.' : 'No trips started on these dates.',
        item: (context, row) => TripCard(
          trip: Trip.fromJson(row),
          name: row.text('name')!,
          about: '${row.text('engineer')} • ${timeText(row.time('started_at'))}',
          onTap: () => openPage(context, PortalTripPage(id: row.text('trip_id')!)),
        ),
      ),
    ),
  );
}

/// One trip of an engineer. Its name and photos belong to the engineer, so they cannot be changed.
class PortalTripPage extends ConsumerStatefulWidget {
  const PortalTripPage({required this.id, super.key});

  final String id;

  @override
  ConsumerState<PortalTripPage> createState() => _PortalTripPageState();
}

class _PortalTripPageState extends ConsumerState<PortalTripPage> {
  Json? _row;
  Trip? _trip;
  String? _error;
  bool _busy = false;

  PortalApi get _portal => ref.read(portalProvider);

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (_error != null) setState(() => _error = null);
    try {
      final row = await _portal.get('/trips/${widget.id}', {'points': 'false'});
      if (!mounted) return;
      setState(() {
        _row = row;
        _trip = Trip.fromJson(row);
      });
    } on TrackerException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  /// The portal's answer has no map source, because the portal knows it already.
  Future<TripRoute> _route() async {
    final route = await _portal.get('/trips/${widget.id}/route');
    return TripRoute.fromJson({...route, 'map': _row!['map']});
  }

  Future<void> _match() async {
    setState(() => _busy = true);
    try {
      await _portal.send('POST', '/trips/${widget.id}/match', const {});
      if (mounted) showMessage(context, 'Roads and paths are being looked for again.');
      await _load();
    } on TrackerException catch (e) {
      if (mounted) showMessage(context, e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final (row, trip) = (_row, _trip);
    if (row == null || trip == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Trip details')),
        body: Center(
          child: switch (_error) {
            final error? => Problem(error, onRetry: _load),
            null => const CircularProgressIndicator(),
          },
        ),
      );
    }
    return Scaffold(
      appBar: AppBar(title: const Text('Trip details')),
      bottomNavigationBar: SafeArea(
        minimum: const EdgeInsets.all(16),
        child: FilledButton.icon(
          icon: const Icon(Icons.map_outlined),
          label: const Text('View map'),
          onPressed: () => openPage(context, TripMapScreen(trip: trip, load: _route)),
        ),
      ),
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: _load,
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              if (_error case final error?) Problem(error, onRetry: _load),
              Text(trip.name, style: Theme.of(context).textTheme.headlineSmall),
              const SizedBox(height: 12),
              RowCard(
                title: row.text('engineer')!,
                subtitle: personText(row),
                leading: EngineerAvatar(row),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => openPage(
                  context,
                  DayRoutePage(engineer: row.text('engineer_id'), day: trip.startedAt),
                ),
              ),
              TripFacts(trip),
              TripPhotos(tripId: trip.id, photos: trip.photos, folder: '/trips/${trip.id}/photos'),
              if (trip.matching != null && trip.endedAt != null)
                TextButton(
                  onPressed: _busy ? null : _match,
                  child: const Text('Look for roads and paths again'),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
