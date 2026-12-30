import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../theme.dart';
import '../tracking/tracker_status.dart';
import '../tracking/trip.dart';
import 'fact.dart';
import 'trip_facts.dart';

/// Whether tracking is on, for how long, and the buttons to start and stop it. It is dark in both
/// looks of the phone.
class TrackingCard extends StatelessWidget {
  const TrackingCard({
    required this.status,
    required this.mode,
    required this.onPickMode,
    required this.onStart,
    required this.onStop,
    required this.onChooseInterval,
    required this.onOpenTrip,
    super.key,
  });

  final TrackerStatus status;
  final TravelMode? mode;
  final void Function(TravelMode)? onPickMode;
  final VoidCallback? onStart;
  final VoidCallback? onStop;
  final VoidCallback? onChooseInterval;
  final VoidCallback onOpenTrip;

  static final _look = appTheme(Brightness.dark);

  @override
  Widget build(BuildContext context) {
    final light = Theme.of(context).brightness == Brightness.light;
    return Theme(
      data: _look.copyWith(
        cardTheme: _look.cardTheme.copyWith(color: light ? Brand.charcoal : Brand.charcoalSoft),
      ),
      child: Card(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Builder(builder: _content),
        ),
      ),
    );
  }

  Widget _content(BuildContext context) {
    final theme = Theme.of(context);
    final muted = TextStyle(color: theme.colorScheme.onSurfaceVariant);
    final tones = Tones.of(context);
    final now = DateTime.now();
    final active = status.sessionActive;
    final next = status.nextIntervalSeconds(mode);
    // The organisation decides how often a walk or run is recorded.
    final fixed = status.footIntervalSeconds != null && (mode?.onFoot ?? false);
    final (title, text, dot) = switch (status.stateAt(now)) {
      TrackingState.tracking => (
        'Tracking is active',
        'Your route is being recorded. Your managers can see your location live.',
        tones.good.strong,
      ),
      TrackingState.offlineTracking => (
        'Tracking is active, offline',
        'Your route is saved on this phone and uploads when you are online.',
        tones.good.strong,
      ),
      TrackingState.interrupted => (
        'Tracking is interrupted',
        'No location is being received. Check the settings below, and move into the open.',
        tones.bad.strong,
      ),
      TrackingState.notConfigured => (
        'Setup needed',
        'Finish the steps below to start tracking.',
        tones.warn.strong,
      ),
      TrackingState.syncPending ||
      TrackingState.ready => ('Tracking is off', null, theme.colorScheme.outline),
    };
    final start = status.sessionStartedAt;
    final elapsed = start == null || start.isAfter(now) ? Duration.zero : now.difference(start);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // On two lines when large text needs them.
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.circle, size: 10, color: dot),
                const SizedBox(width: 8),
                Flexible(child: Text(title, style: theme.textTheme.titleMedium)),
              ],
            ),
            _Interval(
              active ? status.intervalSeconds : next,
              onTap: fixed ? null : onChooseInterval,
              fixed: fixed,
            ),
          ],
        ),
        const SizedBox(height: 16),
        Center(
          child: _Pulse(
            active: active && dot == tones.good.strong,
            child: _Dial(elapsed: elapsed, active: active),
          ),
        ),
        const SizedBox(height: 16),
        if (text != null) Text(text, textAlign: TextAlign.center, style: muted),
        if (status.iphone && active) ...[
          const SizedBox(height: 8),
          const Text(
            'You can lock the phone or use other apps. Do not swipe this app away: '
            'that stops recording.',
            textAlign: TextAlign.center,
          ),
        ],
        if (active) ...[
          const SizedBox(height: 10),
          if (mode case final mode?) Fact('Travelling by', mode.label),
          Fact('Started', timeText(start)),
          Fact('Last location', timeText(status.lastPointAt)),
          if (!fixed && next != status.intervalSeconds)
            Fact('From your next trip', intervalText(next)),
          const SizedBox(height: 14),
          if (status.sessionId != null) ...[
            OutlinedButton.icon(
              icon: const Icon(Icons.add_a_photo_outlined),
              label: const Text('Trip name and photos'),
              onPressed: onOpenTrip,
            ),
            const SizedBox(height: 10),
          ],
          FilledButton.icon(
            onPressed: onStop,
            icon: const Icon(Icons.stop_rounded),
            label: const Text('Stop tracking'),
          ),
        ] else ...[
          if (text != null) const SizedBox(height: 14),
          if (mode == null) ...[
            const Text('Choose how you will travel', textAlign: TextAlign.center),
            const SizedBox(height: 10),
          ],
          _ModeChoice(selected: mode, onPick: onPickMode),
          const SizedBox(height: 14),
          FilledButton.icon(
            onPressed: onStart,
            iconAlignment: IconAlignment.end,
            icon: const Icon(Icons.play_arrow_rounded),
            label: const Text('Start tracking'),
          ),
        ],
      ],
    );
  }
}

/// How often the location is recorded, and a tap to change it.
class _Interval extends StatelessWidget {
  const _Interval(this.seconds, {required this.onTap, required this.fixed});

  final int seconds;
  final VoidCallback? onTap;

  /// Set by the organisation, so there is nothing to change.
  final bool fixed;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final words = intervalText(seconds).toLowerCase();
    return Semantics(
      button: !fixed,
      label: 'Records location $words${fixed ? '' : '. Change how often'}',
      excludeSemantics: true,
      onTap: onTap,
      child: InkWell(
        borderRadius: BorderRadius.circular(99),
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: Center(
            widthFactor: 1,
            heightFactor: 1,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: colors.onSurface.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(99),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: Text(
                      seconds < 60 ? 'Every ${seconds}s' : 'Every ${seconds ~/ 60} min',
                      style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                    ),
                  ),
                  if (!fixed) const Icon(Icons.expand_more, size: 18, color: Brand.amber),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The hours and minutes of the trip. The ring goes round once an hour.
class _Dial extends StatelessWidget {
  const _Dial({required this.elapsed, required this.active});

  final Duration elapsed;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final hours = elapsed.inHours;
    final minutes = elapsed.inMinutes % 60;
    String two(int number) => '$number'.padLeft(2, '0');
    return Semantics(
      label: active ? 'Tracking for $hours hours and $minutes minutes' : 'No trip is running',
      excludeSemantics: true,
      child: CustomPaint(
        painter: _Ring(
          // A new trip shows a little of it at once.
          active ? max(minutes / 60, 0.02) : 0,
          colors.surfaceContainerHighest,
        ),
        child: SizedBox.square(
          dimension: 176,
          child: Padding(
            padding: const EdgeInsets.all(30),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Column(
                children: [
                  Text(
                    '${two(hours)}:${two(minutes)}',
                    style: const TextStyle(
                      fontSize: 42,
                      height: 1.1,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -1,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'HRS : MIN',
                    style: TextStyle(
                      fontSize: 12,
                      letterSpacing: 1,
                      fontWeight: FontWeight.w600,
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Ring extends CustomPainter {
  const _Ring(this.part, this.track);

  final double part;
  final Color track;

  @override
  void paint(Canvas canvas, Size size) {
    const width = 12.0;
    final ring = (Offset.zero & size).deflate(width / 2);
    final brush = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..strokeCap = StrokeCap.round;
    canvas.drawOval(ring, brush..color = track);
    if (part > 0) canvas.drawArc(ring, -pi / 2, 2 * pi * part, false, brush..color = Brand.amber);
  }

  @override
  bool shouldRepaint(_Ring old) => old.part != part || old.track != track;
}

/// Walking, running or driving, side by side on one line at any text size.
class _ModeChoice extends StatelessWidget {
  const _ModeChoice({required this.selected, required this.onPick});

  final TravelMode? selected;
  final void Function(TravelMode)? onPick;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: colors.onSurface.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(99),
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
                  color: mode == selected ? colors.primary : Colors.transparent,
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
                              color: mode == selected ? colors.onPrimary : colors.onSurfaceVariant,
                            ),
                            const SizedBox(width: 5),
                            Text(
                              mode.label,
                              softWrap: false,
                              style: TextStyle(
                                fontWeight: FontWeight.w600,
                                color: mode == selected
                                    ? colors.onPrimary
                                    : colors.onSurfaceVariant,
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
        // The rings are only around it.
        color: CardTheme.of(context).color,
        boxShadow: [
          if (_rings.isAnimating)
            BoxShadow(
              color: Brand.amber.withValues(alpha: 0.45 * (1 - _rings.value)),
              spreadRadius: 18 * _rings.value,
            ),
        ],
      ),
      child: child,
    ),
    child: widget.child,
  );
}
