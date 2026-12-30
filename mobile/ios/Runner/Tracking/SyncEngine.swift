import Foundation

enum SyncResult { case done, retry, signInRequired }

/// Uploads the outbox. Runs are serialised, and a record leaves the outbox only when the server has
/// acknowledged that exact record. Follows SyncEngine.kt.
@MainActor
final class SyncEngine {
  private static let batchSize = 100
  private static let permanentErrors = [
    "SESSION_NOT_FOUND", "SESSION_CONFLICT", "VALIDATION_ERROR",
  ]

  private let store: Store
  private let api: ApiClient
  private let onError: (String) -> Void
  private let turns = Turns()

  init(store: Store, api: ApiClient, onError: @escaping (String) -> Void) {
    self.store = store
    self.api = api
    self.onError = onError
  }

  /// Runs `work` while no upload is running, so records never go out under another account.
  func whileIdle<T>(_ work: () async throws -> T) async rethrows -> T {
    try await turns.take(work)
  }

  func sync() async -> SyncResult {
    await whileIdle {
      guard let owner = api.account?.username else { return .signInRequired }
      do {
        if store.text("device_id") == nil { try await registerDevice() }
        for kind in Kind.allCases { try await drain(owner, kind) }
        try await finishSignOut()
        try store.set("last_sync_at", String(milliseconds(Date())))
        return .done
      } catch ApiFailure.signInRequired {
        return .signInRequired
      } catch ApiFailure.refused(let status, let code, _) {
        if code == "DEVICE_NOT_FOUND" { try? store.set("device_id", nil) }
        onError("\(status) \(code ?? "no code")")
        return .retry
      } catch {
        return .retry
      }
    }
  }

  func registerDevice() async throws {
    let key = store.text("device_key") ?? newId()
    try store.set("device_key", key)
    let reply = try await api.callObject(
      "POST", "/devices/register",
      [
        "device_key": key, "manufacturer": Phone.manufacturer, "model": Phone.model,
        "android_version": Phone.system, "app_version": Phone.appVersion,
      ])
    try store.set("device_id", reply["device_id"] as? String)
  }

  /// Reports that the app is alive, and picks up a changed interval for the next session.
  func heartbeat() async {
    guard let owner = api.account?.username, let device = store.text("device_id") else { return }
    // The server notices missing heartbeats by itself; the next one follows shortly.
    _ = try? await api.call(
      "POST", "/devices/heartbeat",
      [
        "device_id": device, "app_version": Phone.appVersion, "android_version": Phone.system,
        "battery_percent": Phone.batteryPercent ?? NSNull(),
        "pending_records": store.pendingCount(owner),
      ])
    try? await refreshConfiguration()
  }

  func refreshConfiguration() async throws {
    let reply = try await api.callObject("GET", "/mobile/configuration")
    if let seconds = reply["interval_seconds"] as? Int {
      try store.set("interval_seconds", encoding: seconds)
    }
    // Older servers do not send these.
    try store.set("foot_interval_seconds", encoding: reply["foot_interval_seconds"] as? Int)
    if let photo = reply["photo_id"] { try store.set("photo_id", photo as? String) }
    if let options = reply["interval_options"] as? [Int] {
      try store.set("interval_options", encoding: options)
    }
  }

  private func finishSignOut() async throws {
    guard let account = api.account, account.isSignedOut,
      store.pendingCount(account.username) == 0,
      // Trip names and photos still need this sign-in.
      store.pendingExtras(account.username) == 0
    else { return }
    try await api.signOut(account.refreshToken)
    api.account = nil
  }

  private func drain(_ owner: String, _ kind: Kind) async throws {
    let single = kind == .sessionStart || kind == .sessionEnd
    while true {
      let records = try store.next(owner: owner, kind, limit: single ? 1 : Self.batchSize)
      if records.isEmpty { return }
      do {
        if single { try await sendSession(kind, records[0]) } else { try await send(kind, records) }
      } catch ApiFailure.refused(_, let code?, _) where Self.permanentErrors.contains(code) {
        // Set aside only what our own API says can never succeed. Anything else, such as a
        // gateway's 404 page, is worth retrying.
        for record in records { try store.reject(record, reason: code) }
        onError("\(kind.rawValue) refused: \(code)")
      }
    }
  }

  private func sendSession(_ kind: Kind, _ record: OutboxRecord) async throws {
    var body = record.payload
    if kind == .sessionStart {
      body["device_id"] = store.text("device_id")
      _ = try await api.call("POST", "/tracking/sessions", body)
    } else {
      _ = try await api.call("PATCH", "/tracking/sessions/\(record.sessionId ?? "")", body)
    }
    try store.acknowledge(record)
  }

  private func send(_ kind: Kind, _ records: [OutboxRecord]) async throws {
    var body: [String: Any] = ["records": records.map(\.payload)]
    body["device_id"] = store.text("device_id")
    let path: String
    switch kind {
    case .point:
      path = "/locations/batch"
      body["session_id"] = records[0].sessionId
    case .event: path = "/device-events/batch"
    default: path = "/application-logs/batch"
    }
    let reply = try await api.callObject("POST", path, body, key: newId())
    let results = reply["results"] as? [[String: Any]] ?? []
    var settled = 0
    try store.together {
      for result in results {
        let id = result["client_record_id"] as? String
        guard let record = records.first(where: { $0.recordId == id }) else { continue }
        if result["status"] as? String == "ACCEPTED" {
          try store.acknowledge(record)
        } else {
          try store.reject(record, reason: result["reason"] as? String ?? "")
        }
        settled += 1
      }
    }
    // Without this, a reply that settles nothing would send the same batch forever.
    if settled == 0 { throw ApiFailure.offline }
  }
}

/// Lets one piece of work run at a time; the others wait.
@MainActor
final class Turns {
  private(set) var busy = false
  private var waiting: [CheckedContinuation<Void, Never>] = []

  func take<T>(_ work: () async throws -> T) async rethrows -> T {
    while busy { await withCheckedContinuation { waiting.append($0) } }
    busy = true
    defer {
      busy = false
      let next = waiting
      waiting = []
      next.forEach { $0.resume() }
    }
    return try await work()
  }
}

/// Lower case, as the server writes it back.
func newId() -> String { UUID().uuidString.lowercased() }

func milliseconds(_ date: Date) -> Int { Int((date.timeIntervalSince1970 * 1000).rounded()) }
