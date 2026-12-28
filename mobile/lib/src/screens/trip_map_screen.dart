import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import '../tracking/tracker_platform.dart';
import '../tracking/trip.dart';
import 'fact.dart';

// The portal's colours. They are drawn on the map, which stays light in a dark theme.
const _routeColor = Color(0xFF1B64BE);
const _gapColor = Color(0xFF5A6775);

class TripMapScreen extends ConsumerStatefulWidget {
  const TripMapScreen({required this.trip, super.key});

  final Trip trip;

  @override
  ConsumerState<TripMapScreen> createState() => _TripMapScreenState();
}

class _TripMapScreenState extends ConsumerState<TripMapScreen> {
  TripRoute? _route;

  /// How often the route was replaced; each time the whole route is shown again.
  int _refreshes = 0;
  String? _error;
  bool _loading = false;
  bool _noBackground = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
      _noBackground = false;
    });
    try {
      final route = await ref
          .read(trackerPlatformProvider)
          .tripRoute(widget.trip.id, version: widget.trip.routeVersion);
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
    final inProgress = widget.trip.endedAt == null;
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.trip.name),
        actions: [
          if (inProgress)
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
              if (inProgress) const _Note('Shows what has been uploaded so far.'),
              if (_noBackground)
                const _Note(
                  'The map background could not be loaded. The route itself is complete.',
                ),
              Expanded(child: _map(area, source, route?.lines ?? const [])),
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

  Widget _map(LatLngBounds area, MapSource source, List<List<LatLng>> lines) {
    return FlutterMap(
      key: ValueKey(_refreshes),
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
              Polyline(
                points: [lines[i - 1].last, lines[i].first],
                color: _gapColor,
                strokeWidth: 2,
                pattern: StrokePattern.dashed(segments: const [6, 8]),
              ),
            for (final line in lines)
              Polyline(
                points: line,
                color: _routeColor,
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
