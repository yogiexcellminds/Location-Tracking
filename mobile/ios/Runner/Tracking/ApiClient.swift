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
  /// For photos, which take minutes on a slow connection.
  private let transfers: URLSession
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
    let patient = configuration.copy() as! URLSessionConfiguration
    patient.timeoutIntervalForResource = 900
    transfers = URLSession(configuration: patient)
    account = accounts.load()
  }

  /// Nil if the account can do nothing in this app.
  func signIn(username: String, password: String) async throws -> Account? {
    let name = username.trimmingCharacters(in: .whitespacesAndNewlines)
    let reply = try await object(
      "POST", "/auth/token", ["username": name, "password": password])
    guard let refreshToken = reply["refresh_token"] as? String,
      let access = reply["access_token"] as? String
    else { throw unexpected(200) }
    let code = reply["employee_code"] as? String
    let role = reply["role"] as? String
    // An older server does not tell the role.
    guard code != nil || role == "ADMIN" || role == "MANAGER" else {
      try? await signOut(refreshToken)
      return nil
    }
    accessToken = access
    return Account(
      username: name.lowercased(), displayName: reply["display_name"] as? String ?? name,
      employeeCode: code, refreshToken: refreshToken, role: role)
  }

  func signOut(_ refreshToken: String) async throws {
    _ = try await send("POST", "/auth/logout", ["refresh_token": refreshToken])
    accessToken = nil
  }

  /// The next request needs an account again.
  func forgetAccess() { accessToken = nil }

  /// A report as a file.
  func export(_ body: [String: Any]) async throws -> Data {
    try await withToken { token in
      var request = try self.request("POST", "/exports", token: token)
      request.setValue("application/json", forHTTPHeaderField: "Content-Type")
      request.httpBody = try JSONSerialization.data(withJSONObject: body)
      let (data, response) = try await answer {
        try await transfers.data(for: request, delegate: NoRedirects())
      }
      let status = try check(data, response)
      // A Wi-Fi sign-in page is not a report.
      guard let type = response.mimeType, type != "text/html" else { throw unexpected(status) }
      return data
    }
  }

  /// Sends an authenticated request, renewing the access token once if it has expired.
  func call(
    _ method: String, _ path: String, _ body: [String: Any]? = nil, key: String? = nil
  ) async throws -> Data {
    try await withToken { try await send(method, path, body, token: $0, key: key) }
  }

  private func withToken<T>(_ request: (String) async throws -> T) async throws -> T {
    let token: String
    if let accessToken { token = accessToken } else { token = try await refresh() }
    do {
      return try await request(token)
    } catch ApiFailure.refused(status: 401, _, _) {
      return try await request(try await refresh())
    }
  }

  /// `onProgress` gets how much has gone, from 0 to 1.
  func upload(_ path: String, jpeg: Data, onProgress: @escaping @MainActor (Double) -> Void)
    async throws
  {
    try await withToken { token in
      var request = try self.request("PUT", path, token: token)
      request.setValue("image/jpeg", forHTTPHeaderField: "Content-Type")
      let (data, response) = try await answer {
        try await transfers.upload(for: request, from: jpeg, delegate: Progress(onProgress))
      }
      // A Wi-Fi sign-in page answers with 200 as well.
      if try check(data, response) != 204 { throw unexpected(200) }
    }
  }

  func download(_ path: String) async throws -> Data {
    try await withToken { token in
      let request = try self.request("GET", path, token: token)
      let (data, response) = try await answer {
        try await transfers.data(for: request, delegate: NoRedirects())
      }
      let status = try check(data, response)
      guard response.mimeType?.hasPrefix("image/") == true else { throw unexpected(status) }
      return data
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
    var request = try self.request(method, path, token: token)
    if let key { request.setValue(key, forHTTPHeaderField: "Idempotency-Key") }
    if let body {
      request.setValue("application/json", forHTTPHeaderField: "Content-Type")
      request.httpBody = try JSONSerialization.data(withJSONObject: body)
    }
    let (data, response) = try await answer { try await session.data(for: request) }
    if try check(data, response) == 204 { return Data("{}".utf8) }
    // A Wi-Fi sign-in page must not be mistaken for a successful upload.
    _ = try parse(data)
    return data
  }

  private func request(_ method: String, _ path: String, token: String?) throws -> URLRequest {
    guard let url = URL(string: baseUrl + path) else { throw unexpected(0) }
    var request = URLRequest(url: url)
    request.httpMethod = method
    request.setValue("application/json", forHTTPHeaderField: "Accept")
    if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
    return request
  }

  private func answer<T>(_ ask: () async throws -> T) async throws -> T {
    do { return try await ask() } catch { throw ApiFailure.offline }
  }

  /// The status, if the request succeeded.
  private func check(_ data: Data, _ response: URLResponse) throws -> Int {
    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
    if (200..<300).contains(status) { return status }
    let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    guard let error = json?["error"] as? [String: Any] else { throw unexpected(status) }
    throw ApiFailure.refused(
      status: status, code: error["code"] as? String,
      message: error["message"] as? String ?? "Server error (\(status))")
  }
}

private final class Progress: NoRedirects, @unchecked Sendable {
  private let report: @MainActor (Double) -> Void

  init(_ report: @escaping @MainActor (Double) -> Void) { self.report = report }

  func urlSession(
    _: URLSession, task _: URLSessionTask, didSendBodyData _: Int64, totalBytesSent: Int64,
    totalBytesExpectedToSend: Int64
  ) {
    guard totalBytesExpectedToSend > 0 else { return }
    let sent = Double(totalBytesSent) / Double(totalBytesExpectedToSend)
    Task { @MainActor [report] in report(sent) }
  }
}

private class NoRedirects: NSObject, URLSessionTaskDelegate {
  func urlSession(
    _: URLSession, task _: URLSessionTask, willPerformHTTPRedirection _: HTTPURLResponse,
    newRequest _: URLRequest
  ) async -> URLRequest? { nil }
}
