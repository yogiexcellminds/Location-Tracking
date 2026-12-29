import Foundation
import SQLite3

/// In upload order: a session must exist on the server before its points, and ends after them.
enum Kind: String, CaseIterable {
  case sessionStart = "SESSION_START"
  case point = "POINT"
  case event = "EVENT"
  case log = "LOG"
  case sessionEnd = "SESSION_END"
}

struct OutboxRecord {
  let rowId: Int64
  let recordId: String
  let sessionId: String?
  var payload: [String: Any]
}

struct StoreError: Error {
  let message: String
}

/// The queue of everything the server has not acknowledged yet, and the small facts that must
/// survive a restart. The rules are those of Outbox.kt and LocalState.kt.
///
/// iOS encrypts the file. It can be read once the phone was unlocked after a restart, because
/// recording continues while the phone is locked. It is left out of backups.
@MainActor
final class Store {
  private var db: OpaquePointer?

  init(folder: URL) throws {
    var folder = folder
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    var values = URLResourceValues()
    values.isExcludedFromBackup = true
    try folder.setResourceValues(values)
    let flags =
      SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE
      | SQLITE_OPEN_FILEPROTECTION_COMPLETEUNTILFIRSTUSERAUTHENTICATION
    let path = folder.appendingPathComponent("tracking.db").path
    guard sqlite3_open_v2(path, &db, flags, nil) == SQLITE_OK else { throw failure() }
    try run("PRAGMA journal_mode = WAL")
    // WAL's default may lose the last commits on power loss; a captured point must survive.
    try run("PRAGMA synchronous = FULL")
    try run(
      """
      CREATE TABLE IF NOT EXISTS outbox (
        row_id INTEGER PRIMARY KEY AUTOINCREMENT,
        record_id TEXT NOT NULL,
        owner TEXT NOT NULL,
        kind TEXT NOT NULL,
        session_id TEXT,
        payload TEXT NOT NULL,
        rejection_reason TEXT,
        UNIQUE (record_id, kind)
      )
      """)
    try run(
      "CREATE INDEX IF NOT EXISTS outbox_pending ON outbox (owner, kind, rejection_reason, row_id)")
    try run("CREATE TABLE IF NOT EXISTS state (key TEXT PRIMARY KEY, value TEXT NOT NULL)")
    // Read and written by Extras.swift.
    try run(
      """
      CREATE TABLE IF NOT EXISTS extras (
        row_id INTEGER PRIMARY KEY AUTOINCREMENT,
        owner TEXT NOT NULL,
        kind TEXT NOT NULL,
        id TEXT NOT NULL,
        trip_id TEXT,
        name TEXT,
        error TEXT,
        created_at INTEGER NOT NULL
      )
      """)
  }

  deinit { sqlite3_close_v2(db) }

  /// Either everything in `work` is stored or nothing is.
  func together(_ work: () throws -> Void) throws {
    try run("BEGIN IMMEDIATE")
    do {
      try work()
      try run("COMMIT")
    } catch {
      _ = try? run("ROLLBACK")
      throw error
    }
  }

  // MARK: Outbox

  func add(
    owner: String, _ kind: Kind, id: String, sessionId: String?, _ payload: [String: Any]
  ) throws {
    let json = try JSONSerialization.data(withJSONObject: payload)
    try run(
      "INSERT INTO outbox (record_id, owner, kind, session_id, payload) VALUES (?, ?, ?, ?, ?)",
      [id, owner, kind.rawValue, sessionId, String(decoding: json, as: UTF8.self)])
  }

  /// The oldest pending records of one kind. Points come from a single session per call.
  func next(owner: String, _ kind: Kind, limit: Int) throws -> [OutboxRecord] {
    let rows = try run(
      "SELECT row_id, record_id, session_id, payload FROM outbox "
        + "WHERE owner = ? AND kind = ? AND rejection_reason IS NULL ORDER BY row_id LIMIT ?",
      [owner, kind.rawValue, String(limit)])
    let records = try rows.map { row in
      let json = try JSONSerialization.jsonObject(with: Data((row[3] ?? "").utf8))
      return OutboxRecord(
        rowId: Int64(row[0] ?? "") ?? 0, recordId: row[1] ?? "", sessionId: row[2],
        payload: json as? [String: Any] ?? [:])
    }
    guard kind == .point else { return records }
    return Array(records.prefix { $0.sessionId == records[0].sessionId })
  }

  func acknowledge(_ record: OutboxRecord) throws {
    try run("DELETE FROM outbox WHERE row_id = ?", [String(record.rowId)])
  }

  /// Kept, so that it can be investigated.
  func reject(_ record: OutboxRecord, reason: String) throws {
    try run(
      "UPDATE outbox SET rejection_reason = ? WHERE row_id = ?", [reason, String(record.rowId)])
  }

  func pendingCount(_ owner: String) -> Int {
    count("owner = ? AND rejection_reason IS NULL", owner)
  }

  func rejectedCount(_ owner: String) -> Int {
    count("owner = ? AND rejection_reason IS NOT NULL", owner)
  }

  func othersPendingCount(_ owner: String) -> Int {
    count("owner <> ? AND rejection_reason IS NULL", owner)
  }

  private func count(_ condition: String, _ owner: String) -> Int {
    let rows = try? run("SELECT count(*) FROM outbox WHERE \(condition)", [owner])
    return Int((rows?.first?.first ?? nil) ?? "") ?? 0
  }

  // MARK: State

  func text(_ key: String) -> String? {
    let rows = try? run("SELECT value FROM state WHERE key = ?", [key])
    return rows?.first?.first ?? nil
  }

  func set(_ key: String, _ value: String?) throws {
    if let value {
      try run("INSERT OR REPLACE INTO state (key, value) VALUES (?, ?)", [key, value])
    } else {
      try run("DELETE FROM state WHERE key = ?", [key])
    }
  }

  func value<T: Decodable>(_ key: String, _ type: T.Type = T.self) -> T? {
    text(key).flatMap { try? JSONDecoder().decode(type, from: Data($0.utf8)) }
  }

  func set(_ key: String, encoding value: (some Encodable)?) throws {
    try set(key, value.map { String(decoding: try JSONEncoder().encode($0), as: UTF8.self) })
  }

  // MARK: SQLite

  /// Runs one statement. Every value is bound and read as text; SQLite converts as needed.
  @discardableResult
  func run(_ sql: String, _ values: [String?] = []) throws -> [[String?]] {
    var statement: OpaquePointer?
    guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { throw failure() }
    defer { sqlite3_finalize(statement) }
    let copy = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
    for (index, value) in values.enumerated() {
      let position = Int32(index + 1)
      if let value {
        sqlite3_bind_text(statement, position, value, -1, copy)
      } else {
        sqlite3_bind_null(statement, position)
      }
    }
    var rows: [[String?]] = []
    while true {
      switch sqlite3_step(statement) {
      case SQLITE_ROW:
        rows.append(
          (0..<sqlite3_column_count(statement)).map { column in
            sqlite3_column_text(statement, column).map { String(cString: $0) }
          })
      case SQLITE_DONE: return rows
      default: throw failure()
      }
    }
  }

  private func failure() -> StoreError {
    StoreError(message: db.map { String(cString: sqlite3_errmsg($0)) } ?? "Cannot open the store")
  }
}
