import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'extra.dart';
import 'tracker_platform.dart';
import 'trip.dart';

/// The latest known name of each trip, by its ID.
///
/// Screens keep the trips they loaded, so without this a renamed trip would have its old name again
/// as soon as the new one had been uploaded and no longer waited on the phone.
class TripNames extends Notifier<Map<String, String>> {
  /// When each name last changed here, counted in [_moment]s.
  final _changed = <String, int>{};
  Set<String> _waiting = const {};
  int _moment = 0;

  @override
  Map<String, String> build() {
    final known = stateOrNull ?? const <String, String>{};
    final extras = ref.watch(trackerStatusProvider).value?.extras ?? const <Extra>[];
    final waiting = {
      for (final extra in extras)
        if (extra.kind == ExtraKind.tripName) extra.id: extra.name!,
    };
    for (final id in _waiting.difference(waiting.keys.toSet())) {
      _changed[id] = ++_moment;
    }
    _waiting = waiting.keys.toSet();
    // The same map again tells the screens that nothing changed.
    return waiting.entries.every((name) => known[name.key] == name.value)
        ? known
        : {...known, ...waiting};
  }

  /// To be passed to [loaded], from before the trips were asked for.
  int get now => _moment;

  void renamed(String id, String name) {
    _changed[id] = ++_moment;
    state = {...state, id: name};
  }

  /// The server's names count, except where the answer can be older than a change made here.
  void loaded(Iterable<Trip> trips, {required int askedAt}) {
    final news = {
      for (final trip in trips)
        if (!_waiting.contains(trip.id) &&
            (_changed[trip.id] ?? 0) <= askedAt &&
            state[trip.id] != trip.name)
          trip.id: trip.name,
    };
    if (news.isNotEmpty) state = {...state, ...news};
  }
}

final tripNamesProvider = NotifierProvider<TripNames, Map<String, String>>(TripNames.new);

/// The name to show for [trip].
extension KnownName on Map<String, String> {
  String of(Trip trip) => this[trip.id] ?? trip.name;
}
