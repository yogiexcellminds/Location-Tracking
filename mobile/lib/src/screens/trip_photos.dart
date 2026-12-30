import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../theme.dart';
import '../tracking/extra.dart';
import '../tracking/tracker_platform.dart';
import '../tracking/trip.dart';
import 'add_photo.dart';
import 'avatar.dart';
import 'fact.dart';
import 'profile_screen.dart';

/// The photos of a trip as thumbnails, with those still waiting on this phone.
class TripPhotos extends ConsumerWidget {
  const TripPhotos({required this.tripId, required this.photos, this.folder, super.key});

  final String tripId;
  final List<String> photos;

  /// Where the server has the photos of somebody else's trip, which can only be looked at.
  final String? folder;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final extras = ref.watch(trackerStatusProvider).value?.extras ?? const <Extra>[];
    final waiting = {
      for (final extra in extras)
        if (extra.kind == ExtraKind.tripPhoto && extra.tripId == tripId) extra.id: extra,
    };
    final colors = Theme.of(context).colorScheme;
    final sending = waiting.values.where((extra) => extra.progress != null).firstOrNull;
    final refused = waiting.values.where((extra) => extra.error != null).firstOrNull;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Text('Photos', style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(width: 10),
                Pill(
                  photos.isEmpty ? '0 photos' : '${photos.length} of $maxTripPhotos',
                  tone: photos.isEmpty ? null : Tones.of(context).accent,
                ),
              ],
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final (index, id) in photos.indexed)
                  _Thumbnail(
                    id: id,
                    folder: folder,
                    label: 'Photo ${index + 1}',
                    waiting: waiting[id],
                    onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute<void>(
                        builder: (_) => PhotoScreen(photos: photos, first: index, folder: folder),
                      ),
                    ),
                  ),
              ],
            ),
            if (sending ?? refused ?? waiting.values.firstOrNull case final extra?)
              ExtraProgress(extra),
            if (folder == null && photos.isNotEmpty) const SizedBox(height: 12),
            if (folder == null)
              CustomPaint(
                foregroundPainter: _Dashes(colors.outline),
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(side: BorderSide.none),
                  icon: const Icon(Icons.photo_camera_outlined),
                  label: const Text('Add photo'),
                  onPressed: photos.length >= maxTripPhotos
                      ? null
                      : () => addPhoto(context, ref, tripId: tripId),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// A dashed line around a pill.
class _Dashes extends CustomPainter {
  const _Dashes(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final edge = Path()
      ..addRRect(
        RRect.fromRectAndRadius(
          (Offset.zero & size).deflate(0.75),
          Radius.circular(size.height / 2),
        ),
      );
    final brush = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    for (final part in edge.computeMetrics()) {
      for (var at = 0.0; at < part.length; at += 10) {
        canvas.drawPath(part.extractPath(at, at + 6), brush);
      }
    }
  }

  @override
  bool shouldRepaint(_Dashes old) => old.color != color;
}

class _Thumbnail extends ConsumerWidget {
  const _Thumbnail({
    required this.id,
    required this.folder,
    required this.label,
    required this.waiting,
    required this.onTap,
  });

  final String id;
  final String? folder;
  final String label;
  final Extra? waiting;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final extra = waiting;
    return Semantics(
      button: true,
      label: extra == null ? label : '$label, not uploaded yet',
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: SizedBox.square(
            dimension: 88,
            child: Stack(
              fit: StackFit.expand,
              children: [
                ColoredBox(color: Theme.of(context).colorScheme.surfaceContainerHighest),
                _Picture(id, folder: folder, small: true, fit: BoxFit.cover),
                if (extra != null)
                  ColoredBox(
                    color: Colors.black38,
                    child: Center(
                      child: extra.progress != null
                          ? CircularProgressIndicator(value: extra.progress, color: Colors.white)
                          : Icon(
                              extra.error == null ? Icons.cloud_upload_outlined : Icons.error,
                              color: Colors.white,
                            ),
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

class _Picture extends ConsumerWidget {
  const _Picture(this.id, {required this.folder, required this.small, required this.fit});

  final String id;
  final String? folder;
  final bool small;
  final BoxFit fit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final photo = photoProvider((
      id: id,
      small: small,
      path: folder == null ? null : '$folder/$id',
    ));
    return switch (ref.watch(photo)) {
      AsyncValue(:final value?) => Image.memory(
        value,
        fit: fit,
        cacheWidth: small ? 320 : null,
        gaplessPlayback: true,
      ),
      AsyncError() when small => const Icon(Icons.image_not_supported_outlined),
      AsyncError(:final error) => Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(error is TrackerException ? error.message : 'The photo could not be loaded.'),
            TextButton(onPressed: () => ref.invalidate(photo), child: const Text('Try again')),
          ],
        ),
      ),
      _ => const Center(child: CircularProgressIndicator()),
    };
  }
}

/// One photo as large as the screen, and its neighbours by swiping.
class PhotoScreen extends ConsumerStatefulWidget {
  const PhotoScreen({required this.photos, required this.first, this.folder, super.key});

  final List<String> photos;
  final int first;

  /// As in [TripPhotos].
  final String? folder;

  @override
  ConsumerState<PhotoScreen> createState() => _PhotoScreenState();
}

class _PhotoScreenState extends ConsumerState<PhotoScreen> {
  late final _pages = PageController(initialPage: widget.first);
  late int _index = widget.first;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  Future<void> _delete() async {
    final id = widget.photos[_index];
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete this photo?'),
        content: const Text('It is removed from this phone and from the server.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Delete')),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await ref.read(trackerPlatformProvider).deletePhoto(id);
      if (mounted) Navigator.pop(context);
    } on TrackerException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
      }
    }
  }

  @override
  Widget build(BuildContext context) => Theme(
    data: ThemeData(brightness: Brightness.dark, fontFamily: 'Inter'),
    child: Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        title: Text('Photo ${_index + 1} of ${widget.photos.length}'),
        actions: [
          if (widget.folder == null)
            IconButton(
              tooltip: 'Delete photo',
              icon: const Icon(Icons.delete_outline),
              onPressed: _delete,
            ),
        ],
      ),
      body: PageView(
        controller: _pages,
        onPageChanged: (index) => setState(() => _index = index),
        children: [
          for (final id in widget.photos)
            InteractiveViewer(
              maxScale: 5,
              child: SizedBox.expand(
                child: _Picture(id, folder: widget.folder, small: false, fit: BoxFit.contain),
              ),
            ),
        ],
      ),
    ),
  );
}
