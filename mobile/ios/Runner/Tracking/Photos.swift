import UIKit

/// Photos on this phone: those waiting to be uploaded, which are kept until the server has them, and
/// copies of uploaded ones, which iOS may delete at any time. iOS encrypts both. Follows Photos.kt.
struct Photos {
  private static let maxCopies = 200
  /// Many web servers refuse more than 1 MB unless told otherwise.
  private static let targetBytes = 900_000

  let waitingFolder: URL
  let copiesFolder: URL
  private var files: FileManager { .default }

  init(waiting: URL, copies: URL) {
    waitingFolder = waiting
    copiesFolder = copies
  }

  func add(_ id: String, _ jpeg: Data) throws {
    try files.createDirectory(at: waitingFolder, withIntermediateDirectories: true)
    // Readable while the phone is locked, because a trip and its uploads continue then.
    try jpeg.write(
      to: file(waitingFolder, id),
      options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
  }

  func waiting(_ id: String) -> Data? { try? Data(contentsOf: file(waitingFolder, id)) }

  /// A small photo is found in the full one as well.
  func get(_ id: String, small: Bool) -> Data? {
    waiting(id) ?? (small ? try? Data(contentsOf: file(copiesFolder, id + "-small")) : nil)
      ?? (try? Data(contentsOf: file(copiesFolder, id)))
  }

  func keepCopy(_ id: String, small: Bool, _ jpeg: Data) {
    try? files.createDirectory(at: copiesFolder, withIntermediateDirectories: true)
    try? jpeg.write(
      to: file(copiesFolder, small ? id + "-small" : id),
      options: [.atomic, .completeFileProtection])
    let all =
      (try? files.contentsOfDirectory(
        at: copiesFolder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
    guard all.count > Self.maxCopies else { return }
    func modified(_ url: URL) -> Date {
      let values = try? url.resourceValues(forKeys: [.contentModificationDateKey])
      return values?.contentModificationDate ?? .distantPast
    }
    all.sorted { modified($0) > modified($1) }.dropFirst(Self.maxCopies)
      .forEach { try? files.removeItem(at: $0) }
  }

  func uploaded(_ id: String) {
    try? files.createDirectory(at: copiesFolder, withIntermediateDirectories: true)
    try? files.moveItem(at: file(waitingFolder, id), to: file(copiesFolder, id))
    try? files.removeItem(at: file(waitingFolder, id))
  }

  func delete(_ id: String) {
    for url in [
      file(waitingFolder, id), file(copiesFolder, id), file(copiesFolder, id + "-small"),
    ] { try? files.removeItem(at: url) }
  }

  func clearCopies() { try? files.removeItem(at: copiesFolder) }

  private func file(_ folder: URL, _ id: String) -> URL { folder.appendingPathComponent(id) }

  /// `rgba` is what the edit screen drew, so nothing hidden in the original file, such as where it
  /// was taken, can be in the result.
  static func jpeg(rgba: Data, width: Int, height: Int) -> Data? {
    guard rgba.count == width * height * 4, let provider = CGDataProvider(data: rgba as CFData),
      let image = CGImage(
        width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
        bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
        provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    else { return nil }
    for quality in [0.85, 0.7, 0.55] {
      if let data = UIImage(cgImage: image).jpegData(compressionQuality: quality),
        data.count <= targetBytes
      {
        return data
      }
    }
    return UIImage(cgImage: image).jpegData(compressionQuality: 0.4)
  }
}
