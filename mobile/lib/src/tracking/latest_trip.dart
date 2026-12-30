import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'tracker_platform.dart';
import 'trip.dart';
import 'trip_names.dart';

/// The engineer's newest trip as the server knows it, for the home page and the map.
///
/// It is asked for again when a trip starts or stops and when everything has been uploaded, which
/// is when its distance can be known. During a trip, records come and go all the time.
final serverLatestTripProvider = FutureProvider.autoDispose<Trip?>((ref) async {
  ref.watch(
    trackerStatusProvider.select((status) {
      final value = status.value;
      final active = value?.sessionActive ?? false;
      return (value?.sessionId, active, !active && value?.pending == 0);
    }),
  );
  final names = ref.read(tripNamesProvider.notifier);
  final askedAt = names.now;
  final page = await ref.read(trackerPlatformProvider).trips();
  if (!ref.mounted) return null;
  if (!page.offline) names.loaded(page.trips, askedAt: askedAt);
  return page.trips.firstOrNull;
}, retry: (_, _) => null);

/// As [serverLatestTripProvider], or the phone's own record of a trip the server does not have yet.
final latestTripProvider = Provider.autoDispose<AsyncValue<Trip?>>((ref) {
  final server = ref.watch(serverLatestTripProvider);
  final own = ref.watch(
    trackerStatusProvider.select((status) => status.value?.recentTrips.firstOrNull),
  );
  final known = server.value;
  // A trip that runs now, or ended just now, is better known by the phone.
  final newer =
      own != null &&
      (known == null ||
          own.startedAt.isAfter(known.startedAt) && own.id != known.id ||
          own.id == known.id && (own.endedAt == null) != (known.endedAt == null));
  if (newer) return AsyncData(own);
  // Without a connection, no trip is known rather than an error.
  return server.hasError ? const AsyncData(null) : server;
});
