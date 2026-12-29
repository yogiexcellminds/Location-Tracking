import Foundation

enum ExtraKind: String {
  case tripName = "TRIP_NAME"
  case tripPhoto = "TRIP_PHOTO"
  case photoDelete = "PHOTO_DELETE"
  case profilePhoto = "PROFILE_PHOTO"
  case profileRemove = "PROFILE_REMOVE"
}

/// A trip name or photo the server does not have yet. `id` is the photo's, or the trip's for a
/// name. `error` is set when only the engineer can help.
struct Extra {
  let rowId: String
  let kind: ExtraKind
  let id: String
  let tripId: String?
  let name: String?
  let error: String?
  let createdAt: Int
}

/// Apart from the outbox, so that nothing here can hold up a location. Follows Extras.kt.
extension Store {
  /// Adds a change in place of the waiting ones it makes pointless, whose IDs are returned.
  func addExtra(
    owner: String, _ kind: ExtraKind, id: String, tripId: String? = nil, name: String? = nil
  ) throws -> [String] {
    let replaced = extras(owner).filter {
      switch kind {
      case .tripName: $0.kind == kind && $0.id == id
      case .photoDelete: $0.id == id
      case .tripPhoto: false
      case .profilePhoto, .profileRemove: $0.kind == .profilePhoto || $0.kind == .profileRemove
      }
    }
    try together {
      for extra in replaced { try removeExtra(extra) }
      try run(
        "INSERT INTO extras (owner, kind, id, trip_id, name, created_at) VALUES (?, ?, ?, ?, ?, ?)",
        [owner, kind.rawValue, id, tripId, name, String(milliseconds(Date()))])
    }
    return replaced.map(\.id)
  }

  func extras(_ owner: String) -> [Extra] {
    let rows =
      (try? run(
        "SELECT row_id, kind, id, trip_id, name, error, created_at FROM extras "
          + "WHERE owner = ? ORDER BY row_id", [owner])) ?? []
    return rows.compactMap { row in
      guard let rowId = row[0], let kind = ExtraKind(rawValue: row[1] ?? ""), let id = row[2]
      else { return nil }
      return Extra(
        rowId: rowId, kind: kind, id: id, tripId: row[3], name: row[4], error: row[5],
        createdAt: Int(row[6] ?? "") ?? 0)
    }
  }

  func pendingExtras(_ owner: String) -> Int { extras(owner).filter { $0.error == nil }.count }

  func removeExtra(_ extra: Extra) throws {
    try run("DELETE FROM extras WHERE row_id = ?", [extra.rowId])
  }

  /// Without an `error` it is sent again.
  func setError(_ extra: Extra, _ error: String?) throws {
    try run("UPDATE extras SET error = ? WHERE row_id = ?", [error, extra.rowId])
  }
}

/// Uploads one change at a time, each only once every waiting location has gone.
@MainActor
final class ExtrasEngine {
  private static let final: Set = [
    "TRIP_NOT_FOUND", "TOO_MANY_PHOTOS", "PHOTO_CONFLICT", "UNSUPPORTED_PHOTO", "PHOTO_TOO_LARGE",
    "BODY_TOO_LARGE", "VALIDATION_ERROR",
  ]

  private let store: Store
  private let api: ApiClient
  private let photos: Photos
  /// True once no location or other record waits any more.
  private let recordsSent: () async -> Bool
  private let onChange: () -> Void
  private let onError: (String) -> Void
  private let turns = Turns()
  private var transfer: Task<Void, Error>?
  private var failures = 0
  private var nextTry = Date.distantPast

  /// The photo being sent, and how much of it has gone, from 0 to 1.
  private(set) var progress: (id: String, sent: Double)?

  init(
    store: Store, api: ApiClient, photos: Photos, recordsSent: @escaping () async -> Bool,
    onChange: @escaping () -> Void, onError: @escaping (String) -> Void
  ) {
    self.store = store
    self.api = api
    self.photos = photos
    self.recordsSent = recordsSent
    self.onChange = onChange
    self.onError = onError
  }

  /// After a failure, waits longer each time before it is worth trying by itself.
  var isDue: Bool { !turns.busy && Date() >= nextTry }

  /// Runs `work` while nothing is sent, breaking off an upload: it starts again later.
  func whileIdle<T>(_ work: () async throws -> T) async rethrows -> T {
    transfer?.cancel()
    return try await turns.take(work)
  }

  func upload() async -> SyncResult {
    await turns.take {
      var result = SyncResult.retry
      do {
        result = try await sendAll()
      } catch ApiFailure.signInRequired {
        result = .signInRequired
      } catch ApiFailure.refused(let status, let code, _) {
        onError("\(status) \(code ?? "no code")")
      } catch {}
      progress = nil
      failures = result == .done ? 0 : failures + 1
      let wait = min(900, 15 * pow(2, Double(min(failures, 10) - 1)))
      nextTry = failures == 0 ? .distantPast : Date(timeIntervalSinceNow: wait)
      onChange()
      return result
    }
  }

  private func sendAll() async throws -> SyncResult {
    while true {
      guard let owner = api.account?.username else { return .signInRequired }
      guard let extra = store.extras(owner).first(where: { $0.error == nil }) else { return .done }
      guard await recordsSent() else { return .retry }
      do {
        try await send(extra)
        try store.removeExtra(extra)
      } catch ApiFailure.refused(let status, let code, let message)
        where Self.final.contains(code ?? "") || status == 413
      {
        // Whatever is not known to be final, such as a gateway's error page, is tried again.
        try store.setError(extra, code == nil ? "The photo is too large." : message)
        onError("\(extra.kind.rawValue) refused: \(code ?? "no code")")
      }
      progress = nil
      onChange()
    }
  }

  private func send(_ extra: Extra) async throws {
    switch extra.kind {
    case .tripName:
      _ = try await api.call("PATCH", "/mobile/trips/\(extra.id)", ["name": extra.name ?? ""])
    case .tripPhoto:
      try await put(extra, "/mobile/trips/\(extra.tripId ?? "")/photos/\(extra.id)")
    case .profilePhoto:
      try await put(extra, "/mobile/profile/photo/\(extra.id)")
      try store.set("photo_id", extra.id)
    case .profileRemove:
      _ = try await api.call("DELETE", "/mobile/profile/photo")
      try store.set("photo_id", nil)
    case .photoDelete:
      do {
        _ = try await api.call("DELETE", "/mobile/photos/\(extra.id)")
      } catch ApiFailure.refused(_, code: "PHOTO_NOT_FOUND", _) {
        // It never arrived, or is gone already.
      }
    }
  }

  private func put(_ extra: Extra, _ path: String) async throws {
    // The file is gone if the photo was deleted a moment ago; then so is its row.
    guard let jpeg = photos.waiting(extra.id) else {
      try store.setError(extra, "The photo is no longer on this phone.")
      throw ApiFailure.offline
    }
    progress = (extra.id, 0)
    onChange()
    let work = Task {
      try await api.upload(path, jpeg: jpeg) { [weak self] sent in
        guard let self, let now = progress, now.id == extra.id, sent - now.sent >= 0.05
        else { return }
        progress = (extra.id, sent)
        onChange()
      }
    }
    transfer = work
    defer { transfer = nil }
    try await work.value
    photos.uploaded(extra.id)
  }
}
