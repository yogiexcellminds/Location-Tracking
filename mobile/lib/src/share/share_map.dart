import 'dart:async';

import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import '../theme.dart';
import '../tracking/trip.dart';

/// Knows when the background of a [ShareMap] is complete, so that no picture is made before.
class MapTiles {
  static const _step = Duration(milliseconds: 100);
  static const _patience = 100;

  /// Those on the map now. Others were asked for and dropped again while it was built.
  final _tiles = <TileImage>{};
  final _failed = Completer<void>();

  void _fail() {
    if (!_failed.isCompleted) _failed.complete();
  }

  /// Completes when a part of the background could not be loaded.
  Future<void> get failed => _failed.future;

  /// Whether the background arrived completely, and in time.
  Future<bool> complete() async {
    for (var step = 0; step < _patience && !_failed.isCompleted; step++) {
      if (_tiles.isNotEmpty && _tiles.every((tile) => tile.readyToDisplay)) return true;
      await Future<void>.delayed(_step);
    }
    return false;
  }
}

/// The organisation's map in dark colours with the whole route on it. It cannot be moved.
class ShareMap extends StatelessWidget {
  const ShareMap({required this.route, required this.tiles, this.top = 0, super.key});

  final TripRoute route;
  final MapTiles tiles;

  /// Kept free of the route.
  final double top;

  @override
  Widget build(BuildContext context) {
    final lines = [
      for (final line in route.lines)
        if (line.isNotEmpty) line,
    ];
    final (start, finish) = (lines.first.first, lines.last.last);
    final area = LatLngBounds.fromPoints([for (final line in lines) ...line]);
    // The names stand outside the route, or on either side where it ends near its beginning.
    final startRight = start.longitude > area.center.longitude;
    final close = (start.latitude - finish.latitude).abs() < (area.north - area.south) * 0.15;
    final finishRight = close
        ? (start.longitude == finish.longitude ? !startRight : finish.longitude > start.longitude)
        : finish.longitude > area.center.longitude;
    return FlutterMap(
      options: MapOptions(
        backgroundColor: Brand.charcoalDeep,
        initialCameraFit: CameraFit.bounds(
          bounds: area,
          // Enough for the names beside the two ends.
          padding: EdgeInsets.fromLTRB(64, 28 + top, 64, 32),
          maxZoom: 17,
        ),
        maxZoom: 19,
        interactionOptions: const InteractionOptions(flags: InteractiveFlag.none),
      ),
      children: [
        TileLayer(
          urlTemplate: route.map.tileUrl,
          userAgentPackageName: 'com.excellminds.fieldtracker',
          // The picture has three pixels for each of the map's.
          retinaMode: true,
          maxNativeZoom: 19,
          panBuffer: 0,
          tileDisplay: const TileDisplay.instantaneous(),
          tileBuilder: (_, tile, image) => _Counted(
            key: ObjectKey(image),
            tile: image,
            tiles: tiles,
            child: ColorFiltered(colorFilter: _dark, child: tile),
          ),
          errorTileCallback: (_, _, _) => tiles._fail(),
        ),
        // Nothing is drawn between two stretches, because the way there is not known.
        PolylineLayer(
          polylines: [
            for (final line in lines)
              Polyline(
                points: line,
                color: Brand.amber,
                strokeWidth: 5,
                borderColor: Brand.charcoalDeep,
                borderStrokeWidth: 2,
              ),
          ],
        ),
        MarkerLayer(
          markers: [
            _end(finish, 'Finish', right: finishRight),
            _end(start, 'Start', right: close ? !finishRight : startRight),
          ],
        ),
        // Map providers require their name to be visible on the map.
        Align(
          alignment: Alignment.bottomRight,
          child: Container(
            color: const Color(0xB3141416),
            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
            child: Text(
              route.map.attribution,
              style: const TextStyle(color: Color(0xFFD4D4D8), fontSize: 8),
            ),
          ),
        ),
      ],
    );
  }

  Marker _end(LatLng at, String name, {required bool right}) {
    final dot = Container(
      width: 16,
      height: 16,
      decoration: BoxDecoration(
        color: name == 'Start' ? Colors.white : Brand.amber,
        shape: BoxShape.circle,
        border: Border.all(color: name == 'Start' ? Brand.charcoal : Colors.white, width: 3),
      ),
    );
    final label = Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(6)),
      child: Text(
        name,
        style: const TextStyle(color: Brand.charcoal, fontSize: 11, fontWeight: FontWeight.w700),
      ),
    );
    const gap = SizedBox(width: 3);
    return Marker(
      point: at,
      width: 190,
      height: 22,
      child: Row(
        children: [
          Expanded(
            child: right
                ? const SizedBox.shrink()
                : Row(mainAxisAlignment: MainAxisAlignment.end, children: [label, gap]),
          ),
          dot,
          Expanded(child: right ? Row(children: [gap, label]) : const SizedBox.shrink()),
        ],
      ),
    );
  }
}

/// Tells [tiles] about a tile for as long as it is on the map.
class _Counted extends StatefulWidget {
  const _Counted({required this.tile, required this.tiles, required this.child, super.key});

  final TileImage tile;
  final MapTiles tiles;
  final Widget child;

  @override
  State<_Counted> createState() => _CountedState();
}

class _CountedState extends State<_Counted> {
  @override
  void initState() {
    super.initState();
    widget.tiles._tiles.add(widget.tile);
  }

  @override
  void dispose() {
    widget.tiles._tiles.remove(widget.tile);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Grey and inverted, and not fully black or white, so that the route stands out.
const _dark = ColorFilter.matrix([
  -0.17, -0.57, -0.06, 0, 226, //
  -0.17, -0.57, -0.06, 0, 226,
  -0.17, -0.57, -0.06, 0, 232,
  0, 0, 0, 1, 0,
]);
