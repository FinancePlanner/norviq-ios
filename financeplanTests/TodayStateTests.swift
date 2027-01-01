import Foundation
import StockPlanShared
import XCTest
@testable import financeplan

@MainActor
final class TodayStateTests: XCTestCase {
  private let locale = Locale(identifier: "en_US")
  private var calendar: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC") ?? .gmt
    return calendar
  }

  /// 2026-11-20 12:00 UTC.
  private var today: Date {
    calendar.date(from: DateComponents(year: 2026, month: 11, day: 20, hour: 12)) ?? Date()
  }

  private func day(_ offset: Int) -> String {
    let date = calendar.date(byAdding: .day, value: offset, to: today) ?? today
    return TodayLoader.dayString(date, calendar: calendar)
  }

  private func performance(
    _ values: [Double], endingOffset: Int = 0, base: String = "USD", changes: PortfolioChanges? = nil
  ) -> PortfolioPerformanceResponse {
    let points = values.enumerated().map { index, value in
      PerformancePoint(date: day(endingOffset - (values.count - 1 - index)), value: value)
    }
    return PortfolioPerformanceResponse(baseCurrency: base, points: points, changes: changes)
  }

  private func make(_ raw: TodayRaw) -> TodayState {
    TodayState.make(raw, range: .oneMonth, today: today, calendar: calendar, locale: locale)
  }

  func testEurOnlyAccountPrintsEuro() {
    var raw = TodayRaw()
    raw.baseCurrencies = ["EUR", "eur"]
    raw.performance = performance([100, 105, 110])
    let hero = make(raw).hero
    XCTAssertTrue(hero.valueText?.contains("€") == true, hero.valueText ?? "nil")
    XCTAssertFalse(hero.valueText?.contains("$") == true)
    XCTAssertEqual(hero.deltaText, "+€10.00 (+10.0%)")
    XCTAssertEqual(hero.basisText, "1 month")
    XCTAssertFalse(hero.loadFailed)
  }

  func testMixedAccountShowsSubtotalsWithoutChart() {
    var raw = TodayRaw()
    raw.baseCurrencies = ["EUR", "USD"]
    raw.performance = performance([100, 105, 110])
    raw.subtotals = ["USD": 37630.22, "EUR": 61210.40]
    let hero = make(raw).hero
    XCTAssertEqual(hero.subtotalTexts, ["€61,210.40", "$37,630.22"])
    XCTAssertNotNil(hero.historyCaption)
    XCTAssertNil(hero.deltaText)
    XCTAssertTrue(hero.points.isEmpty)
    XCTAssertFalse(hero.loadFailed)
  }

  func testMixedWithoutSubtotalsIsError() {
    var raw = TodayRaw()
    raw.baseCurrencies = ["EUR", "USD"]
    raw.performance = performance([100, 105, 110])
    XCTAssertTrue(make(raw).hero.loadFailed)
  }

  func testNoPortfoliosCallIsError() {
    var raw = TodayRaw()
    raw.baseCurrencies = nil
    raw.performance = performance([100, 105, 110])
    let hero = make(raw).hero
    XCTAssertTrue(hero.loadFailed)
    XCTAssertNil(hero.valueText)
  }

  func testPerformanceFailureIsErrorButKeepsLiveTotal() {
    var raw = TodayRaw()
    raw.baseCurrencies = ["EUR"]
    raw.performanceFailed = true
    raw.subtotals = ["EUR": 1250]
    let hero = make(raw).hero
    XCTAssertTrue(hero.loadFailed)
    XCTAssertEqual(hero.valueText, "€1,250.00")
  }

  func testSparseAndEmpty() {
    var raw = TodayRaw()
    raw.baseCurrencies = ["EUR"]
    raw.performance = performance([])
    raw.subtotals = ["EUR": 1250]
    var hero = make(raw).hero
    XCTAssertEqual(hero.historyCaption, "No history yet. Your first snapshot is taken tonight.")
    XCTAssertEqual(hero.valueText, "€1,250.00")
    XCTAssertFalse(hero.loadFailed)

    raw.subtotals = [:]
    hero = make(raw).hero
    XCTAssertNil(hero.valueText)
    XCTAssertEqual(hero.historyCaption, "No history yet. Your first snapshot is taken tonight.")

    // Fewer than three points: the points only (§ 5.5.6), one and two alike.
    for values in [[100.0], [100, 102]] {
      raw.performance = performance(values)
      hero = make(raw).hero
      XCTAssertTrue(hero.points.isEmpty, "\(values.count) point(s) draw no line")
      XCTAssertEqual(hero.sparsePoints.map(\.value), values, "\(values.count) point(s) are drawn as points")
      XCTAssertNil(hero.deltaText)
      XCTAssertNil(hero.basisText)
      XCTAssertEqual(hero.historyCaption, "Too little history for a trend yet.")
    }

    // Three points are a line, never points.
    raw.performance = performance([100, 102, 104])
    hero = make(raw).hero
    XCTAssertEqual(hero.points.count, 3)
    XCTAssertTrue(hero.sparsePoints.isEmpty)
  }

  func testStaleSparseSeriesDrawsNothing() {
    var raw = TodayRaw()
    raw.baseCurrencies = ["EUR"]
    raw.performance = performance([100, 102], endingOffset: -6)
    let hero = make(raw).hero
    XCTAssertTrue(hero.points.isEmpty)
    XCTAssertTrue(hero.sparsePoints.isEmpty)
    XCTAssertNotNil(hero.asOfText)
  }

  func testStaleUsesLiveTotal() {
    var raw = TodayRaw()
    raw.baseCurrencies = ["EUR"]
    raw.performance = performance([100, 105, 110], endingOffset: -6)
    raw.subtotals = ["EUR": 1250]
    let hero = make(raw).hero
    XCTAssertEqual(hero.valueText, "€1,250.00")
    XCTAssertNil(hero.deltaText)
    XCTAssertNotNil(hero.asOfText)
  }

  func testFocusInputWiring() {
    var raw = TodayRaw()
    raw.baseCurrencies = ["EUR"]
    raw.heldSymbols = ["aapl", "AAPL", " msft "]
    raw.guided = FocusInput.Setup(cardVisible: true, done: ["add_holding"])
    var input = make(raw).focusInput
    XCTAssertEqual(input.heldSymbols, ["AAPL", "MSFT"])
    XCTAssertTrue(input.goals.isEmpty)
    XCTAssertTrue(input.alerts.isEmpty)
    XCTAssertTrue(input.earnings.isEmpty)
    XCTAssertNil(input.budget)
    XCTAssertEqual(input.setup, FocusInput.Setup(cardVisible: true, done: ["add_holding"]))

    raw.goals = [.init(id: "g1", title: "House", driftState: "behind")]
    raw.budget = .init(spent: 10, planned: 20, currency: "EUR")
    input = make(raw).focusInput
    XCTAssertEqual(input.goals, [.init(id: "g1", title: "House", driftState: "behind")])
    XCTAssertEqual(input.budget, .init(spent: 10, planned: 20))
  }

  func testThisMonthNoBudget() {
    var raw = TodayRaw()
    raw.budget = .init(spent: 50, planned: 0, currency: "EUR")
    XCTAssertNil(make(raw).thisMonth.spending)
    raw.budget = nil
    XCTAssertNil(make(raw).thisMonth.spending)
  }

  func testThisMonthNumbers() {
    var raw = TodayRaw()
    raw.budget = .init(spent: 1587, planned: 2000, currency: "EUR")
    raw.goals = [
      .init(id: "a", title: "A", driftState: "behind"),
      .init(id: "b", title: "B", driftState: "on_track")
    ]
    let month = make(raw).thisMonth
    XCTAssertEqual(month.month, "2026-11")
    XCTAssertEqual(month.spending, .init(spent: 1587, planned: 2000, remaining: 413, daysLeft: 11, currency: "EUR"))
    XCTAssertEqual(month.goals, .init(active: 2, behind: 1))
  }

  func testThisMonthIgnoresOtherMonths() {
    let december = calendar.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 12)) ?? today
    let november = BudgetMonthSummaryResponse(
      monthStart: "2026-11-01", planned: 2000, actual: 1900, salary: 3000, pillarActuals: [:], pillarPlans: [:])
    let budget = TodayLoader.currentMonthBudget([november], today: december, calendar: calendar, currency: "EUR")
    XCTAssertNil(budget)
    var raw = TodayRaw()
    raw.budget = budget
    let state = TodayState.make(raw, range: .oneMonth, today: december, calendar: calendar, locale: locale)
    XCTAssertNil(state.thisMonth.spending)
    XCTAssertEqual(state.thisMonth.month, "2026-12")

    let current = BudgetMonthSummaryResponse(
      monthStart: "2026-12-01", planned: 60, actual: 80, salary: 100, myActual: 40, partnerActual: 40,
      pillarActuals: [:], pillarPlans: [:])
    XCTAssertEqual(
      TodayLoader.currentMonthBudget([november, current], today: december, calendar: calendar, currency: " eur "),
      .init(spent: 40, planned: 100, currency: "EUR"))
  }

  /// The same "left" as on Budget: the month's income less your own share.
  func testThisMonthComparesWithTheBudgetNotThePlan() {
    let november = BudgetMonthSummaryResponse(
      monthStart: "2026-11-01", planned: 0, actual: 706, salary: 2000, myActual: 706,
      pillarActuals: [:], pillarPlans: [:])
    var raw = TodayRaw()
    raw.budget = TodayLoader.currentMonthBudget([november], today: today, calendar: calendar, currency: "USD")
    let spending = make(raw).thisMonth.spending
    XCTAssertEqual(spending?.planned, 2000)
    XCTAssertEqual(spending?.remaining, 1294)
  }

  func testBriefHeadlineSelection() {
    func brief(_ items: [(MarketBriefItemKind, String)]) -> MarketBriefResponse {
      MarketBriefResponse(
        enabled: true, tradingDate: nil, slot: nil, language: "en", greeting: nil, groups: [],
        items: items.map { MarketBriefItem(kind: $0.0, text: $0.1, tickers: [], sourceUrl: nil) },
        generatedAt: nil, degraded: false, previous: nil)
    }
    XCTAssertEqual(TodayLoader.briefHeadline(brief([(.highlight, "H"), (.story, "S")])), "S")
    XCTAssertEqual(TodayLoader.briefHeadline(brief([(.earnings, "E"), (.highlight, "H")])), "H")
    XCTAssertNil(TodayLoader.briefHeadline(brief([(.story, String(repeating: "x", count: 91))])))
    XCTAssertEqual(
      TodayLoader.briefHeadline(brief([(.story, String(repeating: "x", count: 90))]))?.count, 90)
    XCTAssertNil(TodayLoader.briefHeadline(nil))
  }

  func testSummaryTemplate() {
    func changes(_ percent: Double, toDate: String) -> PortfolioChanges {
      PortfolioChanges(day: PortfolioChange(percent: percent, absolute: 0, fromDate: toDate, toDate: toDate, basis: "previousTradingDay"))
    }
    var raw = TodayRaw()
    raw.baseCurrencies = ["EUR"]
    raw.briefHeadline = "Technology leads sell-off"
    raw.performance = performance([100, 105, 110], changes: changes(0.012, toDate: day(0)))
    XCTAssertEqual(make(raw).summary, "Your portfolio rose 1.2% today. Technology leads sell-off.")

    raw.briefHeadline = "Markets rally!"
    XCTAssertEqual(make(raw).summary, "Your portfolio rose 1.2% today. Markets rally!")

    raw.briefHeadline = "Technology leads sell-off"
    raw.performance = performance([100, 105, 110], changes: changes(0.012, toDate: day(-1)))
    XCTAssertEqual(make(raw).summary, "Technology leads sell-off.")

    // Mixed and stale drop the portfolio clause.
    raw.baseCurrencies = ["EUR", "USD"]
    raw.subtotals = ["EUR": 1, "USD": 2]
    raw.performance = performance([100, 105, 110], changes: changes(0.012, toDate: day(0)))
    XCTAssertEqual(make(raw).summary, "Technology leads sell-off.")
    raw.baseCurrencies = ["EUR"]
    raw.subtotals = [:]
    raw.performance = performance([100, 105, 110], endingOffset: -6, changes: changes(0.012, toDate: day(0)))
    XCTAssertEqual(make(raw).summary, "Technology leads sell-off.")

    raw.performance = performance([100, 105, 110], changes: changes(-0.004, toDate: day(0)))
    raw.briefHeadline = nil
    XCTAssertEqual(make(raw).summary, "Your portfolio fell 0.4% today.")
    raw.performance = performance([100, 105, 110], changes: changes(0, toDate: day(0)))
    XCTAssertEqual(make(raw).summary, "Your portfolio was flat today.")

    raw.performance = performance([100, 105, 110])
    XCTAssertNil(make(raw).summary)
  }

  /// 18,153.92 now, 18,381.42 at the previous close: 1.2% down. The recorded
  /// day says something else, because it starts near the open.
  private func liveRaw(dayChange: Double?, unpricedCount: Int = 0) -> TodayRaw {
    let recorded = PortfolioChange(
      percent: 0.031, absolute: 540, fromDate: day(-1), toDate: day(0), basis: "previousTradingDay")
    var raw = TodayRaw()
    raw.baseCurrencies = ["USD"]
    raw.performance = performance([18000, 17500, 18040], changes: PortfolioChanges(day: recorded))
    raw.subtotals = ["USD": 18153.92]
    raw.dayChange = dayChange
    raw.unpricedCount = unpricedCount
    return raw
  }

  func testSummaryMeasuresTheLiveTotalFromThePreviousClose() {
    XCTAssertEqual(make(liveRaw(dayChange: -227.50)).summary, "Your portfolio fell 1.2% today.")
    XCTAssertEqual(make(liveRaw(dayChange: 227.50)).summary, "Your portfolio rose 1.3% today.")
    XCTAssertEqual(make(liveRaw(dayChange: 0)).summary, "Your portfolio was flat today.")

    // The whole value came today: there is no previous close to measure from.
    XCTAssertNil(make(liveRaw(dayChange: 18153.92)).summary)
  }

  func testNoSentenceWithoutTheDayChangeOrWithAnUnpricedHolding() {
    let unknown = make(liveRaw(dayChange: nil))
    XCTAssertNil(unknown.summary)
    XCTAssertEqual(unknown.hero.valueText, "$18,153.92")

    var raw = liveRaw(dayChange: -227.50, unpricedCount: 1)
    raw.briefHeadline = "Technology leads sell-off"
    let unpriced = make(raw)
    XCTAssertEqual(unpriced.summary, "Technology leads sell-off.")
    XCTAssertEqual(unpriced.hero.valueText, "$18,153.92")
    XCTAssertEqual(unpriced.hero.unpricedCaption, "Excludes 1 unpriced holding")
    XCTAssertNil(unpriced.hero.deltaText)
  }

  /// A closed market has no "today": the last recorded day decides, as a UTC
  /// day. At this moment it is already the 21st in Auckland.
  func testSummaryNeedsARecordedDayThatIsTodayInUTC() {
    var auckland = calendar
    auckland.timeZone = TimeZone(identifier: "Pacific/Auckland") ?? .gmt
    let state = TodayState.make(
      liveRaw(dayChange: -227.50), range: .oneMonth, today: today, calendar: auckland, locale: locale)
    XCTAssertEqual(state.summary, "Your portfolio fell 1.2% today.")

    var raw = liveRaw(dayChange: -227.50)
    let friday = PortfolioChange(percent: 0.01, absolute: 1, fromDate: day(-2), toDate: day(-1), basis: "previousTradingDay")
    raw.performance = performance([100, 105, 110], endingOffset: -1, changes: PortfolioChanges(day: friday))
    XCTAssertNil(make(raw).summary)
  }

  /// Subtotals leave an unpriced holding out too, so a mixed account says so.
  func testMixedAccountNamesItsUnpricedHoldings() {
    var raw = TodayRaw()
    raw.baseCurrencies = ["EUR", "USD"]
    raw.subtotals = ["EUR": 1, "USD": 2]
    raw.unpricedCount = 2
    let hero = make(raw).hero
    XCTAssertEqual(hero.unpricedCaption, "Excludes 2 unpriced holdings")
    XCTAssertFalse(hero.showsRangePicker)
  }

  func testAccountCurrencyRules() {
    XCTAssertEqual(AccountCurrency.from([]), AccountCurrency(code: nil, mixed: false))
    XCTAssertEqual(AccountCurrency.from(["EUR"]), AccountCurrency(code: "EUR", mixed: false))
    XCTAssertEqual(AccountCurrency.from(["EUR", "USD"]), AccountCurrency(code: nil, mixed: true))
    XCTAssertEqual(AccountCurrency.from([nil, "  "]), AccountCurrency(code: nil, mixed: false))
    XCTAssertEqual(AccountCurrency.from(["EURO"]), AccountCurrency(code: nil, mixed: false))
    XCTAssertEqual(AccountCurrency.from([" eur ", "EUR"]), AccountCurrency(code: "EUR", mixed: false))
  }

  // MARK: - Review fixes

  func testMixedWithZeroSubtotalNeverUsesSeriesCurrency() {
    var raw = TodayRaw()
    raw.baseCurrencies = ["EUR", "USD"]
    raw.performance = performance([100, 105, 110])
    raw.subtotals = ["EUR": 61210.40, "USD": 0]
    let hero = make(raw).hero
    XCTAssertEqual(hero.subtotalTexts, ["€61,210.40", "$0.00"])
    XCTAssertNil(hero.valueText)
    XCTAssertNil(hero.deltaText)
    XCTAssertTrue(hero.points.isEmpty)
    XCTAssertFalse(hero.loadFailed)
    XCTAssertEqual(hero.historyCaption, "Not converted. A combined total needs exchange rates (coming).")
  }

  func testMixedHeroSurvivesFailedPerformance() {
    var raw = TodayRaw()
    raw.baseCurrencies = ["EUR", "USD"]
    raw.performanceFailed = true
    raw.subtotals = ["EUR": 5, "USD": 6]
    XCTAssertFalse(make(raw).hero.loadFailed)
    XCTAssertEqual(make(raw).hero.subtotalTexts.count, 2)
  }

  func testZeroLiveTotalKeepsAccountCurrency() {
    var raw = TodayRaw()
    raw.baseCurrencies = ["EUR"]
    raw.performance = performance([])
    raw.subtotals = ["EUR": 0]
    XCTAssertEqual(make(raw).hero.valueText, "€0.00")
    raw.performance = nil
    raw.performanceFailed = true
    XCTAssertEqual(make(raw).hero.valueText, "€0.00")
  }

  private func summary(_ code: String, _ value: Double) -> PortfolioSummaryResponse {
    PortfolioSummaryResponse(baseCurrency: code, totalValue: value, totalCost: 0, unrealizedPnl: 0, realizedPnl: 0, allocation: [])
  }

  func testDayChangeIsKnownOnlyWhenEverySummaryHasIt() {
    func summary(_ dayChange: Double?) -> PortfolioSummaryResponse {
      PortfolioSummaryResponse(
        baseCurrency: "EUR", totalValue: 1, totalCost: 0, unrealizedPnl: 0, realizedPnl: 0, allocation: [],
        dayChange: dayChange)
    }
    XCTAssertEqual(TodayLoader.dayChange([summary(-200), summary(-27.5)]), -227.5)
    XCTAssertNil(TodayLoader.dayChange([summary(-200), summary(nil)]))
    XCTAssertNil(TodayLoader.dayChange([]))
  }

  func testSubtotalAggregation() {
    XCTAssertEqual(
      TodayLoader.subtotals(portfolioCurrencies: ["EUR", "eur", "USD"], summaries: [summary("EUR", 1), summary("EUR", 2), summary("USD", 5)]),
      ["EUR": 3, "USD": 5])
    // One failed summary: none.
    XCTAssertTrue(TodayLoader.subtotals(portfolioCurrencies: ["EUR", "EUR"], summaries: [summary("EUR", 1), nil]).isEmpty)
    // Mismatched currency: none.
    XCTAssertTrue(TodayLoader.subtotals(portfolioCurrencies: ["EUR"], summaries: [summary("USD", 1)]).isEmpty)
    // More than 10 portfolios: none.
    let many = Array(repeating: "EUR" as String?, count: 11)
    XCTAssertTrue(TodayLoader.subtotals(portfolioCurrencies: many, summaries: many.map { _ in summary("EUR", 1) }).isEmpty)
    XCTAssertTrue(TodayLoader.subtotals(portfolioCurrencies: [], summaries: []).isEmpty)
  }
}
