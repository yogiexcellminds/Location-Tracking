import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../theme.dart';

String timeText(DateTime? time) {
  if (time == null) return 'Not yet';
  final now = DateTime.now();
  final today = DateUtils.isSameDay(time, now);
  return (today ? DateFormat.jm() : DateFormat.MMMd().add_jm()).format(time);
}

String intervalText(int seconds) => switch (seconds) {
  60 => 'Every minute',
  < 60 => 'Every $seconds seconds',
  _ => 'Every ${seconds ~/ 60} minutes',
};

/// One line of a card: what it is on the left, its value on the right.
class Fact extends StatelessWidget {
  const Fact(this.label, this.value, {super.key});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Text(label, style: TextStyle(color: theme.colorScheme.onSurfaceVariant)),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              value,
              textAlign: TextAlign.end,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }
}

/// Something could not be loaded, and can be tried again.
class Problem extends StatelessWidget {
  const Problem(this.text, {required this.onRetry, super.key});

  final String text;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(24),
    child: Column(
      children: [
        Text(text, textAlign: TextAlign.center),
        const SizedBox(height: 8),
        OutlinedButton(onPressed: onRetry, child: const Text('Try again')),
      ],
    ),
  );
}

/// Lines of a card with thin lines between them.
class FactList extends StatelessWidget {
  const FactList(this.facts, {super.key});

  final List<Widget> facts;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      for (final (index, fact) in facts.indexed) ...[
        if (index > 0) const Divider(),
        Padding(padding: const EdgeInsets.symmetric(vertical: 6), child: fact),
      ],
    ],
  );
}

/// A few words on a soft colour.
class Pill extends StatelessWidget {
  const Pill(this.text, {this.icon, this.tone, super.key});

  final String text;
  final Widget? icon;

  /// Grey without one.
  final Tone? tone;

  @override
  Widget build(BuildContext context) {
    final tone = this.tone ?? Tones.of(context).off;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(color: tone.soft, borderRadius: BorderRadius.circular(99)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon case final icon?) ...[
            IconTheme(
              data: IconThemeData(size: 16, color: tone.strong),
              child: icon,
            ),
            const SizedBox(width: 5),
          ],
          Flexible(
            child: Text(
              text,
              style: TextStyle(color: tone.strong, fontSize: 13, fontWeight: FontWeight.w500),
            ),
          ),
        ],
      ),
    );
  }
}

/// An icon on a round, soft colour.
class RoundIcon extends StatelessWidget {
  const RoundIcon(this.icon, {required this.tone, this.size = 44, super.key});

  final Widget icon;
  final Tone tone;
  final double size;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(color: tone.soft, shape: BoxShape.circle),
    alignment: Alignment.center,
    child: IconTheme(
      data: IconThemeData(size: size / 2, color: tone.strong),
      child: icon,
    ),
  );
}

/// Something the engineer should know about the whole screen.
class Notice extends StatelessWidget {
  const Notice(this.icon, this.text, {required this.tone, super.key});

  final IconData icon;
  final String text;
  final Tone tone;

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.only(bottom: 12),
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(color: tone.soft, borderRadius: BorderRadius.circular(16)),
    child: Row(
      children: [
        Icon(icon, color: tone.strong),
        const SizedBox(width: 12),
        Expanded(
          child: Text(text, style: TextStyle(color: tone.strong)),
        ),
      ],
    ),
  );
}
