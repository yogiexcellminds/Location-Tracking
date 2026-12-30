import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../screens/fact.dart';
import '../theme.dart';
import '../tracking/tracker_platform.dart';
import '../tracking/tracker_status.dart';
import 'alerts_page.dart';
import 'day_route_page.dart';
import 'engineers_page.dart';
import 'live_page.dart';
import 'logs_page.dart';
import 'phones_page.dart';
import 'portal_api.dart';
import 'regions_page.dart';
import 'reports_page.dart';
import 'tracking_page.dart';
import 'trips_page.dart';
import 'users_page.dart';
import 'widgets.dart';

/// The app for administrators and managers, who are not tracked themselves. It has the pages of the
/// web portal.
class PortalHome extends ConsumerStatefulWidget {
  const PortalHome({required this.status, super.key});

  final TrackerStatus status;

  @override
  ConsumerState<PortalHome> createState() => _PortalHomeState();
}

class _PortalHomeState extends ConsumerState<PortalHome> {
  int _tab = 0;

  Future<void> _signOut() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Sign out'),
        content: const Text('What you looked at is removed from this phone.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Sign out'),
          ),
        ],
      ),
    );
    if (confirmed == true) await ref.read(trackerPlatformProvider).signOut();
  }

  @override
  Widget build(BuildContext context) {
    final me = ref.watch(meProvider);
    if (!me.hasValue) {
      return Scaffold(
        appBar: AppBar(
          title: const Text(appName),
          actions: [
            IconButton(tooltip: 'Sign out', icon: const Icon(Icons.logout), onPressed: _signOut),
          ],
        ),
        body: Center(
          child: switch (me.error) {
            null => const CircularProgressIndicator(),
            final TrackerException error => Problem(
              error.message,
              onRetry: () => ref.invalidate(meProvider),
            ),
            _ => Problem(
              'Something went wrong. Try again.',
              onRetry: () => ref.invalidate(meProvider),
            ),
          },
        ),
      );
    }
    final alerts = ref.watch(openAlertsProvider).value ?? 0;
    Widget bell(IconData icon) =>
        Badge(isLabelVisible: alerts > 0, label: Text('$alerts'), child: Icon(icon));
    final line = Theme.of(context).colorScheme.outlineVariant;
    return PopScope(
      canPop: _tab == 0,
      onPopInvokedWithResult: (left, _) {
        if (!left) setState(() => _tab = 0);
      },
      child: Scaffold(
        body: switch (_tab) {
          0 => const LivePage(),
          1 => const PortalTripsPage(),
          2 => const AlertsPage(),
          _ => _More(me: me.requireValue, status: widget.status, onSignOut: _signOut),
        },
        bottomNavigationBar: DecoratedBox(
          decoration: BoxDecoration(
            border: Border(top: BorderSide(color: line)),
          ),
          child: NavigationBar(
            selectedIndex: _tab,
            onDestinationSelected: (index) => setState(() => _tab = index),
            destinations: [
              const NavigationDestination(
                icon: Icon(Icons.location_on_outlined),
                selectedIcon: Icon(Icons.location_on),
                label: 'Live',
              ),
              const NavigationDestination(
                icon: Icon(Icons.map_outlined),
                selectedIcon: Icon(Icons.map),
                label: 'Trips',
              ),
              NavigationDestination(
                icon: bell(Icons.notifications_outlined),
                selectedIcon: bell(Icons.notifications),
                label: 'Alerts',
              ),
              const NavigationDestination(icon: Icon(Icons.menu), label: 'More'),
            ],
          ),
        ),
      ),
    );
  }
}

class _More extends ConsumerWidget {
  const _More({required this.me, required this.status, required this.onSignOut});

  final Me me;
  final TrackerStatus status;
  final VoidCallback onSignOut;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    Widget link(IconData icon, String title, String about, Widget page) => ListTile(
      minTileHeight: 68,
      leading: Icon(icon),
      title: Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
      subtitle: Text(about),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => openPage(context, page),
    );
    Widget group(List<Widget> links) => Card(
      child: Column(
        children: [
          for (final (index, link) in links.indexed) ...[if (index > 0) const Divider(), link],
        ],
      ),
    );
    Widget heading(String text) => Padding(
      padding: const EdgeInsets.fromLTRB(4, 4, 4, 8),
      child: Text(text, style: Theme.of(context).textTheme.titleMedium),
    );
    return Scaffold(
      appBar: AppBar(title: const Text('More')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            RowCard(
              title: status.displayName ?? me.username,
              subtitle: me.isAdmin ? 'Administrator' : 'Manager',
              leading: RoundIcon(
                const Icon(Icons.admin_panel_settings_outlined),
                tone: Tones.of(context).cyan,
              ),
            ),
            heading('Engineers'),
            group([
              link(
                Icons.groups_outlined,
                'Engineers',
                'Who is tracking, and their phones',
                const EngineersPage(),
              ),
              link(
                Icons.route_outlined,
                'Route playback',
                'The route of one day',
                const DayRoutePage(),
              ),
              link(
                Icons.insights_outlined,
                'Insights',
                'Travel, stops and coverage',
                const ReportsPage.insights(),
              ),
              link(
                Icons.bar_chart,
                'Reports',
                'Distances and tracking health',
                const ReportsPage(),
              ),
              link(
                Icons.list_alt,
                'Logs',
                'What happened on the phones and in the app',
                const LogsPage(),
              ),
            ]),
            if (me.isAdmin) ...[
              heading('Administration'),
              group([
                link(
                  Icons.manage_accounts_outlined,
                  'Users',
                  'Add, change and disable accounts',
                  const UsersPage(),
                ),
                link(
                  Icons.phone_android,
                  'Phones',
                  'Deactivate a lost or replaced phone',
                  const PhonesPage(),
                ),
                link(
                  Icons.public,
                  'Regions',
                  'Which engineers a manager sees',
                  const RegionsPage(),
                ),
                link(
                  Icons.tune,
                  'Tracking settings',
                  'Intervals and limits for everyone',
                  const TrackingPage(),
                ),
              ]),
            ],
            heading('This app'),
            group([
              ListTile(
                minTileHeight: 60,
                leading: const Icon(Icons.privacy_tip_outlined),
                title: const Text('Privacy policy', style: TextStyle(fontWeight: FontWeight.w600)),
                onTap: () => ref
                    .read(trackerPlatformProvider)
                    .openSettings(SettingsTarget.privacyPolicy)
                    .ignore(),
              ),
              ListTile(
                minTileHeight: 60,
                leading: const Icon(Icons.info_outline),
                title: const Text('App version', style: TextStyle(fontWeight: FontWeight.w600)),
                trailing: Text(status.phone.appVersion),
              ),
            ]),
            OutlinedButton.icon(
              icon: const Icon(Icons.logout),
              label: const Text('Sign out'),
              onPressed: onSignOut,
            ),
          ],
        ),
      ),
    );
  }
}
