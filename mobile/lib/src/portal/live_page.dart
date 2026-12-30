import 'dart:async';

import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import '../screens/avatar.dart';
import '../screens/fact.dart';
import '../theme.dart';
import '../tracking/tracker_platform.dart';
import 'day_route_page.dart';
import 'map_parts.dart';
import 'portal_api.dart';
import 'trips_page.dart';
import 'widgets.dart';

const _labels = {'MOVING': 'Moving', 'STOPPED': 'Stopped', 'OFFLINE': 'Offline'};

/// Where everyone is whose tracking is on.
class LivePage extends ConsumerStatefulWidget {
  const LivePage({super.key});

  @override
  ConsumerState<LivePage> createState() => _LivePageState();
}

class _LivePageState extends ConsumerState<LivePage> {
  static const _refreshEvery = Duration(seconds: 5);

  /// Without a new answer for this long, nothing on screen may be called live.
  static const _outdatedAfter = Duration(seconds: 20);

  final _camera = MapController();
  Timer? _next;
  Scope _scope = const Scope();
  List<Json>? _items;
  DateTime? _answeredAt;
  String? _error;
  String? _selected;
  int _asked = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _next?.cancel();
    _camera.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    _next?.cancel();
    final request = ++_asked;
    final state = WidgetsBinding.instance.lifecycleState;
    try {
      // Nobody looks at it behind other apps.
      if (state == null || state == AppLifecycleState.resumed) {
        final answer = await ref.read(portalProvider).get('/live', {
          ..._scope.query,
          'tracking': 'true',
        });
        if (!mounted || request != _asked) return;
        final first = _items == null;
        setState(() {
          _items = answer.rows('items');
          _answeredAt = DateTime.now();
          _error = null;
        });
        if (first) _showAll();
      }
    } on TrackerException catch (e) {
      if (!mounted || request != _asked) return;
      setState(() => _error = e.message);
    }
    if (mounted && request == _asked) _next = Timer(_refreshEvery, _load);
  }

  bool get _outdated {
    final answered = _answeredAt;
    return answered != null && DateTime.now().difference(answered) > _outdatedAfter;
  }

  /// After a lost connection these are only the places where people were last seen.
  List<Json> get _rows => [
    for (final row in _items ?? const <Json>[])
      _outdated && row.flag('live') ? {...row, 'live': false, 'status': 'OFFLINE'} : row,
  ];

  LatLng? _place(Json row) => row.number('latitude') == null
      ? null
      : LatLng(row.number('latitude')!.toDouble(), row.number('longitude')!.toDouble());

  void _showAll() {
    final places = [for (final row in _rows) ?_place(row)];
    if (places.isEmpty) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _camera.fitCamera(fitPlaces(places));
    });
  }

  void _select(Json row) {
    final id = row.text('engineer_id');
    setState(() => _selected = id);
    if (_place(row) case final place?) {
      _camera.move(place, _camera.camera.zoom < 14 ? 15 : _camera.camera.zoom);
    }
  }

  String _seen(Json row) {
    final at = row.time('recorded_at');
    if (at == null) return 'No position yet';
    return row.flag('live') ? 'Live, ${timeText(at)}' : 'Last seen ${timeText(at)}';
  }

  @override
  Widget build(BuildContext context) {
    final me = ref.watch(meProvider).value;
    final tones = Tones.of(context);
    final rows = _rows;
    Tone tone(Json row) => switch (row.text('status')) {
      'MOVING' => tones.good,
      'STOPPED' => tones.warn,
      _ => tones.off,
    };
    return Scaffold(
      appBar: AppBar(
        title: const Text('Live map'),
        actions: [
          IconButton(
            tooltip: 'Show everyone',
            icon: const Icon(Icons.zoom_out_map),
            onPressed: rows.isEmpty ? null : _showAll,
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: me == null
                  ? const SizedBox()
                  : PortalMap(
                      source: me.map,
                      controller: _camera,
                      children: [
                        MarkerLayer(
                          markers: [
                            for (final row in rows)
                              if (_place(row) case final place?)
                                Marker(
                                  point: place,
                                  width: 52,
                                  height: 52,
                                  child: GestureDetector(
                                    onTap: () => _select(row),
                                    child: Semantics(
                                      button: true,
                                      label: '${row.text('engineer')}, ${_seen(row)}',
                                      child: Opacity(
                                        opacity: row.flag('live') ? 1 : 0.6,
                                        child: Container(
                                          padding: const EdgeInsets.all(4),
                                          decoration: BoxDecoration(
                                            color: tone(row).strong,
                                            shape: BoxShape.circle,
                                            border: Border.all(
                                              color: Colors.white,
                                              width: row.text('engineer_id') == _selected ? 4 : 2,
                                            ),
                                          ),
                                          child: _avatar(row),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                          ],
                        ),
                      ],
                    ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  ScopeBar(
                    scope: _scope,
                    dates: false,
                    onChanged: (scope) {
                      setState(() {
                        _scope = scope;
                        _items = null;
                      });
                      _load();
                    },
                  ),
                  if (_error case final error?)
                    Notice(
                      Icons.cloud_off,
                      _items == null ? error : '$error These are the last known positions.',
                      tone: tones.warn,
                    ),
                  if (_items == null && _error == null)
                    const Padding(
                      padding: EdgeInsets.all(24),
                      child: Center(child: CircularProgressIndicator()),
                    ),
                  if (_items != null && rows.isEmpty)
                    const Padding(
                      padding: EdgeInsets.all(24),
                      child: Text('Nobody is tracking now.', textAlign: TextAlign.center),
                    ),
                  for (final row in rows)
                    RowCard(
                      title: row.text('engineer')!,
                      subtitle: _seen(row),
                      leading: _avatar(row, radius: 20),
                      trailing: Pill(_labels[row.text('status')] ?? 'Offline', tone: tone(row)),
                      onTap: () => _select(row),
                      children: [
                        if (row.text('engineer_id') == _selected) ...[
                          FactList([
                            Fact('Trip', row.text('trip_name') ?? '–'),
                            Fact('Started', timeText(row.time('trip_started_at'))),
                            Fact('Today', kmText(row.number('today_distance_m'))),
                            Fact('Speed', switch (row.number('speed_mps')) {
                              final speed? when row.flag('live') => '${(speed * 3.6).round()} km/h',
                              _ => '–',
                            }),
                            Fact('Battery', percentText(row.number('battery_percent'))),
                            Fact('Region', row.text('region') ?? 'No region'),
                          ]),
                          Wrap(
                            spacing: 8,
                            children: [
                              if (row.text('trip_id') case final trip?)
                                TextButton(
                                  onPressed: () => openPage(context, PortalTripPage(id: trip)),
                                  child: const Text('Open trip'),
                                ),
                              TextButton(
                                onPressed: () => openPage(
                                  context,
                                  DayRoutePage(engineer: row.text('engineer_id')),
                                ),
                                child: const Text('Route of today'),
                              ),
                            ],
                          ),
                        ],
                      ],
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _avatar(Json row, {double radius = 18}) => Avatar(
    name: row.text('engineer')!,
    employeeCode: row.text('employee_code')!,
    photoId: row.text('photo_id'),
    photoPath: '/engineers/${row.text('engineer_id')}/photo',
    radius: radius,
  );
}
