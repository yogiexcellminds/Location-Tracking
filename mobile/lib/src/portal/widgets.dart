import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../screens/avatar.dart';
import '../screens/date_filter.dart';
import '../screens/fact.dart';
import '../tracking/tracker_platform.dart';
import 'portal_api.dart';

/// The server's limit for reports.
const maxReportDays = 92;

void showMessage(BuildContext context, String text) => ScaffoldMessenger.of(context)
  ..hideCurrentSnackBar()
  ..showSnackBar(SnackBar(content: Text(text)));

Future<void> openPage(BuildContext context, Widget page) =>
    Navigator.push(context, MaterialPageRoute<void>(builder: (_) => page));

/// The picture of someone else, or the first letter of the name.
class EngineerAvatar extends ConsumerWidget {
  const EngineerAvatar(this.row, {this.radius = 20, super.key});

  /// Anything with an engineer in it.
  final Json row;
  final double radius;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final id = row.text('engineer_id');
    return Avatar(
      name: row.text('engineer') ?? row.text('display_name') ?? '',
      employeeCode: row.text('employee_code') ?? '',
      photoId: ref.watch(engineerPhotosProvider).value?[id],
      photoPath: '/engineers/$id/photo',
      radius: radius,
    );
  }
}

String personText(Json row) =>
    '${row.text('employee_code') ?? ''} • ${row.text('region') ?? 'No region'}';

/// A card about something with a name, a line below it, and more.
class RowCard extends StatelessWidget {
  const RowCard({
    required this.title,
    this.subtitle,
    this.leading,
    this.trailing,
    this.onTap,
    this.children = const [],
    super.key,
  });

  final String title;
  final String? subtitle;
  final Widget? leading;
  final Widget? trailing;
  final VoidCallback? onTap;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  if (leading case final leading?) ...[leading, const SizedBox(width: 12)],
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(title, style: theme.textTheme.titleMedium),
                        if (subtitle case final subtitle?)
                          Text(
                            subtitle,
                            style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
                          ),
                      ],
                    ),
                  ),
                  if (trailing case final trailing?) ...[const SizedBox(width: 12), trailing],
                ],
              ),
              if (children.isNotEmpty) ...[const SizedBox(height: 8), ...children],
            ],
          ),
        ),
      ),
    );
  }
}

/// Whose rows, and of which days.
class Scope {
  const Scope({this.engineer, this.region, this.days});

  final String? engineer;
  final String? region;
  final DaySpan? days;

  Map<String, String?> get query => {
    'engineer_id': engineer,
    'region_id': region,
    'from_date': days?.from,
    'to_date': days?.to,
  };
}

/// The choices above a list. [more] adds the page's own.
class ScopeBar extends ConsumerWidget {
  const ScopeBar({
    required this.scope,
    required this.onChanged,
    this.dates = true,
    this.allDates = true,
    this.more = const [],
    super.key,
  });

  final Scope scope;
  final void Function(Scope) onChanged;
  final bool dates;

  /// Whether no dates at all may be chosen. Reports need some, and not too many.
  final bool allDates;
  final List<Widget> more;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final me = ref.watch(meProvider).value;
    final engineer = me?.engineers
        .where((row) => row.text('engineer_id') == scope.engineer)
        .firstOrNull;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          if (dates)
            DateFilter(
              value: scope.days,
              allowAll: allDates,
              maxDays: allDates ? null : maxReportDays,
              onChanged: (days) =>
                  onChanged(Scope(engineer: scope.engineer, region: scope.region, days: days)),
            ),
          FilterMenu<String>(
            tooltip: 'Choose a region',
            label: me?.regions[scope.region] ?? 'All regions',
            selected: scope.region ?? '',
            options: {'': 'All regions', ...?me?.regions},
            onSelected: (id) => onChanged(
              Scope(engineer: scope.engineer, region: id.isEmpty ? null : id, days: scope.days),
            ),
          ),
          PickerButton(
            label: engineer?.text('display_name') ?? 'All engineers',
            onTap: me == null
                ? null
                : () async {
                    final choice = await pickEngineer(context, me, all: true);
                    if (choice == null) return;
                    onChanged(Scope(engineer: choice.id, region: scope.region, days: scope.days));
                  },
          ),
          ...more,
        ],
      ),
    );
  }
}

/// Looks like a [FilterMenu], for choices that need more room.
class PickerButton extends StatelessWidget {
  const PickerButton({required this.label, required this.onTap, super.key});

  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: colors.primary.withValues(alpha: 0.1),
      borderRadius: BorderRadius.circular(99),
      child: InkWell(
        borderRadius: BorderRadius.circular(99),
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 44),
          padding: const EdgeInsets.only(left: 14, right: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.person_search_outlined, size: 18, color: colors.primary),
              const SizedBox(width: 8),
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
      ),
    );
  }
}

/// A null result means that the list was closed, and a null ID everyone.
Future<({String? id})?> pickEngineer(BuildContext context, Me me, {bool all = false}) =>
    showModalBottomSheet<({String? id})>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _EngineerList(me.engineers, all: all),
    );

class _EngineerList extends StatefulWidget {
  const _EngineerList(this.engineers, {required this.all});

  final List<Json> engineers;
  final bool all;

  @override
  State<_EngineerList> createState() => _EngineerListState();
}

class _EngineerListState extends State<_EngineerList> {
  String _search = '';

  @override
  Widget build(BuildContext context) {
    final found = [
      for (final row in widget.engineers)
        if ('${row.text('display_name')} ${row.text('employee_code')}'.toLowerCase().contains(
          _search,
        ))
          row,
    ];
    final everyone = widget.all && _search.isEmpty;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: TextField(
              decoration: const InputDecoration(
                labelText: 'Search name or employee code',
                prefixIcon: Icon(Icons.search),
              ),
              onChanged: (text) => setState(() => _search = text.trim().toLowerCase()),
            ),
          ),
          Expanded(
            child: ListView(
              children: [
                if (everyone)
                  ListTile(
                    leading: const Icon(Icons.groups_outlined),
                    title: const Text('All engineers'),
                    onTap: () => Navigator.pop(context, (id: null)),
                  ),
                for (final row in found)
                  ListTile(
                    leading: EngineerAvatar(row, radius: 18),
                    title: Text(row.text('display_name')!),
                    subtitle: Text(row.text('employee_code')!),
                    onTap: () => Navigator.pop(context, (id: row.text('engineer_id'))),
                  ),
                if (found.isEmpty)
                  const Padding(
                    padding: EdgeInsets.all(24),
                    child: Text('Nobody found.', textAlign: TextAlign.center),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Loads a list of the server and shows it below [header], page by page if it has several.
///
/// Another [path] or [query] loads it again.
class ServerList extends ConsumerStatefulWidget {
  const ServerList({
    required this.path,
    required this.item,
    this.query = const {},
    this.header = const [],
    this.summary,
    this.empty = 'Nothing found.',
    this.paged = true,
    this.where,
    super.key,
  });

  final String path;
  final Map<String, String?> query;
  final List<Widget> header;

  /// Shown above the rows, from the first answer.
  final Widget Function(Json page)? summary;
  final Widget Function(BuildContext context, Json row) item;
  final String empty;
  final bool paged;

  /// Which of the loaded rows to show.
  final bool Function(Json row)? where;

  @override
  ConsumerState<ServerList> createState() => ServerListState();
}

class ServerListState extends ConsumerState<ServerList> {
  static const _pageSize = 50;

  List<Json> _rows = const [];
  Json? _page;
  bool _loading = false;
  String? _error;
  int _asked = 0;

  String get _question => '${widget.path} ${widget.query}';

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(ServerList oldWidget) {
    super.didUpdateWidget(oldWidget);
    if ('${oldWidget.path} ${oldWidget.query}' == _question) return;
    _rows = const [];
    _page = null;
    _load();
  }

  Future<void> reload() => _load();

  /// Replaces one row by what the server answered to a change.
  void change(Json row, Json news) => setState(
    () => _rows = [
      for (final other in _rows) identical(other, row) ? {...row, ...news} : other,
    ],
  );

  Future<void> _load({bool more = false}) async {
    final request = ++_asked;
    void show(VoidCallback change) {
      if (mounted && request == _asked) setState(change);
    }

    _loading = true;
    _error = null;
    // Not while the widget is being built, which is when a new question arrives.
    if (more) setState(() {});
    try {
      final page = await ref.read(portalProvider).get(widget.path, {
        ...widget.query,
        if (widget.paged) 'limit': '$_pageSize',
        if (more) 'offset': '${_rows.length}',
      });
      show(() {
        _rows = [if (more) ..._rows, ...page.rows('items')];
        _page = page;
      });
    } on TrackerException catch (e) {
      show(() => _error = e.message);
    } finally {
      show(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final rows = [
      for (final row in _rows)
        if (widget.where?.call(row) ?? true) row,
    ];
    final total = _page?.number('total') ?? 0;
    final above = [
      ...widget.header,
      if (_page case final page? when _rows.isNotEmpty) ?widget.summary?.call(page),
    ];
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView.builder(
        padding: const EdgeInsets.all(16),
        physics: const AlwaysScrollableScrollPhysics(),
        itemCount: above.length + rows.length + 1,
        itemBuilder: (context, index) {
          if (index < above.length) return above[index];
          final at = index - above.length;
          if (at < rows.length) return widget.item(context, rows[at]);
          if (_error case final error?) return Problem(error, onRetry: () => setState(_load));
          if (_loading && (_page == null || widget.paged && _rows.length < total)) {
            return const Padding(
              padding: EdgeInsets.all(24),
              child: Center(child: CircularProgressIndicator()),
            );
          }
          if (rows.isEmpty) {
            return Padding(
              padding: const EdgeInsets.all(24),
              child: Text(widget.empty, textAlign: TextAlign.center),
            );
          }
          if (!widget.paged || _rows.length >= total) return const SizedBox();
          return TextButton(
            onPressed: () => _load(more: true),
            child: Text('Show more (${_rows.length} of $total)'),
          );
        },
      ),
    );
  }
}

/// Saves what a list shows as a file, and lets the user send or open it.
class ExportButton extends ConsumerStatefulWidget {
  const ExportButton({required this.report, required this.query, super.key});

  final String report;
  final Map<String, String?> query;

  @override
  ConsumerState<ExportButton> createState() => _ExportButtonState();
}

class _ExportButtonState extends ConsumerState<ExportButton> {
  static const _formats = {'xlsx': 'Excel', 'csv': 'CSV', 'pdf': 'PDF'};
  bool _busy = false;

  Future<void> _export(String format) async {
    setState(() => _busy = true);
    final query = {
      for (final MapEntry(:key, :value) in widget.query.entries)
        if (value != null && value.isNotEmpty) key: value,
    };
    final period = query['month'] ?? [?query['from_date'], ?query['to_date']].join('_');
    final name = [widget.report, if (period.isNotEmpty) period].join('_');
    try {
      await ref.read(portalProvider).export({
        ...query,
        'report': widget.report,
        'format': format,
      }, '$name.$format');
    } on TrackerException catch (e) {
      if (mounted) showMessage(context, e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => _busy
      ? const Padding(
          padding: EdgeInsets.all(14),
          child: SizedBox.square(
            dimension: 20,
            child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
          ),
        )
      : PopupMenuButton<String>(
          tooltip: 'Export',
          icon: const Icon(Icons.ios_share),
          onSelected: _export,
          itemBuilder: (_) => [
            for (final MapEntry(:key, :value) in _formats.entries)
              PopupMenuItem(value: key, child: Text('Export as $value')),
          ],
        );
}

/// A page with fields and a button that saves them. It closes with true once they are saved.
class FormPage extends StatefulWidget {
  const FormPage({required this.title, required this.fields, required this.save, super.key});

  final String title;
  final List<Widget> Function(StateSetter setState) fields;

  /// Throws a [TrackerException] with what the server did not accept.
  final Future<void> Function() save;

  @override
  State<FormPage> createState() => _FormPageState();
}

class _FormPageState extends State<FormPage> {
  final _form = GlobalKey<FormState>();
  bool _busy = false;
  String? _error;

  Future<void> _save() async {
    if (!_form.currentState!.validate()) {
      setState(() => _error = 'Check the fields marked in red.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.save();
      if (mounted) Navigator.pop(context, true);
    } on TrackerException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(widget.title)),
    body: SafeArea(
      child: Form(
        key: _form,
        // Not a lazy list: a field out of sight must be checked as well.
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final field in widget.fields(setState)) ...[field, const SizedBox(height: 16)],
              if (_error case final error?)
                Padding(
                  padding: const EdgeInsets.only(bottom: 16),
                  child: Text(error, style: TextStyle(color: Theme.of(context).colorScheme.error)),
                ),
              FilledButton(
                onPressed: _busy ? null : _save,
                child: Text(_busy ? 'Saving…' : 'Save'),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class FormText extends StatelessWidget {
  const FormText(
    this.controller,
    this.label, {
    this.hint,
    this.required = true,
    this.validator,
    this.number = false,
    this.name = false,
    super.key,
  });

  final TextEditingController controller;
  final String label;
  final String? hint;
  final bool required;
  final String? Function(String text)? validator;
  final bool number;

  /// Starts each word with a capital letter.
  final bool name;

  @override
  Widget build(BuildContext context) => TextFormField(
    controller: controller,
    autocorrect: false,
    enableSuggestions: name,
    textCapitalization: name ? TextCapitalization.words : TextCapitalization.none,
    keyboardType: number ? const TextInputType.numberWithOptions(decimal: true) : null,
    decoration: InputDecoration(labelText: label, helperText: hint, helperMaxLines: 5),
    validator: (value) {
      final text = value?.trim() ?? '';
      if (required && text.isEmpty) return 'Fill in this field.';
      return validator?.call(text);
    },
  );
}

/// One of a few values. The empty text stands for none of them.
class FormChoice extends StatelessWidget {
  const FormChoice({
    required this.label,
    required this.value,
    required this.options,
    required this.onChanged,
    this.hint,
    super.key,
  });

  final String label;
  final String value;
  final Map<String, String> options;
  final void Function(String) onChanged;
  final String? hint;

  @override
  Widget build(BuildContext context) => DropdownButtonFormField<String>(
    initialValue: options.containsKey(value) ? value : null,
    isExpanded: true,
    decoration: InputDecoration(labelText: label, helperText: hint, helperMaxLines: 5),
    items: [
      for (final MapEntry(:key, :value) in options.entries)
        DropdownMenuItem(
          value: key,
          child: Text(value, overflow: TextOverflow.ellipsis),
        ),
    ],
    onChanged: (value) => onChanged(value!),
  );
}
