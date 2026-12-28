import Foundation

/// The phone settings that can stop or degrade tracking. The names are those of Health.kt, which
/// also covers settings that an iPhone does not have; `map` gives those their harmless value.
struct Health: Codable, Equatable {
  /// Location Services, for the whole phone.
  var gpsOn = true
  var preciseLocation = true
  var anyLocation = true
  var backgroundLocation = true
  /// Background App Refresh is off, so iOS does not start the app again after closing it.
  var backgroundRestricted = false

  var hasPermissions: Bool { preciseLocation && backgroundLocation }

  var map: [String: Bool] {
    [
      "gpsOn": gpsOn, "batterySavingLocation": false, "preciseLocation": preciseLocation,
      "anyLocation": anyLocation, "backgroundLocation": backgroundLocation,
      "notifications": true, "batteryOptimised": false,
      "backgroundRestricted": backgroundRestricted,
    ]
  }

  /// Event types for what changed between `before` and this. Names match the backend's alerts.
  func changes(since before: Health) -> [String] {
    var events: [String] = []
    func change(_ was: Bool, _ now: Bool, _ turnedOn: String, _ turnedOff: String) {
      if was != now { events.append(now ? turnedOn : turnedOff) }
    }
    change(before.gpsOn, gpsOn, "GPS_ENABLED", "GPS_DISABLED")
    if before.anyLocation && !anyLocation {
      // Losing everything also loses "precise" and "always"; report it once.
      events.append("LOCATION_PERMISSION_REVOKED")
    } else {
      change(
        before.backgroundLocation, backgroundLocation,
        "LOCATION_PERMISSION_ALL_THE_TIME", "LOCATION_PERMISSION_DOWNGRADED")
      change(
        before.preciseLocation, preciseLocation,
        "PRECISE_LOCATION_ENABLED", "PRECISE_LOCATION_DISABLED")
    }
    change(
      before.backgroundRestricted, backgroundRestricted,
      "BACKGROUND_RESTRICTED", "BACKGROUND_UNRESTRICTED")
    return events
  }
}
