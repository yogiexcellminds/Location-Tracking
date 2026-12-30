import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../tracking/tracker_platform.dart';
import '../tracking/trip.dart';

/// An object as the server sent it. The same rows are described in web/src/app/core/models.ts.
typedef Json = Map<String, Object?>;

extension JsonFields on Json {
  String? text(String key) => this[key] as String?;
  num? number(String key) => this[key] as num?;
  int count(String key) => (this[key] as num? ?? 0).toInt();
  bool flag(String key) => this[key] == true;
  DateTime? time(String key) => switch (this[key]) {
    final String time => DateTime.parse(time).toLocal(),
    _ => null,
  };
  List<Json> rows(String key) => (this[key] as List<Object?>? ?? const []).cast<Json>();
}

/// What the web portal asks of the server, for administrators and managers. Which engineers they
/// see and what they may change is decided there, anew for each request.
class PortalApi {
  const PortalApi(this._tracker);

  final TrackerPlatform _tracker;

  /// Null and empty values of [query] are left out.
  Future<Json> get(String path, [Map<String, String?> query = const {}]) =>
      _tracker.portal('GET', _with(path, query));

  Future<Json> send(String method, String path, Json body) => _tracker.portal(method, path, body);

  Future<void> export(Json body, String name) => _tracker.export(body, name);

  static String _with(String path, Map<String, String?> query) {
    final given = {
      for (final MapEntry(:key, :value) in query.entries)
        if (value != null && value.isNotEmpty) key: value,
    };
    return given.isEmpty ? path : '$path?${Uri(queryParameters: given).query}';
  }
}

final portalProvider = Provider((ref) => PortalApi(ref.watch(trackerPlatformProvider)));

/// The signed-in user, and what to know before anything is shown.
class Me {
  Me(this._json);

  final Json _json;

  String get username => _json.text('username')!;
  bool get isAdmin => _json.text('role') == 'ADMIN';
  MapSource get map => MapSource.fromJson(_json['map']! as Json);
  late final regions = {
    for (final row in _json.rows('regions')) row.text('region_id')!: row.text('region_name')!,
  };
  late final engineers = _json.rows('engineers');
  List<String> get alertTypes => (_json['alert_types']! as List<Object?>).cast<String>();
  late final Map<String, String> eventLabels = (_json['event_labels']! as Json)
      .cast<String, String>();

  String event(String? code) => eventLabels[code] ?? code ?? '';
}

final meProvider = FutureProvider.autoDispose<Me>(
  (ref) async => Me(await ref.watch(portalProvider).get('/me')),
  retry: (_, _) => null,
);

/// The profile picture of each engineer who has one, by the engineer's ID.
final engineerPhotosProvider = FutureProvider.autoDispose<Map<String, String>>(
  (ref) async => {
    for (final row in (await ref.watch(portalProvider).get('/engineer-photos')).rows('items'))
      row.text('engineer_id')!: row.text('photo_id')!,
  },
  retry: (_, _) => null,
);

final openAlertsProvider = FutureProvider.autoDispose<int>(
  (ref) async => (await ref.watch(portalProvider).get('/alerts', {
    'status': 'OPEN',
    'limit': '1',
  })).count('total'),
  retry: (_, _) => null,
);

String kmText(num? metres) => metres == null ? '–' : '${(metres / 1000).toStringAsFixed(2)} km';

/// A calendar date such as 2026-12-23.
String dayText(String? date) =>
    date == null ? '–' : DateFormat('EEE, d MMM y').format(DateTime.parse(date));

String clockText(DateTime? time) => time == null ? '–' : DateFormat.jm().format(time);

String secondsText(num? seconds) {
  if (seconds == null) return '–';
  final minutes = (seconds / 60).round();
  return minutes < 60 ? '$minutes min' : '${minutes ~/ 60} h ${minutes % 60} min';
}

String percentText(num? percent, [int digits = 0]) =>
    percent == null ? '–' : '${percent.toStringAsFixed(digits)}%';
