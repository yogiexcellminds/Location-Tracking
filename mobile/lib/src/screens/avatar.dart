import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../tracking/tracker_platform.dart';

/// [path] is where the server has somebody else's picture, and null for the engineer's own.
typedef PhotoKey = ({String id, bool small, String? path});

/// The phone keeps the files, so this only has to live as long as the picture is on screen.
final photoProvider = FutureProvider.autoDispose.family<Uint8List, PhotoKey>(
  (ref, photo) {
    final tracker = ref.read(trackerPlatformProvider);
    return switch (photo.path) {
      final path? => tracker.portalPhoto(path, photo.id, small: photo.small),
      null => tracker.photo(photo.id, small: photo.small),
    };
  },
  // Without a connection there is no use in asking over and over.
  retry: (_, _) => null,
);

/// White is readable on each of them. The same list is in web/src/app/shared/avatar.ts.
const _colours = [
  Color(0xFF0B6E69),
  Color(0xFFB3261E),
  Color(0xFF6750A4),
  Color(0xFF1F5FA8),
  Color(0xFF8A4B08),
  Color(0xFF2E6B2E),
  Color(0xFFA0286A),
  Color(0xFF4A5568),
];

Color avatarColour(String employeeCode) =>
    _colours[employeeCode.codeUnits.fold(0, (sum, unit) => (sum * 31 + unit) % 997) %
        _colours.length];

String initialOf(String name) => name.trim().characters.firstOrNull?.toUpperCase() ?? '?';

/// The engineer's picture, or the first letter of the name while there is none.
class Avatar extends ConsumerWidget {
  const Avatar({
    required this.name,
    required this.employeeCode,
    required this.photoId,
    this.photoPath,
    this.radius = 18,
    this.colour,
    super.key,
  });

  final String name;
  final String employeeCode;
  final String? photoId;
  final String? photoPath;
  final double radius;

  /// Behind the letter. Without one it depends on the engineer, to tell several apart.
  final Color? colour;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final picture = switch (photoId) {
      final id? => ref.watch(photoProvider((id: id, small: radius < 40, path: photoPath))).value,
      null => null,
    };
    return CircleAvatar(
      radius: radius,
      backgroundColor: colour ?? avatarColour(employeeCode),
      foregroundColor: Colors.white,
      foregroundImage: picture == null ? null : MemoryImage(picture),
      // The name is always written beside it.
      child: ExcludeSemantics(
        child: Text(initialOf(name), style: TextStyle(fontSize: radius)),
      ),
    );
  }
}
