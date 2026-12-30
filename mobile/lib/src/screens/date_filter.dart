import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

/// Whole days, both included. They are calendar dates without a time.
class DaySpan {
  const DaySpan(this.first, this.last);

  /// The [days] days that end today.
  factory DaySpan.latest(int days) {
    final today = DateUtils.dateOnly(DateTime.now());
    return DaySpan(DateUtils.addDaysToDate(today, 1 - days), today);
  }

  factory DaySpan.of(DateTimeRange range) =>
      DaySpan(DateUtils.dateOnly(range.start), DateUtils.dateOnly(range.end));

  final DateTime first;
  final DateTime last;

  bool contains(DateTime time) {
    final day = DateUtils.dateOnly(time);
    return !day.isBefore(first) && !day.isAfter(last);
  }

  /// As the server reads them.
  String get from => DateFormat('yyyy-MM-dd', 'en_US').format(first);
  String get to => DateFormat('yyyy-MM-dd', 'en_US').format(last);

  String get label {
    final today = DateUtils.dateOnly(DateTime.now());
    final day = DateFormat('d MMM y');
    if (first != last) {
      final start = first.year == last.year ? DateFormat('d MMM') : day;
      return '${start.format(first)} – ${day.format(last)}';
    }
    if (first == today) return 'Today';
    if (first == DateUtils.addDaysToDate(today, -1)) return 'Yesterday';
    return day.format(first);
  }

  @override
  bool operator ==(Object other) => other is DaySpan && other.first == first && other.last == last;

  @override
  int get hashCode => Object.hash(first, last);
}

enum _Choice {
  all('All dates'),
  today('Today'),
  yesterday('Yesterday'),
  week('Last 7 days'),
  month('Last 30 days'),
  day('Choose a day…'),
  range('Choose dates…');

  const _Choice(this.label);
  final String label;
}

/// Picks a day or several, or with [allowAll] none, which means every date.
class DateFilter extends StatelessWidget {
  const DateFilter({
    required this.value,
    required this.onChanged,
    this.allowAll = true,
    this.onlyDay = false,
    this.maxDays,
    super.key,
  });

  final DaySpan? value;
  final void Function(DaySpan?) onChanged;
  final bool allowAll;

  /// A single day only.
  final bool onlyDay;

  /// The server's limit for reports.
  final int? maxDays;

  Future<void> _choose(BuildContext context, _Choice choice) async {
    final today = DateUtils.dateOnly(DateTime.now());
    final earliest = DateTime(2020);
    switch (choice) {
      case _Choice.all:
        onChanged(null);
      case _Choice.today:
        onChanged(DaySpan(today, today));
      case _Choice.yesterday:
        final day = DateUtils.addDaysToDate(today, -1);
        onChanged(DaySpan(day, day));
      case _Choice.week:
        onChanged(DaySpan.latest(7));
      case _Choice.month:
        onChanged(DaySpan.latest(30));
      case _Choice.day:
        final day = await showDatePicker(
          context: context,
          initialDate: value?.last ?? today,
          firstDate: earliest,
          lastDate: today,
          helpText: 'Choose a day',
        );
        if (day != null) onChanged(DaySpan(day, day));
      case _Choice.range:
        final messenger = ScaffoldMessenger.of(context);
        final range = await showDateRangePicker(
          context: context,
          initialDateRange: switch (value) {
            final span? => DateTimeRange(start: span.first, end: span.last),
            null => null,
          },
          firstDate: earliest,
          lastDate: today,
          helpText: 'Choose the first and last day',
          saveText: 'Show',
        );
        if (range == null) return;
        final span = DaySpan.of(range);
        if (maxDays case final most?
            when !span.last.isBefore(DateUtils.addDaysToDate(span.first, most))) {
          messenger.showSnackBar(SnackBar(content: Text('Choose at most $most days.')));
        } else {
          onChanged(span);
        }
    }
  }

  @override
  Widget build(BuildContext context) => FilterMenu<_Choice>(
    tooltip: 'Choose dates',
    icon: Icons.calendar_today_outlined,
    label: value?.label ?? _Choice.all.label,
    options: {
      for (final choice in _Choice.values)
        if (switch (choice) {
          _Choice.all => allowAll,
          _Choice.week || _Choice.month || _Choice.range => !onlyDay,
          _ => true,
        })
          choice: choice.label,
    },
    onSelected: (choice) => _choose(context, choice),
  );
}

/// A rounded button that opens a menu of choices.
class FilterMenu<T extends Object> extends StatelessWidget {
  const FilterMenu({
    required this.tooltip,
    required this.label,
    required this.options,
    required this.onSelected,
    this.selected,
    this.icon,
    super.key,
  });

  final String tooltip;
  final String label;
  final Map<T, String> options;
  final void Function(T) onSelected;
  final T? selected;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return PopupMenuButton<T>(
      tooltip: tooltip,
      initialValue: selected,
      onSelected: onSelected,
      itemBuilder: (_) => [
        for (final MapEntry(:key, :value) in options.entries)
          PopupMenuItem(value: key, child: Text(value)),
      ],
      child: Container(
        constraints: const BoxConstraints(minHeight: 44),
        padding: const EdgeInsets.only(left: 14, right: 8),
        decoration: ShapeDecoration(
          color: Theme.of(context).cardTheme.color,
          shape: StadiumBorder(side: BorderSide(color: colors.outlineVariant)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 18, color: colors.primary),
              const SizedBox(width: 8),
            ],
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontWeight: FontWeight.w500, color: colors.primary),
              ),
            ),
            Icon(Icons.arrow_drop_down, color: colors.primary),
          ],
        ),
      ),
    );
  }
}
