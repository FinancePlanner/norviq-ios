import Foundation
import StockPlanShared
import XCTest
@testable import financeplan

/// Records calls; each result can be swapped between loads.
final class MockCadenceService: CadenceServicing, @unchecked Sendable {
  var statusResult: Result<Void, any Error> = .success(())
  var zonesResult: Result<[CadenceListItemDTO], any Error> = .success([])
  var detailResult: Result<CadenceStockDetailDTO, any Error> = .success(.fixture())
  var statusDelay: Duration = .zero
  var detailDelay: Duration = .zero
  private(set) var statusCalls = 0
  private(set) var zonesCalls: [CadenceListScope] = []
  private(set) var detailCalls: [String] = []

  func status() async throws {
    statusCalls += 1
    if statusDelay > .zero { try? await Task.sleep(for: statusDelay) }
    try statusResult.get()
  }

  func zones(scope: CadenceListScope) async throws -> [CadenceListItemDTO] {
    zonesCalls.append(scope)
    return try zonesResult.get()
  }

  func detail(symbol: String) async throws -> CadenceStockDetailDTO {
    detailCalls.append(symbol)
    if detailDelay > .zero { try? await Task.sleep(for: detailDelay) }
    return try detailResult.get()
  }
}

extension CadenceStockDetailDTO {
  static func fixture(symbol: String = "AAPL") -> CadenceStockDetailDTO {
    CadenceStockDetailDTO(
      symbol: symbol,
      status: "ready",
      timeframes: ["W": CadenceTimeframeDTO(locked: true, confirmed: nil, forming: nil, history: nil, valuation: nil)],
      rules: CadenceRulesDTO(version: 2, x4: 0.03, x3: 0.1, x2: 0.25, extended: 0.9, veryExtended: 0.97, lens: "valuation")
    )
  }
}

// Async even when nothing is awaited: see PilotsStoreTests for the toolchain crash.
@MainActor
final class CadenceStoreTests: XCTestCase {
  private let notFound = CadenceHTTPClient.Error.rejected(status: 404, message: "Not Found")

  func testStatusOKMarksCadenceAvailable() async {
    let store = CadenceStore(service: MockCadenceService())
    await store.load()
    XCTAssertEqual(store.availability, .available)
    XCTAssertTrue(store.isAvailable)
  }

  func testNotFoundMeansCadenceIsOffForThisAccount() async {
    let service = MockCadenceService()
    service.statusResult = .failure(notFound)
    let store = CadenceStore(service: service)
    await store.load()
    XCTAssertEqual(store.availability, .unavailable)
    XCTAssertFalse(store.isAvailable)
  }

  func testForbiddenIsNotTreatedAsOff() async {
    let service = MockCadenceService()
    service.statusResult = .failure(CadenceHTTPClient.Error.rejected(status: 403, message: "scope"))
    let store = CadenceStore(service: service)
    await store.load()
    XCTAssertEqual(store.availability, .unknown)
  }

  func testCancellationLeavesAvailabilityAlone() async {
    let service = MockCadenceService()
    service.statusResult = .failure(CadenceHTTPClient.Error.cancelled)
    let store = CadenceStore(service: service)
    await store.load()
    XCTAssertEqual(store.availability, .unknown)
    XCTAssertNil(store.errorMessage)
  }

  func testConcurrentLoadsShareOneRequest() async {
    let service = MockCadenceService()
    service.statusDelay = .milliseconds(50)
    let store = CadenceStore(service: service)
    async let first: Void = store.load()
    async let second: Void = store.load()
    _ = await (first, second)
    XCTAssertEqual(service.statusCalls, 1)
    XCTAssertEqual(store.availability, .available)
  }

  func testDetailIsCachedForTheSession() async throws {
    let service = MockCadenceService()
    let store = CadenceStore(service: service)
    _ = try await store.detail(for: "aapl")
    _ = try await store.detail(for: "AAPL")
    XCTAssertEqual(service.detailCalls, ["AAPL"])
    _ = try await store.detail(for: "AAPL", refresh: true)
    XCTAssertEqual(service.detailCalls, ["AAPL", "AAPL"])
  }

  /// A pending symbol gets zones at the next sweep; a cached "pending" would
  /// hide them for the rest of the session.
  func testPendingDetailIsNotCached() async throws {
    let service = MockCadenceService()
    let pending = CadenceStockDetailDTO(
      symbol: "ZZZZ", status: "pending", timeframes: [:], rules: CadenceStockDetailDTO.fixture().rules
    )
    service.detailResult = .success(pending)
    let store = CadenceStore(service: service)
    _ = try await store.detail(for: "ZZZZ")
    _ = try await store.detail(for: "ZZZZ")
    XCTAssertEqual(service.detailCalls, ["ZZZZ", "ZZZZ"])
  }

  func testZonesAreCachedPerScope() async throws {
    let service = MockCadenceService()
    let store = CadenceStore(service: service)
    _ = try await store.zones(scope: .holdings)
    _ = try await store.zones(scope: .holdings)
    _ = try await store.zones(scope: .watchlist)
    XCTAssertEqual(service.zonesCalls, [.holdings, .watchlist])
  }

  func testResetForgetsAvailabilityAndCaches() async throws {
    let service = MockCadenceService()
    let store = CadenceStore(service: service)
    await store.load()
    _ = try await store.detail(for: "AAPL")
    _ = try await store.zones(scope: .holdings)

    store.reset()

    XCTAssertEqual(store.availability, .unknown)
    _ = try await store.detail(for: "AAPL")
    _ = try await store.zones(scope: .holdings)
    XCTAssertEqual(service.detailCalls.count, 2)
    XCTAssertEqual(service.zonesCalls.count, 2)
  }

  func testAProbeFinishingAfterSignOutDoesNotMarkTheNextAccount() async {
    let service = MockCadenceService()
    service.statusDelay = .milliseconds(200)
    let store = CadenceStore(service: service)
    let probe = Task { await store.load() }
    try? await Task.sleep(for: .milliseconds(50))
    store.reset()
    await probe.value
    XCTAssertEqual(store.availability, .unknown)
  }

  func testDetailPathEscapesTheSymbol() {
    XCTAssertEqual(CadenceZoneDetailEndpoint(symbol: "BRK.B").path, "/v1/cadence/zones/BRK.B")
    XCTAssertEqual(CadenceZoneDetailEndpoint(symbol: "A/B?x").path, "/v1/cadence/zones/A%2FB%3Fx")
  }

  func testScopeQueryValues() {
    XCTAssertEqual(CadenceListScope.holdings.rawValue, "holdings")
    XCTAssertEqual(CadenceListScope.watchlist.rawValue, "watchlist")
  }

  // MARK: Expiry

  /// A clock the test moves by hand.
  private final class Clock: @unchecked Sendable {
    var now = Date(timeIntervalSince1970: 1_800_000_000)
  }

  func testDetailIsFetchedAgainAfterTheCacheExpires() async throws {
    let service = MockCadenceService()
    let clock = Clock()
    let store = CadenceStore(service: service, now: { clock.now })
    _ = try await store.detail(for: "AAPL")
    clock.now += CadenceStore.cacheTTL - 60
    _ = try await store.detail(for: "AAPL")
    XCTAssertEqual(service.detailCalls, ["AAPL"])
    clock.now += 120
    _ = try await store.detail(for: "AAPL")
    XCTAssertEqual(service.detailCalls, ["AAPL", "AAPL"])
  }

  func testZonesAreFetchedAgainAfterTheCacheExpires() async throws {
    let service = MockCadenceService()
    let clock = Clock()
    let store = CadenceStore(service: service, now: { clock.now })
    _ = try await store.zones(scope: .holdings)
    clock.now += CadenceStore.cacheTTL + 1
    _ = try await store.zones(scope: .holdings)
    XCTAssertEqual(service.zonesCalls, [.holdings, .holdings])
  }

  /// The sweep runs every 6 hours; an hour-old answer is the most a session shows.
  func testTheCacheLivesWellUnderTheSweepInterval() {
    XCTAssertLessThanOrEqual(CadenceStore.cacheTTL, 3600)
  }

  func testInvalidateDropsCachesAndBumpsTheGeneration() async throws {
    let service = MockCadenceService()
    let store = CadenceStore(service: service)
    _ = try await store.detail(for: "AAPL")
    _ = try await store.zones(scope: .watchlist)
    let before = store.generation
    store.invalidate()
    XCTAssertEqual(store.generation, before + 1)
    _ = try await store.detail(for: "AAPL")
    _ = try await store.zones(scope: .watchlist)
    XCTAssertEqual(service.detailCalls, ["AAPL", "AAPL"])
    XCTAssertEqual(service.zonesCalls, [.watchlist, .watchlist])
  }

  // MARK: Feature turned off or on mid-session

  /// The account left the allowlist after the probe said yes: the first 404
  /// turns Cadence off so every entry point hides.
  func testA404OnDetailTurnsCadenceOff() async throws {
    let service = MockCadenceService()
    let store = CadenceStore(service: service)
    await store.load()
    _ = try await store.zones(scope: .holdings)
    service.detailResult = .failure(notFound)
    do {
      _ = try await store.detail(for: "AAPL")
      XCTFail("expected the 404 to be thrown")
    } catch {}
    XCTAssertEqual(store.availability, .unavailable)
    service.zonesResult = .success([])
    _ = try? await store.zones(scope: .holdings)
    XCTAssertEqual(service.zonesCalls.count, 2, "the cached list must go with it")
  }

  func testA404OnTheListTurnsCadenceOff() async {
    let service = MockCadenceService()
    let store = CadenceStore(service: service)
    await store.load()
    service.zonesResult = .failure(notFound)
    _ = try? await store.zones(scope: .watchlist)
    XCTAssertEqual(store.availability, .unavailable)
  }

  /// An answer older than the cache's life is asked again, so an account
  /// added to (or dropped from) the allowlist sees it without signing out.
  func testTheProbeIsRepeatedOnceItsAnswerIsOld() async {
    let service = MockCadenceService()
    let clock = Clock()
    let store = CadenceStore(service: service, now: { clock.now })
    service.statusResult = .failure(notFound)
    XCTAssertTrue(store.needsProbe)
    await store.load()
    XCTAssertFalse(store.needsProbe)
    clock.now += CadenceStore.cacheTTL + 1
    XCTAssertTrue(store.needsProbe)
    service.statusResult = .success(())
    await store.load()
    XCTAssertEqual(store.availability, .available)
  }

  // MARK: Late answers

  /// A detail that lands after sign-out belonged to the previous account.
  func testADetailThatLandsAfterResetIsNotKept() async throws {
    let service = MockCadenceService()
    service.detailDelay = .milliseconds(200)
    let store = CadenceStore(service: service)
    let late = Task { try await store.detail(for: "AAPL") }
    try await Task.sleep(for: .milliseconds(50))
    store.reset()
    _ = try await late.value
    service.detailDelay = .zero
    _ = try await store.detail(for: "AAPL")
    XCTAssertEqual(service.detailCalls, ["AAPL", "AAPL"])
  }
}
