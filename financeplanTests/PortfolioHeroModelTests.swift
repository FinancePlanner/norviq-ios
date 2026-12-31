import Foundation
import StockPlanShared
import XCTest
@testable import financeplan

/// The portfolio hero shows real data or says why it can't (spec § 2.0 A1, A2,
/// A5; § 5.5). Dates are UTC days, as the API sends them.
@MainActor
final class PortfolioHeroModelTests: XCTestCase {
  private let unitedStates = Locale(identifier: "en_US")
  private let portugal = Locale(identifier: "pt_PT")

  /// 24 Nov 2026, midday UTC.
  private let now = Date(timeIntervalSince1970: 1_795_521_600)

  private func performance(
    base: String = "USD",
    _ points: [(String, Double)]
  ) -> PortfolioPerformanceResponse {
    PortfolioPerformanceResponse(
      baseCurrency: base,
      points: points.map { PerformancePoint(date: $0.0, value: $0.1) }
    )
  }

  private var freshMonth: PortfolioPerformanceResponse {
    performance([("2026-10-26", 45000), ("2026-11-10", 46500), ("2026-11-23", 48432.05)])
  }

  func testNowFixtureIsTwentyFourthOfNovember() {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    XCTAssertEqual(calendar.dateComponents([.year, .month, .day], from: now), DateComponents(year: 2026, month: 11, day: 24))
  }

  func testSingleCurrencyUsesPerformanceBaseCurrency() {
    let model = PortfolioHeroModel.make(
      performance: freshMonth,
      liveTotal: nil,
      subtotals: ["USD": 48432.05],
      range: .month,
      now: now,
      locale: portugal
    )
    XCTAssertEqual(model.valueText, "48\u{00A0}432,05\u{00A0}US$")
    XCTAssertTrue(model.subtotalTexts.isEmpty)
  }

  func testMixedCurrencyShowsSubtotals() {
    let model = PortfolioHeroModel.make(
      performance: freshMonth,
      liveTotal: nil,
      subtotals: ["USD": 37630.22, "EUR": 61210.40],
      range: .month,
      now: now,
      locale: unitedStates
    )
    XCTAssertNil(model.valueText)
    XCTAssertEqual(model.subtotalTexts, ["€61,210.40", "$37,630.22"])
    // The series is in one base currency; a money change or an axis in it
    // under per-currency subtotals would imply a summed total.
    XCTAssertNil(model.deltaText)
    XCTAssertNil(model.basisText)
    XCTAssertTrue(model.points.isEmpty)
    XCTAssertNotNil(model.historyCaption)
  }

  func testTheChangeEndsAtTheLiveTotal() {
    let model = PortfolioHeroModel.make(
      performance: freshMonth,
      liveTotal: 50000,
      subtotals: ["USD": 50000],
      range: .month,
      now: now,
      locale: unitedStates
    )
    // 50,000 on screen and a change that adds up with it: 50,000 minus 45,000.
    XCTAssertEqual(model.valueText, "$50,000.00")
    XCTAssertEqual(model.deltaText, "+$5,000.00 (+11.1%)")
    XCTAssertEqual(model.points.map(\.value), [45000, 46500, 48432.05, 50000])
    XCTAssertEqual(model.points.last?.date, now)
  }

  func testStaleSeriesHidesDelta() {
    let model = PortfolioHeroModel.make(
      performance: performance([("2026-11-05", 810.19), ("2026-11-07", 850), ("2026-11-11", 919.06)]),
      liveTotal: nil,
      subtotals: [:],
      range: .month,
      now: now,
      locale: unitedStates
    )
    XCTAssertNil(model.deltaText)
    XCTAssertNil(model.basisText)
    XCTAssertNotNil(model.asOfText)
    XCTAssertTrue(model.points.isEmpty)
  }

  func testFourDayOldSeriesIsStillFresh() {
    let model = PortfolioHeroModel.make(
      performance: performance([("2026-11-01", 100), ("2026-11-10", 105), ("2026-11-20", 110)]),
      liveTotal: nil,
      subtotals: [:],
      range: .month,
      now: now,
      locale: unitedStates
    )
    XCTAssertNotNil(model.deltaText)
    XCTAssertNil(model.asOfText)
  }

  func testTwoPointsShowNoTrend() {
    let model = PortfolioHeroModel.make(
      performance: performance([("2026-11-22", 100), ("2026-11-23", 110)]),
      liveTotal: nil,
      subtotals: ["USD": 110],
      range: .month,
      now: now,
      locale: unitedStates
    )
    XCTAssertTrue(model.points.isEmpty)
    XCTAssertNil(model.deltaText)
    XCTAssertNil(model.basisText)
    XCTAssertNotNil(model.historyCaption)
  }

  func testRangeBasisNeverSaysPreviousClose() {
    let model = PortfolioHeroModel.make(
      performance: freshMonth,
      liveTotal: nil,
      subtotals: ["USD": 48432.05],
      range: .month,
      now: now,
      locale: unitedStates
    )
    XCTAssertEqual(model.basisText, "1 month")
    XCTAssertEqual(model.deltaText, "+$3,432.05 (+7.6%)")
    XCTAssertEqual(model.direction, .up)
    XCTAssertEqual(model.points.count, 3)
  }

  func testAllRangeBasisNamesTheFirstPoint() {
    let model = PortfolioHeroModel.make(
      performance: freshMonth,
      liveTotal: nil,
      subtotals: [:],
      range: .all,
      now: now,
      locale: unitedStates
    )
    XCTAssertEqual(model.basisText, "since 26 Oct 2026")
  }

  func testFallingSeriesPointsDown() {
    let model = PortfolioHeroModel.make(
      performance: performance([("2026-11-17", 200), ("2026-11-20", 190), ("2026-11-23", 180)]),
      liveTotal: nil,
      subtotals: [:],
      range: .week,
      now: now,
      locale: unitedStates
    )
    XCTAssertEqual(model.direction, .down)
    XCTAssertEqual(model.deltaText, "\u{2212}$20.00 (\u{2212}10.0%)")
    XCTAssertEqual(model.basisText, "1 week")
  }

  private func quote(_ symbol: String, _ currency: String, _ price: Double) -> QuoteResponse {
    QuoteResponse(
      symbol: symbol, currency: currency, currentPrice: price, change: nil, percentChange: nil,
      high: nil, low: nil, open: nil, previousClose: nil, timestamp: 0
    )
  }

  /// The series is in the portfolio base currency. A headline in another
  /// currency cannot carry a change computed in the base: hide it, keep
  /// the line with its own axis currency.
  func testHeadlineInAnotherCurrencyHidesTheSeriesChange() {
    let model = PortfolioHeroModel.make(
      performance: freshMonth,
      liveTotal: 1000,
      subtotals: ["EUR": 1000],
      range: .month,
      now: now,
      locale: unitedStates
    )
    XCTAssertEqual(model.valueText, "€1,000.00")
    XCTAssertEqual(model.currencyCode, "EUR")
    XCTAssertEqual(model.seriesCurrencyCode, "USD")
    XCTAssertNil(model.deltaText)
    XCTAssertNil(model.basisText)
    // Euros never join a line in dollars.
    XCTAssertEqual(model.points.map(\.value), [45000, 46500, 48432.05])
  }

  func testHeadlineInTheBaseCurrencyKeepsTheChange() {
    let model = PortfolioHeroModel.make(
      performance: freshMonth,
      liveTotal: 48432.05,
      subtotals: ["USD": 48432.05],
      range: .month,
      now: now,
      locale: unitedStates
    )
    XCTAssertEqual(model.seriesCurrencyCode, "USD")
    XCTAssertNotNil(model.deltaText)
  }

  /// Rows are valued as `HoldingRowModel` does: the P/L when priced, else the
  /// live quote, in the instrument currency.
  func testValuationMatchesTheRows() {
    let holdings = [
      PortfolioHeroModel.Holding(symbol: "ABCL", shares: 255.05, costBasis: 965.54),
      PortfolioHeroModel.Holding(symbol: "A6I", shares: 100, costBasis: 1075.89),
      PortfolioHeroModel.Holding(symbol: "SAP", shares: 2, costBasis: 300),
      PortfolioHeroModel.Holding(symbol: "VST", shares: 10, costBasis: 1000),
    ]
    let pnl = [
      "ABCL": PnlBySymbol(symbol: "ABCL", currency: "USD", realizedPnl: 0, unrealizedPnl: 0, currentPrice: 10.78, marketValue: 2749.47),
      "A6I": PnlBySymbol(symbol: "A6I", currency: "USD", realizedPnl: 0, unrealizedPnl: -1075.89, currentPrice: 0, marketValue: 0),
      // P/L price 0, live quote present: the quote prices it, as on the row.
      "VST": PnlBySymbol(symbol: "VST", currency: "USD", realizedPnl: 0, unrealizedPnl: 0, currentPrice: 0, marketValue: 0),
    ]
    let quotes = ["SAP": quote("SAP", "EUR", 200), "VST": quote("VST", "USD", 150)]

    let valuation = PortfolioHeroModel.valuation(holdings, pnlBySymbol: pnl, quotes: quotes)
    XCTAssertEqual(valuation.byCurrency["USD"] ?? 0, 2749.47 + 1500, accuracy: 0.001)
    XCTAssertEqual(valuation.byCurrency["EUR"] ?? 0, 400, accuracy: 0.001)
    XCTAssertEqual(valuation.pricedCount, 3)
    XCTAssertTrue(valuation.isLoaded)

    // A USD + EUR mix: per-currency subtotals, never one summed figure.
    let model = PortfolioHeroModel.make(
      performance: freshMonth,
      liveTotal: nil,
      subtotals: valuation.byCurrency,
      range: .month,
      now: now,
      locale: unitedStates
    )
    XCTAssertNil(model.valueText)
    XCTAssertEqual(model.subtotalTexts, ["€400.00", "$4,249.47"])
  }

  func testValuationCountsASymbolOnce() {
    // The same symbol in two lists: the P/L is per symbol, so not doubled.
    let holdings = [
      PortfolioHeroModel.Holding(symbol: "abcl", shares: 100, costBasis: 400),
      PortfolioHeroModel.Holding(symbol: "ABCL", shares: 155.05, costBasis: 565.54),
    ]
    let pnl = ["ABCL": PnlBySymbol(symbol: "ABCL", currency: "USD", realizedPnl: 0, unrealizedPnl: 0, currentPrice: 10.78, marketValue: 2749.47)]
    let valuation = PortfolioHeroModel.valuation(holdings, pnlBySymbol: pnl, quotes: [:])
    XCTAssertEqual(valuation.byCurrency, ["USD": 2749.47])
    XCTAssertEqual(valuation.pricedCount, 1)
  }

  func testValuationBeforeAnythingLoaded() {
    let holdings = [PortfolioHeroModel.Holding(symbol: "ABCL", shares: 1, costBasis: 1)]
    let valuation = PortfolioHeroModel.valuation(holdings, pnlBySymbol: [:], quotes: [:])
    XCTAssertFalse(valuation.isLoaded)
  }

  func testUnpricedHoldingsKeepTheTotalAndSaySo() {
    func model(unpriced: Int) -> PortfolioHeroModel {
      PortfolioHeroModel.make(
        performance: freshMonth, liveTotal: 2749.47, subtotals: ["USD": 2749.47], range: .month,
        now: now, locale: unitedStates, unpricedCount: unpriced)
    }
    XCTAssertEqual(model(unpriced: 1).valueText, "$2,749.47")
    XCTAssertEqual(model(unpriced: 1).unpricedCaption, "Excludes 1 unpriced holding")
    XCTAssertEqual(model(unpriced: 2).unpricedCaption, "Excludes 2 unpriced holdings")
    XCTAssertNil(model(unpriced: 0).unpricedCaption)
  }

  func testHomeStaleSeriesFallsBackToLiveTotalWithoutDelta() {
    let model = PortfolioHeroModel.forHome(
      performance: performance([("2026-11-05", 810.19), ("2026-11-07", 850), ("2026-11-11", 919.06)]),
      reportTotal: 46874.85,
      now: now,
      locale: unitedStates
    )
    XCTAssertEqual(model.valueText, "$46,874.85")
    XCTAssertNil(model.deltaText)
    XCTAssertTrue(model.points.isEmpty)
    XCTAssertTrue(model.asOfText?.contains("11 Nov") ?? false, model.asOfText ?? "nil")
  }

  func testHomeFreshSeriesShowsItsRangeChange() {
    let model = PortfolioHeroModel.forHome(
      performance: freshMonth,
      reportTotal: 48000,
      now: now,
      locale: portugal
    )
    XCTAssertEqual(model.valueText, "48\u{00A0}432,05\u{00A0}US$")
    XCTAssertEqual(model.basisText, PortfolioHeroModel.basis(for: PortfolioHeroModel.homeRange, firstDate: now, locale: portugal))
    XCTAssertNotNil(model.deltaText)
  }

  func testHomeWithoutReportTotalOrSeriesShowsNoValue() {
    let model = PortfolioHeroModel.forHome(performance: nil, reportTotal: nil, now: now, locale: unitedStates)
    XCTAssertNil(model.valueText)
    XCTAssertNil(model.deltaText)
  }

  // MARK: - One total for Today and Wealth

  private func summary(
    _ total: Double, base: String = "USD", unpriced: [String]? = nil
  ) -> PortfolioSummaryResponse {
    PortfolioSummaryResponse(
      baseCurrency: base, totalValue: total, totalCost: 0, unrealizedPnl: 0, realizedPnl: 0, allocation: [],
      unpriced: unpriced)
  }

  /// Rows that add up to something else than the summary, in one currency.
  private func rows(_ byCurrency: [String: Double] = ["USD": 17000], isLoaded: Bool = true) -> PortfolioHeroModel.Valuation {
    PortfolioHeroModel.Valuation(byCurrency: byCurrency, pricedCount: byCurrency.count, isLoaded: isLoaded)
  }

  private var fallingMonth: PortfolioPerformanceResponse {
    performance([("2026-10-26", 18881.40), ("2026-11-10", 18500), ("2026-11-23", 18247.37)])
  }

  private func today(
    _ performance: PortfolioPerformanceResponse?, total: Double?, unpricedCount: Int = 0
  ) -> PortfolioHeroModel {
    PortfolioHeroModel.forToday(
      performance: performance, range: .month, account: AccountCurrency(code: "USD", mixed: false),
      subtotals: total.map { ["USD": $0] } ?? [:], now: now, locale: unitedStates, unpricedCount: unpricedCount)
  }

  private func wealth(
    _ performance: PortfolioPerformanceResponse?, _ summary: PortfolioSummaryResponse?,
    rows: PortfolioHeroModel.Valuation? = nil
  ) -> PortfolioHeroModel {
    PortfolioHeroModel.forWealth(
      performance: performance, summary: summary, rows: rows ?? self.rows(), range: .month, now: now,
      locale: unitedStates)
  }

  func testTodayAndWealthShowTheSameTotalAndChange() {
    let screens = [
      "Today": today(fallingMonth, total: 18153.92),
      "Wealth": wealth(fallingMonth, summary(18153.92))
    ]
    for (screen, model) in screens {
      XCTAssertEqual(model.valueText, "$18,153.92", screen)
      XCTAssertEqual(model.deltaText, "\u{2212}$727.48 (\u{2212}3.9%)", screen)
      XCTAssertEqual(model.basisText, "1 month", screen)
      XCTAssertEqual(model.direction, .down, screen)
      XCTAssertEqual(model.points.map(\.value), [18881.40, 18500, 18247.37, 18153.92], screen)
      XCTAssertEqual(model.points.last?.date, now, screen)
      XCTAssertNil(model.asOfText, screen)
      XCTAssertTrue(model.showsRangePicker, screen)
    }
  }

  /// The recorded day is a UTC day: at 23:30 UTC the live value still replaces
  /// it, and half an hour later it becomes the day before.
  func testAPointDatedTodayIsReplaced() {
    let series = performance([("2026-11-10", 100), ("2026-11-23", 110), ("2026-11-24", 111)])
    func points(at time: Date) -> [Double] {
      PortfolioHeroModel.make(
        performance: series, liveTotal: 120, subtotals: ["USD": 120], range: .month, now: time, locale: unitedStates
      ).points.map(\.value)
    }
    XCTAssertEqual(points(at: now), [100, 110, 120])
    XCTAssertEqual(points(at: now.addingTimeInterval(11.5 * 3600)), [100, 110, 120])
    XCTAssertEqual(points(at: now.addingTimeInterval(12 * 3600)), [100, 110, 111, 120])
  }

  /// The recorded days still count the holding, so its missing price would
  /// read as a loss: the live value and the recorded line, but no change.
  func testAnUnpricedHoldingHidesTheChangeAndTheLiveEnd() {
    let screens = [
      "Today": today(fallingMonth, total: 18153.92, unpricedCount: 1),
      "Wealth": wealth(fallingMonth, summary(18153.92, unpriced: ["BND"]))
    ]
    for (screen, model) in screens {
      XCTAssertEqual(model.valueText, "$18,153.92", screen)
      XCTAssertEqual(model.unpricedCaption, "Excludes 1 unpriced holding", screen)
      XCTAssertNil(model.deltaText, screen)
      XCTAssertNil(model.basisText, screen)
      XCTAssertEqual(model.direction, .flat, screen)
      XCTAssertEqual(model.points.map(\.value), [18881.40, 18500, 18247.37], screen)
      XCTAssertNil(model.accessibilitySummary, screen)
    }
  }

  func testUnpricedSymbolsCountOnce() {
    XCTAssertEqual(
      PortfolioHeroModel.unpricedCount([summary(1, unpriced: ["BND", "vwce"]), summary(2, unpriced: ["bnd "]), summary(3)]),
      2)
    XCTAssertEqual(PortfolioHeroModel.unpricedCount([summary(1)]), 0)
  }

  /// Stale is about what was recorded: a live value does not make it fresh.
  func testAStaleSeriesUnderALiveValueIsHistory() {
    let old = performance([("2026-11-01", 100), ("2026-11-05", 105), ("2026-11-12", 110)])
    let screens = ["Today": today(old, total: 120), "Wealth": wealth(old, summary(120))]
    for (screen, model) in screens {
      XCTAssertEqual(model.valueText, "$120.00", screen)
      XCTAssertEqual(model.asOfText, "History until 12 Nov 2026", screen)
      XCTAssertFalse(model.showsRangePicker, screen)
      XCTAssertNil(model.deltaText, screen)
      XCTAssertTrue(model.points.isEmpty, screen)
    }

    // Only the recorded value is left: its date belongs to the price.
    let recorded = today(old, total: nil)
    XCTAssertEqual(recorded.valueText, "$110.00")
    XCTAssertEqual(recorded.asOfText, "Prices as of 12 Nov 2026")
    XCTAssertFalse(recorded.showsRangePicker)
  }

  func testWealthInTwoCurrenciesShowsTheRowsSubtotals() {
    // NVDA in dollars, ASML in euros: the summary's one figure is not shown.
    let holdings = [
      PortfolioHeroModel.Holding(symbol: "NVDA", shares: 10, costBasis: 1000),
      PortfolioHeroModel.Holding(symbol: "ASML", shares: 2, costBasis: 1200)
    ]
    let valuation = PortfolioHeroModel.valuation(
      holdings, pnlBySymbol: [:], quotes: ["NVDA": quote("NVDA", "USD", 120.50), "ASML": quote("ASML", "EUR", 650)])
    let model = wealth(fallingMonth, summary(2505), rows: valuation)
    XCTAssertEqual(model.subtotalTexts, ["€1,300.00", "$1,205.00"])
    XCTAssertNil(model.valueText)
    XCTAssertNil(model.deltaText)
    XCTAssertTrue(model.points.isEmpty)
    XCTAssertFalse(model.showsRangePicker)
  }

  /// Until the rows have a price, one currency or several is not known.
  func testWealthWaitsForTheRowsBeforeItShowsTheTotal() {
    let model = wealth(nil, summary(2505), rows: rows([:], isLoaded: false))
    XCTAssertNil(model.valueText)
    // Cash alone has no rows to wait for.
    let cashOnly = wealth(nil, summary(500), rows: PortfolioHeroModel.valuation([], pnlBySymbol: [:], quotes: [:]))
    XCTAssertEqual(cashOnly.valueText, "$500.00")
  }

  /// The total is the summary's, so its currency is too, not the rows' or the series'.
  func testWealthTotalIsInTheSummarysCurrency() {
    let model = wealth(nil, summary(2505, base: "EUR"), rows: rows(["USD": 2700]))
    XCTAssertEqual(model.valueText, "€2,505.00")
    XCTAssertEqual(wealth(nil, summary(0, base: "EUR"), rows: rows([:])).valueText, "€0.00")
  }

  func testOneOrTwoPointsGetALowerChart() {
    let two = [("2026-11-22", 100.0), ("2026-11-23", 110.0)]
    XCTAssertEqual(today(performance([two[1]]), total: nil).chartHeight, 64)
    XCTAssertEqual(today(performance(two), total: nil).chartHeight, 64)
    XCTAssertEqual(today(performance([two[1]]), total: 120).chartHeight, 64, "one recorded day and now")
    XCTAssertEqual(today(fallingMonth, total: nil).chartHeight, 180)

    // The live end counts: two recorded days and now are a trend.
    let withLiveEnd = today(performance(two), total: 120)
    XCTAssertEqual(withLiveEnd.points.map(\.value), [100, 110, 120])
    XCTAssertEqual(withLiveEnd.deltaText, "+$20.00 (+20.0%)")
    XCTAssertTrue(withLiveEnd.sparsePoints.isEmpty)
    XCTAssertEqual(withLiveEnd.chartHeight, 180)
  }

  func testNewTextsAreInPortuguese() throws {
    let catalog = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
      .appendingPathComponent("financeplan/Localizable.xcstrings")
    let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: catalog)) as? [String: Any])
    let strings = try XCTUnwrap(json["strings"] as? [String: Any])
    let expected = [
      "History until %@": "Histórico até %@",
      "Could not refresh. Showing the last values.": "Não foi possível atualizar. A mostrar os últimos valores."
    ]
    for (key, translation) in expected {
      let localizations = (strings[key] as? [String: Any])?["localizations"] as? [String: Any]
      let unit = (localizations?["pt-PT"] as? [String: Any])?["stringUnit"] as? [String: Any]
      XCTAssertEqual(unit?["value"] as? String, translation, key)
    }
  }
}
