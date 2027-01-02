import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../screens/add_photo.dart';
import '../tracking/tracker_platform.dart';
import '../tracking/trip.dart';
import 'route_shape.dart';
import 'share_card.dart';
import 'share_map.dart';

/// Makes a picture of a finished walk or run and hands it to another app.
class ShareScreen extends ConsumerStatefulWidget {
  const ShareScreen({required this.trip, super.key});

  /// Has ended, and has a distance.
  final Trip trip;

  @override
  ConsumerState<ShareScreen> createState() => _ShareScreenState();
}

class _ShareScreenState extends ConsumerState<ShareScreen> {
  final _picture = GlobalKey();
  ShareTemplate _template = ShareTemplate.minimal;
  ShareFormat _format = ShareFormat.portrait;

  TripRoute? _route;
  RouteShape? _shape;
  bool _loading = true;
  String? _routeError;

  /// Null once the background of the map turned out not to be available.
  MapTiles? _tiles = MapTiles();

  ui.Image? _photo;
  Alignment _photoAt = Alignment.center;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _watch(_tiles!);
    _loadRoute();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    precacheImage(shareLogo, context);
  }

  @override
  void dispose() {
    _photo?.dispose();
    super.dispose();
  }

  Future<void> _watch(MapTiles tiles) async {
    await tiles.failed;
    // Tiles can fail while the map is being built.
    await WidgetsBinding.instance.endOfFrame;
    if (mounted && _tiles == tiles) setState(() => _tiles = null);
  }

  Future<void> _loadRoute() async {
    setState(() {
      _loading = true;
      _routeError = null;
    });
    try {
      final trip = widget.trip;
      final route = await ref
          .read(trackerPlatformProvider)
          .tripRoute(trip.id, version: trip.routeVersion);
      if (!mounted) return;
      setState(() {
        _route = route;
        _shape = RouteShape.of(route.lines);
      });
    } on TrackerException catch (e) {
      if (mounted) setState(() => _routeError = e.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _show(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  void _pickTemplate(ShareTemplate template) {
    if (template == _template) {
      if (template == ShareTemplate.photo && _photo == null) _pickPhoto();
      return;
    }
    setState(() => _template = template);
    if (template == ShareTemplate.photo && _photo == null) _pickPhoto();
  }

  void _pickFormat(ShareFormat format) {
    if (format == _format) return;
    setState(() => _format = format);
  }

  Future<void> _pickPhoto() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final photo = await pickImage(ref, ImageSource.gallery);
      if (photo == null) return;
      if (!mounted) return photo.dispose();
      final before = _photo;
      setState(() {
        _photo = photo;
        _photoAt = Alignment.center;
      });
      before?.dispose();
    } on TrackerException catch (e) {
      if (mounted) _show(e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Shows another part of a photo that does not fit the shape of the picture.
  void _movePhoto(DragUpdateDetails details, Size shown) {
    final photo = _photo;
    if (photo == null) return;
    final size = Size(photo.width.toDouble(), photo.height.toDouble());
    final covering =
        size *
        (shown.width / size.width > shown.height / size.height
            ? shown.width / size.width
            : shown.height / size.height);
    double moved(double at, double by, double spare) =>
        spare < 1 ? at : (at - by * 2 / spare).clamp(-1, 1);
    setState(() {
      _photoAt = Alignment(
        moved(_photoAt.x, details.delta.dx, covering.width - shown.width),
        moved(_photoAt.y, details.delta.dy, covering.height - shown.height),
      );
    });
  }

  Future<void> _share() async {
    setState(() => _busy = true);
    try {
      final tiles = _tiles;
      if (_template == ShareTemplate.map && tiles != null && !await tiles.complete()) {
        if (!mounted) return;
        setState(() => _tiles = null);
      }
      if (!mounted) return;
      await precacheImage(shareLogo, context);
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
      final png = await _render();
      final trip = widget.trip;
      final day = DateFormat('yyyy-MM-dd', 'en_US').format(trip.startedAt);
      final kind = trip.travelMode == TravelMode.running ? 'run' : 'walk';
      await ref.read(trackerPlatformProvider).sharePicture(png, 'track-sales-$kind-$day.png');
    } on TrackerException catch (e) {
      if (mounted) _show(e.message);
    } on Exception {
      // For example not enough memory.
      if (mounted) _show('The picture could not be made. Try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<Uint8List> _render() async {
    final boundary = _picture.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: sharePixelRatio);
    try {
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      return bytes!.buffer.asUint8List();
    } finally {
      image.dispose();
    }
  }

  ShareCard _card(ShareTemplate template, {bool preview = true}) => ShareCard(
    template: template,
    format: _format,
    trip: widget.trip,
    shape: _shape,
    route: _route,
    tiles: preview ? _tiles : null,
    photo: _photo,
    photoAt: _photoAt,
  );

  String? get _note {
    if (_template == ShareTemplate.photo) {
      return _photo == null ? null : 'Drag the photo to move it.';
    }
    if (_template != ShareTemplate.map) return null;
    return _tiles == null
        ? 'The map background could not be loaded. The route itself is complete.'
        : 'People can see where you started and finished.';
  }

  @override
  Widget build(BuildContext context) {
    final needsPhoto = _template == ShareTemplate.photo && _photo == null;
    return Scaffold(
      appBar: AppBar(title: const Text('Share activity')),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(child: _preview()),
            if (_note case final note?)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: Text(note, textAlign: TextAlign.center),
              ),
            if (_routeError case final error?) _noRoute(error),
            const SizedBox(height: 12),
            _formats(),
            const SizedBox(height: 12),
            _templates(),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  icon: _busy
                      ? const SizedBox.square(
                          dimension: 20,
                          child: CircularProgressIndicator(strokeWidth: 2.5),
                        )
                      : Icon(needsPhoto ? Icons.photo_library_outlined : Icons.ios_share),
                  label: Text(needsPhoto ? 'Choose photo' : 'Share'),
                  onPressed: _busy || _loading ? null : (needsPhoto ? _pickPhoto : _share),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _preview() => Padding(
    padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
    child: Stack(
      alignment: Alignment.center,
      children: [
        Semantics(
          label: 'Preview of the picture',
          image: true,
          child: GestureDetector(
            onTap: _template == ShareTemplate.photo ? _pickPhoto : null,
            child: FittedBox(
              child: GestureDetector(
                onPanUpdate: _template == ShareTemplate.photo && _photo != null
                    ? (details) => _movePhoto(details, _format.size)
                    : null,
                // Only on the screen; the picture itself has no edge and straight corners.
                child: _Framed(
                  radius: 14,
                  child: RepaintBoundary(key: _picture, child: _card(_template)),
                ),
              ),
            ),
          ),
        ),
        if (_loading) const CircularProgressIndicator(),
      ],
    ),
  );

  Widget _noRoute(String error) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 8, 8, 0),
    child: Row(
      children: [
        Expanded(child: Text('The route could not be loaded. $error')),
        TextButton(onPressed: _loading ? null : _loadRoute, child: const Text('Try again')),
      ],
    ),
  );

  Widget _formats() => SegmentedButton<ShareFormat>(
    showSelectedIcon: false,
    segments: [
      for (final format in ShareFormat.values)
        ButtonSegment(value: format, label: Text(format.label)),
    ],
    selected: {_format},
    onSelectionChanged: _busy ? null : (chosen) => _pickFormat(chosen.single),
  );

  Widget _templates() {
    final colors = Theme.of(context).colorScheme;
    const height = 92.0;
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(
        children: [
          for (final template in ShareTemplate.values)
            // Without a route there is no map to show.
            if (template != ShareTemplate.map || _shape != null)
              Padding(
                padding: const EdgeInsets.only(right: 10),
                child: Semantics(
                  button: true,
                  selected: template == _template,
                  child: GestureDetector(
                    onTap: _busy ? null : () => _pickTemplate(template),
                    behavior: HitTestBehavior.opaque,
                    child: Column(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(2),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: template == _template ? colors.primary : Colors.transparent,
                              width: 2.5,
                            ),
                          ),
                          child: _Framed(
                            radius: 8,
                            child: ExcludeSemantics(
                              child: SizedBox(
                                height: height,
                                width: height * _format.size.aspectRatio,
                                child: FittedBox(
                                  child: RepaintBoundary(child: _card(template, preview: false)),
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          template.label,
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: template == _template ? FontWeight.w700 : FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
        ],
      ),
    );
  }
}

/// Round corners and a thin edge, as some pictures have the colour of the page.
class _Framed extends StatelessWidget {
  const _Framed({required this.radius, required this.child});

  final double radius;
  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
    foregroundDecoration: BoxDecoration(
      borderRadius: BorderRadius.circular(radius),
      border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
    ),
    child: ClipRRect(borderRadius: BorderRadius.circular(radius), child: child),
  );
}
