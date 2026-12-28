import Foundation

enum ApiFailure: Error {
  /// No network, or it dropped. Expected in the field.
  case offline
  /// The engineer has to sign in again before anything more can be uploaded.
  case signInRequired
  /// The server answered with an error. `code` is nil when the answer did not come from our API.
  case refused(status: Int, code: String?, message: String)
}

/// Follows ApiClient.kt: one renewal of the access token when the server no longer accepts it.
@MainActor
final class ApiClient {
  private let baseUrl: String
  private let session: URLSession
  private let accounts: AccountStore
  private var accessToken: String?

  var account: Account? {
    didSet { if account != oldValue { accounts.save(account) } }
  }

  init(baseUrl: String, accounts: AccountStore, configuration: URLSessionConfiguration = .ephemeral)
  {
    self.baseUrl = baseUrl
    self.accounts = accounts
    configuration.timeoutIntervalForRequest = 30
    configuration.timeoutIntervalForResource = 60
    session = URLSession(configuration: configuration, delegate: NoRedirects(), delegateQueue: nil)
    account = accounts.load()
  }

  /// Nil if the account belongs to nobody who records trips.
  func signIn(username: String, password: String) async throws -> Account? {
    let name = username.trimmingCharacters(in: .whitespacesAndNewlines)
    let reply = try await object(
      "POST", "/auth/token", ["username": name, "password": password])
    guard let refreshToken = reply["refresh_token"] as? String,
      let access = reply["access_token"] as? String
    else { throw unexpected(200) }
    guard let code = reply["employee_code"] as? String else {
      try? await signOut(refreshToken)
      return nil
    }
    accessToken = access
    return Account(
      username: name.lowercased(), displayName: reply["display_name"] as? String ?? name,
      employeeCode: code, refreshToken: refreshToken)
  }

  func signOut(_ refreshToken: String) async throws {
    _ = try await send("POST", "/auth/logout", ["refresh_token": refreshToken])
    accessToken = nil
  }

  /// Sends an authenticated request, renewing the access token once if it has expired.
  func call(
    _ method: String, _ path: String, _ body: [String: Any]? = nil, key: String? = nil
  ) async throws -> Data {
    let token: String
    if let accessToken { token = accessToken } else { token = try await refresh() }
    do {
      return try await send(method, path, body, token: token, key: key)
    } catch ApiFailure.refused(status: 401, _, _) {
      return try await send(method, path, body, token: try await refresh(), key: key)
    }
  }

  func callObject(
    _ method: String, _ path: String, _ body: [String: Any]? = nil, key: String? = nil
  ) async throws -> [String: Any] {
    try parse(try await call(method, path, body, key: key))
  }

  private func refresh() async throws -> String {
    guard let account else { throw ApiFailure.signInRequired }
    do {
      let reply = try await object(
        "POST", "/auth/refresh", ["refresh_token": account.refreshToken])
      guard let token = reply["access_token"] as? String else { throw unexpected(200) }
      accessToken = token
      return token
    } catch ApiFailure.refused(_, code: "INVALID_REFRESH_TOKEN", _) {
      throw ApiFailure.signInRequired
    }
  }

  private func unexpected(_ status: Int) -> ApiFailure {
    .refused(status: status, code: nil, message: "Unexpected reply from the server (\(status))")
  }

  private func parse(_ data: Data) throws -> [String: Any] {
    guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
      throw unexpected(200)
    }
    return json
  }

  private func object(_ method: String, _ path: String, _ body: [String: Any]) async throws
    -> [String: Any]
  {
    try parse(try await send(method, path, body))
  }

  private func send(
    _ method: String, _ path: String, _ body: [String: Any]?, token: String? = nil,
    key: String? = nil
  ) async throws -> Data {
    guard let url = URL(string: baseUrl + path) else { throw unexpected(0) }
    var request = URLRequest(url: url)
    request.httpMethod = method
    request.setValue("application/json", forHTTPHeaderField: "Accept")
    if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
    if let key { request.setValue(key, forHTTPHeaderField: "Idempotency-Key") }
    if let body {
      request.setValue("application/json", forHTTPHeaderField: "Content-Type")
      request.httpBody = try JSONSerialization.data(withJSONObject: body)
    }
    let data: Data
    let response: URLResponse
    do {
      (data, response) = try await session.data(for: request)
    } catch {
      throw ApiFailure.offline
    }
    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
    if status == 204 { return Data("{}".utf8) }
    if (200..<300).contains(status) {
      // A Wi-Fi sign-in page must not be mistaken for a successful upload.
      _ = try parse(data)
      return data
    }
    let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    guard let error = json?["error"] as? [String: Any] else { throw unexpected(status) }
    throw ApiFailure.refused(
      status: status, code: error["code"] as? String,
      message: error["message"] as? String ?? "Server error (\(status))")
  }
}

private final class NoRedirects: NSObject, URLSessionTaskDelegate {
  func urlSession(
    _: URLSession, task _: URLSessionTask, willPerformHTTPRedirection _: HTTPURLResponse,
    newRequest _: URLRequest
  ) async -> URLRequest? { nil }
}
