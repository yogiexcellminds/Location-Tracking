import CoreLocation
import UIKit

@MainActor
protocol LocationSource: AnyObject {
  var running: Bool { get }
  var onLocation: (CLLocation) -> Void { get set }
  /// A permission or Location Services may have changed.
  var onSettingsChanged: () -> Void { get set }
  func start()
  func stop()
  func health() async -> Health
}

/// iOS keeps the app running, also with the screen locked, for as long as it receives locations.
@MainActor
final class PhoneLocation: NSObject, LocationSource {
  private let manager = CLLocationManager()
  private(set) var running = false
  var onLocation: (CLLocation) -> Void = { _ in }
  var onSettingsChanged: () -> Void = {}
  private var lastPermissions = Health()

  override init() {
    super.init()
    manager.delegate = self
    manager.desiredAccuracy = kCLLocationAccuracyBest
    manager.distanceFilter = kCLDistanceFilterNone
    // iOS would otherwise stop at a long visit and not start again by itself.
    manager.pausesLocationUpdatesAutomatically = false
    manager.activityType = .otherNavigation
  }

  func start() {
    manager.allowsBackgroundLocationUpdates = true
    manager.showsBackgroundLocationIndicator = true
    manager.startUpdatingLocation()
    // If iOS closes the app, this opens it again in the background after about 500 m.
    manager.startMonitoringSignificantLocationChanges()
    running = true
  }

  func stop() {
    manager.stopUpdatingLocation()
    manager.stopMonitoringSignificantLocationChanges()
    manager.allowsBackgroundLocationUpdates = false
    running = false
  }

  func health() async -> Health {
    // Apple advises against asking this on the main thread.
    let gpsOn = await Task.detached { CLLocationManager.locationServicesEnabled() }.value
    var health = lastPermissions
    // With Location Services off, every permission reads as denied. Keep what was last known, so
    // that one switch is not reported as a removed permission.
    if gpsOn {
      let status = manager.authorizationStatus
      health.anyLocation = status == .authorizedAlways || status == .authorizedWhenInUse
      health.backgroundLocation = status == .authorizedAlways
      health.preciseLocation =
        health.anyLocation && manager.accuracyAuthorization == .fullAccuracy
    }
    health.gpsOn = gpsOn
    health.backgroundRestricted = UIApplication.shared.backgroundRefreshStatus != .available
    lastPermissions = health
    return health
  }

  /// Shows iOS's own question where it still can, and this app's page in Settings otherwise.
  func openSettings(_ target: String, askedForAlways: Bool) {
    switch (target, manager.authorizationStatus) {
    case (_, .notDetermined): manager.requestWhenInUseAuthorization()
    case ("backgroundLocation", .authorizedWhenInUse) where !askedForAlways:
      manager.requestAlwaysAuthorization()
    default:
      if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
    }
  }
}

extension PhoneLocation: @preconcurrency CLLocationManagerDelegate {
  func locationManager(_: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
    locations.forEach { onLocation($0) }
  }

  func locationManagerDidChangeAuthorization(_: CLLocationManager) {
    // Locations do not resume by themselves after a permission was removed and given back.
    if running { start() }
    onSettingsChanged()
  }

  func locationManager(_: CLLocationManager, didFailWithError _: Error) { onSettingsChanged() }
}
