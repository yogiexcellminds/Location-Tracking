import CoreLocation
import XCTest

@testable import Runner

@MainActor
final class TrackerTests: XCTestCase {
  private var folder: URL!
  private var store: Store!
  private var location: FakeLocation!
  private var accounts: FakeAccounts!
  private var tracker: Tracker!

  override func setUp() async throws {
    folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    FakeServer.reset()
    accounts = FakeAccounts()
    try open()
    try store.set("device_id", "device-1")
  }

  override func tearDown() async throws { try? FileManager.default.removeItem(at: folder) }

  /// A new process with the same files.
  private func open() throws {
    store = try Store(folder: folder)
    location = FakeLocation()
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [FakeServer.self]
    let api = ApiClient(
      baseUrl: "https://server.test", accounts: accounts, configuration: configuration)
    tracker = Tracker(
      store: store, api: api, location: location,
      routes: RouteCache(folder: folder.appendingPathComponent("routes")),
      photos: Photos(
        waiting: folder.appendingPathComponent("photos"),
        copies: folder.appendingPathComponent("copies")))
  }

  private func send(_ at: Date, accuracy: Double = 8) {
    location.onLocation(place(at, accuracy: accuracy))
  }

  private func place(_ at: Date, accuracy: Double = 8) -> CLLocation {
    CLLocation(
      coordinate: .init(latitude: 18.52, longitude: 73.85), altitude: 560,
      horizontalAccuracy: accuracy, verticalAccuracy: -1, course: -1, speed: -1, timestamp: at)
  }

  private func stored(_ kind: Kind) throws -> [[String: Any]] {
    try store.next(owner: "asha", kind, limit: 1000).map(\.payload)
  }

  private func events() throws -> [String] {
    try stored(.event).compactMap { $0["event_type"] as? String }
  }

  func testASharedPictureReplacesTheOneBefore() throws {
    let first = try tracker.fileToShare(Data([1, 2]), name: "track-sales-run-2027-01-01.png")
    XCTAssertEqual(try Data(contentsOf: first), Data([1, 2]))
    let second = try tracker.fileToShare(Data([3]), name: "../track-sales-run-2027-01-02.png")
    XCTAssertEqual(second.deletingLastPathComponent(), first.deletingLastPathComponent())
    XCTAssertFalse(FileManager.default.fileExists(atPath: first.path))
    try FileManager.default.removeItem(at: second)
  }

  func testATripIsUploadedInOrder() async throws {
    try await tracker.startTracking("WALKING")
    let start = try XCTUnwrap(tracker.session)
    XCTAssertTrue(location.running)
    send(Date())
    try await tracker.stopTracking()
    XCTAssertFalse(location.running)
    await tracker.uploadNow()

    let paths = FakeServer.requests.map(\.path).filter { !$0.contains("device") }
    XCTAssertEqual(paths.first, "POST /auth/refresh")
    let first = try XCTUnwrap(paths.firstIndex(of: "POST /tracking/sessions"))
    let points = try XCTUnwrap(paths.firstIndex(of: "POST /locations/batch"))
    let end = try XCTUnwrap(paths.firstIndex(of: "PATCH /tracking/sessions/\(start.id)"))
    XCTAssertLessThan(first, points)
    XCTAssertLessThan(points, end)
    XCTAssertEqual(store.pendingCount("asha"), 0)

    let batch = try XCTUnwrap(FakeServer.requests.first { $0.path == "POST /locations/batch" })
    XCTAssertEqual(batch.body["session_id"] as? String, start.id)
    XCTAssertEqual(batch.body["device_id"] as? String, "device-1")
    let point = try XCTUnwrap((batch.body["records"] as? [[String: Any]])?.first)
    // iOS reports unknown values as negative numbers, which the server refuses.
    XCTAssertNil(point["speed_mps"])
    XCTAssertNil(point["bearing_deg"])
    XCTAssertNil(point["altitude_m"])
    XCTAssertEqual(point["accuracy_m"] as? Double, 8)
  }

  func testNothingIsLostOffline() async throws {
    FakeServer.offline = true
    try await tracker.startTracking("WALKING")
    send(Date())
    try await tracker.stopTracking()
    await tracker.uploadNow()
    XCTAssertEqual(try stored(.sessionStart).count, 1)
    XCTAssertEqual(try stored(.point).count, 1)
    XCTAssertEqual(try stored(.sessionEnd).count, 1)

    try open()
    FakeServer.offline = false
    await tracker.uploadNow()
    XCTAssertEqual(store.pendingCount("asha"), 0)
  }

  func testEachLocationIsSentAsItIsRecorded() async throws {
    try await tracker.startTracking("DRIVING")
    await tracker.uploadNow()
    let start = Date()
    for minute in 0..<3 {
      send(start.addingTimeInterval(Double(60 * minute)))
      for _ in 0..<100 where store.pendingCount("asha") > 0 {
        try await Task.sleep(nanoseconds: 20_000_000)
      }
      XCTAssertEqual(store.pendingCount("asha"), 0)
    }
    let paths = FakeServer.requests.map(\.path)
    XCTAssertEqual(paths.filter { $0 == "POST /locations/batch" }.count, 3)
    // Only a location is sent each time; the rest follows every five minutes.
    XCTAssertEqual(paths.filter { $0 == "POST /devices/heartbeat" }.count, 1)
  }

  func testARefusedRecordIsKeptAndDoesNotBlockTheRest() async throws {
    FakeServer.offline = true
    try await tracker.startTracking("DRIVING")
    send(Date())
    FakeServer.offline = false
    FakeServer.refusePoints = true
    await tracker.uploadNow()
    XCTAssertEqual(store.rejectedCount("asha"), 1)
    XCTAssertEqual(store.pendingCount("asha"), 0)
  }

  func testAWifiSignInPageIsNotASuccessfulUpload() async throws {
    FakeServer.page = true
    try await tracker.startTracking("DRIVING")
    send(Date())
    await tracker.uploadNow()
    XCTAssertEqual(try stored(.sessionStart).count, 1)
    XCTAssertEqual(try stored(.point).count, 1)
  }

  func testTheIntervalDecidesWhichLocationsAreKept() {
    let now = Date()
    let session = ActiveSession(
      id: "s", startedAt: now.addingTimeInterval(-600), intervalSeconds: 60)
    func due(_ seconds: Double, accuracy: Double = 8, last: Date?) -> Bool {
      Tracker.isDue(
        place(now.addingTimeInterval(seconds), accuracy: accuracy), session: session, last: last,
        now: now)
    }
    let last = now.addingTimeInterval(-60)
    XCTAssertTrue(due(0, last: last))
    XCTAssertTrue(due(-0.4, last: last))
    XCTAssertFalse(due(-2, last: last))
    XCTAssertFalse(due(0, accuracy: -1, last: last), "invalid")
    XCTAssertFalse(due(-601, last: nil), "from before the trip")
    XCTAssertFalse(due(0, accuracy: 900, last: last), "rough, wait for better")
    XCTAssertTrue(due(0, accuracy: 900, last: now.addingTimeInterval(-80)), "rough, waited")
    XCTAssertTrue(due(0, last: now.addingTimeInterval(3600)), "clock set back during the trip")
  }

  func testTrackingNeedsAlwaysAndPrecise() async throws {
    location.current.backgroundLocation = false
    do {
      try await tracker.startTracking("WALKING")
      XCTFail("started")
    } catch let failure as TrackerFailure {
      XCTAssertTrue(failure.message.contains("Always"))
    }
    XCTAssertNil(tracker.session)
  }

  func testChangedSettingsAreReportedOnce() async throws {
    FakeServer.offline = true
    try await tracker.startTracking("WALKING")
    location.current.anyLocation = false
    location.current.backgroundLocation = false
    location.current.preciseLocation = false
    await tracker.checkHealth("live")
    await tracker.checkHealth("live")
    XCTAssertEqual(try events(), ["TRACKING_STARTED", "LOCATION_PERMISSION_REVOKED"])
  }

  func testATripContinuesAfterTheAppWasClosed() async throws {
    FakeServer.offline = true
    try await tracker.startTracking("WALKING")
    let id = tracker.session?.id
    tracker.closing()
    try open()
    tracker.reconcile(phoneStartedAt: .distantPast)
    tracker.resumeIfActive()
    XCTAssertEqual(tracker.session?.id, id)
    XCTAssertTrue(location.running)
    XCTAssertEqual(try events().last, "APP_FORCE_STOPPED")
  }

  func testWhatEndedTheLastProcess() async throws {
    FakeServer.offline = true
    try await tracker.startTracking("WALKING")
    try open()
    tracker.reconcile(phoneStartedAt: .distantPast)
    XCTAssertEqual(try events(), ["TRACKING_STARTED"], "a quick restart, such as an update")

    try store.set("last_alive_at", encoding: Date(timeIntervalSinceNow: -600))
    // The trip must have started before that too.
    let old = ActiveSession(
      id: tracker.session!.id, startedAt: Date(timeIntervalSinceNow: -900), intervalSeconds: 60)
    try store.set("session", encoding: old)
    try open()
    tracker.reconcile(phoneStartedAt: .distantPast)
    XCTAssertEqual(try events().last, "TRACKING_INTERRUPTED")

    try open()
    tracker.reconcile(phoneStartedAt: Date(timeIntervalSinceNow: 1))
    XCTAssertEqual(try events().last, "DEVICE_REBOOTED")
  }

  func testSigningOutOfflineKeepsTheSignInUntilEverythingIsUploaded() async throws {
    FakeServer.offline = true
    try await tracker.startTracking("WALKING")
    try await tracker.signOut()
    XCTAssertEqual(tracker.status()["signedIn"] as? Bool, false)
    XCTAssertNotNil(accounts.account)

    FakeServer.offline = false
    await tracker.uploadNow()
    XCTAssertNil(accounts.account)
    XCTAssertEqual(FakeServer.requests.last?.path, "POST /auth/logout")
  }

  func testOneEngineersRecordsAreNotSentAsAnothers() async throws {
    try store.add(owner: "ravi", .log, id: "x", sessionId: nil, ["message": "x"])
    await tracker.uploadNow()
    XCTAssertEqual(store.othersPendingCount("asha"), 1)
    XCTAssertFalse(FakeServer.requests.contains { $0.path == "POST /application-logs/batch" })
  }

  func testAChosenIntervalWaitsForTheNextTrip() async throws {
    try store.set("interval_options", encoding: [5, 60])
    try await tracker.startTracking("WALKING")
    try tracker.chooseInterval(5)
    XCTAssertEqual(tracker.status()["intervalSeconds"] as? Int, 60)
    try await tracker.stopTracking()
    try await tracker.startTracking("WALKING")
    XCTAssertEqual(tracker.session?.intervalSeconds, 5)
  }

  func testOnFootTheMostAccurateReadingOfEachIntervalIsSaved() async throws {
    FakeServer.offline = true
    try store.set("foot_interval_seconds", encoding: 10)
    try store.set("chosen_interval_asha", encoding: 300)
    try await tracker.startTracking("RUNNING")
    let start = try XCTUnwrap(tracker.session)
    XCTAssertEqual(start.intervalSeconds, 10)
    func read(_ second: Double, _ accuracy: Double) {
      send(start.startedAt.addingTimeInterval(second), accuracy: accuracy)
    }
    for (second, accuracy) in [(-60, 2), (1, 40), (3, 12), (5, -1), (7, 25)] {
      read(Double(second), Double(accuracy))
    }
    XCTAssertEqual(try stored(.point).count, 0, "the interval is not over")
    read(11, 30)
    read(9, 3)  // Late: its interval has a point already.
    read(15, 8)
    try await tracker.stopTracking()
    XCTAssertEqual(try stored(.point).compactMap { $0["accuracy_m"] as? Double }, [12, 8])

    try await tracker.startTracking("DRIVING")
    XCTAssertEqual(tracker.session?.intervalSeconds, 300)
    send(Date(), accuracy: 20)
    XCTAssertNotNil(tracker.status()["lastPointAt"] as? Int, "driving saves the first one at once")
  }

  func testTheEngineerAgreesToTheLocationNoticeOnce() throws {
    XCTAssertEqual(tracker.status()["noticeAccepted"] as? Bool, false)
    try tracker.acceptNotice()
    XCTAssertEqual(tracker.status()["noticeAccepted"] as? Bool, true)
  }

  func testTheWayOfTravellingBelongsToTheTripAndIsOfferedAgain() async throws {
    XCTAssertNil(tracker.status()["travelMode"] as? String)
    try await tracker.startTracking("DRIVING")
    await tracker.uploadNow()
    let start = FakeServer.requests.first { $0.path == "POST /tracking/sessions" }
    XCTAssertEqual(start?.body["travel_mode"] as? String, "DRIVING")
    try await tracker.stopTracking()
    XCTAssertEqual(tracker.status()["travelMode"] as? String, "DRIVING")
    do {
      try await tracker.startTracking("FLYING")
      XCTFail("an unknown way of travelling was accepted")
    } catch is TrackerFailure {}
    XCTAssertNil(tracker.session)
  }

  func testATripStartedByAnOlderBuildGoesOn() throws {
    let old = #"{"id":"s","startedAt":0,"intervalSeconds":60}"#
    XCTAssertNil(try JSONDecoder().decode(ActiveSession.self, from: Data(old.utf8)).travelMode)
  }

  func testASignInFromTheFirstBuildStillWorks() throws {
    let old = #"{"username":"a","displayName":"A","employeeCode":"1","refreshToken":"r"}"#
    XCTAssertFalse(try JSONDecoder().decode(Account.self, from: Data(old.utf8)).isSignedOut)
  }

  func testAFinishedRouteIsKeptUntilItChangesOrTheEngineerSignsOut() async throws {
    func requests() -> Int { FakeServer.requests.filter { $0.path.hasSuffix("/route") }.count }
    _ = try await tracker.tripRoute("t", version: nil)
    let first = try await tracker.tripRoute("t", version: "v1")
    XCTAssertEqual(requests(), 2, "a trip in progress is not kept")
    let again = try await tracker.tripRoute("t", version: "v1")
    XCTAssertEqual(again, first)
    XCTAssertEqual(requests(), 2)
    _ = try await tracker.tripRoute("t", version: "v2")
    XCTAssertEqual(requests(), 3)
    try await tracker.signOut()
    XCTAssertFalse(
      FileManager.default.fileExists(atPath: folder.appendingPathComponent("routes").path))
  }

  func testUploadDelaysGrowToHalfAnHour() {
    XCTAssertEqual(Tracker.uploadDelay(0, savingBattery: false), 0)
    XCTAssertEqual(Tracker.uploadDelay(0, savingBattery: true), 300)
    XCTAssertTrue((15...30).contains(Tracker.uploadDelay(1, savingBattery: false)))
    XCTAssertTrue((900...1800).contains(Tracker.uploadDelay(50, savingBattery: true)))
  }

  func testOnlyALowBatteryThatIsNotChargingIsSaved() {
    XCTAssertTrue(Tracker.isSavingBattery(percent: 19, charging: false))
    XCTAssertFalse(Tracker.isSavingBattery(percent: 19, charging: true))
    XCTAssertFalse(Tracker.isSavingBattery(percent: 20, charging: false))
    XCTAssertFalse(Tracker.isSavingBattery(percent: nil, charging: false))
  }

  func testThePhoneStartedInThePast() {
    XCTAssertLessThan(Phone.startedAt, Date())
  }

  // MARK: Names and photos

  private let trip = "11111111-2222-3333-4444-555555555555"
  private let jpeg = Data(repeating: 7, count: 40_000)

  private func photoCalls() -> [String] {
    FakeServer.requests.map(\.path).filter { $0.contains("/photo") }
  }

  /// The uploads the tracker starts by itself have to come to rest.
  private func untilNothingWaits() async throws {
    for _ in 0..<200 where !store.extras("asha").isEmpty {
      try await Task.sleep(nanoseconds: 20_000_000)
    }
    XCTAssertTrue(store.extras("asha").isEmpty)
  }

  func testAPhotoAddedOfflineIsUploadedOnce() async throws {
    FakeServer.offline = true
    try tracker.addPhoto(tripId: trip, jpeg)
    let offline = await tracker.uploadExtras()
    XCTAssertEqual(offline, .retry)
    let id = try XCTUnwrap(store.extras("asha").first).id
    // The first "process" also tries by itself, which must be over before it is replaced.
    try await Task.sleep(nanoseconds: 200_000_000)

    try open()
    var shown = try await tracker.photo(id, small: true)
    XCTAssertEqual(shown, jpeg)
    FakeServer.offline = false
    await tracker.uploadExtras()
    await tracker.uploadExtras()
    try await untilNothingWaits()
    XCTAssertEqual(Set(photoCalls()), ["PUT /mobile/trips/\(trip)/photos/\(id)"])
    XCTAssertEqual(photoCalls().count, 1)
    // Still shown without asking the server.
    FakeServer.offline = true
    shown = try await tracker.photo(id, small: false)
    XCTAssertEqual(shown, jpeg)
  }

  func testLocationsGoFirstAndAFailingPhotoDoesNotHoldThemUp() async throws {
    try await tracker.startTracking("DRIVING")
    await tracker.uploadNow()
    FakeServer.photoStatus = 502
    FakeServer.requests = []
    FakeServer.offline = true
    send(Date())
    try tracker.addPhoto(tripId: trip, jpeg)
    FakeServer.offline = false
    let first = await tracker.uploadExtras()
    XCTAssertEqual(first, .retry)
    let paths = FakeServer.requests.map(\.path)
    let point = try XCTUnwrap(paths.firstIndex(of: "POST /locations/batch"))
    let photo = try XCTUnwrap(paths.firstIndex { $0.contains("/photos/") })
    XCTAssertLessThan(point, photo)

    send(Date().addingTimeInterval(60))
    await tracker.uploadNow()
    XCTAssertEqual(store.pendingCount("asha"), 0)
    XCTAssertEqual(store.extras("asha").count, 1)
  }

  func testARefusedPhotoSaysWhyAndCanBeTriedAgain() async throws {
    FakeServer.photoStatus = 409
    try tracker.addPhoto(tripId: trip, jpeg)
    await tracker.uploadExtras()
    XCTAssertEqual(store.extras("asha").first?.error, "A trip has at most 10 photos.")
    FakeServer.photoStatus = 204
    tracker.retryExtras()
    try await untilNothingWaits()
  }

  func testOnlyTheLastNameAndProfilePictureAreSent() async throws {
    FakeServer.offline = true
    for name in ["One", "Two"] { try tracker.renameTrip(trip, name) }
    for _ in 0..<2 { try tracker.addPhoto(tripId: nil, jpeg) }
    XCTAssertEqual(store.extras("asha").map(\.kind), [.tripName, .profilePhoto])
    let picture = store.extras("asha")[1].id
    FakeServer.offline = false
    await tracker.uploadExtras()
    try await untilNothingWaits()
    let names = FakeServer.requests.compactMap { $0.body["name"] as? String }
    XCTAssertEqual(names, ["Two"])
    XCTAssertEqual(tracker.status()["photoId"] as? String, picture)
    try tracker.removeProfilePhoto()
    try await untilNothingWaits()
    XCTAssertNil(store.text("photo_id"))
  }

  func testASignOutWaitsForThePhotos() async throws {
    FakeServer.photoStatus = 502
    try tracker.addPhoto(tripId: trip, jpeg)
    await tracker.uploadExtras()
    try await tracker.signOut()
    XCTAssertNotNil(accounts.account)
    FakeServer.photoStatus = 204
    await tracker.uploadExtras()
    XCTAssertNil(accounts.account)
  }

  func testTripsOpenWithoutAConnection() async throws {
    _ = try await tracker.trips(offset: 0)
    FakeServer.offline = true
    let answer = Data(try await tracker.trips(offset: 0).utf8)
    let json = try XCTUnwrap(JSONSerialization.jsonObject(with: answer) as? [String: Any])
    XCTAssertEqual(json["offline"] as? Bool, true)
    try await tracker.startTracking("WALKING")
    try await tracker.stopTracking()
    let recent = try XCTUnwrap(tracker.status()["recentTrips"] as? String)
    XCTAssertTrue(recent.contains("endedAt"))
  }

  func testAnAdministratorSignsInWithoutBecomingPartOfTracking() async throws {
    FakeServer.role = "ADMIN"
    try await tracker.signIn(username: "Boss", password: "pw")
    XCTAssertEqual(tracker.status()["role"] as? String, "ADMIN")
    XCTAssertNil(tracker.status()["employeeCode"] as? String)
    do {
      try await tracker.startTracking("DRIVING")
      XCTFail("an administrator is not tracked")
    } catch is TrackerFailure {}
    XCTAssertThrowsError(try tracker.renameTrip("trip", "Name"))
    tracker.log("ERROR", "TEST", "Not kept")
    await tracker.uploadNow()
    XCTAssertEqual(store.pendingCount("boss"), 0)
    XCTAssertEqual(FakeServer.requests.map(\.path), ["POST /auth/token"])

    try open()
    let answer = try await tracker.portal("GET", "/me", nil)
    XCTAssertTrue(answer.contains("ADMIN"))
  }

  func testAnAdministratorSignsOutWithoutAConnection() async throws {
    FakeServer.role = "MANAGER"
    try await tracker.signIn(username: "Boss", password: "pw")
    let file = try await tracker.export("{}", name: "../daily.csv")
    XCTAssertEqual(file.deletingLastPathComponent().lastPathComponent, "exports")
    XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
    FakeServer.offline = true
    try await tracker.signOut()
    XCTAssertNil(accounts.account)
    XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
  }

  func testOnlyKnownRolesMaySignIn() async throws {
    accounts.account = nil
    do {
      try await tracker.signIn(username: "Boss", password: "pw")
      XCTFail("the server did not tell a role")
    } catch is TrackerFailure {}
    XCTAssertNil(accounts.account)
  }

  func testAnEngineerCannotUseThePagesOfAdministrators() async throws {
    do {
      _ = try await tracker.portal("GET", "/me", nil)
      XCTFail("an engineer is not an administrator")
    } catch is TrackerFailure {}
  }

  func testTripsOfChosenDatesAreNotTakenForTheLatest() async throws {
    _ = try await tracker.trips(offset: 0)
    _ = try await tracker.trips(offset: 0, from: "2026-12-01", to: "2026-12-02")
    FakeServer.offline = true
    _ = try await tracker.trips(offset: 0)
    do {
      _ = try await tracker.trips(offset: 0, from: "2026-12-01", to: "2026-12-02")
      XCTFail("there is no copy of these")
    } catch is TrackerFailure {}
  }

  func testAPhotoIsDrawnAsASmallJpeg() throws {
    let noise = Data((0..<1600 * 1200 * 4).map { _ in UInt8.random(in: 0...255) })
    let drawn = try XCTUnwrap(Photos.jpeg(rgba: noise, width: 1600, height: 1200))
    let image = try XCTUnwrap(UIImage(data: drawn))
    XCTAssertEqual(image.size, CGSize(width: 1600, height: 1200))
    let flat = Data(repeating: 200, count: 1600 * 1200 * 4)
    XCTAssertLessThan(
      try XCTUnwrap(Photos.jpeg(rgba: flat, width: 1600, height: 1200)).count, 900_000)
    XCTAssertNil(Photos.jpeg(rgba: flat, width: 10, height: 10))
  }
}

@MainActor
private final class FakeLocation: LocationSource {
  var running = false
  var onLocation: (CLLocation) -> Void = { _ in }
  var onSettingsChanged: () -> Void = {}
  var current = Health()
  func start() { running = true }
  func stop() { running = false }
  func health() async -> Health { current }
}

@MainActor
private final class FakeAccounts: AccountStore {
  var account: Account? = Account(
    username: "asha", displayName: "Asha", employeeCode: "SE-1", refreshToken: "refresh")
  func load() -> Account? { account }
  func save(_ account: Account?) { self.account = account }
}

/// Answers as the backend does, and remembers what it was sent.
private final class FakeServer: URLProtocol {
  nonisolated(unsafe) static var requests: [(path: String, body: [String: Any])] = []
  nonisolated(unsafe) static var offline = false
  nonisolated(unsafe) static var page = false
  nonisolated(unsafe) static var refusePoints = false
  nonisolated(unsafe) static var photoStatus = 204
  /// Of an account that is not an engineer.
  nonisolated(unsafe) static var role: String?

  static func reset() {
    requests = []
    offline = false
    page = false
    refusePoints = false
    photoStatus = 204
    role = nil
  }

  override class func canInit(with _: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func stopLoading() {}

  override func startLoading() {
    DispatchQueue.main.async { self.answer() }
  }

  private func answer() {
    if Self.offline {
      client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
      return
    }
    let path = "\(request.httpMethod!) \(request.url!.path)"
    let body = Self.json(request.httpBodyStream)
    Self.requests.append((path, body))
    var reply: [String: Any] = [:]
    switch path {
    case "POST /auth/refresh": reply = ["access_token": "access"]
    case "POST /auth/token":
      reply = ["access_token": "access", "refresh_token": "new", "display_name": "Boss"]
      if let role = Self.role { reply["role"] = role }
    case "GET /me": reply = ["role": Self.role ?? ""]
    case "GET /mobile/configuration":
      reply = ["interval_seconds": 60, "interval_options": [5, 60]]
    default:
      let records = body["records"] as? [[String: Any]] ?? []
      let refused = Self.refusePoints && path == "POST /locations/batch"
      reply = [
        "results": records.map {
          [
            "client_record_id": $0["client_record_id"] ?? "",
            "status": refused ? "REJECTED" : "ACCEPTED", "reason": "test",
          ]
        }
      ]
    }
    let page = Data("<html>Sign in to this Wi-Fi</html>".utf8)
    let empty = path.hasPrefix("PUT ") || path.hasPrefix("DELETE ")
    if path.hasPrefix("PUT "), Self.photoStatus == 409 {
      reply = ["error": ["code": "TOO_MANY_PHOTOS", "message": "A trip has at most 10 photos."]]
    }
    let data = Self.page ? page : try! JSONSerialization.data(withJSONObject: reply)
    let response = HTTPURLResponse(
      url: request.url!, statusCode: Self.page ? 200 : empty ? Self.photoStatus : 200,
      httpVersion: nil, headerFields: nil)!
    client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    client?.urlProtocol(self, didLoad: data)
    client?.urlProtocolDidFinishLoading(self)
  }

  private static func json(_ stream: InputStream?) -> [String: Any] {
    guard let stream else { return [:] }
    stream.open()
    defer { stream.close() }
    var data = Data()
    var buffer = [UInt8](repeating: 0, count: 65536)
    while case let count = stream.read(&buffer, maxLength: buffer.count), count > 0 {
      data.append(buffer, count: count)
    }
    return (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
  }
}
