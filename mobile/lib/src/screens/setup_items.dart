import '../tracking/tracker_platform.dart';
import '../tracking/tracker_status.dart';

class SetupItem {
  const SetupItem(this.title, this.reason, this.target, {this.blocking = false});

  final String title;
  final String reason;
  final SettingsTarget target;

  /// Tracking cannot start until this is fixed.
  final bool blocking;
}

/// What the engineer still has to fix, in the order the phone lets them do it.
List<SetupItem> setupItems(PhoneHealth health, {bool iphone = false}) =>
    iphone ? _iphoneItems(health) : _androidItems(health);

List<SetupItem> _iphoneItems(PhoneHealth health) => [
  if (!health.gpsOn)
    const SetupItem(
      'Turn on Location Services',
      'In Settings, open Privacy & Security, then Location Services.',
      SettingsTarget.gps,
      blocking: true,
    )
  else if (!health.anyLocation)
    const SetupItem(
      'Allow location',
      'Used to record the route you travel while tracking is on.',
      SettingsTarget.location,
      blocking: true,
    )
  else ...[
    if (!health.preciseLocation)
      const SetupItem(
        'Turn on Precise Location',
        'In Settings, open Location and turn on Precise Location.',
        SettingsTarget.location,
        blocking: true,
      ),
    if (!health.backgroundLocation)
      const SetupItem(
        'Always allow location',
        'Choose "Always" so tracking continues when the screen is off.',
        SettingsTarget.backgroundLocation,
        blocking: true,
      ),
  ],
  if (health.backgroundRestricted)
    const SetupItem(
      'Turn on Background App Refresh',
      'Lets iOS continue your trip if it closes the app. Low Power Mode also turns it off.',
      SettingsTarget.app,
    ),
];

List<SetupItem> _androidItems(PhoneHealth health) => [
  if (!health.gpsOn)
    const SetupItem(
      'Turn on GPS',
      'Without it your route cannot be recorded.',
      SettingsTarget.gps,
      blocking: true,
    ),
  if (!health.preciseLocation)
    const SetupItem(
      'Allow precise location',
      'Used to record the route you travel while tracking is on.',
      SettingsTarget.location,
      blocking: true,
    )
  else if (!health.backgroundLocation)
    const SetupItem(
      'Allow location all the time',
      'Choose "Allow all the time" so tracking continues when the screen is off.',
      SettingsTarget.backgroundLocation,
      blocking: true,
    ),
  if (!health.notifications)
    const SetupItem(
      'Allow notifications',
      'Shows you when tracking is on.',
      SettingsTarget.notifications,
    ),
  if (health.batteryOptimised)
    const SetupItem(
      'Turn off battery optimisation for this app',
      'In the app settings, open Battery and choose "Unrestricted". '
          'Otherwise Android may stop tracking to save power.',
      SettingsTarget.battery,
    ),
  if (health.backgroundRestricted)
    const SetupItem(
      'Allow background activity',
      'In the app settings, open Battery and choose "Unrestricted".',
      SettingsTarget.app,
    ),
];

const _aggressiveManufacturers = {
  'xiaomi', 'redmi', 'poco', 'vivo', 'iqoo', 'oppo', 'realme', 'oneplus', 'samsung', //
};

/// These brands have their own setting that Android gives apps no way to read.
bool hasManufacturerSetting(PhoneInfo phone) =>
    _aggressiveManufacturers.contains(phone.manufacturer.toLowerCase());
