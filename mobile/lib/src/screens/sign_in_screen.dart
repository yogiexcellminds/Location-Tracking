import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../theme.dart';
import '../tracking/tracker_platform.dart';
import 'pins.dart';

class SignInScreen extends ConsumerStatefulWidget {
  const SignInScreen({super.key});

  @override
  ConsumerState<SignInScreen> createState() => _SignInScreenState();
}

class _SignInScreenState extends ConsumerState<SignInScreen> {
  final _form = GlobalKey<FormState>();
  final _username = TextEditingController();
  final _password = TextEditingController();
  bool _busy = false;
  bool _passwordVisible = false;
  String? _error;

  @override
  void dispose() {
    _username.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy || !_form.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(trackerPlatformProvider).signIn(_username.text, _password.text);
    } on TrackerException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openPrivacyPolicy() async {
    try {
      await ref.read(trackerPlatformProvider).openSettings(SettingsTarget.privacyPolicy);
    } on TrackerException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _forgotten() => showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Forgot your password?'),
      scrollable: true,
      content: const Text(
        'Ask your $appName administrator for a new one.\n\n'
        'Passwords are not sent by email, and nobody can look up your old one.',
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close'))],
    ),
  );

  @override
  Widget build(BuildContext context) => AnnotatedRegion(
    value: SystemUiOverlayStyle.light,
    child: Scaffold(
      backgroundColor: Brand.charcoal,
      body: CustomScrollView(
        physics: const ClampingScrollPhysics(),
        slivers: [
          const SliverToBoxAdapter(child: _Hero()),
          SliverFillRemaining(hasScrollBody: false, child: _sheet(context)),
        ],
      ),
    ),
  );

  Widget _sheet(BuildContext context) {
    final theme = Theme.of(context);
    String? required(String? value) => value == null || value.trim().isEmpty ? 'Required' : null;
    const label = TextStyle(fontWeight: FontWeight.w600);
    InputDecoration field(String hint, IconData icon, {Widget? eye}) {
      final line = OutlineInputBorder(
        borderRadius: BorderRadius.circular(99),
        borderSide: BorderSide(color: theme.colorScheme.outlineVariant, width: 1.5),
      );
      return InputDecoration(
        hintText: hint,
        hintStyle: TextStyle(color: theme.colorScheme.onSurfaceVariant),
        prefixIcon: Padding(
          padding: const EdgeInsets.only(left: 16, right: 10),
          child: Icon(icon, color: theme.colorScheme.onSurfaceVariant),
        ),
        suffixIcon: eye,
        border: line,
        enabledBorder: line,
      );
    }

    return Container(
      alignment: Alignment.topCenter,
      color: theme.cardTheme.color,
      child: SafeArea(
        top: false,
        child: Container(
          constraints: const BoxConstraints(maxWidth: 440),
          padding: const EdgeInsets.fromLTRB(24, 4, 24, 24),
          child: Form(
            key: _form,
            child: AutofillGroup(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('Sign In', style: theme.textTheme.headlineSmall),
                  const SizedBox(height: 4),
                  Text(
                    'Welcome back! Enter your details to access your field route.',
                    style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
                  ),
                  const SizedBox(height: 20),
                  const ExcludeSemantics(child: Text('Username', style: label)),
                  const SizedBox(height: 6),
                  TextFormField(
                    controller: _username,
                    validator: required,
                    autofillHints: const [AutofillHints.username],
                    autocorrect: false,
                    textInputAction: TextInputAction.next,
                    decoration: field('Enter your username', Icons.person_outline),
                  ),
                  const SizedBox(height: 16),
                  const ExcludeSemantics(child: Text('Password', style: label)),
                  const SizedBox(height: 6),
                  TextFormField(
                    controller: _password,
                    validator: required,
                    obscureText: !_passwordVisible,
                    // Otherwise the keyboard may change or remember a visible password.
                    autocorrect: false,
                    enableSuggestions: false,
                    autofillHints: const [AutofillHints.password],
                    onFieldSubmitted: (_) => _submit(),
                    decoration: field(
                      'Enter your password',
                      Icons.key_outlined,
                      eye: IconButton(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        tooltip: _passwordVisible ? 'Hide password' : 'Show password',
                        icon: Icon(
                          _passwordVisible
                              ? Icons.visibility_off_outlined
                              : Icons.visibility_outlined,
                        ),
                        onPressed: () => setState(() => _passwordVisible = !_passwordVisible),
                      ),
                    ),
                  ),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(onPressed: _forgotten, child: const Text('Forgot password?')),
                  ),
                  if (_error case final error?) ...[
                    Text(error, style: TextStyle(color: theme.colorScheme.error)),
                    const SizedBox(height: 12),
                  ],
                  FilledButton(
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(64, 52),
                      shape: const StadiumBorder(),
                    ),
                    onPressed: _busy ? null : _submit,
                    child: Text(_busy ? 'Signing in…' : 'Sign in'),
                  ),
                  const SizedBox(height: 20),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(Icons.lock, size: 16, color: theme.colorScheme.outline),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          'Location is recorded only while tracking is on',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ],
                  ),
                  TextButton(onPressed: _openPrivacyPolicy, child: const Text('Privacy policy')),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The name of the app on a city map, which is drawn and shows no real place.
class _Hero extends StatelessWidget {
  const _Hero();

  @override
  Widget build(BuildContext context) => Stack(
    clipBehavior: Clip.none,
    children: [
      Container(
        alignment: Alignment.center,
        constraints: BoxConstraints(minHeight: MediaQuery.sizeOf(context).height * 0.4),
        decoration: const BoxDecoration(
          image: DecorationImage(image: AssetImage('assets/images/city.webp'), fit: BoxFit.cover),
        ),
        child: const SafeArea(
          bottom: false,
          child: Padding(
            // The form covers the lower edge.
            padding: EdgeInsets.fromLTRB(20, 20, 20, 20 + _overlap),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                GlowingPin(),
                SizedBox(height: 8),
                Text(
                  appName,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 36,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.5,
                  ),
                ),
                SizedBox(height: 2),
                Text(
                  'Sales Field Tracking',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Brand.amber, fontSize: 16),
                ),
              ],
            ),
          ),
        ),
      ),
      // The top of the form, with the map beside its round corners. A pixel more leaves no gap.
      Positioned(
        left: 0,
        right: 0,
        bottom: -1,
        height: _overlap + 1,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: Theme.of(context).cardTheme.color,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(_overlap)),
          ),
        ),
      ),
    ],
  );
}

const _overlap = 28.0;
