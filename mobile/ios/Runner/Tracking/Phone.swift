import UIKit

@MainActor
enum Phone {
  static let manufacturer = "Apple"

  /// For example "iPhone17,3"; iOS does not tell apps the name it is sold under.
  static let model: String = {
    var info = utsname()
    uname(&info)
    let name = withUnsafeBytes(of: &info.machine) { bytes in
      String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
    }
    return name.isEmpty ? UIDevice.current.model : name
  }()

  static let version = UIDevice.current.systemVersion
  /// Tells the portal, whose phones are otherwise Android, what the number means.
  static let system = "iOS \(version)"
  static let appVersion =
    Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "Unknown"

  static var batteryPercent: Int? {
    UIDevice.current.isBatteryMonitoringEnabled = true
    let level = UIDevice.current.batteryLevel
    return level < 0 ? nil : Int((level * 100).rounded())
  }

  static var isCharging: Bool {
    UIDevice.current.isBatteryMonitoringEnabled = true
    return [.charging, .full].contains(UIDevice.current.batteryState)
  }

  /// When the phone started, by the phone's own clock.
  static var startedAt: Date {
    // This clock starts with the phone and, on iOS, keeps counting while it sleeps.
    let seconds = Double(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1_000_000_000
    return Date(timeIntervalSinceNow: -seconds)
  }
}
