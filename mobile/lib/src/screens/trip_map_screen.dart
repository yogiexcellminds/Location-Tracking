import 'dart:async';

import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import '../tracking/tracker_platform.dart';
import '../tracking/trip.dart';
import '../tracking/trip_names.dart';
import 'fact.dart';

// The portal's colours. They are drawn on the map, which stays light in a dark theme.
const _routeColor = Color(0xFF1B64BE);
const _recordedColor = Color(0xFFC25A00);
const _gapColor = Color(0xFF5A6775);

class TripMapScreen extends ConsumerStatefulWidget {
  const TripMapScreen({required this.trip, this.load, super.key});

  final Trip trip;

  /// Fetches the route of somebody else's trip.
  final Future<TripRoute> Function()? load;

  @override
  ConsumerState<TripMapScreen> createState() => _TripMapScreenState();
}

class _TripMapScreenState extends ConsumerState<TripMapScreen> {
  static const _updateEvery = Duration(seconds: 15);

  TripRoute? _route;

  /// How often the route was replaced; each time the whole route is shown again.
  int _refreshes = 0;
  String? _error;
  bool _loading = false;
  bool _noBackground = false;
  bool _updating = false;
  final _camera = MapController();
  late final Timer _clock;

  bool get _inProgress => widget.trip.endedAt == null;

  @override
  void initState() {
    super.initState();
    _load();
    _clock = Timer.periodic(_updateEvery, (_) => _update());
  }

  @override
  void dispose() {
    _clock.cancel();
    _camera.dispose();
    super.dispose();
  }

  /// Whether the server may soon have a better route.
  bool get _changing {
    final matching = _route?.matching;
    if (_inProgress) return matching?.isFinal != true;
    return matching != null && !matching.isFinal && matching.status != 'FAILED';
  }

  /// Fetches the route again, without moving the map or replacing it by an error.
  Future<void> _update() async {
    final state = WidgetsBinding.instance.lifecycleState;
    // The trip keeps the app running behind other apps. Nobody sees the map then.
    if (state != null && state != AppLifecycleState.resumed) return;
    if (_updating || _loading || _error != null || !_changing) return;
    _updating = true;
    try {
      final tracker = ref.read(trackerPlatformProvider);
      // With little battery left, the phone uploads only every five minutes.
      if (_inProgress && widget.load == null) await tracker.sync();
      final route = await (widget.load?.call() ?? tracker.tripRoute(widget.trip.id));
      if (!mounted || _loading) return;
      final before = _route?.lines.lastOrNull?.last;
      setState(() => _route = route);
      _follow(before, route.lines.lastOrNull?.last);
    } on TrackerException {
      // The next one may work. Until then the last route stays.
    } finally {
      _updating = false;
    }
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
      _noBackground = false;
    });
    try {
      final route =
          await (widget.load?.call() ??
              ref
                  .read(trackerPlatformProvider)
                  .tripRoute(widget.trip.id, version: widget.trip.routeVersion));
      if (!mounted) return;
      setState(() {
        if (_route != null) _refreshes++;
        _route = route;
      });
    } on TrackerException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// Keeps the latest position on the screen, unless the engineer had moved the map away from it.
  void _follow(LatLng? before, LatLng? latest) {
    if (!_inProgress || before == null || latest == null) return;
    final visible = _camera.camera.visibleBounds;
    if (visible.contains(before) && !visible.contains(latest)) {
      _camera.move(latest, _camera.camera.zoom);
    }
  }

  void _tileFailed(TileImage tile, Object error, StackTrace? stack) {
    if (_noBackground) return;
    // Tiles can fail while the map is being built.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() => _noBackground = true);
    });
  }

  @override
  Widget build(BuildContext context) {
    final route = _route;
    final area = _area(route);
    final source = route?.map ?? widget.trip.map;
    return Scaffold(
      appBar: AppBar(
        title: Text(ref.watch(tripNamesProvider).of(widget.trip)),
        actions: [
          if (_inProgress)
            IconButton(
              tooltip: 'Refresh',
              icon: const Icon(Icons.refresh),
              onPressed: _loading ? null : _load,
            ),
        ],
      ),
      body: SafeArea(
        child: switch (_error) {
          final error? => Center(child: Problem(error, onRetry: _load)),
          _ when route != null && route.lines.isEmpty => const Center(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: Text(
                'No locations have been uploaded for this trip.',
                textAlign: TextAlign.center,
              ),
            ),
          ),
          _ when area == null || source == null => const Center(child: CircularProgressIndicator()),
          _ => Column(
            children: [
              if (_loading) const LinearProgressIndicator(),
              if (_note(route) case final note?) _Note(note),
              if (_noBackground)
                const _Note(
                  'The map background could not be loaded. The route itself is complete.',
                ),
              Expanded(child: _map(area, source, route)),
            ],
          ),
        },
      ),
    );
  }

  /// Known from the trip's details before the route itself has arrived.
  LatLngBounds? _area(TripRoute? route) => route == null || route.lines.isEmpty
      ? widget.trip.area
      : LatLngBounds.fromPoints([for (final line in route.lines) ...line]);

  /// Says which part of the route is not on roads, and why. The engineer must not take recorded
  /// points for a matched route.
  String? _note(TripRoute? route) {
    final matching = route?.matching;
    if (_inProgress) {
      // Always the same during a trip, so that the map does not move up and down.
      return matching == null
          ? 'Shows what has been uploaded so far.'
          : 'Shows what has been uploaded so far. Blue follows roads and paths. '
                'Orange connects recorded locations.';
    }
    if (route == null || matching == null || route.lines.isEmpty) return null;
    final roads = [for (var i = 0; i < route.lines.length; i++) route.isOnRoads(i)];
    if (!roads.contains(false)) return null;
    const legend = 'Blue follows roads and paths. Orange connects recorded locations.';
    if (roads.contains(true)) return legend;
    return switch (matching.status) {
      'PENDING' => 'Shows recorded locations. Roads and paths are still being looked for.',
      'FAILED' => 'Shows recorded locations. Roads and paths could not be looked for yet.',
      _ => 'Shows recorded locations. No road or path fits them.',
    };
  }

  Widget _map(LatLngBounds area, MapSource source, TripRoute? route) {
    final lines = route?.lines ?? const [];
    return FlutterMap(
      key: ValueKey(_refreshes),
      mapController: _camera,
      options: MapOptions(
        initialCameraFit: CameraFit.bounds(
          bounds: area,
          padding: const EdgeInsets.all(48),
          maxZoom: 17,
        ),
        maxZoom: 19,
        interactionOptions: const InteractionOptions(
          flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
        ),
      ),
      children: [
        TileLayer(
          urlTemplate: source.tileUrl,
          userAgentPackageName: 'com.excellminds.fieldtracker',
          errorTileCallback: _tileFailed,
        ),
        PolylineLayer(
          polylines: [
            for (var i = 1; i < lines.length; i++)
              if (lines[i - 1].last != lines[i].first)
                Polyline(
                  points: [lines[i - 1].last, lines[i].first],
                  color: _gapColor,
                  strokeWidth: 2,
                  pattern: StrokePattern.dashed(segments: const [6, 8]),
                ),
            for (final (i, line) in lines.indexed)
              Polyline(
                points: line,
                color: route!.matching == null || route.isOnRoads(i) ? _routeColor : _recordedColor,
                strokeWidth: 5,
                borderColor: Colors.white,
                borderStrokeWidth: 1.5,
              ),
          ],
        ),
        if (lines.isNotEmpty)
          MarkerLayer(
            markers: [
              _flag(lines.first.first, 'Start'),
              _flag(lines.last.last, widget.trip.endedAt == null ? 'Latest' : 'End'),
            ],
          ),
        // Map providers require their name to be visible on the map.
        Align(
          alignment: Alignment.bottomRight,
          child: Container(
            color: Colors.white70,
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            child: Text(
              source.attribution,
              style: const TextStyle(color: Colors.black, fontSize: 11),
            ),
          ),
        ),
      ],
    );
  }

  /// The label stands on the point, with a dot at the point itself.
  Marker _flag(LatLng at, String text) => Marker(
    point: at,
    width: 72,
    height: 80,
    child: Column(
      children: [
        SizedBox(
          height: 32,
          child: Align(
            alignment: Alignment.bottomCenter,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(6),
                boxShadow: const [BoxShadow(blurRadius: 4, color: Colors.black26)],
              ),
              child: Text(
                text,
                style: const TextStyle(color: Colors.black, fontSize: 13, height: 1.2),
              ),
            ),
          ),
        ),
        Container(
          width: 16,
          height: 16,
          decoration: BoxDecoration(
            color: _routeColor,
            shape: BoxShape.circle,
            border: Border.all(color: Colors.white, width: 3),
          ),
        ),
      ],
    ),
  );
}

class _Note extends StatelessWidget {
  const _Note(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
    child: Text(text, textAlign: TextAlign.center),
  );
}
