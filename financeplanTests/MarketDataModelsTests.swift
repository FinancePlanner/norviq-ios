import XCTest
@testable import financeplan

@MainActor
final class MarketDataModelsTests: XCTestCase {
  func testStockBasicFinancials_OverviewItemsKeepExpectedOrder() async throws {
    await Task.yield()
    let financials = StockBasicFinancials(
      symbol: "AAPL",
      metricType: "all",
      currencyCode: "USD",
      peRatio: 29.4,
      netMargin: 0.2124,
      currentRatio: 1.5401,
      beta: 1.2989,
      fiftyTwoWeekHigh: 310.43,
      fiftyTwoWeekLow: 149.22,
      fiftyTwoWeekLowDate: "2019-01-14",
      fiftyTwoWeekPriceReturnDaily: 101.96334,
      tenDayAverageTradingVolume: 32.50147,
      salesPerShareAnnual: [],
      currentRatioAnnual: [],
      netMarginAnnual: []
    )

    XCTAssertEqual(
      financials.overviewItems.map(\.id),
      [
        "peRatio",
        "netMargin",
        "currentRatio",
        "beta",
        "52WeekHigh",
        "52WeekLow",
        "52WeekReturn",
        "10DayAverageTradingVolume"
      ]
    )
    let firstOverviewValue = try XCTUnwrap(financials.overviewItems.first?.value)
    XCTAssertEqual(firstOverviewValue, 29.4, accuracy: 0.0001)
    XCTAssertFalse(financials.overviewItems[5].detail?.isEmpty ?? true)
  }

  private func financials(finnhubReturn: Double?, oneYear: Double? = nil) -> StockBasicFinancials {
    StockBasicFinancials(
      symbol: "RKLB", metricType: "all", currencyCode: "USD", peRatio: nil, netMargin: nil,
      currentRatio: nil, beta: nil, fiftyTwoWeekHigh: nil, fiftyTwoWeekLow: nil, fiftyTwoWeekLowDate: nil,
      fiftyTwoWeekPriceReturnDaily: finnhubReturn, tenDayAverageTradingVolume: nil,
      salesPerShareAnnual: [], currentRatioAnnual: [], netMarginAnnual: []
    ).withOneYearReturn(oneYear)
  }

  func testFiftyTwoWeekReturnPrefersTheReturnsEndpoint() throws {
    let item = try XCTUnwrap(financials(finnhubReturn: 12.1, oneYear: 72.4).overviewItems.first { $0.id == "52WeekReturn" })
    XCTAssertEqual(item.value, 72.4, accuracy: 0.0001)
  }

  func testFiftyTwoWeekReturnFallsBackToFinnhub() throws {
    let item = try XCTUnwrap(financials(finnhubReturn: 12.1).overviewItems.first { $0.id == "52WeekReturn" })
    XCTAssertEqual(item.value, 12.1, accuracy: 0.0001)
  }

  /// Finnhub answers 0 when it has no figure (RKLB showed "0.0%").
  func testFiftyTwoWeekReturnRowHidesWhenOnlyAZeroOrNothingIsKnown() {
    XCTAssertFalse(financials(finnhubReturn: 0).overviewItems.contains { $0.id == "52WeekReturn" })
    XCTAssertFalse(financials(finnhubReturn: nil).overviewItems.contains { $0.id == "52WeekReturn" })
    XCTAssertFalse(financials(finnhubReturn: .nan).overviewItems.contains { $0.id == "52WeekReturn" })
  }

  func testAReturnsEndpointZeroIsReal() {
    // A measured flat year from stored prices is a real 0, unlike Finnhub's.
    XCTAssertEqual(StockBasicFinancials.resolvedOneYearReturn(oneYear: 0, finnhub: 5), 0)
  }

  func testTenDayVolumeFormatsCompactInShares() {
    let enUS = Locale(identifier: "en_US")
    XCTAssertEqual(StockMetricFormatter.compactNumber(18_570_000, locale: enUS), "18.6M")
    XCTAssertEqual(StockMetricFormatter.compactNumber(1_250_000_000, locale: enUS), "1.25B")
  }

  func testStockBasicFinancials_AnnualSeriesItemsUseLatestPointPerMetric() async throws {
    await Task.yield()
    let financials = StockBasicFinancials(
      symbol: "AAPL",
      metricType: "all",
      currencyCode: "USD",
      peRatio: nil,
      netMargin: nil,
      currentRatio: nil,
      beta: nil,
      fiftyTwoWeekHigh: nil,
      fiftyTwoWeekLow: nil,
      fiftyTwoWeekLowDate: nil,
      fiftyTwoWeekPriceReturnDaily: nil,
      tenDayAverageTradingVolume: nil,
      salesPerShareAnnual: [
        StockBasicFinancialSeriesPoint(period: "2018-09-29", value: 53.1178),
        StockBasicFinancialSeriesPoint(period: "2019-09-28", value: 55.9645)
      ],
      currentRatioAnnual: [
        StockBasicFinancialSeriesPoint(period: "2019-09-28", value: 1.5401),
        StockBasicFinancialSeriesPoint(period: "2018-09-29", value: 1.1329)
      ],
      netMarginAnnual: [
        StockBasicFinancialSeriesPoint(period: "2018-09-29", value: 0.2241),
        StockBasicFinancialSeriesPoint(period: "2019-09-28", value: 0.2124)
      ]
    )

    XCTAssertEqual(
      financials.annualSeriesItems.map(\.id),
      ["salesPerShare", "currentRatioAnnual", "netMarginAnnual"]
    )
    let salesPerShareValue = try XCTUnwrap(financials.annualSeriesItems.first?.value)
    let currentRatioValue = try XCTUnwrap(financials.annualSeriesItems.dropFirst().first?.value)
    let netMarginValue = try XCTUnwrap(financials.annualSeriesItems.dropFirst(2).first?.value)

    XCTAssertEqual(salesPerShareValue, 55.9645, accuracy: 0.0001)
    XCTAssertEqual(currentRatioValue, 1.5401, accuracy: 0.0001)
    XCTAssertEqual(netMarginValue, 0.2124, accuracy: 0.0001)
  }

  func testStockFinancialStatements_PeriodSelectionFiltersExpectedRecords() async {
    await Task.yield()
    let statements = StockFinancialStatements.mock(symbol: "aapl")

    XCTAssertEqual(statements.symbol, "AAPL")
    XCTAssertEqual(statements.balanceSheets(for: .fy).map(\.period), ["FY"])
    XCTAssertEqual(statements.balanceSheets(for: .fy).first?.fiscalYear, "2024")
    XCTAssertEqual(statements.balanceSheets(for: .annual).map(\.period), ["FY", "FY"])
    XCTAssertEqual(statements.balanceSheets(for: .quarter).map(\.period), ["Q4", "Q3", "Q2", "Q1"])
    XCTAssertEqual(statements.cashFlows(for: .q2).map(\.period), ["Q2"])
    XCTAssertEqual(statements.cashFlows(for: .q2).first?.fiscalYear, "2024")
    XCTAssertEqual(statements.ratios(for: .fy).map(\.period), ["FY"])
    XCTAssertEqual(statements.ratios(for: .fy).first?.fiscalYear, "2024")
    XCTAssertEqual(statements.growth(for: .quarter).map(\.period), ["Q4", "Q3", "Q2", "Q1"])
    XCTAssertEqual(statements.estimates.count, 3)
    XCTAssertNil(
      statements.growth(for: .fy)
        .first?
        .entries
        .first(where: { $0.id == "ebitdaGrowth" })?
        .value
    )
  }

  func testStockAnalystConsensus_SupportedTickerListAndWarningMessage() async {
    await Task.yield()
    XCTAssertTrue(StockAnalystConsensus.isSupportedTicker("UBER"))
    XCTAssertFalse(StockAnalystConsensus.isSupportedTicker("ZETA"))
    XCTAssertEqual(
      StockAnalystConsensus.unsupportedPlanMessage(for: "zeta"),
      "Analyst consensus is not available for ZETA on the current market data coverage. You can still review the parts of this stock profile that are available."
    )
  }

  func testFMPFreeTierCoverage_AnalysisUsesSameSupportedTickerList() async {
    await Task.yield()
    XCTAssertTrue(FMPFreeTierCoverage.isSupportedTicker("UBER"))
    XCTAssertFalse(FMPFreeTierCoverage.isSupportedTicker("ZETA"))
    XCTAssertEqual(
      FMPFreeTierCoverage.unsupportedAnalysisMessage(for: "zeta"),
      "Advanced analysis is not available for ZETA on the current market data coverage. Try one of the supported symbols, or check Data Availability in Settings."
    )
  }
}
