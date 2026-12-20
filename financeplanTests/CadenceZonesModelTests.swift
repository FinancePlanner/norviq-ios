import Foundation
import StockPlanShared
import XCTest
@testable import financeplan

final class CadenceZonesModelTests: XCTestCase {
  private func reading(_ zone: CadenceZoneKind, capped: CadenceZoneKind? = nil, basis: String = "valuation")
    -> CadenceZoneDTO {
    CadenceZoneDTO(
      zone: zone, cappedZone: capped ?? zone, multiplier: 1, guardReason: nil, guardChecked: true,
      periodEnd: "2026-12-31", asOf: "2026-12-18", close: 120.5, trend: nil, distance: nil, percentile: 0.2,
      sampleCount: 120, touchZone: nil, ruleVersion: 2, basis: basis, trendZone: nil, trendPercentile: nil,
      valuationZone: nil, valuationPercentile: nil
    )
  }

  private func item(
    _ symbol: String,
    _ zone: CadenceZoneKind,
    confirmed: CadenceZoneKind? = nil,
    capped: CadenceZoneKind? = nil,
    basis: String = "valuation"
  ) -> CadenceListItemDTO {
    CadenceListItemDTO(
      symbol: symbol, status: "ready", confirmed: reading(confirmed ?? zone, basis: basis),
      forming: reading(zone, capped: capped, basis: basis)
    )
  }

  func testSectionsFollowTheZoneOrder() {
    let model = CadenceZonesModel(items: [
      item("A", .x2), item("B", .veryExtended), item("C", .x4), item("D", .steady), item("E", .extended),
      item("F", .x3), item("G", .insufficient)
    ])
    XCTAssertEqual(model.sections.map(\.kind), [.x4, .x3, .x2, .steady, .extended, .veryExtended, .insufficient])
  }

  func testOnlyTheFourAndThreeSectionsAreGolden() {
    let model = CadenceZonesModel(items: [item("A", .x4), item("B", .x3), item("C", .x2)])
    XCTAssertEqual(model.sections.map(\.isGolden), [true, true, false])
  }

  func testUnknownZonesJoinNotEnoughHistoryAtTheEnd() {
    let model = CadenceZonesModel(items: [item("A", .unknown), item("B", .insufficient), item("C", .x2)])
    XCTAssertEqual(model.sections.map(\.kind), [.x2, .insufficient])
    XCTAssertEqual(model.sections.last?.rows.map(\.symbol), ["A", "B"])
  }

  func testTheCappedZoneDecidesTheSection() {
    let model = CadenceZonesModel(items: [item("A", .x4, capped: .steady)])
    XCTAssertEqual(model.sections.map(\.kind), [.steady])
    XCTAssertEqual(model.sections.first?.isGolden, false)
  }

  func testRowsSortBySymbolWithinASection() {
    let model = CadenceZonesModel(items: [item("MSFT", .x2), item("AMZN", .x2)])
    XCTAssertEqual(model.sections.first?.rows.map(\.symbol), ["AMZN", "MSFT"])
  }

  func testRowShowsCloseBasisAndAFormingNote() throws {
    let model = CadenceZonesModel(items: [item("AMZN", .x2, confirmed: .steady), item("VWCE", .steady, basis: "trend")])
    let amzn = try XCTUnwrap(model.sections.first { $0.kind == .x2 }?.rows.first)
    XCTAssertEqual(amzn.close, 120.5)
    XCTAssertEqual(amzn.basisLabel, "On valuation")
    XCTAssertEqual(amzn.note, "Last month closed in Steady")
    let fund = try XCTUnwrap(model.sections.first { $0.kind == .steady }?.rows.first)
    XCTAssertEqual(fund.basisLabel, "Based on price trend")
    XCTAssertNil(fund.note)
  }

  func testPendingSymbolsAreListedApartAsUpdating() {
    let pending = CadenceListItemDTO(symbol: "ZZZZ", status: "pending", confirmed: nil, forming: nil)
    let empty = CadenceListItemDTO(symbol: "YYYY", status: "ready", confirmed: nil, forming: nil)
    let model = CadenceZonesModel(items: [pending, empty, item("A", .x2)])
    XCTAssertEqual(model.sections.map(\.kind), [.x2])
    XCTAssertEqual(model.pending.map(\.symbol), ["YYYY", "ZZZZ"])
    XCTAssertEqual(model.pending.first?.note, "Updating")
    XCTAssertFalse(model.isEmpty)
  }

  func testNoItemsIsEmpty() {
    XCTAssertTrue(CadenceZonesModel(items: []).isEmpty)
  }
}
