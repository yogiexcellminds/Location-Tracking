import 'package:material_ui/material_ui.dart';

import '../theme.dart';

/// What the engineer agrees to before any location permission is asked and before the first trip.
///
/// Google Play checks this text: it has to say "location", that it is collected with the app
/// closed, and what for. See "Google Play's rules" in mobile/README.md.
class LocationNotice extends StatelessWidget {
  const LocationNotice({
    required this.onPrivacyPolicy,
    required this.iphone,
    this.asking = true,
    super.key,
  });

  final VoidCallback onPrivacyPolicy;
  final bool iphone;

  /// False when it is only being read again.
  final bool asking;

  @override
  Widget build(BuildContext context) => AlertDialog(
    icon: const Icon(Icons.my_location),
    title: const Text('Your location at work'),
    scrollable: true,
    content: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          '$appName collects location data to record your work route, measure the distance '
          'you travel and tell your organisation when tracking is interrupted, even when the app '
          'is closed or not in use.',
        ),
        const SizedBox(height: 12),
        Text(
          'This happens only between Start tracking and Stop tracking. '
          '${iphone ? 'The iPhone shows its location sign while you use other apps.' : 'A notification is shown the whole time.'}',
        ),
        const SizedBox(height: 12),
        const Text(
          'Your trips and the photos you add are sent to your organisation. Its administrators and '
          'the managers of your region can see them, and where you are while tracking is on.',
        ),
        const SizedBox(height: 8),
        TextButton(
          style: TextButton.styleFrom(padding: EdgeInsets.zero),
          onPressed: onPrivacyPolicy,
          child: const Text('Privacy policy'),
        ),
      ],
    ),
    actions: asking
        ? [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Not now'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('I agree'),
            ),
          ]
        : [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close'))],
  );
}
