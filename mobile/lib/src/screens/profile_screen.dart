import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../tracking/extra.dart';
import '../tracking/tracker_platform.dart';
import 'add_photo.dart';
import 'avatar.dart';
import 'fact.dart';

class ProfileScreen extends ConsumerWidget {
  const ProfileScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(trackerStatusProvider).value;
    if (status == null || !status.signedIn) return const Scaffold();
    final name = status.displayName ?? '';
    final photo = status.currentPhotoId;
    final waiting = status.extras
        .where((e) => e.kind == ExtraKind.profilePhoto || e.kind == ExtraKind.profileRemove)
        .lastOrNull;
    return Scaffold(
      appBar: AppBar(title: const Text('Profile')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(24),
          children: [
            Center(
              child: Avatar(
                name: name,
                employeeCode: status.employeeCode ?? '',
                photoId: photo,
                radius: 72,
              ),
            ),
            const SizedBox(height: 16),
            Text(
              name,
              style: Theme.of(context).textTheme.headlineSmall,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              icon: const Icon(Icons.photo_camera_outlined),
              label: Text(photo == null ? 'Add picture' : 'Change picture'),
              onPressed: () => addPhoto(context, ref),
            ),
            if (photo != null)
              TextButton(
                onPressed: () => _remove(context, ref.read(trackerPlatformProvider)),
                child: const Text('Remove picture'),
              ),
            if (waiting != null) ExtraProgress(waiting),
            const SizedBox(height: 16),
            if (status.employeeCode case final code?) Fact('Employee code', code),
            const SizedBox(height: 8),
            const Text('Managers of your region and administrators see your picture and name.'),
          ],
        ),
      ),
    );
  }

  Future<void> _remove(BuildContext context, TrackerPlatform tracker) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await tracker.removeProfilePhoto();
    } on TrackerException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    }
  }
}

/// How far one change is on its way to the server.
class ExtraProgress extends ConsumerWidget {
  const ExtraProgress(this.extra, {super.key});

  final Extra extra;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final error = extra.error;
    return Column(
      children: [
        const SizedBox(height: 8),
        if (extra.progress case final progress?) LinearProgressIndicator(value: progress),
        const SizedBox(height: 4),
        Text(
          error != null
              ? 'Not uploaded: $error'
              : extra.progress != null
              ? 'Uploading…'
              : 'Saved on this phone. It uploads when you are online.',
          textAlign: TextAlign.center,
          style: error == null ? null : TextStyle(color: Theme.of(context).colorScheme.error),
        ),
        if (extra.progress == null)
          TextButton(
            onPressed: () => ref.read(trackerPlatformProvider).retryExtras().ignore(),
            child: const Text('Try again now'),
          ),
      ],
    );
  }
}
