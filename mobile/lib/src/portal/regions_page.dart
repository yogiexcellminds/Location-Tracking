import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'portal_api.dart';
import 'widgets.dart';

/// Regions decide which engineers a manager sees.
class RegionsPage extends ConsumerStatefulWidget {
  const RegionsPage({super.key});

  @override
  ConsumerState<RegionsPage> createState() => _RegionsPageState();
}

class _RegionsPageState extends ConsumerState<RegionsPage> {
  final _list = GlobalKey<ServerListState>();

  Future<void> _open(Json? region) async {
    final saved = await Navigator.push(
      context,
      MaterialPageRoute<bool>(builder: (_) => RegionForm(region: region)),
    );
    if (saved != true || !mounted) return;
    showMessage(context, 'Saved.');
    ref.invalidate(meProvider);
    await _list.currentState?.reload();
  }

  @override
  Widget build(BuildContext context) {
    final names = ref.watch(meProvider).value?.regions ?? const <String, String>{};
    return Scaffold(
      appBar: AppBar(title: const Text('Regions')),
      floatingActionButton: FloatingActionButton.extended(
        icon: const Icon(Icons.add),
        label: const Text('Add region'),
        onPressed: () => _open(null),
      ),
      body: SafeArea(
        child: ServerList(
          key: _list,
          path: '/admin/regions',
          paged: false,
          empty: 'No regions yet. Managers see engineers by region, so add one first.',
          item: (context, row) => RowCard(
            title: row.text('region_name')!,
            subtitle: [
              row.text('region_code')!,
              if (names[row.text('parent_region_id')] case final above?) 'part of $above',
            ].join(' • '),
            trailing: const Icon(Icons.edit_outlined),
            onTap: () => _open(row),
          ),
        ),
      ),
    );
  }
}

class RegionForm extends ConsumerStatefulWidget {
  const RegionForm({required this.region, super.key});

  final Json? region;

  @override
  ConsumerState<RegionForm> createState() => _RegionFormState();
}

class _RegionFormState extends ConsumerState<RegionForm> {
  late final _name = TextEditingController(text: widget.region?.text('region_name'));
  late final _code = TextEditingController(text: widget.region?.text('region_code'));
  late String _above = widget.region?.text('parent_region_id') ?? '';

  @override
  void dispose() {
    _name.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final id = widget.region?.text('region_id');
    await ref.read(portalProvider).send(
      id == null ? 'POST' : 'PUT',
      ['/admin/regions', ?id].join('/'),
      {
        'region_name': _name.text.trim(),
        'region_code': _code.text.trim(),
        'parent_region_id': _above.isEmpty ? null : _above,
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final regions = ref.watch(meProvider).value?.regions ?? const <String, String>{};
    return FormPage(
      title: widget.region?.text('region_name') ?? 'Add region',
      save: _save,
      fields: (setState) => [
        FormText(_name, 'Name', name: true),
        FormText(_code, 'Code'),
        FormChoice(
          label: 'Part of',
          value: _above,
          hint: 'Managers of the region above also see the engineers of this one.',
          options: {
            '': 'No other region',
            for (final MapEntry(:key, :value) in regions.entries)
              if (key != widget.region?.text('region_id')) key: value,
          },
          onChanged: (above) => setState(() => _above = above),
        ),
      ],
    );
  }
}
