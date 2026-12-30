import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'portal/portal_home.dart';
import 'screens/home_screen.dart';
import 'screens/sign_in_screen.dart';
import 'theme.dart';
import 'tracking/tracker_platform.dart';

class FieldTrackerApp extends StatelessWidget {
  const FieldTrackerApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: appName,
    theme: appTheme(Brightness.light),
    darkTheme: appTheme(Brightness.dark),
    home: const _Root(),
  );
}

class _Root extends ConsumerStatefulWidget {
  const _Root();

  @override
  ConsumerState<_Root> createState() => _RootState();
}

class _RootState extends ConsumerState<_Root> {
  late final AppLifecycleListener _lifecycle;

  void _refresh() => ref.read(trackerPlatformProvider).refresh().ignore();

  @override
  void initState() {
    super.initState();
    // Permissions are changed outside the app, so look again each time the engineer returns.
    _lifecycle = AppLifecycleListener(onResume: _refresh);
    _refresh();
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final status = ref.watch(trackerStatusProvider);
    return switch (status) {
      AsyncValue(:final value?) =>
        !value.signedIn
            ? const SignInScreen()
            : value.isPortal
            ? PortalHome(status: value)
            : HomeScreen(status: value),
      AsyncValue(hasError: true) => const Scaffold(
        body: Center(child: Text('The tracker could not be started. Restart the app.')),
      ),
      _ => const Scaffold(body: Center(child: CircularProgressIndicator())),
    };
  }
}
