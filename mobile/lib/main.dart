import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'src/app.dart';
import 'src/tracking/tracker_platform.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  const platform = ChannelTrackerPlatform();

  // Type and location only: error messages can contain personal data.
  void report(Object error, StackTrace? stack) {
    final origin = stack.toString().split('\n').first;
    platform.logError('FLUTTER_ERROR', '${error.runtimeType} at $origin').ignore();
  }

  final presentError = FlutterError.onError;
  FlutterError.onError = (details) {
    presentError?.call(details);
    report(details.exception, details.stack);
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    report(error, stack);
    return false;
  };

  runApp(
    ProviderScope(
      overrides: [trackerPlatformProvider.overrideWithValue(platform)],
      child: const FieldTrackerApp(),
    ),
  );
}
