import Foundation
import StockPlanShared
import XCTest
@testable import financeplan

private let ready = MarketMoodResponse(
  status: "ready", score: 62, band: .greed, asOf: "2026-12-24",
  comparisons: [.init(period: "previous_close", score: 54, band: .neutral), .init(period: "decade", score: 1, band: .fear)],
  inputs: [.init(key: "volatility", score: 99), .init(key: "options", score: 1)]
)

private final class MarketMoodServiceStub: MarketMoodServicing, @unchecked Sendable {
  var moodResult: Result<MarketMoodResponse, any Error> = .success(ready)
  var preferences = MarketMoodNotificationPreferences(enabled: false, language: "en")
  var readError: (any Error)?
  var updateError: (any Error)?
  private(set) var updates: [MarketMoodNotificationPreferences] = []

  func mood() async throws -> MarketMoodResponse { try moodResult.get() }

  var beforeAnswer: (@MainActor () -> Void)?

  func notificationPreferences() async throws -> MarketMoodNotificationPreferences {
    beforeAnswer?()
    if let readError { throw readError }
    return preferences
  }

  func updateNotificationPreferences(enabled: Bool, language: String) async throws -> MarketMoodNotificationPreferences {
    if let updateError { throw updateError }
    preferences = .init(enabled: enabled, language: language)
    updates.append(preferences)
    return preferences
  }
}

@MainActor
final class MarketMoodModelTests: XCTestCase {
  func testReadyAnswerKeepsKnownPeriodsAndInputsOnly() throws {
    let model = try XCTUnwrap(MarketMoodModel(ready))
    XCTAssertEqual(model.score, 62)
    XCTAssertEqual(model.band, MarketMoodModel.title(.greed, score: 62))
    XCTAssertEqual(model.comparisons.map(\.score), [54])
    XCTAssertEqual(model.inputs.map(\.score), [99])
  }

  func testNoModelWithoutAUsableScore() {
    XCTAssertNil(MarketMoodModel(.init(status: "pending")))
    XCTAssertNil(MarketMoodModel(.init(status: "ready")))
    XCTAssertNil(MarketMoodModel(.init(status: "ready", score: 140, band: .greed)))
    XCTAssertEqual(MarketMoodModel(.init(status: "ready", score: 0, band: .extremeFear))?.score, 0)
  }

  func testUnknownBandFallsBackToTheScoresOwn() {
    XCTAssertEqual(MarketMoodModel(.init(status: "ready", score: 90, band: .unknown))?.band, MarketMoodModel.title(.extremeGreed, score: 90))
  }

  func testSegmentsFollowTheServersBands() {
    let segments = [24, 25, 44, 45, 55, 56, 75, 76].map { MarketMoodModel(.init(status: "ready", score: $0))?.segment }
    XCTAssertEqual(segments, [0, 1, 1, 2, 2, 3, 3, 4])
  }

  func testDayLabelIsTheSessionDay() {
    XCTAssertEqual(MarketMoodModel.dayLabel("2026-12-24", locale: Locale(identifier: "en_GB")), "24 Dec 2026")
    XCTAssertNil(MarketMoodModel.dayLabel("soon", locale: Locale(identifier: "en")))
  }

  func testAFailureKeepsTheReadingAndA404RemovesIt() async {
    let service = MarketMoodServiceStub()
    let viewModel = MarketMoodViewModel(service: service)
    await viewModel.load()
    XCTAssertEqual(viewModel.mood?.score, 62)

    service.moodResult = .failure(URLError(.notConnectedToInternet))
    await viewModel.load()
    XCTAssertEqual(viewModel.mood?.score, 62)

    service.moodResult = .failure(MarketMoodHTTPClient.Error.makeStatus(404, message: "Not Found"))
    await viewModel.load()
    XCTAssertNil(viewModel.mood)
  }
}

@MainActor
final class MarketMoodAlertsStoreTests: XCTestCase {
  func testNoSwitchWhileTheServerSays404() async {
    let service = MarketMoodServiceStub()
    let store = MarketMoodAlertsStore(service: service, ensurePushOptIn: { true })
    await store.load(language: "en")
    XCTAssertTrue(store.isAvailable)

    service.readError = MarketMoodHTTPClient.Error.makeStatus(404, message: "Not Found")
    await store.load(language: "en")
    XCTAssertFalse(store.isAvailable)
  }

  func testTurningOnAsksForPushThenWritesTheLanguage() async {
    let service = MarketMoodServiceStub()
    let store = MarketMoodAlertsStore(service: service, ensurePushOptIn: { true })
    await store.setEnabled(true, language: "pt-PT")
    XCTAssertEqual(service.updates, [.init(enabled: true, language: "pt-PT")])
    XCTAssertTrue(store.isEnabled)
  }

  func testDeclinedPushAndFailedWriteLeaveTheSwitchOff() async {
    let service = MarketMoodServiceStub()
    let declined = MarketMoodAlertsStore(service: service, ensurePushOptIn: { false })
    await declined.setEnabled(true, language: "en")
    XCTAssertFalse(declined.isEnabled)
    XCTAssertTrue(service.updates.isEmpty)

    service.updateError = URLError(.notConnectedToInternet)
    let failed = MarketMoodAlertsStore(service: service, ensurePushOptIn: { true })
    await failed.setEnabled(true, language: "en")
    XCTAssertFalse(failed.isEnabled)
    XCTAssertNotNil(failed.errorMessage)
  }

  func testAnAnswerFromBeforeSignOutIsDropped() async {
    let service = MarketMoodServiceStub()
    service.preferences = .init(enabled: true, language: "en")
    let store = MarketMoodAlertsStore(service: service, ensurePushOptIn: { true })
    service.beforeAnswer = { store.reset() }
    await store.load(language: "en")
    XCTAssertFalse(store.isEnabled)
    XCTAssertFalse(store.isAvailable)
    XCTAssertFalse(store.isLoading)
    XCTAssertNil(store.serverLanguage)
  }

  func testPushesFollowTheAppLanguageOnlyWhileOn() async {
    let service = MarketMoodServiceStub()
    let store = MarketMoodAlertsStore(service: service, ensurePushOptIn: { true })
    await store.load(language: "en")
    await store.languageChanged(to: "pt-PT")
    XCTAssertTrue(service.updates.isEmpty)

    await store.setEnabled(true, language: "en")
    await store.languageChanged(to: "pt-PT")
    XCTAssertEqual(service.updates.last, .init(enabled: true, language: "pt-PT"))
  }
}

@MainActor
final class MarketMoodRoutingTests: XCTestCase {
  /// The backend's payload (`push.MarketMood`).
  private let payload: [AnyHashable: Any] = [
    "aps": ["alert": ["title": "Market mood", "body": "Fear"], "category": "MARKET_MOOD", "thread-id": "market-mood"],
    "type": "market_mood", "band": "fear", "sessionDate": "2026-12-24", "deepLink": "financeplan://market/mood"
  ]

  func testThePushRoutesToMarketMood() {
    XCTAssertEqual(PushNotificationPayloadParser.parse(userInfo: payload)?.kind, .marketMood)
    XCTAssertEqual(PushNotificationPayloadParser.parse(userInfo: ["type": "market_mood"])?.kind, .marketMood)
    XCTAssertEqual(
      PushNotificationPayloadParser.parse(userInfo: ["deepLink": "financeplan://market/mood"])?.kind, .marketMood)
  }

  func testBriefAndMoodLinksDoNotMix() throws {
    let mood = try XCTUnwrap(URL(string: "financeplan://market/mood"))
    let brief = try XCTUnwrap(URL(string: "financeplan://market/brief"))
    XCTAssertTrue(MarketMoodDeepLink.matches(mood))
    XCTAssertFalse(MarketMoodDeepLink.matches(brief))
    XCTAssertNil(MarketBriefDeepLink.parse(mood))
    XCTAssertFalse(MarketMoodDeepLink.matches(try XCTUnwrap(URL(string: "https://norviq.org/market/mood"))))
  }
}

/// Every string the feature shows has a pt-PT translation, read from its sources.
final class MarketMoodStringsTests: XCTestCase {
  func testEveryStringHasPortuguese() throws {
    let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    let data = try Data(contentsOf: repo.appendingPathComponent("financeplan/Localizable.xcstrings"))
    let catalog = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    let strings = try XCTUnwrap(catalog["strings"] as? [String: [String: Any]])
    let translated = Set(strings.filter { entry in
      let pt = (entry.value["localizations"] as? [String: Any])?["pt-PT"] as? [String: Any]
      return !(((pt?["stringUnit"] as? [String: Any])?["value"] as? String) ?? "").isEmpty
    }.map { CadenceStringsTests.normalized($0.key) })

    let folder = repo.appendingPathComponent("financeplan/Features/MarketMood")
    // Looked up from variables, so the source scan cannot see these.
    let model = try XCTUnwrap(MarketMoodModel(.init(
      status: "ready", score: 50,
      comparisons: ["previous_close", "week", "month", "year"].map { .init(period: $0, score: 50, band: .neutral) },
      inputs: ["trend", "volatility", "breadth", "treasuries", "junk"].map { .init(key: $0, score: 50) })))
    XCTAssertEqual(model.comparisons.count + model.inputs.count, 9)
    var keys = Set(model.comparisons.map(\.label) + model.inputs.map(\.label) + ["Coins rising today"])
    keys.formUnion(MarketMoodBand.allCases.map { MarketMoodModel.title($0, score: 50) })
    for file in try FileManager.default.contentsOfDirectory(atPath: folder.path) where file.hasSuffix(".swift") {
      keys.formUnion(CadenceStringsTests.literals(in: try String(contentsOf: folder.appendingPathComponent(file), encoding: .utf8)))
    }
    XCTAssertGreaterThan(keys.count, 15)
    XCTAssertEqual(keys.subtracting(translated).sorted(), [])
  }
}
