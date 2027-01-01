import Foundation
import StockPlanShared
import XCTest
@testable import financeplan

/// Today's Cadence card: which zone it names, what it says, and when there
/// is no card at all.
@MainActor
final class TodayCadenceSignalTests: XCTestCase {
  private let notFound = CadenceHTTPClient.Error.rejected(status: 404, message: "Not Found")

  private func item(
    _ symbol: String, _ zone: CadenceZoneKind, capped: CadenceZoneKind? = nil, basis: String = "valuation"
  ) -> CadenceListItemDTO {
    let reading = CadenceZoneDTO(
      zone: zone, cappedZone: capped ?? zone, multiplier: 1, guardReason: nil, guardChecked: true,
      periodEnd: "2026-12-31", asOf: "2026-12-18", close: 120.5, trend: nil, distance: nil, percentile: 0.2,
      sampleCount: 120, touchZone: nil, ruleVersion: 2, basis: basis, trendZone: nil, trendPercentile: nil,
      valuationZone: nil, valuationPercentile: nil
    )
    return CadenceListItemDTO(symbol: symbol, status: "ready", confirmed: reading, forming: reading)
  }

  private func makeStore(_ service: MockCadenceService, now: @escaping () -> Date = Date.init) throws -> CadenceStore {
    let suite = "TodayCadenceSignalTests.\(UUID().uuidString)"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
    return CadenceStore(service: service, now: now, defaults: defaults)
  }

  // MARK: - What the card says

  func testNamesTheDeepestZoneAndCountsTheOthers() async throws {
    let signal = try XCTUnwrap(TodayCadenceSignal(items: [
      item("AMD", .x2), item("TE", .x4), item("ASTS", .x4), item("AMZN", .x2), item("KO", .x3), item("PG", .steady)
    ]))
    XCTAssertEqual(signal.kind, .x4)
    XCTAssertEqual(signal.headline, "2 holdings in the 4x zone: ASTS, TE")
    XCTAssertEqual(signal.explanation, "Very low against its own past valuation")
    XCTAssertEqual(signal.othersLine, "Also 1 in 3x, 2 in 2x")
  }

  func testOneHoldingIsSingularWithNothingElseToCount() async throws {
    let signal = try XCTUnwrap(TodayCadenceSignal(items: [item("AMZN", .x2, basis: "trend")]))
    XCTAssertEqual(signal.headline, "1 holding in the 2x zone: AMZN")
    XCTAssertEqual(signal.explanation, "A little low against its own price trend")
    XCTAssertNil(signal.othersLine)
  }

  func testLongListsAreCutShort() async throws {
    let signal = try XCTUnwrap(TodayCadenceSignal(items: ["E", "D", "C", "B", "A"].map { item($0, .x3) }))
    XCTAssertEqual(signal.headline, "5 holdings in the 3x zone: A, B, C +2")
    let three = try XCTUnwrap(TodayCadenceSignal(items: ["C", "B", "A"].map { item($0, .x3) }))
    XCTAssertEqual(three.names, "A, B, C")
  }

  func testNoWordsWhenTheReadingsDiffer() async throws {
    let signal = try XCTUnwrap(
      TodayCadenceSignal(items: [item("ASTS", .x4), item("TE", .x4, basis: "trend")]))
    XCTAssertNil(signal.explanation)
    XCTAssertEqual(signal.symbols, ["ASTS", "TE"])
  }

  /// A safety check moved TE from 4x to 2x: it counts where it sits now, and
  /// "a little low" would be wrong for it.
  func testNoWordsWhenASafetyCheckMovedOne() async throws {
    let signal = try XCTUnwrap(TodayCadenceSignal(items: [item("AMZN", .x2), item("TE", .x4, capped: .x2)]))
    XCTAssertEqual(signal.kind, .x2)
    XCTAssertEqual(signal.symbols, ["AMZN", "TE"])
    XCTAssertNil(signal.explanation)
  }

  func testNoCardWithoutAHoldingInALowZone() async {
    XCTAssertNil(TodayCadenceSignal(items: []))
    XCTAssertNil(TodayCadenceSignal(items: [
      item("PG", .steady), item("KO", .extended), item("MSFT", .veryExtended), item("NEW", .insufficient),
      item("TE", .x4, capped: .steady),
      CadenceListItemDTO(symbol: "WAIT", status: "pending", confirmed: nil, forming: nil)
    ]))
  }

  /// The card and the list read the same model.
  func testAgreesWithTheCadenceList() async throws {
    let items = [item("TE", .x4, capped: .x3), item("ASTS", .x3), item("AMD", .x2)]
    let signal = try XCTUnwrap(TodayCadenceSignal(items: items))
    let first = try XCTUnwrap(CadenceZonesModel(items: items).sections.first)
    XCTAssertEqual(signal.kind, first.kind)
    XCTAssertEqual(signal.symbols, first.rows.map(\.symbol))
  }

  // MARK: - Loading

  func testLoadsHoldingsOnceWithinTheHour() async throws {
    let service = MockCadenceService()
    service.zonesResult = .success([item("ASTS", .x4)])
    let store = try makeStore(service)
    let model = TodayCadenceModel()
    await model.load(from: store)
    await model.load(from: store)
    XCTAssertEqual(model.signal?.symbols, ["ASTS"])
    XCTAssertEqual(service.zonesCalls, [.holdings])
    XCTAssertEqual(service.statusCalls, 1)
  }

  func testASoldHoldingLeavesTheCard() async throws {
    let service = MockCadenceService()
    service.zonesResult = .success([item("ASTS", .x4)])
    let store = try makeStore(service)
    let model = TodayCadenceModel()
    await model.load(from: store)
    service.zonesResult = .success([])
    store.invalidate()
    await model.load(from: store)
    XCTAssertNil(model.signal)
  }

  func testNothingWhileCadenceIsOff() async throws {
    let service = MockCadenceService()
    service.statusResult = .failure(notFound)
    let model = TodayCadenceModel()
    await model.load(from: try makeStore(service))
    XCTAssertNil(model.signal)
    XCTAssertEqual(service.zonesCalls, [], "Asked for zones with Cadence off")
  }

  func testAnErrorTakesAnOldCardAway() async throws {
    let service = MockCadenceService()
    service.zonesResult = .success([item("ASTS", .x4)])
    let store = try makeStore(service)
    let model = TodayCadenceModel()
    await model.load(from: store)
    store.invalidate()

    service.zonesResult = .failure(URLError(.cancelled))
    await model.load(from: store)
    XCTAssertNotNil(model.signal, "A request that was only stopped is not an error")

    service.zonesResult = .failure(URLError(.notConnectedToInternet))
    await model.load(from: store)
    XCTAssertNil(model.signal)
  }
}
