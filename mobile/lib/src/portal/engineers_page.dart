import 'package:material_ui/material_ui.dart';

import '../screens/date_filter.dart';
import '../screens/fact.dart';
import '../theme.dart';
import 'alerts_page.dart';
import 'day_route_page.dart';
import 'portal_api.dart';
import 'widgets.dart';

/// Who is tracking now, and the state of their phones.
class EngineersPage extends StatefulWidget {
  const EngineersPage({super.key});

  @override
  State<EngineersPage> createState() => _EngineersPageState();
}

class _EngineersPageState extends State<EngineersPage> {
  static const _statuses = {
    'TRACKING': 'Tracking',
    'SILENT': 'No signal',
    'NOT_TRACKING': 'Not tracking',
    'NO_DEVICE': 'No phone yet',
  };
  Scope _scope = const Scope();
  String _status = '';

  @override
  Widget build(BuildContext context) {
    final tones = Tones.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Engineers'),
        actions: [ExportButton(report: 'devices', query: _scope.query)],
      ),
      body: SafeArea(
        child: ServerList(
          path: '/devices',
          paged: false,
          query: _scope.query,
          empty: 'No engineers found.',
          where: (row) => _status.isEmpty || row.text('status') == _status,
          header: [
            ScopeBar(
              scope: _scope,
              dates: false,
              onChanged: (scope) => setState(() => _scope = scope),
              more: [
                FilterMenu<String>(
                  tooltip: 'Choose a status',
                  label: _statuses[_status] ?? 'Any status',
                  selected: _status,
                  options: const {'': 'Any status', ..._statuses},
                  onSelected: (status) => setState(() => _status = status),
                ),
              ],
            ),
          ],
          item: (context, row) {
            final alerts = row.count('open_alerts');
            return RowCard(
              title: row.text('engineer')!,
              subtitle: personText(row),
              leading: EngineerAvatar(row),
              trailing: Pill(
                _statuses[row.text('status')] ?? '',
                tone: switch (row.text('status')) {
                  'TRACKING' => tones.good,
                  'SILENT' => tones.bad,
                  _ => tones.off,
                },
              ),
              onTap: () => openPage(context, DayRoutePage(engineer: row.text('engineer_id'))),
              children: [
                if (row.text('device_id') != null) ...[
                  Fact('Today', kmText(row.number('today_distance_m'))),
                  Fact('Battery', percentText(row.number('battery_percent'))),
                  Fact('Last sync', timeText(row.time('last_sync_at'))),
                  if (row.count('pending_records') > 0)
                    Fact('Records waiting', '${row.count('pending_records')}'),
                  Fact('Phone', '${row.text('manufacturer')} ${row.text('model')}'),
                  Fact(
                    'Versions',
                    'System ${row.text('android_version')}, app ${row.text('app_version')}',
                  ),
                ],
                if (alerts > 0)
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      onPressed: () =>
                          openPage(context, AlertsPage(engineer: row.text('engineer_id'))),
                      child: Text('$alerts open ${alerts == 1 ? 'alert' : 'alerts'}'),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}
