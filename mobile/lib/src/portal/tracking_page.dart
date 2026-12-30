import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../screens/fact.dart';
import '../tracking/tracker_platform.dart';
import 'portal_api.dart';
import 'widgets.dart';

/// One number of the tracking policy. [unit] is how many of the stored unit make one on screen.
typedef _Field = ({String key, String label, String hint, double unit, num min, num max});

/// The same fields and limits as in web/src/app/pages/admin/tracking.ts.
const _kmh = 1 / 3.6;
const List<_Field> _fields = [
  (
    key: 'max_accuracy_m',
    label: 'Worst accuracy that still counts (metres)',
    hint: 'Points less accurate than this are kept but add no distance.',
    unit: 1,
    min: 1,
    max: 500,
  ),
  (
    key: 'stationary_radius_m',
    label: 'Movement treated as standing still (metres)',
    hint: 'Higher values remove more false distance from parked phones.',
    unit: 1,
    min: 0,
    max: 500,
  ),
  (
    key: 'max_speed_mps',
    label: 'Fastest plausible speed when driving (km/h)',
    hint: 'A jump faster than this is rejected.',
    unit: _kmh,
    min: 1,
    max: 1260,
  ),
  (
    key: 'gap_threshold_seconds',
    label: 'Silence that breaks the route when driving (minutes)',
    hint: 'No distance is added across the gap. At least twice the interval.',
    unit: 60,
    min: 1,
    max: 1440,
  ),
  (
    key: 'walking_max_speed_mps',
    label: 'Fastest walking speed (km/h)',
    hint: 'Faster points are rejected, with an allowance for GPS error.',
    unit: _kmh,
    min: 1,
    max: 72,
  ),
  (
    key: 'running_max_speed_mps',
    label: 'Fastest running speed (km/h)',
    hint: 'Faster points are rejected, with an allowance for GPS error.',
    unit: _kmh,
    min: 1,
    max: 72,
  ),
  (
    key: 'foot_gap_threshold_seconds',
    label: 'Silence that breaks a walk or run (seconds)',
    hint: 'Longer silences are drawn dashed and add no distance.',
    unit: 1,
    min: 30,
    max: 86400,
  ),
  (
    key: 'heartbeat_timeout_seconds',
    label: 'Silence that raises an alert (minutes)',
    hint: 'Phones report every few minutes, so low values raise false alerts.',
    unit: 60,
    min: 5,
    max: 1440,
  ),
  (
    key: 'max_future_skew_seconds',
    label: 'Phone clock allowed ahead of the server (minutes)',
    hint: 'Points dated further ahead are rejected.',
    unit: 60,
    min: 0,
    max: 1440,
  ),
  (
    key: 'stop_radius_m',
    label: 'Size of a stop (metres)',
    hint: 'A stop is counted when a phone stays within this distance. Applies to past days too.',
    unit: 1,
    min: 30,
    max: 1000,
  ),
  (
    key: 'stop_seconds',
    label: 'Shortest stop (minutes)',
    hint: 'Shorter halts count as travel. Applies to past days too.',
    unit: 60,
    min: 2,
    max: 240,
  ),
  (
    key: 'long_stop_seconds',
    label: 'Highlight stops from (minutes)',
    hint: 'Days with a stop at least this long are marked "Long stop".',
    unit: 60,
    min: 5,
    max: 1440,
  ),
  (
    key: 'low_coverage_percent',
    label: 'Highlight coverage below (%)',
    hint: 'Coverage is the share of expected locations that arrived and could be used.',
    unit: 1,
    min: 1,
    max: 100,
  ),
  (
    key: 'repeated_route_percent',
    label: 'Highlight repeated routes from (%)',
    hint: 'How much of a trip must match another one of the 30 days before it.',
    unit: 1,
    min: 50,
    max: 100,
  ),
];

/// As typed by hand: two digits at most, and none that say nothing.
String _shown(num stored, double unit) =>
    (stored / unit).toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '');

/// The tracking settings that apply to everyone.
class TrackingPage extends ConsumerStatefulWidget {
  const TrackingPage({super.key});

  @override
  ConsumerState<TrackingPage> createState() => _TrackingPageState();
}

class _TrackingPageState extends ConsumerState<TrackingPage> {
  Json? _policy;
  String? _error;
  final _texts = <String, TextEditingController>{};
  late String _driving;
  late String _onFoot;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final text in _texts.values) {
      text.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    if (_error != null) setState(() => _error = null);
    try {
      final policy = await ref.read(portalProvider).get('/admin/tracking-policy');
      if (!mounted) return;
      setState(() {
        _policy = policy;
        _driving = '${policy.count('interval_seconds')}';
        _onFoot = '${policy.count('foot_interval_seconds')}';
        for (final field in _fields) {
          final text = _shown(policy.number(field.key)!, field.unit);
          (_texts[field.key] ??= TextEditingController()).text = text;
        }
      });
    } on TrackerException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _save() async {
    final after = <String, Object?>{
      ..._policy!,
      'interval_seconds': int.parse(_driving),
      'foot_interval_seconds': int.parse(_onFoot),
    };
    for (final (:key, label: _, hint: _, :unit, min: _, max: _) in _fields) {
      final entered = _texts[key]!.text.trim();
      // An untouched field keeps its exact value instead of the rounded one on screen.
      if (entered == _shown(_policy!.number(key)!, unit)) continue;
      final value = double.parse(entered) * unit;
      after[key] = key.endsWith('_mps') || key.endsWith('_m') ? value : value.round();
    }
    if (after.number('gap_threshold_seconds')! < 2 * after.number('interval_seconds')!) {
      // Otherwise every normal pair of points would be a gap, and all distances zero.
      throw const TrackerException(
        'The silence that breaks the route must be at least twice the time between locations.',
      );
    }
    await ref.read(portalProvider).send('PUT', '/admin/tracking-policy', after);
  }

  @override
  Widget build(BuildContext context) {
    if (_policy == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Tracking settings')),
        body: Center(
          child: switch (_error) {
            final error? => Problem(error, onRetry: _load),
            null => const CircularProgressIndicator(),
          },
        ),
      );
    }
    return FormPage(
      title: 'Tracking settings',
      save: _save,
      fields: (setState) => [
        const Text(
          'These settings apply to all engineers. Distances already calculated stay as they are, '
          'unless a trip receives more points: that whole trip is then calculated with the new '
          'settings.',
        ),
        FormChoice(
          label: 'Time between locations when driving',
          value: _driving,
          options: {
            for (final seconds in const [5, 10, 30, 60, 120, 300])
              '$seconds': intervalText(seconds),
          },
          hint:
              'Used unless an engineer has chosen another in the app. Applies from the next '
              'trip. 5 and 10 seconds use much more battery, mobile data and server storage.',
          onChanged: (value) => setState(() => _driving = value),
        ),
        FormChoice(
          label: 'Time between locations when walking or running',
          value: _onFoot,
          options: {
            for (final seconds in const [5, 10]) '$seconds': intervalText(seconds),
          },
          hint: 'Engineers cannot change it. Applies from the next trip.',
          onChanged: (value) => setState(() => _onFoot = value),
        ),
        for (final field in _fields)
          FormText(
            _texts[field.key]!,
            field.label,
            hint: field.hint,
            number: true,
            validator: (text) => switch (double.tryParse(text)) {
              final value? when value >= field.min && value <= field.max => null,
              _ => 'Enter a number from ${field.min} to ${field.max}.',
            },
          ),
      ],
    );
  }
}
