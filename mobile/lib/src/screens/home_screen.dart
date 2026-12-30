import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../theme.dart';
import '../tracking/tracker_platform.dart';
import '../tracking/tracker_status.dart';
import '../tracking/trip.dart';
import 'avatar.dart';
import 'fact.dart';
import 'location_notice.dart';
import 'pins.dart';
import 'profile_screen.dart';
import 'setup_items.dart';
import 'trip_facts.dart';
import 'trips_screen.dart';

enum _Tab { home, trips, sync, settings }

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
    Navigator.push(context, MaterialPageRoute<void>(builder: (_) => TripScreen(trip: trip)));
  }

  void _open(_Tab tab) => setState(() => _tab = tab);

  void _signOut() => _confirm(
    'Sign out',
    'Tracking stops. Records still on this phone are uploaded when it is online.',
    (tracker) => tracker.signOut(),
  );

  void _openProfile() =>
      Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const ProfileScreen()));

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
    final line = Theme.of(context).colorScheme.outlineVariant;
    return PopScope(
      canPop: _tab == _Tab.home,
      onPopInvokedWithResult: (left, _) {
        if (!left) _open(_Tab.home);
      },
      child: Scaffold(
        appBar: switch (_tab) {
          _Tab.home => _header(),
          _Tab.trips => null,
          _Tab.sync => AppBar(title: const Text('Sync')),
          _Tab.settings => AppBar(title: const Text('Settings')),
        },
        body: switch (_tab) {
          _Tab.home => _page(_home()),
          _Tab.trips => TripsScreen(onBack: () => _open(_Tab.home)),
          _Tab.sync => _page(_sync()),
          _Tab.settings => _page(_settings()),
        },
        bottomNavigationBar: DecoratedBox(
          decoration: BoxDecoration(
            border: Border(top: BorderSide(color: line)),
          ),
          child: NavigationBar(
            selectedIndex: _tab.index,
            onDestinationSelected: (index) => _open(_Tab.values[index]),
            destinations: const [
              NavigationDestination(
                icon: Icon(Icons.home_outlined),
                selectedIcon: Icon(Icons.home),
                label: 'Home',
              ),
              NavigationDestination(
                icon: Icon(Icons.map_outlined),
                selectedIcon: Icon(Icons.map),
                label: 'Trips',
              ),
              NavigationDestination(icon: Icon(Icons.sync), label: 'Sync'),
              NavigationDestination(
                icon: Icon(Icons.settings_outlined),
                selectedIcon: Icon(Icons.settings),
                label: 'Settings',
              ),
            ],
          ),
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
    return AppBar(
      centerTitle: false,
      title: const Text(appName, style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
      bottom: PreferredSize(
        preferredSize: const Size.fromHeight(72),
        // As the title above, so that very large text still fits.
        child: MediaQuery.withClampedTextScaling(
          maxScaleFactor: 1.35,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 4, 12),
            child: Row(
              children: [
                IconButton(
                  tooltip: 'Profile',
                  onPressed: _openProfile,
                  icon: Avatar(
                    name: status.displayName ?? '',
                    employeeCode: status.employeeCode ?? '',
                    photoId: status.currentPhotoId,
                    radius: 22,
                  ),
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        status.displayName ?? '',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      if (status.employeeCode case final code?) ...[
                        const SizedBox(height: 4),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 2),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(99),
                          ),
                          child: Text(
                            code,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: Color(0xFFCBD5E1), fontSize: 12.5),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Sign out',
                  color: Brand.cyan,
                  icon: const Icon(Icons.logout),
                  onPressed: _busy ? null : _signOut,
                ),
              ],
            ),
          ),
        ),
      ),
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
      _TrackingCard(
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
      Card(
        child: ListTile(
          minTileHeight: 68,
          leading: const RouteIcon(size: 30, color: Color(0xFF06B6D4)),
          title: const Text('My trips', style: TextStyle(fontWeight: FontWeight.w600)),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => _open(_Tab.trips),
        ),
      ),
      _SyncCard(status: status, onSync: _syncNow),
      if (status.phone.batteryPercent case final battery?) _BatteryCard(battery),
    ];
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

  List<Widget> _sync() {
    final status = widget.status;
    return [
      _SyncCard(status: status, onSync: _syncNow),
      Card(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: FactList([
            Fact('Locations and events waiting', '${status.pending}'),
            Fact('Names and photos waiting', '${status.extras.length}'),
            if (status.rejected > 0)
              Fact('Not accepted by the server', '${status.rejected}, kept on this phone'),
            if (status.othersPending > 0)
              Fact('From an earlier user', '${status.othersPending}, upload when they sign in'),
          ]),
        ),
      ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Text(
          'Records are saved on this phone first. They upload by themselves when it is online.',
          style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
        ),
      ),
    ];
  }

  List<Widget> _settings() {
    final status = widget.status;
    final phone = status.phone;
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
              subtitle: const Text('Profile and picture'),
              trailing: const Icon(Icons.chevron_right),
              onTap: _openProfile,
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
          child: FactList([
            if (status.employeeCode case final code?) Fact('Employee code', code),
            Fact('Phone', '${phone.manufacturer} ${phone.model}'),
            Fact(status.iphone ? 'iOS version' : 'Android version', phone.androidVersion),
            Fact('App version', phone.appVersion),
          ]),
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
    final muted = TextStyle(color: theme.colorScheme.onSurfaceVariant);
    final tones = Tones.of(context);
    final next = status.nextIntervalSeconds(mode);
    final shown = status.sessionActive ? status.intervalSeconds : next;
    // The organisation decides how often a walk or run is recorded.
    final fixed = status.footIntervalSeconds != null && (mode?.onFoot ?? false);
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
      TrackingState.syncPending ||
      TrackingState.ready => (null, 'Tracking is off', null, tones.off),
    };
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          children: [
            _Pulse(
              active: tone == on,
              child: icon == null ? const PinOff() : RoundIcon(Icon(icon), tone: tone, size: 72),
            ),
            const SizedBox(height: 12),
            Text(title, style: theme.textTheme.headlineSmall, textAlign: TextAlign.center),
            if (text != null) ...[
              const SizedBox(height: 4),
              Text(text, textAlign: TextAlign.center, style: muted),
            ],
            if (status.iphone && status.sessionActive) ...[
              const SizedBox(height: 4),
              const Text(
                'You can lock the phone or use other apps. Do not swipe this app away: '
                'that stops recording.',
                textAlign: TextAlign.center,
              ),
            ],
            Wrap(
              alignment: WrapAlignment.center,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  'Records ${intervalText(shown).toLowerCase()}${fixed ? '' : ' ·'}',
                  style: muted,
                ),
                if (!fixed)
                  TextButton(
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      textStyle: const TextStyle(
                        fontFamily: 'Inter',
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    onPressed: onChooseInterval,
                    child: const Text('Change', semanticsLabel: 'Change how often'),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            if (status.sessionActive) ...[
              if (mode case final mode?) Fact('Travelling by', mode.label),
              Fact('Started', timeText(status.sessionStartedAt)),
              Fact('Last location', timeText(status.lastPointAt)),
            ],
            if (status.sessionActive && !fixed && next != status.intervalSeconds)
              Fact('From your next trip', intervalText(next)),
            const SizedBox(height: 8),
            if (!status.sessionActive) ...[
              if (mode == null) ...[
                const Text('Choose how you will travel'),
                const SizedBox(height: 8),
              ],
              _ModeChoice(selected: mode, onPick: onPickMode),
              const SizedBox(height: 14),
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
                  ? OutlinedButton.icon(
                      onPressed: onStop,
                      icon: const Icon(Icons.stop_rounded),
                      label: const Text('Stop tracking'),
                    )
                  : FilledButton.icon(
                      onPressed: onStart,
                      icon: const Icon(Icons.play_arrow_rounded),
                      label: const Text('Start tracking'),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Walking, running or driving, side by side on one line at any text size.
class _ModeChoice extends StatelessWidget {
  const _ModeChoice({required this.selected, required this.onPick});

  final TravelMode? selected;
  final void Function(TravelMode)? onPick;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final tone = Tones.of(context).cyan;
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(99),
        border: Border.all(color: colors.outlineVariant, width: 1.5),
      ),
      child: Row(
        children: [
          for (final mode in TravelMode.values)
            Expanded(
              child: Semantics(
                inMutuallyExclusiveGroup: true,
                selected: mode == selected,
                button: true,
                child: Material(
                  color: mode == selected ? tone.soft : Colors.transparent,
                  shape: const StadiumBorder(),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: onPick == null ? null : () => onPick!(mode),
                    child: Container(
                      height: 44,
                      alignment: Alignment.center,
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Row(
                          children: [
                            Icon(
                              modeIcon(mode),
                              size: 20,
                              color: mode == selected ? tone.strong : colors.onSurfaceVariant,
                            ),
                            const SizedBox(width: 5),
                            Text(
                              mode.label,
                              softWrap: false,
                              style: TextStyle(
                                fontWeight: FontWeight.w500,
                                color: mode == selected ? tone.strong : colors.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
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
    final theme = Theme.of(context);
    final tones = Tones.of(context);
    final connection = status.online ? tones.good : tones.warn;
    final pending = status.pending;
    final extras = status.extras.length;
    final muted = TextStyle(color: theme.colorScheme.onSurfaceVariant);
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 8, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(3),
                  decoration: BoxDecoration(color: connection.soft, shape: BoxShape.circle),
                  child: Icon(
                    Icons.circle,
                    size: 10,
                    color: status.online ? const Color(0xFF10B981) : const Color(0xFFD97706),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  status.online ? 'Online' : 'Offline',
                  style: TextStyle(color: connection.strong, fontWeight: FontWeight.w500),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              pending == 1 ? '1 record pending' : '$pending records pending',
              style: theme.textTheme.titleMedium,
            ),
            if (extras > 0) ...[
              const SizedBox(height: 2),
              Text(
                extras == 1 ? '1 name or photo pending' : '$extras names and photos pending',
                style: muted,
              ),
            ],
            Row(
              children: [
                Expanded(
                  child: Text(
                    status.lastSyncAt == null
                        ? 'No upload yet'
                        : 'Last upload ${timeText(status.lastSyncAt)}',
                    style: muted,
                  ),
                ),
                TextButton.icon(
                  onPressed: onSync,
                  icon: const Icon(Icons.arrow_circle_right_outlined, size: 20),
                  label: const Text('Upload now'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _BatteryCard extends StatelessWidget {
  const _BatteryCard(this.percent);

  final int percent;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text.rich(
            TextSpan(
              text: 'Battery ',
              children: [
                TextSpan(
                  text: '$percent%',
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          ExcludeSemantics(
            child: LinearProgressIndicator(
              value: percent / 100,
              minHeight: 8,
              borderRadius: BorderRadius.circular(4),
              backgroundColor: Theme.of(context).colorScheme.surfaceContainerHighest,
              color: batteryColour(percent),
            ),
          ),
        ],
      ),
    ),
  );
}

/// The same limits as on the portal's Engineers page.
Color batteryColour(int percent) => switch (percent) {
  >= 50 => const Color(0xFF16A34A),
  >= 20 => const Color(0xFFD97706),
  _ => const Color(0xFFDC2626),
};
