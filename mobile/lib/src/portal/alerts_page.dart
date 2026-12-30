import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../screens/date_filter.dart';
import '../screens/fact.dart';
import '../theme.dart';
import '../tracking/tracker_platform.dart';
import 'day_route_page.dart';
import 'portal_api.dart';
import 'widgets.dart';

/// What may have interrupted tracking.
class AlertsPage extends ConsumerStatefulWidget {
  const AlertsPage({this.engineer, super.key});

  final String? engineer;

  @override
  ConsumerState<AlertsPage> createState() => _AlertsPageState();
}

class _AlertsPageState extends ConsumerState<AlertsPage> {
  static const _statuses = {
    'OPEN': 'Open',
    'ACKNOWLEDGED': 'Acknowledged',
    '': 'Open and acknowledged',
  };
  final _list = GlobalKey<ServerListState>();
  late Scope _scope = Scope(engineer: widget.engineer);
  String _status = 'OPEN';
  String _code = '';
  final _saving = <String>{};

  Map<String, String?> get _query => {..._scope.query, 'status': _status, 'code': _code};

  Future<void> _acknowledge(Json row) async {
    final id = row.text('alert_id')!;
    setState(() => _saving.add(id));
    try {
      final news = await ref.read(portalProvider).send('PATCH', '/alerts/$id', const {
        'status': 'ACKNOWLEDGED',
      });
      if (!mounted) return;
      // It stays in place, showing who acknowledged it, until the list is loaded again.
      _list.currentState?.change(row, news);
      ref.invalidate(openAlertsProvider);
    } on TrackerException catch (e) {
      if (mounted) showMessage(context, e.message);
    } finally {
      if (mounted) setState(() => _saving.remove(id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final me = ref.watch(meProvider).value;
    final tones = Tones.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Alerts'),
        actions: [ExportButton(report: 'alerts', query: _query)],
      ),
      body: SafeArea(
        child: ServerList(
          key: _list,
          path: '/alerts',
          query: _query,
          empty: _status == 'OPEN' ? 'No open alerts.' : 'No alerts.',
          header: [
            ScopeBar(
              scope: _scope,
              onChanged: (scope) => setState(() => _scope = scope),
              more: [
                FilterMenu<String>(
                  tooltip: 'Choose a status',
                  label: _statuses[_status]!,
                  selected: _status,
                  options: _statuses,
                  onSelected: (status) => setState(() => _status = status),
                ),
                FilterMenu<String>(
                  tooltip: 'Choose a kind of alert',
                  label: _code.isEmpty ? 'All alerts' : me?.event(_code) ?? _code,
                  selected: _code,
                  options: {
                    '': 'All alerts',
                    for (final type in me?.alertTypes ?? const <String>[]) type: me!.event(type),
                  },
                  onSelected: (code) => setState(() => _code = code),
                ),
              ],
            ),
          ],
          item: (context, row) {
            final high = row.text('severity') == 'HIGH';
            final open = row.text('status') == 'OPEN';
            return RowCard(
              title: me?.event(row.text('alert_type')) ?? '',
              subtitle: '${row.text('engineer')} • ${timeText(row.time('occurred_at'))}',
              leading: EngineerAvatar(row),
              trailing: Pill(high ? 'High' : 'Medium', tone: high ? tones.bad : tones.warn),
              onTap: () => openPage(
                context,
                DayRoutePage(engineer: row.text('engineer_id'), day: row.time('occurred_at')),
              ),
              children: [
                Fact(
                  'How we know',
                  row.text('source_type') == 'INFERRED'
                      ? 'Inferred, not reported by the phone'
                      : 'Reported by the phone',
                ),
                Fact('Phone', row.text('device')!),
                if (row.flag('delayed')) Fact('Received', timeText(row.time('received_at'))),
                if (open)
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      onPressed: _saving.contains(row.text('alert_id'))
                          ? null
                          : () => _acknowledge(row),
                      child: const Text('Acknowledge'),
                    ),
                  )
                else
                  Fact(
                    'Acknowledged',
                    '${row.text('acknowledged_by')}, ${timeText(row.time('acknowledged_at'))}',
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}
