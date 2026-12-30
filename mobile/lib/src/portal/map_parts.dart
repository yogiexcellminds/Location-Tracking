import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import '../tracking/trip.dart';

CameraFit fitPlaces(List<LatLng> places) => CameraFit.bounds(
  bounds: LatLngBounds.fromPoints(places),
  padding: const EdgeInsets.all(48),
  maxZoom: 16,
);

/// The organisation's map with something on it.
class PortalMap extends StatelessWidget {
  const PortalMap({
    required this.source,
    required this.children,
    this.controller,
    this.fit,
    super.key,
  });

  final MapSource source;
  final MapController? controller;
  final CameraFit? fit;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => FlutterMap(
    mapController: controller,
    options: MapOptions(
      // India, until something is known.
      initialCenter: const LatLng(21, 78),
      initialZoom: 4,
      initialCameraFit: fit,
      maxZoom: 19,
      interactionOptions: const InteractionOptions(
        flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
      ),
    ),
    children: [
      TileLayer(
        urlTemplate: source.tileUrl,
        userAgentPackageName: 'com.excellminds.fieldtracker',
        // The list below says the same without a background.
        errorTileCallback: (_, _, _) {},
      ),
      ...children,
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
