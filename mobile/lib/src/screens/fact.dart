import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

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
          Expanded(child: Text(value, textAlign: TextAlign.end)),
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
