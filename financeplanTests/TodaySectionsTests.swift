import Foundation
import StockPlanShared
import XCTest

@testable import financeplan

@MainActor
final class TodaySectionsTests: XCTestCase {
  private let locale = Locale(identifier: "en_US")

  private var appRoot: URL {
    URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .appendingPathComponent("financeplan")
  }

  private func source(_ path: String) throws -> String {
    try String(contentsOf: appRoot.appendingPathComponent(path), encoding: .utf8)
  }

  func testHeroOffersPortfolioRangesOnly() {
    XCTAssertEqual(TodayHeroSection.ranges, ChartRange.portfolio)
  }

  func testHeroHasNoSpendingToggle() throws {
    let src = try source("Features/Home/Today/TodayHeroSection.swift")
    XCTAssertFalse(src.contains("Spending"))
    // `RangePicker(` is the shared range control; a bare `Picker(` is a toggle.
    XCTAssertNil(src.range(of: #"(?<![A-Za-z])Picker\("#, options: .regularExpression))
  }

  func testHeroAccessibilitySummary() {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .gmt
    let now = calendar.date(from: DateComponents(year: 2026, month: 11, day: 20, hour: 12)) ?? Date()
    func day(_ offset: Int) -> String {
      let date = calendar.date(byAdding: .day, value: offset, to: now) ?? now
      let parts = calendar.dateComponents([.year, .month, .day], from: date)
      return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
    let points = [100.0, 105, 110].enumerated().map { PerformancePoint(date: day($0.offset - 2), value: $0.element) }
    let performance = PortfolioPerformanceResponse(baseCurrency: "USD", points: points)
    let hero = PortfolioHeroModel.forToday(
      performance: performance, range: .month, account: AccountCurrency(code: "EUR", mixed: false),
      subtotals: [:], now: now, locale: locale)
    XCTAssertEqual(
      hero.accessibilitySummary, "Portfolio up 10.0 percent over 1 month, from €100.00 to €110.00")
  }

  func testNoSummaryWithoutAChange() {
    let hero = PortfolioHeroModel.forToday(
      performance: nil, range: .month, account: AccountCurrency(code: "EUR", mixed: false),
      subtotals: [:], now: Date(), locale: locale)
    XCTAssertNil(hero.accessibilitySummary)
  }

  func testGreetingBands() {
    XCTAssertEqual(TodayGreeting.text(hour: 5), String(localized: "Good morning"))
    XCTAssertEqual(TodayGreeting.text(hour: 12), String(localized: "Good afternoon"))
    XCTAssertEqual(TodayGreeting.text(hour: 17), String(localized: "Good evening"))
    XCTAssertEqual(TodayGreeting.text(hour: 3), String(localized: "Good night"))
  }

  func testMixedHeroShowsSubtotalsAndCaptionWithoutChartOrDelta() throws {
    let hero = PortfolioHeroModel.forToday(
      performance: nil, range: .month, account: AccountCurrency(code: nil, mixed: true),
      subtotals: ["USD": 37630.22, "EUR": 61210.40], now: Date(), locale: locale)
    XCTAssertEqual(hero.subtotalTexts, ["€61,210.40", "$37,630.22"])
    XCTAssertEqual(hero.historyCaption, String(localized: "Not converted. A combined total needs exchange rates (coming)."))
    XCTAssertNil(hero.valueText)
    XCTAssertNil(hero.deltaText)
    XCTAssertTrue(hero.points.isEmpty)
    // The view branches that draw them: caption when there are no points, chart only with points.
    let src = try source("Features/Home/Today/TodayHeroSection.swift")
    XCTAssertTrue(src.contains("if model.points.isEmpty"))
    XCTAssertTrue(src.contains("model.historyCaption"))
    XCTAssertTrue(src.contains("model.subtotalTexts.joined(separator: \" + \")"))
  }

  func testHeroRendersUnpricedCaption() throws {
    let src = try source("Features/Home/Today/TodayHeroSection.swift")
    XCTAssertTrue(src.contains("model.unpricedCaption"))
  }
}
