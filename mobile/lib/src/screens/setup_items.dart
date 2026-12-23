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

/// What the engineer still has to fix, in the order Android lets them do it.
List<SetupItem> setupItems(PhoneHealth health) => [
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
