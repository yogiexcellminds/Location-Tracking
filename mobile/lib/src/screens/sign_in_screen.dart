import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../theme.dart';
import '../tracking/tracker_platform.dart';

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
      backgroundColor: Brand.navy,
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
    return Container(
      alignment: Alignment.topCenter,
      decoration: BoxDecoration(
        color: theme.cardTheme.color,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
      ),
      child: SafeArea(
        top: false,
        child: Container(
          constraints: const BoxConstraints(maxWidth: 440),
          padding: const EdgeInsets.fromLTRB(24, 32, 24, 24),
          child: Form(
            key: _form,
            child: AutofillGroup(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextFormField(
                    controller: _username,
                    validator: required,
                    autofillHints: const [AutofillHints.username],
                    autocorrect: false,
                    textInputAction: TextInputAction.next,
                    decoration: const InputDecoration(
                      labelText: 'Username',
                      prefixIcon: Icon(Icons.person_outline),
                    ),
                  ),
                  const SizedBox(height: 16),
                  TextFormField(
                    controller: _password,
                    validator: required,
                    obscureText: !_passwordVisible,
                    // Otherwise the keyboard may change or remember a visible password.
                    autocorrect: false,
                    enableSuggestions: false,
                    autofillHints: const [AutofillHints.password],
                    onFieldSubmitted: (_) => _submit(),
                    decoration: InputDecoration(
                      labelText: 'Password',
                      prefixIcon: const Icon(Icons.lock_outline),
                      suffixIcon: IconButton(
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
                    onPressed: _busy ? null : _submit,
                    child: Text(_busy ? 'Signing in…' : 'Sign in'),
                  ),
                  const SizedBox(height: 20),
                  Text(
                    'Your location is recorded only between Start tracking and Stop tracking.',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The name of the app on a drawn city map.
class _Hero extends StatelessWidget {
  const _Hero();

  @override
  Widget build(BuildContext context) => CustomPaint(
    painter: const _CityPainter(),
    child: Container(
      alignment: Alignment.center,
      constraints: BoxConstraints(minHeight: MediaQuery.sizeOf(context).height * 0.38),
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                decoration: const BoxDecoration(
                  shape: BoxShape.circle,
                  boxShadow: [BoxShadow(color: Color(0x6622D3EE), blurRadius: 36)],
                ),
                child: const Icon(Icons.location_on, size: 64, color: Brand.cyan),
              ),
              const SizedBox(height: 8),
              const Text(
                appName,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 32,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.5,
                ),
              ),
              const SizedBox(height: 4),
              const Text(
                'Sales Field Tracking',
                textAlign: TextAlign.center,
                style: TextStyle(color: Color(0xFFB6C4DA), fontSize: 15),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// Streets, a few main roads and one route, faint enough to read the name on them.
class _CityPainter extends CustomPainter {
  const _CityPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final area = Offset.zero & size;
    canvas
      ..save()
      ..clipRect(area)
      ..drawRect(area, Paint()..color = Brand.navySoft)
      ..save()
      ..translate(size.width / 2, size.height / 2)
      ..rotate(-0.35);
    final street = Paint()
      ..color = const Color(0xFF1D3458)
      ..strokeWidth = 1.5;
    final road = Paint()
      ..color = const Color(0xFF2B456B)
      ..strokeWidth = 5;
    final reach = size.longestSide;
    for (var i = -30; i <= 30; i++) {
      final x = i * 34.0;
      final y = i * 26.0;
      canvas
        ..drawLine(Offset(x, -reach), Offset(x, reach), i % 5 == 2 ? road : street)
        ..drawLine(Offset(-reach, y), Offset(reach, y), i % 6 == 3 ? road : street);
    }
    canvas.restore();

    Offset at(double x, double y) => Offset(size.width * x, size.height * y);
    final stops = [at(0.06, 0.86), at(0.2, 0.62), at(0.14, 0.36), at(0.34, 0.2)];
    final others = [at(0.7, 0.22), at(0.88, 0.4), at(0.8, 0.66), at(0.95, 0.84)];
    final line = Paint()
      ..color = Brand.cyan.withValues(alpha: 0.55)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5
      ..strokeJoin = StrokeJoin.round;
    for (final route in [stops, others]) {
      canvas.drawPath(Path()..addPolygon(route, false), line);
      for (final stop in route) {
        canvas
          ..drawCircle(stop, 5, Paint()..color = Brand.navy)
          ..drawCircle(stop, 3, Paint()..color = Brand.cyan);
      }
    }
    // Darker in the middle, behind the name, and at the edge of the form.
    canvas
      ..drawRect(
        area,
        Paint()
          ..shader = const RadialGradient(
            colors: [Color(0xE60A162E), Color(0x330A162E)],
            radius: 0.8,
          ).createShader(area),
      )
      ..drawRect(
        area,
        Paint()
          ..shader = const LinearGradient(
            begin: Alignment(0, 0.4),
            end: Alignment.bottomCenter,
            colors: [Color(0x000A162E), Brand.navy],
          ).createShader(area),
      )
      ..restore();
  }

  @override
  bool shouldRepaint(_CityPainter oldDelegate) => false;
}
