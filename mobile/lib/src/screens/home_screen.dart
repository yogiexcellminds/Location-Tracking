import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../theme.dart';
import '../tracking/tracker_platform.dart';
import '../tracking/tracker_status.dart';
import '../tracking/trip.dart';
import 'avatar.dart';
import 'fact.dart';
import 'profile_screen.dart';
import 'setup_items.dart';
import 'trips_screen.dart';

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({required this.status, super.key});

  final TrackerStatus status;

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  bool _busy = false;

  /// Picked on this screen; before that, the one of the last trip counts.
  TravelMode? _picked;
  late final Timer _clock;

  @override
  void initState() {
    super.initState();
    // "Interrupted" depends on time passing, not only on news from the tracker.
    _clock = Timer.periodic(const Duration(seconds: 30), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _clock.cancel();
    super.dispose();
  }

  Future<void> _run(Future<void> Function(TrackerPlatform) action) async {
    setState(() => _busy = true);
    try {
      await action(ref.read(trackerPlatformProvider));
    } on TrackerException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _confirm(
    String title,
    String text,
    Future<void> Function(TrackerPlatform) action,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(text),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(title)),
        ],
      ),
    );
    if (confirmed == true && mounted) await _run(action);
  }

  Future<void> _chooseInterval() async {
    final choice = await showDialog<_IntervalChoice>(
      context: context,
      builder: (context) => _IntervalDialog(status: widget.status),
    );
    if (choice != null && mounted) {
      await _run((tracker) => tracker.chooseInterval(choice.seconds));
    }
  }

  void _openTrip() {
    final status = widget.status;
    final id = status.sessionId;
    if (id == null) return;
    final trip =
        status.recentTrips.where((trip) => trip.id == id).firstOrNull ??
        Trip(
          id: id,
          name: defaultTripName(status.sessionStartedAt!),
          startedAt: status.sessionStartedAt!,
          endedAt: null,
          distanceM: null,
          intervalSeconds: status.intervalSeconds,
          phone: null,
        );
    Navigator.push(context, MaterialPageRoute<void>(builder: (_) => TripScreen(trip: trip)));
  }

  @override
  Widget build(BuildContext context) {
    final status = widget.status;
    final mode = status.sessionActive ? status.travelMode : _picked ?? status.travelMode;
    final tones = Tones.of(context);
    final items = setupItems(status.health, iphone: status.iphone);
    return Scaffold(
      appBar: AppBar(
        centerTitle: false,
        toolbarHeight: 68,
        titleSpacing: 4,
        leadingWidth: 60,
        leading: IconButton(
          tooltip: 'Profile',
          onPressed: () => Navigator.push(
            context,
            MaterialPageRoute<void>(builder: (_) => const ProfileScreen()),
          ),
          icon: Avatar(
            name: status.displayName ?? '',
            employeeCode: status.employeeCode ?? '',
            photoId: status.currentPhotoId,
          ),
        ),
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(status.displayName ?? appName, overflow: TextOverflow.ellipsis),
            if (status.employeeCode case final code?) ...[
              const SizedBox(height: 4),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(99),
                ),
                child: Text(
                  code,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
                ),
              ),
            ],
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Sign out',
            icon: const Icon(Icons.logout),
            onPressed: _busy
                ? null
                : () => _confirm(
                    'Sign out',
                    'Tracking stops. Records still on this phone are uploaded when it is online.',
                    (tracker) => tracker.signOut(),
                  ),
          ),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (status.signInRequired)
              Notice(
                Icons.error_outline,
                tone: tones.bad,
                'Your sign-in has expired. Your route is still being saved on this phone. '
                'Sign out and sign in again to upload it.',
              ),
            if (status.storageFailed)
              Notice(
                Icons.error_outline,
                tone: tones.bad,
                'This phone\'s storage is full, so your route is not being saved. Free some space.',
              ),
            _TrackingCard(
              status: status,
              mode: mode,
              onPickMode: _busy ? null : (mode) => setState(() => _picked = mode),
              onStart: _busy || !status.health.canTrack || mode == null
                  ? null
                  : () => _confirm(
                      'Start tracking',
                      'Travelling by: ${mode.label}\n'
                          'Records location: ${intervalText(status.nextIntervalSeconds)}\n\n'
                          'Your managers can see your location live until you stop.',
                      (tracker) => tracker.startTracking(mode),
                    ),
              onStop: _busy
                  ? null
                  : () => _confirm(
                      'Stop tracking',
                      'Your route will no longer be recorded.',
                      (tracker) => tracker.stopTracking(),
                    ),
              onChooseInterval: _busy ? null : _chooseInterval,
              onOpenTrip: _openTrip,
            ),
            Card(
              child: ListTile(
                minTileHeight: 64,
                leading: RoundIcon(Icons.route, tone: tones.cyan, size: 40),
                title: const Text('My trips', style: TextStyle(fontWeight: FontWeight.w600)),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(builder: (_) => const TripsScreen()),
                ),
              ),
            ),
            if (items.isNotEmpty || hasManufacturerSetting(status.phone))
              _SetupCard(
                items: items,
                phone: status.phone,
                onOpen: (target) => _run((tracker) => tracker.openSettings(target)),
              ),
            _SyncCard(status: status, onSync: _busy ? null : () => _run((t) => t.sync())),
            _PhoneCard(status: status),
          ],
        ),
      ),
    );
  }
}

/// Null seconds means the organisation's interval; closing the dialog returns no choice at all.
typedef _IntervalChoice = ({int? seconds});

class _IntervalDialog extends StatelessWidget {
  const _IntervalDialog({required this.status});

  final TrackerStatus status;

  @override
  Widget build(BuildContext context) {
    final organisation = intervalText(status.organisationIntervalSeconds);
    return AlertDialog(
      title: const Text('Record location'),
      scrollable: true,
      contentPadding: const EdgeInsets.symmetric(vertical: 16),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
            child: Text(
              'Recording more often follows your route more closely but uses more battery.'
              '${status.sessionActive ? ' A change applies from your next trip.' : ''}',
            ),
          ),
          _option(context, null, 'Set by your organisation', organisation),
          for (final seconds in status.intervalOptions)
            _option(context, seconds, intervalText(seconds)),
        ],
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel'))],
    );
  }

  Widget _option(BuildContext context, int? seconds, String title, [String? subtitle]) {
    final selected = seconds == status.chosenIntervalSeconds;
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 24),
      title: Text(title),
      subtitle: subtitle == null ? null : Text(subtitle),
      selected: selected,
      trailing: selected ? const Icon(Icons.check) : null,
      onTap: () => Navigator.pop<_IntervalChoice>(context, (seconds: seconds)),
    );
  }
}

class _TrackingCard extends StatelessWidget {
  const _TrackingCard({
    required this.status,
    required this.mode,
    required this.onPickMode,
    required this.onStart,
    required this.onStop,
    required this.onChooseInterval,
    required this.onOpenTrip,
  });

  final TrackerStatus status;
  final TravelMode? mode;
  final void Function(TravelMode)? onPickMode;
  final VoidCallback? onStart;
  final VoidCallback? onStop;
  final VoidCallback? onChooseInterval;
  final VoidCallback onOpenTrip;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tones = Tones.of(context);
    // Cyan is only readable on navy.
    const on = (strong: Brand.cyan, soft: Brand.navySoft);
    final (icon, title, text, tone) = switch (status.stateAt(DateTime.now())) {
      TrackingState.tracking => (
        Icons.my_location,
        'Tracking is active',
        'Your route is being recorded. Your managers can see your location live.',
        on,
      ),
      TrackingState.offlineTracking => (
        Icons.cloud_off,
        'Tracking is active, offline',
        'Your route is saved on this phone and uploads when you are online.',
        on,
      ),
      TrackingState.interrupted => (
        Icons.warning_amber,
        'Tracking is interrupted',
        'No location is being received. Check the settings below, and move into the open.',
        tones.bad,
      ),
      TrackingState.notConfigured => (
        Icons.settings,
        'Setup needed',
        'Finish the steps below to start tracking.',
        tones.warn,
      ),
      TrackingState.syncPending || TrackingState.ready => (
        Icons.location_off,
        'Tracking is off',
        'Your location is not being recorded.',
        tones.off,
      ),
    };
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          children: [
            _Pulse(
              active: tone == on,
              child: RoundIcon(icon, tone: tone, size: 72),
            ),
            const SizedBox(height: 12),
            Text(title, style: theme.textTheme.headlineSmall, textAlign: TextAlign.center),
            const SizedBox(height: 4),
            Text(
              text,
              textAlign: TextAlign.center,
              style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
            ),
            if (status.iphone && status.sessionActive) ...[
              const SizedBox(height: 4),
              const Text(
                'You can lock the phone or use other apps. Do not swipe this app away: '
                'that stops recording.',
                textAlign: TextAlign.center,
              ),
            ],
            const SizedBox(height: 16),
            if (status.sessionActive) ...[
              if (mode case final mode?) Fact('Travelling by', mode.label),
              Fact('Started', timeText(status.sessionStartedAt)),
              Fact('Last location', timeText(status.lastPointAt)),
            ],
            Fact('Records location', intervalText(status.intervalSeconds)),
            if (status.nextIntervalSeconds != status.intervalSeconds)
              Fact('From your next trip', intervalText(status.nextIntervalSeconds)),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(onPressed: onChooseInterval, child: const Text('Change how often')),
            ),
            const SizedBox(height: 8),
            if (!status.sessionActive) ...[
              if (mode == null) ...[
                const Text('Choose how you will travel'),
                const SizedBox(height: 8),
              ],
              SizedBox(
                width: double.infinity,
                child: SegmentedButton<TravelMode>(
                  showSelectedIcon: false,
                  emptySelectionAllowed: true,
                  segments: [
                    for (final mode in TravelMode.values)
                      ButtonSegment(
                        value: mode,
                        // Beside the word, the icon would leave too little room for it on an iPhone.
                        label: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(switch (mode) {
                                TravelMode.walking => Icons.directions_walk,
                                TravelMode.running => Icons.directions_run,
                                TravelMode.driving => Icons.directions_car,
                              }),
                              const SizedBox(height: 2),
                              FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(mode.label, softWrap: false),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                  selected: {?mode},
                  onSelectionChanged: onPickMode == null
                      ? null
                      // Tapping the selected one again would leave none.
                      : (picked) => onPickMode!(picked.firstOrNull ?? mode!),
                ),
              ),
              const SizedBox(height: 12),
            ],
            if (status.sessionActive && status.sessionId != null) ...[
              SizedBox(
                width: double.infinity,
                child: FilledButton.tonalIcon(
                  style: FilledButton.styleFrom(
                    backgroundColor: tones.cyan.soft,
                    foregroundColor: tones.cyan.strong,
                  ),
                  icon: const Icon(Icons.add_a_photo_outlined),
                  label: const Text('Trip name and photos'),
                  onPressed: onOpenTrip,
                ),
              ),
              const SizedBox(height: 8),
            ],
            SizedBox(
              width: double.infinity,
              child: status.sessionActive
                  ? OutlinedButton(onPressed: onStop, child: const Text('Stop tracking'))
                  : FilledButton(onPressed: onStart, child: const Text('Start tracking')),
            ),
          ],
        ),
      ),
    );
  }
}

/// Rings that spread a few times when tracking is shown to be on, and then rest: moving for as long
/// as the screen is open would use battery.
class _Pulse extends StatefulWidget {
  const _Pulse({required this.active, required this.child});

  final bool active;
  final Widget child;

  @override
  State<_Pulse> createState() => _PulseState();
}

class _PulseState extends State<_Pulse> with SingleTickerProviderStateMixin {
  late final _rings = AnimationController(vsync: this, duration: const Duration(seconds: 2));

  void _play() {
    if (widget.active && !MediaQuery.disableAnimationsOf(context)) {
      _rings.repeat(count: 3);
    } else {
      _rings.reset();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_rings.isAnimating) _play();
  }

  @override
  void didUpdateWidget(_Pulse old) {
    super.didUpdateWidget(old);
    if (old.active != widget.active) _play();
  }

  @override
  void dispose() {
    _rings.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _rings,
    builder: (context, child) => DecoratedBox(
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        boxShadow: [
          if (_rings.isAnimating)
            BoxShadow(
              color: Brand.cyan.withValues(alpha: 0.45 * (1 - _rings.value)),
              spreadRadius: 18 * _rings.value,
            ),
        ],
      ),
      child: child,
    ),
    child: widget.child,
  );
}

class _SetupCard extends StatelessWidget {
  const _SetupCard({required this.items, required this.phone, required this.onOpen});

  final List<SetupItem> items;
  final PhoneInfo phone;
  final void Function(SettingsTarget) onOpen;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Card(
      child: Column(
        children: [
          for (final item in items)
            ListTile(
              leading: Icon(
                item.blocking ? Icons.error_outline : Icons.info_outline,
                color: item.blocking ? colors.error : null,
              ),
              title: Text(item.title),
              subtitle: Text(item.reason),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => onOpen(item.target),
            ),
          if (items.any((item) => item.blocking))
            TextButton(
              onPressed: () => onOpen(SettingsTarget.app),
              child: const Text('Nothing happens? Open app settings', textAlign: TextAlign.center),
            ),
          if (hasManufacturerSetting(phone))
            ListTile(
              leading: const Icon(Icons.phone_android),
              title: Text('Check ${phone.manufacturer} background settings'),
              subtitle: const Text(
                'Allow this app to start by itself and run in the background. '
                'The app cannot see whether this is done.',
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => onOpen(SettingsTarget.manufacturer),
            ),
        ],
      ),
    );
  }
}

class _SyncCard extends StatelessWidget {
  const _SyncCard({required this.status, required this.onSync});

  final TrackerStatus status;
  final VoidCallback? onSync;

  @override
  Widget build(BuildContext context) {
    final pending = status.pending;
    final tones = Tones.of(context);
    final connection = status.online ? tones.good : tones.warn;
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
        child: Column(
          children: [
            Row(
              children: [
                const Expanded(
                  child: Text('Connection', style: TextStyle(fontWeight: FontWeight.w600)),
                ),
                Icon(Icons.circle, size: 10, color: connection.strong),
                const SizedBox(width: 6),
                Text(
                  status.online ? 'Online' : 'Offline',
                  style: TextStyle(color: connection.strong, fontWeight: FontWeight.w600),
                ),
              ],
            ),
            const SizedBox(height: 8),
            const Divider(),
            const SizedBox(height: 6),
            Fact('Waiting to upload', pending == 1 ? '1 record' : '$pending records'),
            if (status.extras.isNotEmpty)
              Fact('Names and photos waiting', '${status.extras.length}'),
            Fact('Last upload', timeText(status.lastSyncAt)),
            if (status.rejected > 0)
              Fact('Not accepted by the server', '${status.rejected}, kept on this phone'),
            if (status.othersPending > 0)
              Fact('From an earlier user', '${status.othersPending}, upload when they sign in'),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(onPressed: onSync, child: const Text('Upload now')),
            ),
          ],
        ),
      ),
    );
  }
}

class _PhoneCard extends StatelessWidget {
  const _PhoneCard({required this.status});

  final TrackerStatus status;

  @override
  Widget build(BuildContext context) {
    final phone = status.phone;
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
        child: Column(
          children: [
            if (status.employeeCode case final code?) Fact('Employee code', code),
            Fact('Phone', '${phone.manufacturer} ${phone.model}'),
            Fact(status.iphone ? 'iOS version' : 'Android version', phone.androidVersion),
            Fact('App version', phone.appVersion),
            if (phone.batteryPercent case final battery?) _Battery(battery),
          ],
        ),
      ),
    );
  }
}

class _Battery extends StatelessWidget {
  const _Battery(this.percent);

  final int percent;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Expanded(
            child: Text('Battery', style: TextStyle(color: colors.onSurfaceVariant)),
          ),
          SizedBox(
            width: 88,
            child: ExcludeSemantics(
              child: LinearProgressIndicator(
                value: percent / 100,
                minHeight: 8,
                borderRadius: BorderRadius.circular(4),
                backgroundColor: colors.surfaceContainerHighest,
                color: batteryColour(percent),
              ),
            ),
          ),
          const SizedBox(width: 10),
          Text('$percent%', style: const TextStyle(fontWeight: FontWeight.w500)),
        ],
      ),
    );
  }
}

/// The same limits as on the portal's Engineers page.
Color batteryColour(int percent) => switch (percent) {
  >= 50 => const Color(0xFF16A34A),
  >= 20 => const Color(0xFFD97706),
  _ => const Color(0xFFDC2626),
};
