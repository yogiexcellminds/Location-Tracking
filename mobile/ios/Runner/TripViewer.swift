import Flutter
import Security
import UIKit

/// The iPhone's side of lib/src/tracking/tracker_platform.dart. It signs in and reads trips; it does
/// not record any. On Android, Tracker.kt does both.
@MainActor
final class TripViewer: NSObject {
  private let api = ApiClient()
  private var sink: FlutterEventSink?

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
    let arguments = call.arguments as? [String: Any] ?? [:]
    let id = UUID(uuidString: arguments["id"] as? String ?? "")?.uuidString.lowercased() ?? ""
    do {
      switch call.method {
      case "signIn":
        try await api.signIn(
          username: arguments["username"] as? String ?? "",
          password: arguments["password"] as? String ?? "")
        sendStatus()
        result(nil)
      case "signOut":
        await api.signOut()
        sendStatus()
        result(nil)
      case "refresh":
        sendStatus()
        result(nil)
      // Reports go to the server through the outbox, which only Android has.
      case "logError": result(nil)
      case "trips":
        result(try await api.read("/mobile/trips?offset=\(arguments["offset"] as? Int ?? 0)"))
      case "trip": result(try await api.read("/mobile/trips/\(id)"))
      case "tripRoute": result(try await api.read("/mobile/trips/\(id)/route"))
      default: result(FlutterMethodNotImplemented)
      }
    } catch let failure as ApiFailure {
      result(FlutterError(code: "tracker", message: failure.message, details: nil))
    } catch {
      result(FlutterError(code: "unexpected", message: "Something went wrong. Try again.", details: nil))
    }
  }

  /// The keys TrackerStatus.fromMap needs. What belongs to recording is constant.
  private func sendStatus() {
    let app = Bundle.main.infoDictionary
    sink?([
      "recordsTrips": false,
      "signedIn": api.account != nil,
      "displayName": api.account?.displayName,
      "employeeCode": api.account?.employeeCode,
      "intervalSeconds": 60,
      "organisationIntervalSeconds": 60,
      "intervalOptions": [Int](),
      "serviceRunning": false,
      "online": true,
      "pending": 0,
      "rejected": 0,
      "othersPending": 0,
      "signInRequired": false,
      "storageFailed": false,
      "health": [
        "gpsOn": true, "batterySavingLocation": false, "preciseLocation": true,
        "anyLocation": true, "backgroundLocation": true, "notifications": true,
        "batteryOptimised": false, "backgroundRestricted": false,
      ],
      "manufacturer": "Apple",
      "model": UIDevice.current.model,
      "androidVersion": UIDevice.current.systemVersion,
      "appVersion": app?["CFBundleShortVersionString"] as? String ?? "",
    ] as [String: Any?])
  }
}

extension TripViewer: @preconcurrency FlutterStreamHandler {
  func onListen(withArguments _: Any?, eventSink: @escaping FlutterEventSink) -> FlutterError? {
    sink = eventSink
    sendStatus()
    return nil
  }

  func onCancel(withArguments _: Any?) -> FlutterError? {
    sink = nil
    return nil
  }
}

struct Account: Codable {
  let username: String
  let displayName: String
  let employeeCode: String
  let refreshToken: String
}

/// Shown to the engineer as it is.
struct ApiFailure: Error {
  let message: String
  var status = 0
  var code: String?
}

/// Follows ApiClient.kt: one renewal of the access token when the server no longer accepts it.
@MainActor
final class ApiClient {
  private let baseUrl = Bundle.main.object(forInfoDictionaryKey: "ApiBaseUrl") as? String ?? ""
  private let session: URLSession = {
    let settings = URLSessionConfiguration.ephemeral
    settings.timeoutIntervalForRequest = 30
    return URLSession(configuration: settings)
  }()
  private var accessToken: String?
  private(set) var account: Account? = Keychain.load() {
    didSet { Keychain.save(account) }
  }

  func signIn(username: String, password: String) async throws {
    let name = username.trimmingCharacters(in: .whitespaces)
    let reply = try await object("/auth/token", ["username": name, "password": password])
    guard let refreshToken = reply["refresh_token"] as? String,
      let access = reply["access_token"] as? String
    else { throw unexpectedReply }
    guard let code = reply["employee_code"] as? String else {
      _ = try? await send("POST", "/auth/logout", ["refresh_token": refreshToken])
      throw ApiFailure(message: "This account is not set up as an engineer.")
    }
    accessToken = access
    account = Account(
      username: name.lowercased(), displayName: reply["display_name"] as? String ?? name,
      employeeCode: code, refreshToken: refreshToken)
  }

  func signOut() async {
    guard let token = account?.refreshToken else { return }
    account = nil
    accessToken = nil
    _ = try? await send("POST", "/auth/logout", ["refresh_token": token])
  }

  /// The reply as text; Flutter reads the JSON.
  func read(_ path: String) async throws -> String {
    let token: String
    if let accessToken { token = accessToken } else { token = try await refresh() }
    let data: Data
    do {
      data = try await send("GET", path, token: token)
    } catch let failure as ApiFailure where failure.status == 401 {
      data = try await send("GET", path, token: try await refresh())
    }
    return String(decoding: data, as: UTF8.self)
  }

  private func refresh() async throws -> String {
    let expired = ApiFailure(message: "Your sign-in has expired. Sign out and sign in again.")
    guard let account else { throw expired }
    do {
      let reply = try await object("/auth/refresh", ["refresh_token": account.refreshToken])
      guard let token = reply["access_token"] as? String else { throw unexpectedReply }
      accessToken = token
      return token
    } catch let failure as ApiFailure where failure.code == "INVALID_REFRESH_TOKEN" {
      throw expired
    }
  }

  private let unexpectedReply = ApiFailure(message: "Unexpected reply from the server.")

  private func object(_ path: String, _ body: [String: String]) async throws -> [String: Any] {
    let data = try await send("POST", path, body)
    guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
      throw unexpectedReply
    }
    return json
  }

  private func send(
    _ method: String, _ path: String, _ body: [String: String]? = nil, token: String? = nil
  ) async throws -> Data {
    guard let url = URL(string: baseUrl + path) else { throw unexpectedReply }
    var request = URLRequest(url: url)
    request.httpMethod = method
    request.setValue("application/json", forHTTPHeaderField: "Accept")
    if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
    if let body {
      request.setValue("application/json", forHTTPHeaderField: "Content-Type")
      request.httpBody = try JSONSerialization.data(withJSONObject: body)
    }
    let data: Data
    let response: URLResponse
    do {
      (data, response) = try await session.data(for: request)
    } catch {
      throw ApiFailure(message: "Cannot reach the server. Check your internet connection.")
    }
    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
    if (200..<300).contains(status) { return data }
    let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    let error = json?["error"] as? [String: Any]
    throw ApiFailure(
      message: error?["message"] as? String ?? "Server error (\(status))", status: status,
      code: error?["code"] as? String)
  }
}

/// Keeps the sign-in encrypted and on this iPhone only.
private enum Keychain {
  private static let item: [CFString: Any] = [
    kSecClass: kSecClassGenericPassword,
    kSecAttrService: "fieldtracker",
    kSecAttrAccount: "account",
  ]

  static func load() -> Account? {
    var found: CFTypeRef?
    let query = item.merging([kSecReturnData: true]) { $1 }
    guard SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess,
      let data = found as? Data
    else { return nil }
    return try? JSONDecoder().decode(Account.self, from: data)
  }

  static func save(_ account: Account?) {
    SecItemDelete(item as CFDictionary)
    guard let account, let data = try? JSONEncoder().encode(account) else { return }
    let values: [CFString: Any] = [
      kSecValueData: data,
      kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
    ]
    SecItemAdd(item.merging(values) { $1 } as CFDictionary, nil)
  }
}
