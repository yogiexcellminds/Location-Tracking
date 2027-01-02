import Flutter
import UIKit

/// Connects the Flutter UI (lib/src/tracking/tracker_platform.dart) to `Tracker`.
@MainActor
final class TrackerChannel: NSObject {
  private var sink: FlutterEventSink?
  private var statusQueued = false

  init(messenger: FlutterBinaryMessenger) {
    super.init()
    FlutterMethodChannel(name: "fieldtracker/tracker", binaryMessenger: messenger)
      .setMethodCallHandler { [weak self] call, result in
        Task { @MainActor in await self?.handle(call, result) }
      }
    FlutterEventChannel(name: "fieldtracker/status", binaryMessenger: messenger)
      .setStreamHandler(self)
  }

  private func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) async {
    Tracker.open()
    let arguments = call.arguments as? [String: Any] ?? [:]
    func text(_ key: String) -> String { arguments[key] as? String ?? "" }
    let id = UUID(uuidString: text("id"))?.uuidString.lowercased() ?? ""
    do {
      guard let tracker = Tracker.shared else { throw StoreError(message: "not open") }
      var reply: Any?
      switch call.method {
      case "signIn":
        try await tracker.signIn(username: text("username"), password: text("password"))
      case "signOut": try await tracker.signOut()
      case "acceptNotice": try tracker.acceptNotice()
      case "startTracking": try await tracker.startTracking(text("travelMode"))
      case "stopTracking": try await tracker.stopTracking()
      case "chooseInterval": try tracker.chooseInterval(arguments["seconds"] as? Int)
      case "sync": await tracker.uploadNow()
      case "refresh":
        await tracker.checkHealth("app_opened")
        tracker.resumeIfActive()
      case "trips":
        reply = try await tracker.trips(
          offset: arguments["offset"] as? Int ?? 0, from: arguments["from"] as? String,
          to: arguments["to"] as? String)
      case "portal":
        reply = try await tracker.portal(
          text("method"), text("path"), arguments["body"] as? String)
      case "portalPhoto":
        let small = arguments["small"] as? Bool ?? false
        reply = FlutterStandardTypedData(
          bytes: try await tracker.portalPhoto(text("path"), id, small: small))
      case "export": share(try await tracker.export(text("body"), name: text("name")))
      case "sharePicture":
        let png = (arguments["png"] as? FlutterStandardTypedData)?.data ?? Data()
        share(try tracker.fileToShare(png, name: text("name")), once: true)
      case "trip": reply = try await tracker.trip(id)
      case "tripRoute":
        reply = try await tracker.tripRoute(id, version: arguments["version"] as? String)
      case "renameTrip": try tracker.renameTrip(id, text("name"))
      case "addPhoto":
        let rgba = (arguments["rgba"] as? FlutterStandardTypedData)?.data ?? Data()
        let (width, height) = (arguments["width"] as? Int ?? 0, arguments["height"] as? Int ?? 0)
        let jpeg = await Task.detached { Photos.jpeg(rgba: rgba, width: width, height: height) }
          .value
        guard let jpeg else { throw StoreError(message: "cannot save the photo") }
        let trip = UUID(uuidString: text("tripId"))?.uuidString.lowercased()
        try tracker.addPhoto(tripId: trip, jpeg)
      case "deletePhoto": try tracker.deletePhoto(id)
      case "removeProfilePhoto": try tracker.removeProfilePhoto()
      case "retryExtras": tracker.retryExtras()
      case "photo":
        let small = arguments["small"] as? Bool ?? false
        reply = FlutterStandardTypedData(bytes: try await tracker.photo(id, small: small))
      case "logError": tracker.log("ERROR", text("code"), text("message"))
      case "openSettings": openSettings(tracker, text("target"))
      default: return result(FlutterMethodNotImplemented)
      }
      result(reply)
    } catch let failure as TrackerFailure {
      result(FlutterError(code: "tracker", message: failure.message, details: nil))
    } catch {
      Tracker.shared?.log("ERROR", "UNEXPECTED", String(describing: type(of: error)))
      result(
        FlutterError(code: "unexpected", message: "Something went wrong. Try again.", details: nil))
    }
  }

  /// `once` removes the file when the other app has it, or when the user picks none.
  private func share(_ file: URL, once: Bool = false) {
    let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
    guard var top = scene?.keyWindow?.rootViewController else { return }
    while let next = top.presentedViewController { top = next }
    let sheet = UIActivityViewController(activityItems: [file], applicationActivities: nil)
    if once {
      sheet.completionWithItemsHandler = { activity, completed, _, _ in
        // Called without `completed` too when only one app's own page was closed.
        if completed || activity == nil { try? FileManager.default.removeItem(at: file) }
      }
    }
    // An iPad shows it beside something.
    sheet.popoverPresentationController?.sourceView = top.view
    sheet.popoverPresentationController?.sourceRect = CGRect(
      x: top.view.bounds.midX, y: top.view.bounds.midY, width: 1, height: 1)
    top.present(sheet, animated: true)
  }

  private func openSettings(_ tracker: Tracker, _ target: String) {
    if target == "privacyPolicy" {
      let base = Bundle.main.object(forInfoDictionaryKey: "ApiBaseUrl") as? String ?? ""
      if let url = URL(string: base + "/privacy") { UIApplication.shared.open(url) }
      return
    }
    guard let location = tracker.location as? PhoneLocation else { return }
    // iOS shows its "Always" question once and ignores later requests without a word.
    let asked = tracker.store.text("asked_for_always") != nil
    location.openSettings(target, askedForAlways: asked)
    if target == "backgroundLocation" { try? tracker.store.set("asked_for_always", "yes") }
  }

  /// Several changes in quick succession become one update.
  private func sendStatus() {
    guard !statusQueued else { return }
    statusQueued = true
    Task { @MainActor in
      statusQueued = false
      if let status = Tracker.shared?.status() { sink?(status) }
    }
  }
}

extension TrackerChannel: @preconcurrency FlutterStreamHandler {
  func onListen(withArguments _: Any?, eventSink: @escaping FlutterEventSink) -> FlutterError? {
    Tracker.open()
    sink = eventSink
    Tracker.shared?.onChange = { [weak self] in self?.sendStatus() }
    Task {
      // Before the first status, so that the screen does not show settings as right and then wrong.
      await Tracker.shared?.checkHealth("app_opened")
      sendStatus()
    }
    return nil
  }

  func onCancel(withArguments _: Any?) -> FlutterError? {
    sink = nil
    Tracker.shared?.onChange = {}
    return nil
  }
}
