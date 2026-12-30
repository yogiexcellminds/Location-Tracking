import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../theme.dart';
import '../tracking/tracker_platform.dart';
import 'fact.dart';

/// What still waits on this phone, and a button to upload it now.
class SyncScreen extends ConsumerStatefulWidget {
  const SyncScreen({this.notices = const [], super.key});

  /// Shown first: why nothing can be uploaded, for example.
  final List<Widget> notices;

  @override
  ConsumerState<SyncScreen> createState() => _SyncScreenState();
}

class _SyncScreenState extends ConsumerState<SyncScreen> {
  bool _busy = false;

  Future<void> _upload() async {
    setState(() => _busy = true);
    try {
      await ref.read(trackerPlatformProvider).sync();
    } on TrackerException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final status = ref.watch(trackerStatusProvider).value;
    if (status == null || !status.signedIn) return const Scaffold();
    final theme = Theme.of(context);
    final tones = Tones.of(context);
    final pending = status.pending;
    final muted = TextStyle(color: theme.colorScheme.onSurfaceVariant);
    return Scaffold(
      appBar: AppBar(title: const Text('Sync')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            ...widget.notices,
            Card(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Pill(
                        status.online ? 'Online' : 'Offline',
                        icon: const Icon(Icons.circle, size: 9),
                        tone: status.online ? tones.good : tones.warn,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      pending == 1 ? '1 record pending' : '$pending records pending',
                      style: theme.textTheme.titleLarge,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      status.lastSyncAt == null
                          ? 'No upload yet'
                          : 'Last upload ${timeText(status.lastSyncAt)}',
                      style: muted,
                    ),
                    const SizedBox(height: 16),
                    FilledButton.icon(
                      onPressed: _busy ? null : _upload,
                      icon: const Icon(Icons.cloud_upload_outlined),
                      label: const Text('Upload now'),
                    ),
                  ],
                ),
              ),
            ),
            Card(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
                child: FactList([
                  Fact('Locations and events waiting', '$pending'),
                  Fact('Names and photos waiting', '${status.extras.length}'),
                  if (status.rejected > 0)
                    Fact('Not accepted by the server', '${status.rejected}, kept on this phone'),
                  if (status.othersPending > 0)
                    Fact(
                      'From an earlier user',
                      '${status.othersPending}, upload when they sign in',
                    ),
                ]),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Text(
                'Records are saved on this phone first. They upload by themselves when it is online.',
                style: muted,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
