import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../screens/date_filter.dart';
import '../screens/fact.dart';
import '../theme.dart';
import 'portal_api.dart';
import 'widgets.dart';

const _roles = {'ENGINEER': 'Engineer', 'MANAGER': 'Manager', 'ADMIN': 'Administrator'};

/// The accounts of the organisation.
class UsersPage extends ConsumerStatefulWidget {
  const UsersPage({super.key});

  @override
  ConsumerState<UsersPage> createState() => _UsersPageState();
}

class _UsersPageState extends ConsumerState<UsersPage> {
  static const _statuses = {'ACTIVE': 'Active', 'DISABLED': 'Disabled', '': 'Any status'};
  final _list = GlobalKey<ServerListState>();
  String _search = '';
  String _role = '';
  String _status = 'ACTIVE';

  Future<void> _open(Json? user) async {
    final saved = await Navigator.push(
      context,
      MaterialPageRoute<bool>(builder: (_) => UserForm(user: user)),
    );
    if (saved != true || !mounted) return;
    showMessage(context, 'Saved.');
    ref.invalidate(meProvider);
    await _list.currentState?.reload();
  }

  String _where(Json user, Map<String, String> regions) => switch (user.text('role')) {
    'ADMIN' => 'Everything',
    'MANAGER' =>
      (user['region_ids']! as List<Object?>).map((id) => regions[id]).nonNulls.join(', '),
    _ => regions[user.text('region_id')] ?? 'No region',
  };

  @override
  Widget build(BuildContext context) {
    final regions = ref.watch(meProvider).value?.regions ?? const {};
    final tones = Tones.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Users')),
      floatingActionButton: FloatingActionButton.extended(
        icon: const Icon(Icons.person_add_alt),
        label: const Text('Add user'),
        onPressed: () => _open(null),
      ),
      body: SafeArea(
        child: ServerList(
          key: _list,
          path: '/admin/users',
          paged: false,
          empty: 'No users found.',
          where: (row) =>
              (_role.isEmpty || row.text('role') == _role) &&
              (_status.isEmpty || row.text('status') == _status) &&
              '${row.text('display_name')} ${row.text('username')} ${row.text('employee_code')}'
                  .toLowerCase()
                  .contains(_search),
          header: [
            TextField(
              decoration: const InputDecoration(
                labelText: 'Search name, username or employee code',
                prefixIcon: Icon(Icons.search),
              ),
              onChanged: (text) => setState(() => _search = text.trim().toLowerCase()),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilterMenu<String>(
                    tooltip: 'Choose a role',
                    label: _roles[_role] ?? 'All roles',
                    selected: _role,
                    options: const {'': 'All roles', ..._roles},
                    onSelected: (role) => setState(() => _role = role),
                  ),
                  FilterMenu<String>(
                    tooltip: 'Choose a status',
                    label: _statuses[_status]!,
                    selected: _status,
                    options: _statuses,
                    onSelected: (status) => setState(() => _status = status),
                  ),
                ],
              ),
            ),
          ],
          item: (context, row) {
            final active = row.text('status') == 'ACTIVE';
            return RowCard(
              title: row.text('display_name')!,
              subtitle: [row.text('username')!, ?row.text('employee_code')].join(' • '),
              trailing: Pill(active ? 'Active' : 'Disabled', tone: active ? tones.good : tones.off),
              onTap: () => _open(row),
              children: [
                Fact('Role', _roles[row.text('role')] ?? '–'),
                Fact('Region', _where(row, regions)),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// Adds an account, or changes one. Its role and username stay as they are.
class UserForm extends ConsumerStatefulWidget {
  const UserForm({required this.user, super.key});

  final Json? user;

  @override
  ConsumerState<UserForm> createState() => _UserFormState();
}

class _UserFormState extends ConsumerState<UserForm> {
  late final _user = widget.user;
  late final _name = TextEditingController(text: _user?.text('display_name'));
  final _username = TextEditingController();
  late final _code = TextEditingController(text: _user?.text('employee_code'));
  final _password = TextEditingController();
  late String _role = _user?.text('role') ?? 'ENGINEER';
  late String _type = _user?.text('engineer_type') ?? 'SERVICE';
  late String _region = _user?.text('region_id') ?? '';
  late final _managed = {...?(_user?['region_ids'] as List<Object?>?)?.cast<String>()};
  late String _status = _user?.text('status') ?? 'ACTIVE';

  @override
  void dispose() {
    for (final field in [_name, _username, _code, _password]) {
      field.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    final password = _password.text;
    final body = <String, Object?>{
      'display_name': _name.text.trim(),
      if (password.isNotEmpty) 'password': password,
      if (_role == 'ENGINEER') ...{
        'employee_code': _code.text.trim(),
        'engineer_type': _type,
        'region_id': _region.isEmpty ? null : _region,
      },
      if (_role == 'MANAGER') 'region_ids': _managed.toList(),
      if (_user == null) ...{'username': _username.text.trim(), 'role': _role},
      if (_user != null && !_own) 'status': _status,
    };
    final portal = ref.read(portalProvider);
    await (_user == null
        ? portal.send('POST', '/admin/users', body)
        : portal.send('PATCH', '/admin/users/${_user.text('user_id')}', body));
  }

  /// Nobody can lock themselves out.
  bool get _own => ref.read(meProvider).value?.username == _user?.text('username');

  @override
  Widget build(BuildContext context) {
    final regions = ref.watch(meProvider).value?.regions ?? const <String, String>{};
    final theme = Theme.of(context);
    return FormPage(
      title: _user?.text('display_name') ?? 'Add user',
      save: _save,
      fields: (setState) => [
        if (_user == null) ...[
          FormChoice(
            label: 'Role',
            value: _role,
            options: _roles,
            hint: 'Cannot be changed later.',
            onChanged: (role) => setState(() => _role = role),
          ),
          FormText(_username, 'Username', hint: 'Cannot be changed later.'),
        ] else
          Text(
            '${_roles[_role] ?? 'No role'}, username ${_user.text('username')}. '
            'The role and username cannot be changed.',
          ),
        FormText(_name, 'Full name', name: true),
        if (_role == 'ENGINEER') ...[
          FormText(_code, 'Employee code'),
          FormChoice(
            label: 'Type',
            value: _type,
            options: const {'SERVICE': 'Service', 'SALES': 'Sales'},
            onChanged: (type) => setState(() => _type = type),
          ),
          FormChoice(
            label: 'Region',
            value: _region,
            options: {'': 'No region', ...regions},
            hint: 'Without a region, only administrators see this engineer.',
            onChanged: (region) => setState(() => _region = region),
          ),
        ],
        if (_role == 'MANAGER')
          Card(
            margin: EdgeInsets.zero,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Text('Regions this manager sees', style: theme.textTheme.titleMedium),
                  ),
                  for (final MapEntry(:key, :value) in regions.entries)
                    CheckboxListTile(
                      title: Text(value),
                      value: _managed.contains(key),
                      onChanged: (on) =>
                          setState(() => on! ? _managed.add(key) : _managed.remove(key)),
                    ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Text(
                      regions.isEmpty
                          ? 'Add a region first, on the Regions page.'
                          : 'Regions below a chosen region are included.',
                    ),
                  ),
                ],
              ),
            ),
          ),
        TextFormField(
          controller: _password,
          obscureText: true,
          autocorrect: false,
          enableSuggestions: false,
          decoration: InputDecoration(
            labelText: _user == null ? 'Password' : 'New password',
            helperMaxLines: 5,
            helperText: _user == null
                ? 'At least 10 characters.'
                : 'Leave empty to keep the current one. A new password signs the user out; a phone '
                      'keeps its records and uploads them after the next sign-in.',
          ),
          validator: (text) => (_user != null && text!.isEmpty) || text!.length >= 10
              ? null
              : 'Use at least 10 characters.',
        ),
        if (_user != null && !_own)
          FormChoice(
            label: 'Status',
            value: _status,
            options: const {'ACTIVE': 'Active', 'DISABLED': 'Disabled'},
            hint: 'A disabled user is signed out and cannot sign in. Their history is kept.',
            onChanged: (status) => setState(() => _status = status),
          ),
      ],
    );
  }
}
