import Foundation
import Security

struct Account: Codable, Equatable {
  let username: String
  let displayName: String
  /// Nil for someone who looks after engineers and records no trips.
  let employeeCode: String?
  let refreshToken: String
  /// Signed out by the engineer, but kept until the remaining records have been uploaded.
  /// Missing in a sign-in stored by version 0.1.0, build 1.
  var signedOut: Bool?

  /// ADMIN, MANAGER or ENGINEER. Missing in a sign-in stored before version 0.11.0.
  var role: String?

  var isSignedOut: Bool { signedOut == true }
  /// Nothing is ever kept or sent for such an account.
  var isPortal: Bool { employeeCode == nil }
}

@MainActor
protocol AccountStore {
  func load() -> Account?
  func save(_ account: Account?)
}

/// Keeps the sign-in encrypted and on this iPhone only.
struct Keychain: AccountStore {
  private let item: [CFString: Any] = [
    kSecClass: kSecClassGenericPassword,
    kSecAttrService: "fieldtracker",
    kSecAttrAccount: "account",
  ]

  func load() -> Account? {
    var found: CFTypeRef?
    let query = item.merging([kSecReturnData: true]) { $1 }
    guard SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess,
      let data = found as? Data
    else { return nil }
    return try? JSONDecoder().decode(Account.self, from: data)
  }

  func save(_ account: Account?) {
    SecItemDelete(item as CFDictionary)
    guard let account, let data = try? JSONEncoder().encode(account) else { return }
    let values: [CFString: Any] = [
      kSecValueData: data,
      kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
    ]
    SecItemAdd(item.merging(values) { $1 } as CFDictionary, nil)
  }
}
