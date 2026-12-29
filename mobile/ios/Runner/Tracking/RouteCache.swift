import Foundation

/// Routes of finished trips, so that a map opened before opens again at once, and the latest answers
/// about trips, for when there is no connection. iOS encrypts the files and may delete them at any time. Follows RouteCache.kt.
struct RouteCache {
  private static let maxRoutes = 100
  private static let maxAge: TimeInterval = 7 * 24 * 3600

  let folder: URL

  private struct Saved: Codable {
    let version: String
    let route: String
  }

  func get(_ id: String, version: String) -> String? {
    let file = folder.appendingPathComponent(id)
    // The reply also names the map provider, which the organisation can change.
    guard let saved = modified(file), -saved.timeIntervalSinceNow < Self.maxAge,
      let data = try? Data(contentsOf: file),
      let content = try? JSONDecoder().decode(Saved.self, from: data), content.version == version
    else { return nil }
    return content.route
  }

  func put(_ id: String, version: String, _ route: String) {
    let files = FileManager.default
    try? files.createDirectory(at: folder, withIntermediateDirectories: true)
    let data = try? JSONEncoder().encode(Saved(version: version, route: route))
    try? data?.write(
      to: folder.appendingPathComponent(id), options: [.atomic, .completeFileProtection])
    let all = (try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
    guard all.count > Self.maxRoutes else { return }
    let newestFirst = all.sorted {
      (modified($0) ?? .distantPast) > (modified($1) ?? .distantPast)
    }
    newestFirst.dropFirst(Self.maxRoutes).forEach { try? files.removeItem(at: $0) }
  }

  func clear() { try? FileManager.default.removeItem(at: folder) }

  private func modified(_ file: URL) -> Date? {
    let attributes = try? FileManager.default.attributesOfItem(atPath: file.path)
    return attributes?[.modificationDate] as? Date
  }
}
