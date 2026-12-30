import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../screens/date_filter.dart';
import '../screens/fact.dart';
import '../theme.dart';
import 'day_route_page.dart';
import 'portal_api.dart';
import 'widgets.dart';

const _reports = {
  'daily-distance': 'Daily distance',
  'monthly-engineer-distance': 'Monthly by engineer',
  'monthly-region-distance': 'Monthly by region',
  'tracking-health': 'Tracking health',
};
const _insights = {
  'daily-activity': 'Each day',
  'engineer-activity': 'Compare engineers',
  'region-activity': 'Compare regions',
};
const _periods = {'day': 'By day', 'week': 'By week', 'month': 'By month'};

/// The reports or, with other ones, the insights of the portal.
class ReportsPage extends StatefulWidget {
  const ReportsPage({super.key}) : insights = false;
  const ReportsPage.insights({super.key}) : insights = true;

  final bool insights;

  @override
  State<ReportsPage> createState() => _ReportsPageState();
}

class _ReportsPageState extends State<ReportsPage> {
  late final _kinds = widget.insights ? _insights : _reports;
  late String _report = _kinds.keys.first;
  Scope _scope = Scope(days: DaySpan.latest(7));
  String _period = 'week';
  late final _months = [
    for (var i = 0; i < 24; i++) DateTime(DateTime.now().year, DateTime.now().month - i),
  ];
  late DateTime _month = _months.first;

  bool get _monthly => _report.startsWith('monthly');
  bool get _byRegion => _report.startsWith('monthly-region') || _report == 'region-activity';
  bool get _compares => _report == 'engineer-activity' || _report == 'region-activity';
  bool get _daily => !_monthly && !_compares;

  Map<String, String?> get _query => {
    ..._scope.query,
    if (_monthly) ...{
      'from_date': null,
      'to_date': null,
      'month': DateFormat('yyyy-MM', 'en_US').format(_month),
    },
    if (_compares) 'period': _period,
  };

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(widget.insights ? 'Insights' : 'Reports'),
      actions: [ExportButton(report: _report, query: _query)],
    ),
    body: SafeArea(
      child: ServerList(
        path: '/reports/$_report',
        query: _query,
        empty: 'Nothing was recorded.',
        header: [
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Align(
              alignment: Alignment.centerLeft,
              child: FilterMenu<String>(
                tooltip: 'Choose a report',
                icon: Icons.bar_chart,
                label: _kinds[_report]!,
                selected: _report,
                options: _kinds,
                onSelected: (report) => setState(() => _report = report),
              ),
            ),
          ),
          ScopeBar(
            scope: _scope,
            dates: !_monthly,
            allDates: false,
            onChanged: (scope) => setState(() => _scope = scope),
            more: [
              if (_monthly)
                FilterMenu<DateTime>(
                  tooltip: 'Choose a month',
                  icon: Icons.calendar_today_outlined,
                  label: DateFormat.yMMMM().format(_month),
                  selected: _month,
                  options: {for (final month in _months) month: DateFormat.yMMMM().format(month)},
                  onSelected: (month) => setState(() => _month = month),
                ),
              if (_compares)
                FilterMenu<String>(
                  tooltip: 'Compare by',
                  label: _periods[_period]!,
                  selected: _period,
                  options: _periods,
                  onSelected: (period) => setState(() => _period = period),
                ),
            ],
          ),
          if (widget.insights)
            Notice(
              Icons.info_outline,
              'These figures come from phone locations. They are indicators, not proof that a '
              'customer was visited.',
              tone: Tones.of(context).off,
            ),
        ],
        summary: (page) => page['total_distance_m'] == null || _report == 'tracking-health'
            ? const SizedBox()
            : Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(
                  'Total: ${kmText(page.number('total_distance_m'))}',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
        item: _card,
      ),
    ),
  );

  Widget _card(BuildContext context, Json row) {
    final when = _daily
        ? dayText(row.text('date'))
        : _monthly
        ? DateFormat.yMMMM().format(_month)
        : _period == 'month'
        ? DateFormat.yMMMM().format(DateTime.parse(row.text('period')!))
        : _period == 'week'
        ? 'Week of ${dayText(row.text('period'))}'
        : dayText(row.text('period'));
    final marks = _marks(row);
    return RowCard(
      title: _byRegion ? row.text('region') ?? 'No region' : row.text('engineer')!,
      subtitle: _byRegion ? when : '$when • ${row.text('region') ?? 'No region'}',
      leading: _byRegion ? null : EngineerAvatar(row),
      trailing: _report == 'tracking-health'
          ? Text(percentText(row.number('success_rate'), 1), style: _bold)
          : Text(kmText(row.number('distance_m')), style: _bold),
      onTap: _daily
          ? () => openPage(
              context,
              DayRoutePage(
                engineer: row.text('engineer_id'),
                day: DateTime.parse(row.text('date')!),
              ),
            )
          : null,
      children: [
        ..._facts(row),
        if (marks.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [for (final mark in marks) Pill(mark, tone: Tones.of(context).warn)],
            ),
          ),
      ],
    );
  }

  static const _bold = TextStyle(fontWeight: FontWeight.w700);

  List<Widget> _facts(Json row) {
    if (_report == 'tracking-health') {
      return [
        Fact('Phone', row.text('device') ?? '–'),
        Fact('Battery used by the phone', percentText(row.number('battery_used_percent'))),
        Fact('Points used', '${row.count('valid_points')}'),
        Fact('Points not used', '${row.count('rejected_points')}'),
      ];
    }
    if (_monthly) {
      return [
        if (_byRegion)
          Fact('Engineers', '${row.count('engineers')}')
        else
          Fact('Days with tracking', '${row.count('days')}'),
      ];
    }
    if (!widget.insights) return const [];
    return [
      if (_report == 'daily-activity')
        Fact(
          'Start and end',
          row.time('started_at') == null
              ? '–'
              : '${clockText(row.time('started_at'))} – ${clockText(row.time('ended_at'))}',
        ),
      if (_byRegion) Fact('Engineers', '${row.count('engineers')}'),
      if (_compares) Fact('Days', '${row.count('days')}'),
      Fact('Travel', secondsText(row.number('travel_seconds'))),
      Fact('Stopped', secondsText(row.number('stopped_seconds'))),
      Fact('Stops', '${row.number('stop_count') ?? '–'}'),
      Fact('Gaps', switch (row.number('gap_count')) {
        null => '–',
        0 => '0',
        final gaps => '$gaps, ${secondsText(row.number('gap_seconds'))}',
      }),
      Fact('Coverage', percentText(row.number('success_rate'))),
    ];
  }

  List<String> _marks(Json row) {
    const marks = {
      'long_stop': 'Long stop',
      'repeated_route': 'Repeated route',
      'low_coverage': 'Low coverage',
    };
    return [
      for (final MapEntry(:key, :value) in marks.entries)
        if (row.flag(key))
          value
        else if (row.count('${key}_days') case final days when days > 0)
          '$value: $days ${days == 1 ? 'day' : 'days'}',
    ];
  }
}
