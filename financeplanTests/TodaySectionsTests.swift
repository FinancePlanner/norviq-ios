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

  // MARK: - Focus, This month

  func testFocusSectionHiddenWhenEmpty() {
    XCTAssertFalse(TodayFocusSection.isVisible(items: []))
  }

  func testFocusRowsHaveDismissAction() throws {
    let src = try source("Features/Home/Today/TodayFocusSection.swift")
    XCTAssertTrue(src.contains(".swipeActions"))
    XCTAssertTrue(src.contains("accessibilityAction(named:"))
    XCTAssertTrue(src.contains("Dismiss"))
  }

  func testThisMonthNoBudgetCopy() {
    let month = TodayState.ThisMonth(month: "2026-11", spending: nil, goals: nil)
    let title = TodayThisMonthSection.spendingTitle(month, locale: locale)
    XCTAssertEqual(title, "Set your November budget")
    XCTAssertFalse(title.contains("0% of"))
  }

  func testThisMonthSpendingText() {
    let spending = TodayThisMonthSpending(
      spent: 1587, planned: 2000, remaining: 413, daysLeft: 11, currency: "EUR")
    XCTAssertEqual(TodayThisMonthSection.spentOfText(spending, locale: locale), "€1,587.00 of €2,000.00")
    XCTAssertEqual(TodayThisMonthSection.leftText(spending, locale: locale), "€413.00 left")
    XCTAssertEqual(TodayThisMonthSection.paceText(spending, locale: locale), "11 days · €37.55/day")
  }

  func testThisMonthOverBudgetHasNoPace() {
    let spending = TodayThisMonthSpending(
      spent: 2100, planned: 2000, remaining: -100, daysLeft: 5, currency: "EUR")
    XCTAssertEqual(TodayThisMonthSection.leftText(spending, locale: locale), "€100.00 over")
    XCTAssertEqual(TodayThisMonthSection.paceText(spending, locale: locale), "5 days")
  }

  func testThisMonthMissingCurrencyPrintsDash() {
    let spending = TodayThisMonthSpending(
      spent: 10, planned: 20, remaining: 10, daysLeft: 1, currency: nil)
    XCTAssertEqual(
      TodayThisMonthSection.spentOfText(spending, locale: locale),
      "10.00\u{00A0}\u{2014} of 20.00\u{00A0}\u{2014}")
  }

  func testThisMonthGoalsText() {
    XCTAssertEqual(
      TodayThisMonthSection.goalsText(.init(active: 3, behind: 1), locale: locale), "3 active, 1 behind")
    XCTAssertEqual(TodayThisMonthSection.goalsText(nil, locale: locale), "No goals yet")
  }

  // MARK: - Recent activity feed

  func testLimitedFeedDropsSpendAndHealthExtras() {
    XCTAssertFalse(UnifiedActivityFeed.showsExtras(limit: 5))
    XCTAssertTrue(UnifiedActivityFeed.showsExtras(limit: nil))
  }

  func testFailedActivityLoadIsNotTheEmptyState() {
    typealias Feed = UnifiedActivityFeed
    XCTAssertEqual(Feed.rowsState(isLoading: false, hasActivities: false, errorMessage: "x"), .failed)
    XCTAssertEqual(Feed.rowsState(isLoading: false, hasActivities: false, errorMessage: nil), .empty)
    XCTAssertEqual(Feed.rowsState(isLoading: true, hasActivities: false, errorMessage: nil), .loading)
    XCTAssertEqual(Feed.rowsState(isLoading: false, hasActivities: true, errorMessage: "x"), .rows)
  }

  func testFeedRetryRerunsTheLoad() throws {
    let src = try source("Features/Home/UnifiedActivityFeed.swift")
    XCTAssertTrue(src.contains("ErrorRetryView"))
    XCTAssertTrue(src.contains("await viewModel.loadActivities()"))
  }
}
