import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var channel: TrackerChannel?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    UploadLater.register()
    // iOS may have opened the app in the background, with no screen, to continue a trip.
    Tracker.open()
    if Tracker.shared == nil {
      // The phone was restarted and not unlocked yet, so the trip cannot be read.
      NotificationCenter.default.addObserver(
        forName: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil,
        queue: .main
      ) { _ in MainActor.assumeIsolated { Tracker.open() } }
    }
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    channel = TrackerChannel(messenger: engineBridge.applicationRegistrar.messenger())
  }
}
