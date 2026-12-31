import Foundation
import XCTest
@testable import financeplan

@MainActor
final class ValueLineModelTests: XCTestCase {
  private let unitedStates = Locale(identifier: "en_US")

  private func day(_ text: String) -> Date {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = TimeZone(identifier: "UTC")
    formatter.dateFormat = "yyyy-MM-dd"
    return formatter.date(from: text) ?? .distantPast
  }

  private func series(_ values: [(String, Double)]) -> [ChartDataPoint] {
    values.map { ChartDataPoint(date: day($0.0), value: $0.1) }
  }

  private var line: [ChartDataPoint] {
    series([("2026-12-01", 118), ("2026-12-02", 243), ("2026-12-03", 180)])
  }

  func testDomainPadsTheLineByEightPercentAndDoesNotStartAtZero() {
    let model = ValueLineModel(points: series([("2026-12-01", 17_000), ("2026-12-02", 19_000)]))

    XCTAssertEqual(model.domain.lowerBound, 16_840, accuracy: 0.001)
    XCTAssertEqual(model.domain.upperBound, 19_160, accuracy: 0.001)
    XCTAssertFalse(model.domain.contains(0))
  }

  func testFlatSeriesStillHasADomain() {
    for value in [500.0, 0, -20] {
      let model = ValueLineModel(points: series([("2026-12-01", value), ("2026-12-02", value)]))
      XCTAssertLessThan(model.domain.lowerBound, value)
      XCTAssertGreaterThan(model.domain.upperBound, value)
    }
  }

  func testAWeekendTakesItsRoomOnTheAxis() {
    // Thursday, Friday, Monday.
    let model = ValueLineModel(points: series([("2026-12-03", 1), ("2026-12-04", 2), ("2026-12-07", 3)]))
    let axis = model.dateDomain
    let friday = day("2026-12-04").timeIntervalSince(axis.lowerBound)

    XCTAssertEqual(friday / axis.upperBound.timeIntervalSince(axis.lowerBound), 0.25, accuracy: 0.0001)
  }

  func testOnePointSitsInsideTheDateAxis() {
    let model = ValueLineModel(points: series([("2026-12-03", 1)]))

    XCTAssertLessThan(model.dateDomain.lowerBound, day("2026-12-03"))
    XCTAssertGreaterThan(model.dateDomain.upperBound, day("2026-12-03"))
    XCTAssertEqual(model.axisDates, [day("2026-12-03")])
  }

  func testNearestPicksTheCloserDay() {
    let model = ValueLineModel(points: series([("2026-12-04", 1), ("2026-12-07", 2)]))

    XCTAssertEqual(model.nearest(to: day("2026-12-05"))?.value, 1)
    XCTAssertEqual(model.nearest(to: day("2026-12-06"))?.value, 2)
    XCTAssertEqual(model.nearest(to: day("2026-11-01"))?.value, 1)
    XCTAssertEqual(model.nearest(to: day("2027-02-01"))?.value, 2)
    XCTAssertNil(ValueLineModel(points: []).nearest(to: day("2026-12-05")))
  }

  func testMarkerStaysOnlyNearTheLine() {
    XCTAssertEqual(ValueLineModel(points: line, marker: 210).marker, 210)
    XCTAssertNil(ValueLineModel(points: line, marker: 1_200).marker)
    XCTAssertNil(ValueLineModel(points: line, marker: 20).marker)
    XCTAssertNil(ValueLineModel(points: line).marker)
  }

  func testLabelsCarryTheYearOnlyWhenTheLineCrossesNewYear() {
    let oneYear = ValueLineModel(points: series([("2026-01-05", 1), ("2026-12-30", 2)]))
    let twoYears = ValueLineModel(points: series([("2025-12-30", 1), ("2026-12-30", 2)]))

    XCTAssertEqual(oneYear.label(for: day("2026-12-30"), locale: unitedStates), "Dec 30")
    XCTAssertEqual(twoYears.label(for: day("2025-12-30"), locale: unitedStates), "Dec 30, 2025")
    XCTAssertEqual(twoYears.axisDates.first, day("2025-12-30"))
    XCTAssertEqual(twoYears.axisDates.last, day("2026-12-30"))
    XCTAssertEqual(twoYears.axisDates.count, 3)
  }

  func testMoneyAxisStaysInTheCurrencyAndKeepsItsLabelsApart() {
    func labels(_ low: Double, _ high: Double, _ ticks: [Double]) -> [String] {
      let model = ValueLineModel(points: series([("2026-12-01", low), ("2026-12-02", high)]))
      return ticks.map { model.axisMoney($0, currencyCode: "USD", locale: unitedStates) }
    }

    XCTAssertEqual(labels(17_000, 19_000, [17_500, 18_000]), ["$17.5K", "$18K"])
    // Compact would print both as "$17K".
    XCTAssertEqual(labels(17_000, 17_040, [17_000, 17_010]), ["$17,000", "$17,010"])
    XCTAssertEqual(labels(101, 103, [101.5]), ["$101.50"])
  }
}
