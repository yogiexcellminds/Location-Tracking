import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../screens/date_filter.dart';
import '../screens/fact.dart';
import '../theme.dart';
import '../tracking/tracker_platform.dart';
import 'portal_api.dart';
import 'widgets.dart';

/// Every phone that was ever used, to shut out a lost or replaced one.
class PhonesPage extends ConsumerStatefulWidget {
  const PhonesPage({super.key});

  @override
  ConsumerState<PhonesPage> createState() => _PhonesPageState();
}

class _PhonesPageState extends ConsumerState<PhonesPage> {
  static const _statuses = {'ACTIVE': 'Active', 'REVOKED': 'Deactivated', '': 'Any status'};
  final _list = GlobalKey<ServerListState>();
  String _status = 'ACTIVE';

  Future<void> _change(Json phone) async {
    final active = phone.text('status') == 'ACTIVE';
    final verb = active ? 'Deactivate' : 'Reactivate';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('$verb this phone?'),
        content: Text(
          '${phone.text('manufacturer')} ${phone.text('model')} of ${phone.text('engineer')}.\n\n'
          '${active ? 'The engineer is signed out on every phone, and this one can send nothing '
                    'more. Change the password as well if the phone was lost.' : 'The engineer can use it again after signing in.'}',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(verb)),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      final news = await ref.read(portalProvider).send(
        'PATCH',
        '/admin/devices/${phone.text('device_id')}',
        {'status': active ? 'REVOKED' : 'ACTIVE'},
      );
      _list.currentState?.change(phone, news);
      if (mounted) showMessage(context, active ? 'Phone deactivated.' : 'Phone reactivated.');
    } on TrackerException catch (e) {
      if (mounted) showMessage(context, e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tones = Tones.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Phones')),
      body: SafeArea(
        child: ServerList(
          key: _list,
          path: '/admin/devices',
          paged: false,
          empty: 'No phones found.',
          where: (row) => _status.isEmpty || row.text('status') == _status,
          header: [
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Align(
                alignment: Alignment.centerLeft,
                child: FilterMenu<String>(
                  tooltip: 'Choose a status',
                  label: _statuses[_status]!,
                  selected: _status,
                  options: _statuses,
                  onSelected: (status) => setState(() => _status = status),
                ),
              ),
            ),
          ],
          item: (context, row) {
            final active = row.text('status') == 'ACTIVE';
            return RowCard(
              title: '${row.text('manufacturer')} ${row.text('model')}',
              subtitle: '${row.text('engineer')} • ${row.text('employee_code')}',
              trailing: Pill(
                active ? 'Active' : 'Deactivated',
                tone: active ? tones.good : tones.off,
              ),
              children: [
                Fact(
                  'Versions',
                  'System ${row.text('android_version')}, app ${row.text('app_version')}',
                ),
                Fact('Registered', timeText(row.time('registered_at'))),
                Fact('Last seen', timeText(row.time('last_seen_at'))),
                if (row.count('pending_records') > 0)
                  Fact('Records waiting', '${row.count('pending_records')}'),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    onPressed: () => _change(row),
                    child: Text(active ? 'Deactivate' : 'Reactivate'),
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
