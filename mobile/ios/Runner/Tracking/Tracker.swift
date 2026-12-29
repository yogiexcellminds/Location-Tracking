import BackgroundTasks
import CoreLocation
import Network
import UIKit

/// Shown to the engineer as it is.
struct TrackerFailure: Error, Equatable {
  let message: String
}

struct ActiveSession: Codable, Equatable {
  let id: String
  let startedAt: Date
  let intervalSeconds: Int
  /// Nil for a trip that an older version of the app started.
  var travelMode: String?
}

/// The one place that owns sign-in, tracking sessions and the outbox. It works without the Flutter
/// UI, because iOS may open the app in the background. Follows Tracker.kt and TrackingService.kt.
@MainActor
final class Tracker {
  /// Nil until the phone has been unlocked for the first time after a restart.
  private(set) static var shared: Tracker?

  static func open() {
    guard shared == nil else { return }
    let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("Tracking")
    guard let store = try? Store(folder: folder) else { return }
    let api = ApiClient(
      baseUrl: Bundle.main.object(forInfoDictionaryKey: "ApiBaseUrl") as? String ?? "",
      accounts: Keychain())
    let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
    let tracker = Tracker(
      store: store, api: api, location: PhoneLocation(),
      routes: RouteCache(folder: caches.appendingPathComponent("routes")))
    shared = tracker
    tracker.watchPhone()
    tracker.reconcile(phoneStartedAt: Phone.startedAt)
    tracker.resumeIfActive()
  }

  static let travelModes = ["WALKING", "RUNNING", "DRIVING"]
  private static let heartbeatSeconds: TimeInterval = 299
  private static let maintenanceSeconds = 60.0
  private static let interruptionSeconds = 180.0

  let store: Store
  let api: ApiClient
  let location: LocationSource
  private let routes: RouteCache
  private lazy var engine = SyncEngine(store: store, api: api) { [weak self] message in
    self?.log("WARNING", "SYNC_FAILED", message)
  }

  /// Called whenever something the UI shows may have changed.
  var onChange: () -> Void = {}

  private(set) var session: ActiveSession?
  private var online = true
  private var signInRequired = false
  private var storageFailed = false
  private var mockReportedFor: String?
  private var health = Health()
  private var timer: Timer?
  private var nextMaintenance = Date.distantPast
  private var nextUpload = Date.distantPast
  private var nextHeartbeat = Date.distantPast
  private var failures = 0
  private var uploading = false
  private let network = NWPathMonitor()

  init(store: Store, api: ApiClient, location: LocationSource, routes: RouteCache) {
    self.routes = routes
    self.store = store
    self.api = api
    self.location = location
    session = store.value("session")
    location.onLocation = { [weak self] in self?.received($0) }
    location.onSettingsChanged = { [weak self] in Task { await self?.settingsChanged() } }
  }

  private func watchPhone() {
    network.pathUpdateHandler = { path in
      let online = path.status == .satisfied
      Task { @MainActor [weak self] in self?.networkChanged(online) }
    }
    network.start(queue: .main)
    NotificationCenter.default.addObserver(
      forName: UIApplication.willTerminateNotification, object: nil, queue: .main
    ) { [weak self] _ in
      MainActor.assumeIsolated { self?.closing() }
    }
    NotificationCenter.default.addObserver(
      forName: UIApplication.backgroundRefreshStatusDidChangeNotification, object: nil, queue: .main
    ) { [weak self] _ in
      Task { @MainActor in await self?.settingsChanged() }
    }
  }

  // MARK: Sign-in

  func signIn(username: String, password: String) async throws {
    try await engine.whileIdle {
      do {
        guard let account = try await api.signIn(username: username, password: password) else {
          throw TrackerFailure(message: "This account is not set up as an engineer.")
        }
        routes.clear()
        api.account = account
      } catch ApiFailure.refused(_, _, let message) {
        throw TrackerFailure(message: message)
      } catch is ApiFailure {
        throw TrackerFailure(message: "Cannot reach the server. Check your internet connection.")
      }
      signInRequired = false
      do {
        try await engine.registerDevice()
        try await engine.refreshConfiguration()
      } catch {
        api.account = nil
        if case ApiFailure.refused(_, _, let message) = error {
          throw TrackerFailure(message: message)
        }
        throw TrackerFailure(message: "The connection was lost. Try again.")
      }
    }
    upload()
    onChange()
  }

  func signOut() async throws {
    guard api.account?.isSignedOut == false else { return }
    try await stopTracking(reason: "LOGOUT")
    recordEvent("USER_LOGGED_OUT")
    // Kept until the queue is empty, so that a sign-out without signal loses nothing.
    api.account?.signedOut = true
    routes.clear()
    onChange()
    await uploadNow()
  }

  // MARK: Tracking sessions

  /// `travelMode` is one of `travelModes`. The server needs it to choose roads or footpaths.
  func startTracking(_ travelMode: String) async throws {
    guard Self.travelModes.contains(travelMode) else {
      throw TrackerFailure(message: "Choose how you will travel.")
    }
    health = await location.health()
    guard let owner = signedInUser else { throw TrackerFailure(message: "Sign in first.") }
    guard health.gpsOn else {
      throw TrackerFailure(message: "Turn on Location Services to start tracking.")
    }
    guard health.hasPermissions else {
      throw TrackerFailure(message: "Set location to \"Always\" and \"Precise\" to start tracking.")
    }
    if session == nil {
      let new = ActiveSession(
        id: newId(), startedAt: Date(), intervalSeconds: chosenInterval ?? organisationInterval,
        travelMode: travelMode)
      do {
        try store.together {
          try store.add(
            owner: owner, .sessionStart, id: new.id, sessionId: new.id,
            [
              "session_id": new.id, "started_at": iso(new.startedAt),
              "interval_seconds": new.intervalSeconds, "travel_mode": travelMode,
            ])
          try store.set("session", encoding: new)
          try store.set("travel_mode_\(owner)", travelMode)
          try store.set("last_point_at", nil)
          try store.set("closed_at", nil)
          try store.set("last_alive_at", encoding: new.startedAt)
          // Settings that already endanger tracking at the start are reported as well.
          try store.set("health", encoding: Health())
        }
      } catch {
        throw TrackerFailure(
          message: "The phone's storage is full. Free some space and try again.")
      }
      session = new
      recordEvent("TRACKING_STARTED")
      recordChanges("start")
    }
    resumeIfActive()
    upload()
    onChange()
  }

  func stopTracking(reason: String = "USER") async throws {
    guard session != nil else { return }
    await checkHealth("live")
    guard let session, let owner = api.account?.username else { return }
    recordEvent("TRACKING_STOPPED", payload: ["reason": reason])
    location.stop()
    timer?.invalidate()
    timer = nil
    do {
      try store.together {
        try store.add(
          owner: owner, .sessionEnd, id: session.id, sessionId: session.id,
          ["ended_at": iso(Date())])
        try store.set("session", nil)
        try store.set("health", nil)
      }
    } catch {
      onChange()
      throw TrackerFailure(message: "The phone's storage is full. Free some space and stop again.")
    }
    self.session = nil
    upload()
    onChange()
  }

  /// Nil follows the organisation's interval. A trip keeps the interval it started with, because
  /// the server measures its completeness against that, so a change waits for the next trip.
  func chooseInterval(_ seconds: Int?) throws {
    guard let owner = signedInUser else { throw TrackerFailure(message: "Sign in first.") }
    guard seconds == nil || intervalOptions.contains(seconds!) else { return }
    try store.set("chosen_interval_\(owner)", seconds.map(String.init))
    onChange()
  }

  /// Also after iOS had closed the app during a trip.
  func resumeIfActive() {
    guard session != nil, !location.running else { return }
    location.start()
    nextMaintenance = .distantPast
    nextUpload = .distantPast
    let timer = Timer(timeInterval: Self.maintenanceSeconds, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated { self?.maintain() }
    }
    RunLoop.main.add(timer, forMode: .common)
    self.timer = timer
  }

  private var signedInUser: String? {
    api.account.flatMap { $0.isSignedOut ? nil : $0.username }
  }

  private var chosenInterval: Int? {
    signedInUser.flatMap { store.value("chosen_interval_\($0)") }
  }

  private var organisationInterval: Int { store.value("interval_seconds") ?? 60 }

  private var intervalOptions: [Int] { store.value("interval_options") ?? [30, 60, 120, 300] }

  // MARK: Recording

  private func received(_ location: CLLocation) {
    guard let session else { return }
    if Self.isDue(location, session: session, last: store.value("last_point_at")) {
      record(location, session)
      // Managers follow the trip live. After a failure, or to save battery, this waits.
      if Date() >= nextUpload { upload() }
    }
    maintain()
  }

  /// iOS sends about one location a second, whatever the interval. The first ones after a pause can
  /// be old or very rough, so a rough one waits a little for something better.
  static func isDue(
    _ location: CLLocation, session: ActiveSession, last: Date?, now: Date = Date()
  ) -> Bool {
    // A phone clock set back during the trip puts both in the future. Do not wait for them.
    let start = session.startedAt > now ? location.timestamp : session.startedAt
    let last = last.flatMap { $0 > now ? nil : $0 }
    guard location.horizontalAccuracy >= 0, location.timestamp >= start else { return false }
    let due = last.map { $0.addingTimeInterval(Double(session.intervalSeconds)) } ?? start
    // Half a second early is on time: locations do not arrive at exact seconds.
    let late = location.timestamp.timeIntervalSince(due) + 0.5
    return late >= 0 && (location.horizontalAccuracy <= 50 || late >= 15)
  }

  private func record(_ location: CLLocation, _ session: ActiveSession) {
    let isMock = location.sourceInformation?.isSimulatedBySoftware ?? false
    let id = newId()
    var payload: [String: Any] = [
      "client_record_id": id,
      "event_time": iso(location.timestamp),
      "latitude": location.coordinate.latitude,
      "longitude": location.coordinate.longitude,
      "accuracy_m": location.horizontalAccuracy,
      "is_mock": isMock,
    ]
    // iOS marks what it does not know with a negative number.
    if location.speed >= 0 { payload["speed_mps"] = location.speed }
    if location.course >= 0 { payload["bearing_deg"] = location.course }
    if location.verticalAccuracy > 0 { payload["altitude_m"] = location.altitude }
    if let battery = Phone.batteryPercent { payload["battery_percent"] = battery }
    if add(.point, id, session.id, payload) {
      try? store.set("last_point_at", encoding: location.timestamp)
    }
    if isMock && mockReportedFor != session.id {
      mockReportedFor = session.id
      recordEvent("MOCK_LOCATION_DETECTED")
    }
    onChange()
  }

  func checkHealth(_ detected: String) async {
    health = await location.health()
    recordChanges(detected)
    onChange()
  }

  /// Compares the phone's settings with the last check of this trip.
  private func recordChanges(_ detected: String) {
    guard session != nil else { return }
    let before: Health = store.value("health") ?? Health()
    guard health != before else { return }
    for type in health.changes(since: before) {
      recordEvent(type, payload: ["detected": detected])
    }
    try? store.set("health", encoding: health)
    // Alerts are marked "Immediate" in the requirements, so they do not wait for the timer.
    upload()
  }

  private func settingsChanged() async { await checkHealth("live") }

  func recordEvent(
    _ type: String, at time: Date = Date(), confirmed: Bool = true, payload: [String: Any] = [:]
  ) {
    let id = newId()
    add(
      .event, id, session?.id,
      [
        "client_record_id": id, "session_id": session?.id ?? NSNull(), "event_type": type,
        "event_time": iso(time), "detection_source": confirmed ? "CONFIRMED" : "INFERRED",
        "payload": payload,
      ])
  }

  /// Never pass coordinates, passwords or tokens in `message`.
  func log(_ severity: String, _ code: String, _ message: String) {
    let id = newId()
    add(
      .log, id, nil,
      [
        "client_record_id": id, "occurred_at": iso(Date()), "severity": severity,
        "error_code": code, "message": String(message.prefix(2000)),
        "app_version": Phone.appVersion,
      ])
  }

  @discardableResult
  private func add(_ kind: Kind, _ id: String, _ sessionId: String?, _ payload: [String: Any])
    -> Bool
  {
    guard let owner = api.account?.username else { return false }
    let stored: Bool
    do {
      try store.add(owner: owner, kind, id: id, sessionId: sessionId, payload)
      stored = true
    } catch {
      stored = false
    }
    if storageFailed == stored {
      storageFailed = !stored
      onChange()
    }
    return stored
  }

  // MARK: After a restart

  /// Runs once per process. If a trip was active, works out what ended the previous process. iOS
  /// does not say, so except for a restart of the phone these are inferred.
  func reconcile(phoneStartedAt: Date) {
    guard let session else { return }
    let lastAlive = max(store.value("last_alive_at") ?? .distantPast, session.startedAt)
    let payload = ["last_alive_at": iso(lastAlive)]
    let closedAt: Date? = store.value("closed_at")
    if phoneStartedAt > lastAlive {
      recordEvent("DEVICE_REBOOTED", payload: payload)
    } else if let closedAt {
      recordEvent("APP_FORCE_STOPPED", at: closedAt, confirmed: false, payload: payload)
    } else if Date().timeIntervalSince(lastAlive) > Self.interruptionSeconds {
      recordEvent("TRACKING_INTERRUPTED", at: lastAlive, confirmed: false, payload: payload)
    }
    try? store.set("closed_at", nil)
    try? store.set("last_alive_at", encoding: Date())
    Task { await checkHealth("after_restart") }
  }

  /// iOS says this when the engineer swipes the app away while it is recording.
  func closing() {
    if session != nil { try? store.set("closed_at", encoding: Date()) }
  }

  // MARK: Upload

  /// The timer can be late, so each location also calls this.
  private func maintain() {
    let now = Date()
    guard session != nil, now >= nextMaintenance else { return }
    nextMaintenance = now.addingTimeInterval(Self.maintenanceSeconds - 1)
    try? store.set("last_alive_at", encoding: now)
    Task { await checkHealth("live") }
    if now >= nextUpload { upload() }
  }

  private func networkChanged(_ online: Bool) {
    self.online = online
    if online {
      failures = 0
      upload()
    }
    onChange()
  }

  /// Uploads soon, without waiting for it.
  func upload() {
    guard !uploading, let owner = api.account?.username,
      session != nil || api.account?.isSignedOut == true || store.pendingCount(owner) > 0
    else { return }
    uploading = true
    Task { await uploadNow() }
  }

  /// Asks iOS for time to finish, in case the app is about to be paused.
  func uploadNow() async {
    var token = UIBackgroundTaskIdentifier.invalid
    token = UIApplication.shared.beginBackgroundTask {
      UIApplication.shared.endBackgroundTask(token)
      token = .invalid
    }
    // From here on, new records may ask for another run, which waits for this one.
    uploading = false
    let result = await engine.sync()
    signInRequired = result == .signInRequired && api.account != nil
    failures = result == .done ? 0 : failures + 1
    let saving = Self.isSavingBattery(percent: Phone.batteryPercent, charging: Phone.isCharging)
    nextUpload = Date(timeIntervalSinceNow: Self.uploadDelay(failures, savingBattery: saving))
    if result == .done && Date() >= nextHeartbeat {
      nextHeartbeat = Date(timeIntervalSinceNow: Self.heartbeatSeconds)
      await engine.heartbeat()
    }
    if session == nil && result == .retry { UploadLater.schedule() }
    onChange()
    if token != .invalid { UIApplication.shared.endBackgroundTask(token) }
  }

  static func isSavingBattery(percent: Int?, charging: Bool) -> Bool {
    guard let percent else { return false }
    return percent < 20 && !charging
  }

  /// Normally each location is sent as it is recorded, and with little battery left every five
  /// minutes. After failures, exponential backoff with jitter.
  static func uploadDelay(_ failures: Int, savingBattery: Bool) -> TimeInterval {
    if failures == 0 { return savingBattery ? 300 : 0 }
    let limit = min(1800, 30 * pow(2, Double(min(failures - 1, 10))))
    return limit / 2 + .random(in: 0..<limit / 2)
  }

  // MARK: Trip history

  /// Trips live on the server, so one that is not uploaded yet is not in the list.
  func read(_ path: String) async throws -> String {
    do {
      return String(decoding: try await api.call("GET", path), as: UTF8.self)
    } catch ApiFailure.refused(_, _, let message) {
      throw TrackerFailure(message: message)
    } catch ApiFailure.signInRequired {
      throw TrackerFailure(message: "Your sign-in has expired. Sign out and sign in again.")
    } catch {
      throw TrackerFailure(
        message: "Cannot reach the server. Trips are shown when you are online.")
    }
  }

  /// A route with a `version` is kept on the phone until its version changes.
  func tripRoute(_ id: String, version: String?) async throws -> String {
    if let version, let saved = routes.get(id, version: version) { return saved }
    let route = try await read("/mobile/trips/\(id)/route")
    if let version { routes.put(id, version: version, route) }
    return route
  }

  // MARK: Status

  /// Everything the UI shows. Keys are read by lib/src/tracking/tracker_status.dart.
  func status() -> [String: Any?] {
    let owner = api.account?.username ?? ""
    func time(_ key: String) -> Int? { store.value(key, Date.self).map(milliseconds) }
    return [
      "iphone": true,
      "signedIn": signedInUser != nil,
      "displayName": api.account?.displayName,
      "employeeCode": api.account?.employeeCode,
      "sessionStartedAt": session.map { milliseconds($0.startedAt) },
      "intervalSeconds": session?.intervalSeconds ?? chosenInterval ?? organisationInterval,
      "organisationIntervalSeconds": organisationInterval,
      "intervalOptions": intervalOptions,
      "chosenIntervalSeconds": chosenInterval,
      "travelMode": session != nil ? session?.travelMode : store.text("travel_mode_\(owner)"),
      "serviceRunning": location.running,
      "online": online,
      "pending": store.pendingCount(owner),
      "rejected": store.rejectedCount(owner),
      "othersPending": store.othersPendingCount(owner),
      "lastPointAt": time("last_point_at"),
      "lastSyncAt": store.value("last_sync_at", Int.self),
      "signInRequired": signInRequired,
      "storageFailed": storageFailed,
      "health": health.map,
      "manufacturer": Phone.manufacturer,
      "model": Phone.model,
      "androidVersion": Phone.version,
      "appVersion": Phone.appVersion,
      "batteryPercent": Phone.batteryPercent,
    ]
  }
}

/// Uploads what is left when tracking is off and the app is closed, as SyncJob.kt does. iOS decides
/// when.
@MainActor
enum UploadLater {
  private static let id = "com.excellminds.fieldtracker.upload"

  /// Must be called before the app has finished launching.
  static func register() {
    BGTaskScheduler.shared.register(forTaskWithIdentifier: id, using: .main) { task in
      MainActor.assumeIsolated {
        let work = Task { @MainActor in
          await Tracker.shared?.uploadNow()
          if !Task.isCancelled { task.setTaskCompleted(success: true) }
        }
        task.expirationHandler = {
          work.cancel()
          task.setTaskCompleted(success: false)
        }
      }
    }
  }

  static func schedule() {
    let request = BGAppRefreshTaskRequest(identifier: id)
    request.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
    try? BGTaskScheduler.shared.submit(request)
  }
}

private let isoFormat = {
  let format = ISO8601DateFormatter()
  format.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
  return format
}()

func iso(_ date: Date) -> String { isoFormat.string(from: date) }
