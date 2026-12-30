import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../screens/date_filter.dart';
import '../screens/fact.dart';
import '../theme.dart';
import 'portal_api.dart';
import 'widgets.dart';

/// What happened on the phones and in the app.
class LogsPage extends ConsumerStatefulWidget {
  const LogsPage({super.key});

  @override
  ConsumerState<LogsPage> createState() => _LogsPageState();
}

class _LogsPageState extends ConsumerState<LogsPage> {
  static const _kinds = {
    '': 'Activity and app errors',
    'ACTIVITY': 'User and phone activity',
    'APPLICATION': 'App errors',
  };
  Scope _scope = Scope(days: DaySpan.latest(7));
  String _kind = '';
  String _code = '';

  Map<String, String?> get _query => {..._scope.query, 'kind': _kind, 'code': _code};

  @override
  Widget build(BuildContext context) {
    final me = ref.watch(meProvider).value;
    final tones = Tones.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Logs'),
        actions: [ExportButton(report: 'logs', query: _query)],
      ),
      body: SafeArea(
        child: ServerList(
          path: '/logs',
          query: _query,
          empty: 'Nothing was recorded.',
          header: [
            ScopeBar(
              scope: _scope,
              allDates: false,
              onChanged: (scope) => setState(() => _scope = scope),
              more: [
                FilterMenu<String>(
                  tooltip: 'Choose a type',
                  label: _kinds[_kind]!,
                  selected: _kind,
                  options: _kinds,
                  onSelected: (kind) => setState(() {
                    _kind = kind;
                    _code = '';
                  }),
                ),
                if (_kind != 'APPLICATION')
                  FilterMenu<String>(
                    tooltip: 'Choose an event',
                    label: _code.isEmpty ? 'All events' : me?.event(_code) ?? _code,
                    selected: _code,
                    options: {'': 'All events', ...?me?.eventLabels},
                    onSelected: (code) => setState(() => _code = code),
                  ),
              ],
            ),
          ],
          item: (context, row) {
            final severity = row.text('severity');
            final details = row['details'] as Json? ?? const {};
            return RowCard(
              title: me?.event(row.text('code')) ?? '',
              subtitle: '${row.text('engineer')} • ${timeText(row.time('occurred_at'))}',
              trailing: severity == null
                  ? null
                  : Pill(
                      severity,
                      tone: switch (severity) {
                        'INFO' => tones.off,
                        'WARNING' => tones.warn,
                        _ => tones.bad,
                      },
                    ),
              children: [
                if (row.text('message') case final message? when message.isNotEmpty)
                  SelectableText(message, maxLines: 8),
                for (final MapEntry(:key, :value) in details.entries)
                  Fact(key, value is String ? value : jsonEncode(value)),
                Fact('Received', timeText(row.time('received_at'))),
                if (row.text('source') == 'INFERRED') const Fact('How we know', 'Inferred'),
                Fact('Phone', row.text('device') ?? '–'),
              ],
            );
          },
        ),
      ),
    );
  }
}
