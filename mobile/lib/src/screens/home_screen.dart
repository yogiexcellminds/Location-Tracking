import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../theme.dart';
import '../tracking/latest_trip.dart';
import '../tracking/tracker_platform.dart';
import '../tracking/tracker_status.dart';
import '../tracking/trip.dart';
import '../tracking/trip_names.dart';
import 'avatar.dart';
import 'fact.dart';
import 'location_notice.dart';
import 'pill_bar.dart';
import 'profile_screen.dart';
import 'setup_items.dart';
import 'sync_screen.dart';
import 'tracking_card.dart';
import 'trip_facts.dart';
import 'trip_map_screen.dart';
import 'trips_screen.dart';

enum _Tab { home, trips, map, profile }

/// The main pages of the app, with the tabs that lead to them.
class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({required this.status, super.key});

  final TrackerStatus status;

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  bool _busy = false;
  _Tab _tab = _Tab.home;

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
    _show(TripScreen(trip: trip));
  }

  void _show(Widget page) => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => page));

  void _open(_Tab tab) => setState(() => _tab = tab);

  void _signOut() => _confirm(
    'Sign out',
    'Tracking stops. Records still on this phone are uploaded when it is online.',
    (tracker) => tracker.signOut(),
  );

  void _openPrivacyPolicy() =>
      _run((tracker) => tracker.openSettings(SettingsTarget.privacyPolicy));

  Future<bool?> _showNotice({required bool asking}) => showDialog<bool>(
    context: context,
    builder: (_) => LocationNotice(
      asking: asking,
      iphone: widget.status.iphone,
      onPrivacyPolicy: _openPrivacyPolicy,
    ),
  );

  /// Whether the engineer agrees to the notice, now or before. Closing it is not agreeing.
  Future<bool> _consent() async {
    if (widget.status.noticeAccepted) return true;
    if (await _showNotice(asking: true) != true || !mounted) return false;
    var stored = false;
    await _run((tracker) async {
      await tracker.acceptNotice();
      stored = true;
    });
    return stored && mounted;
  }

  Future<void> _openSettings(SettingsTarget target) async {
    // On an iPhone each of them can lead to the question for the location permission.
    final asksForLocation =
        widget.status.iphone ||
        target == SettingsTarget.location ||
        target == SettingsTarget.backgroundLocation;
    if (asksForLocation && !await _consent()) return;
    await _run((tracker) => tracker.openSettings(target));
  }

  Future<void> _start(TravelMode mode) async {
    if (!await _consent()) return;
    await _confirm(
      'Start tracking',
      'Travelling by: ${mode.label}\n'
          'Records location: ${intervalText(widget.status.nextIntervalSeconds(mode))}\n\n'
          'Your managers can see your location live until you stop.',
      (tracker) => tracker.startTracking(mode),
    );
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: _tab == _Tab.home,
      onPopInvokedWithResult: (left, _) {
        if (!left) _open(_Tab.home);
      },
      child: Scaffold(
        appBar: switch (_tab) {
          _Tab.home => _header(),
          // These have their own.
          _Tab.trips || _Tab.map => null,
          _Tab.profile => AppBar(title: const Text('Profile')),
        },
        body: switch (_tab) {
          _Tab.home => _page(_home()),
          _Tab.trips => TripsScreen(onBack: () => _open(_Tab.home)),
          _Tab.map => const _LatestMap(),
          _Tab.profile => _page(_profile()),
        },
        bottomNavigationBar: PillBar(
          selected: _tab.index,
          onSelected: (index) => _open(_Tab.values[index]),
          tabs: const [
            PillTab(Icons.home_outlined, Icons.home, 'Home'),
            PillTab(Icons.route_outlined, Icons.route, 'Trips'),
            PillTab(Icons.map_outlined, Icons.map, 'Map'),
            PillTab(Icons.person_outline, Icons.person, 'Profile'),
          ],
        ),
      ),
    );
  }

  Widget _page(List<Widget> cards) => SafeArea(
    child: ListView(
      // Each page starts at its top.
      key: ValueKey(_tab),
      padding: const EdgeInsets.all(16),
      children: [..._warnings(), ...cards],
    ),
  );

  PreferredSizeWidget _header() {
    final status = widget.status;
    final colors = Theme.of(context).colorScheme;
    final name = status.displayName ?? '';
    final greeting = switch (DateTime.now().hour) {
      < 12 => 'Good morning',
      < 17 => 'Good afternoon',
      _ => 'Good evening',
    };
    return AppBar(
      centerTitle: false,
      toolbarHeight: 76,
      titleSpacing: 20,
      // The bar limits very large text, so that it still fits.
      title: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '$greeting, ${name.split(' ').first}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 20, letterSpacing: -0.3),
          ),
          if (status.employeeCode case final code?) ...[
            const SizedBox(height: 4),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 2),
              decoration: BoxDecoration(
                color: colors.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(99),
              ),
              child: Text(
                code,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: colors.onSurfaceVariant,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ],
        ],
      ),
      actions: [
        IconButton(
          tooltip: 'Sign out',
          icon: const Icon(Icons.logout),
          onPressed: _busy ? null : _signOut,
        ),
        IconButton(
          tooltip: 'Profile',
          onPressed: () => _show(const ProfileScreen()),
          icon: Avatar(
            name: name,
            employeeCode: status.employeeCode ?? '',
            photoId: status.currentPhotoId,
            colour: Brand.charcoal,
            radius: 21,
          ),
        ),
        const SizedBox(width: 10),
      ],
    );
  }

  List<Widget> _warnings() {
    final status = widget.status;
    final tones = Tones.of(context);
    return [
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
    ];
  }

  List<Widget> _home() {
    final status = widget.status;
    final mode = status.sessionActive ? status.travelMode : _picked ?? status.travelMode;
    return [
      TrackingCard(
        status: status,
        mode: mode,
        onPickMode: _busy ? null : (mode) => setState(() => _picked = mode),
        onStart: _busy || !status.health.canTrack || mode == null ? null : () => _start(mode),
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
      ..._setup(),
      _TripsCard(
        onAll: () => _open(_Tab.trips),
        onOpen: (trip) => _show(TripScreen(trip: trip)),
      ),
      _phoneTiles(),
      Card(
        child: ExpansionTile(
          shape: const Border(),
          tilePadding: const EdgeInsets.fromLTRB(20, 0, 16, 0),
          childrenPadding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
          title: Text('Device details', style: Theme.of(context).textTheme.titleMedium),
          children: [_device()],
        ),
      ),
    ];
  }

  /// Side by side, unless large text needs the whole width.
  Widget _phoneTiles() {
    final status = widget.status;
    final sync = _SyncTile(
      status: status,
      onSync: _syncNow,
      onOpen: () => _show(const SyncScreen()),
    );
    final battery = status.phone.batteryPercent;
    final narrow = MediaQuery.sizeOf(context).width < MediaQuery.textScalerOf(context).scale(290);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: battery == null
          ? sync
          : narrow
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [sync, const SizedBox(height: 12), _BatteryTile(battery)],
            )
          : IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(child: sync),
                  const SizedBox(width: 12),
                  Expanded(child: _BatteryTile(battery)),
                ],
              ),
            ),
    );
  }

  Widget _device() {
    final status = widget.status;
    final phone = status.phone;
    return FactList([
      if (status.employeeCode case final code?) Fact('Employee code', code),
      Fact('Phone', '${phone.manufacturer} ${phone.model}'),
      Fact(status.iphone ? 'iOS version' : 'Android version', phone.androidVersion),
      Fact('App version', phone.appVersion),
    ]);
  }

  VoidCallback? get _syncNow => _busy ? null : () => _run((tracker) => tracker.sync());

  List<Widget> _setup() {
    final status = widget.status;
    final items = setupItems(status.health, iphone: status.iphone);
    return [
      if (items.isNotEmpty || hasManufacturerSetting(status.phone))
        _SetupCard(items: items, phone: status.phone, onOpen: _openSettings),
    ];
  }

  List<Widget> _profile() {
    final status = widget.status;
    const bold = TextStyle(fontWeight: FontWeight.w600);
    return [
      Card(
        child: Column(
          children: [
            ListTile(
              minTileHeight: 68,
              leading: Avatar(
                name: status.displayName ?? '',
                employeeCode: status.employeeCode ?? '',
                photoId: status.currentPhotoId,
              ),
              title: Text(status.displayName ?? '', style: bold),
              subtitle: const Text('Your picture, and who sees it'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => _show(const ProfileScreen()),
            ),
            const Divider(),
            ListTile(
              minTileHeight: 68,
              leading: const Icon(Icons.timer_outlined),
              title: const Text('Record location', style: bold),
              subtitle: Text(switch (status.footIntervalSeconds) {
                final foot? =>
                  'Driving: ${intervalText(status.nextIntervalSeconds(null)).toLowerCase()}\n'
                      'On foot: ${intervalText(foot).toLowerCase()}',
                null => intervalText(status.nextIntervalSeconds(null)),
              }),
              trailing: const Icon(Icons.chevron_right),
              onTap: _busy ? null : _chooseInterval,
            ),
            const Divider(),
            ListTile(
              minTileHeight: 68,
              leading: const Icon(Icons.sync),
              title: const Text('Sync', style: bold),
              subtitle: Text('${status.pending + status.extras.length} waiting on this phone'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => _show(const SyncScreen()),
            ),
            const Divider(),
            ListTile(
              minTileHeight: 68,
              leading: const Icon(Icons.privacy_tip_outlined),
              title: const Text('Location and privacy', style: bold),
              subtitle: const Text('What is recorded, and who sees it'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => _showNotice(asking: false),
            ),
          ],
        ),
      ),
      ..._setup(),
      Card(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: _device(),
        ),
      ),
      OutlinedButton.icon(
        icon: const Icon(Icons.logout),
        label: const Text('Sign out'),
        onPressed: _busy ? null : _signOut,
      ),
    ];
  }
}

/// The map of the trip that is running, or of the last one.
class _LatestMap extends ConsumerWidget {
  const _LatestMap();

  @override
  Widget build(BuildContext context, WidgetRef ref) => switch (ref.watch(latestTripProvider)) {
    AsyncValue(value: final trip?) => TripMapScreen(
      // Another trip, or the end of this one, is another map.
      key: ValueKey((trip.id, trip.endedAt == null)),
      trip: trip,
    ),
    AsyncValue(isLoading: true) => const Center(child: CircularProgressIndicator()),
    _ => Scaffold(
      appBar: AppBar(title: const Text('Map')),
      body: const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text(
            'Your latest trip is shown here once you have recorded one.',
            textAlign: TextAlign.center,
          ),
        ),
      ),
    ),
  };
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
              '${switch (status.footIntervalSeconds) {
                final foot? => 'This is for driving. Walking and running are recorded ${intervalText(foot).toLowerCase()}.\n\n',
                null => '',
              }}'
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

/// The newest trip, and the way to all of them.
class _TripsCard extends ConsumerWidget {
  const _TripsCard({required this.onAll, required this.onOpen});

  final VoidCallback onAll;
  final void Function(Trip) onOpen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final latest = ref.watch(latestTripProvider);
    final names = ref.watch(tripNamesProvider);
    final muted = TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant);
    return Card(
      child: Column(
        children: [
          ListTile(
            contentPadding: const EdgeInsets.fromLTRB(20, 0, 16, 0),
            title: Text('My trips', style: Theme.of(context).textTheme.titleMedium),
            trailing: const Icon(Icons.chevron_right),
            onTap: onAll,
          ),
          if (latest.value case final trip?) ...[
            const Divider(indent: 20, endIndent: 20),
            ListTile(
              minTileHeight: 72,
              contentPadding: const EdgeInsets.fromLTRB(20, 4, 16, 4),
              leading: const TripIcon(size: 44),
              title: Text(
                names.of(trip),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              subtitle: Text(tripSummary(trip), style: muted),
              onTap: () => onOpen(trip),
            ),
          ],
        ],
      ),
    );
  }
}

/// A small card that shares its line with another one.
class _Tile extends StatelessWidget {
  const _Tile({required this.child, this.onTap});

  final Widget child;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Card(
    margin: EdgeInsets.zero,
    child: InkWell(
      onTap: onTap,
      child: Padding(padding: const EdgeInsets.fromLTRB(16, 16, 16, 8), child: child),
    ),
  );
}

class _SyncTile extends StatelessWidget {
  const _SyncTile({required this.status, required this.onSync, required this.onOpen});

  final TrackerStatus status;
  final VoidCallback? onSync;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final tones = Tones.of(context);
    final connection = status.online ? tones.good : tones.warn;
    final waiting = status.pending + status.extras.length;
    return _Tile(
      onTap: onOpen,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.circle, size: 9, color: connection.strong),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  status.online ? 'Sync: Online' : 'Sync: Offline',
                  style: TextStyle(color: connection.strong, fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text('$waiting pending', style: Theme.of(context).textTheme.titleMedium),
          TextButton(
            style: TextButton.styleFrom(padding: EdgeInsets.zero),
            onPressed: onSync,
            child: const Text('Upload now'),
          ),
        ],
      ),
    );
  }
}

class _BatteryTile extends StatelessWidget {
  const _BatteryTile(this.percent);

  final int percent;

  @override
  Widget build(BuildContext context) => _Tile(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Battery',
          style: TextStyle(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 8),
        Text('$percent%', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 14),
        ExcludeSemantics(
          child: LinearProgressIndicator(
            value: percent / 100,
            minHeight: 8,
            borderRadius: BorderRadius.circular(4),
            backgroundColor: Theme.of(context).colorScheme.surfaceContainerHighest,
            color: batteryColour(percent),
          ),
        ),
        const SizedBox(height: 8),
      ],
    ),
  );
}

/// The same limits as on the portal's Engineers page.
Color batteryColour(int percent) => switch (percent) {
  >= 50 => const Color(0xFF10B981),
  >= 20 => Brand.amber,
  _ => const Color(0xFFF43F5E),
};
