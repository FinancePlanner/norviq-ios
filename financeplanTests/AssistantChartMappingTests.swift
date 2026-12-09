import StockPlanShared
import SwiftUI
import XCTest
@testable import financeplan

@MainActor
final class AssistantChartMappingTests: XCTestCase {
  private let english = Locale(identifier: "en_US")
  private let portuguese = Locale(identifier: "pt_PT")

  private func panel(
    _ values: [[Double?]],
    periods: [String] = ["FY2021", "FY2022", "FY2023", "FY2024", "FY2025"],
    symbols: [String] = ["AAPL", "MSFT", "GOOGL", "AMZN"],
    kind: AIAssistantChartPanel.Kind = .line,
    format: AIAssistantChartPanel.Format = .currency,
    currency: String? = "USD",
    title: String = "Revenue"
  ) -> AIAssistantChartPanel {
    AIAssistantChartPanel(
      title: title, kind: kind, format: format, currency: currency, periods: periods,
      series: zip(symbols, values).map { symbol, values in
        AIAssistantChartSeries(symbol: symbol, label: title, latest: values.compactMap { $0 }.last, values: values)
      }
    )
  }

  // MARK: - Points

  /// A missing value is neither zero nor a line drawn over it.
  func testMissingValueBreaksTheLine() {
    let points = panel([[1, 2, nil, 4, 5]]).metricPoints()

    XCTAssertEqual(points.map(\.value), [1, 2, 4, 5])
    XCTAssertEqual(points.map(\.label), ["FY2021", "FY2022", "FY2024", "FY2025"])
    XCTAssertEqual(points[0].segment, points[1].segment)
    XCTAssertNotEqual(points[1].segment, points[2].segment)
    XCTAssertEqual(points[2].segment, points[3].segment)
    XCTAssertTrue(points.lonePointIDs.isEmpty)
  }

  func testLonePointBetweenGapsGetsItsOwnMark() {
    let points = panel([[1, 2, nil, 4, nil]]).metricPoints()
    XCTAssertEqual(points.lonePointIDs, [points[2].id])
    XCTAssertEqual(points[2].value, 4)
  }

  func testLeadingAndRepeatedGaps() {
    let points = panel([[nil, 2, nil, nil, 5]]).metricPoints()
    XCTAssertEqual(points.map(\.label), ["FY2022", "FY2025"])
    XCTAssertEqual(points.lonePointIDs.count, 2)
  }

  func testCompaniesNeverShareARun() {
    let points = panel([[1, 2, 3, 4, 5], [5, 4, nil, 2, 1]]).metricPoints()
    let apple = Set(points.filter { $0.series == "AAPL" }.map(\.segment))
    let microsoft = Set(points.filter { $0.series == "MSFT" }.map(\.segment))
    XCTAssertEqual(apple.count, 1)
    XCTAssertEqual(microsoft.count, 2)
    XCTAssertTrue(apple.isDisjoint(with: microsoft))
  }

  func testZeroIsAValue() {
    XCTAssertEqual(panel([[0, nil, 0, 0, 0]]).metricPoints().map(\.value), [0, 0, 0, 0])
  }

  /// The conversation reloads after a turn. Points that compared unequal would
  /// make the chart on screen draw again.
  func testMappingTwiceGivesTheSamePoints() {
    let panel = panel([[1, nil, 3, 4, 5], [5, 4, 3, 2, 1]])
    XCTAssertEqual(panel.metricPoints(), panel.metricPoints())
    XCTAssertEqual(Set(panel.metricPoints().map(\.id)).count, 9)
  }

  func testValuesShorterOrLongerThanThePeriods() {
    XCTAssertEqual(panel([[1, 2]]).metricPoints().map(\.label), ["FY2021", "FY2022"])
    XCTAssertEqual(panel([[1, 2, 3, 4, 5, 6, 7]]).metricPoints().map(\.value), [1, 2, 3, 4, 5])
    XCTAssertTrue(panel([[]]).metricPoints().isEmpty)
    XCTAssertTrue(panel([]).metricPoints().isEmpty)
    XCTAssertTrue(panel([[1, 2]], periods: []).metricPoints().isEmpty)
  }

  // MARK: - Axis

  /// The order is the payload's, even when the first company starts later.
  func testEveryPeriodIsOnTheAxisInOrder() {
    let panel = panel([[nil, nil, 3, 4, 5], [1, 2, 3, 4, nil]])
    XCTAssertEqual(panel.axisPeriods, ["FY2021", "FY2022", "FY2023", "FY2024", "FY2025"])
    XCTAssertEqual(panel.metricPoints().first?.label, "FY2023")
  }

  /// The server labels a quarter without a fiscal period "Q? 2024", so a label can repeat.
  func testARepeatedPeriodKeepsItsOwnPlace() {
    let panel = panel([[1, 2, 3]], periods: ["Q? 2024", "Q? 2024", "Q1 2025"])
    XCTAssertEqual(Set(panel.axisPeriods).count, 3)
    XCTAssertEqual(
      panel.axisPeriods.map { $0.replacingOccurrences(of: "\u{200B}", with: "") },
      ["Q? 2024", "Q? 2024", "Q1 2025"]
    )
    XCTAssertEqual(panel.metricPoints().map(\.label), panel.axisPeriods)
  }

  func testAreaFollowsTheKind() {
    XCTAssertTrue(panel([[1], [2]], kind: .area).chartOptions(locale: english).fillsArea)
    XCTAssertFalse(panel([[1]], kind: .line).chartOptions(locale: english).fillsArea)
    XCTAssertFalse(panel([[1]], kind: .line).chartOptions(locale: english).includesZero)
    XCTAssertTrue(panel([[1]], kind: .area).chartOptions(locale: english).includesZero)
    XCTAssertTrue(panel([[1]], kind: .bar).chartOptions(locale: english).includesZero)
    XCTAssertTrue(panel([[1]], kind: .bar).chartOptions(locale: english).selectsOnTap)
  }

  // MARK: - Values

  func testValueFormatMapping() {
    func format(_ format: AIAssistantChartPanel.Format, _ currency: String?) -> MetricValueFormat {
      panel([[1]], format: format, currency: currency).valueFormat
    }
    XCTAssertEqual(format(.currency, "EUR"), .compactMoney("EUR"))
    XCTAssertEqual(format(.currency, nil), .compact)
    XCTAssertEqual(format(.currency, " "), .compact)
    XCTAssertEqual(format(.percent, nil), .percentFraction)
    XCTAssertEqual(format(.ratio, nil), .multiple(2))
    XCTAssertEqual(format(.perShare, "usd"), .money("USD"))
    XCTAssertEqual(format(.perShare, nil), .decimal(2))
    XCTAssertEqual(format(.shares, "USD"), .compact)
    XCTAssertEqual(format(.other, nil), .decimal(2))
  }

  func testValuesArePrintedInTheAppLanguage() {
    func text(_ value: Double?, _ format: AIAssistantChartPanel.Format, _ currency: String?, _ locale: Locale) -> String {
      panel([[1]], format: format, currency: currency).text(value, locale: locale)
    }
    XCTAssertEqual(text(394_328_000_000, .currency, "USD", english), "$394.33B")
    XCTAssertEqual(text(1_240_000, .currency, "EUR", english), "€1.24M")
    XCTAssertEqual(text(1_240_000, .currency, "EUR", portuguese), "1,24\u{00A0}M\u{00A0}€")
    XCTAssertEqual(text(-2_500_000_000, .currency, "USD", english), "\u{2212}$2.5B")
    XCTAssertEqual(text(391_000_000_000, .currency, nil, english), "391B")
    XCTAssertEqual(text(0.4621, .percent, nil, english), "46.2%")
    XCTAssertEqual(text(0.4621, .percent, nil, portuguese), "46,2%")
    XCTAssertEqual(text(1.87, .ratio, nil, english), "1.87x")
    XCTAssertEqual(text(6.13, .perShare, "USD", english), "$6.13")
    XCTAssertEqual(text(15_408_095_000, .shares, nil, english), "15.41B")
    XCTAssertEqual(text(nil, .currency, "USD", english), "—")
  }

  /// The compact rows of the shared money contract. They are marked web only,
  /// because iOS had no compact money before the chart card.
  func testCompactMoneyMatchesTheSharedFixtures() throws {
    struct Fixtures: Decodable {
      struct Case: Decodable {
        let style: String
        let value: Double
        let currency: String?
        let locale: String
        let expected: String
      }
      let cases: [Case]
    }
    let cases = try JSONDecoder().decode(Fixtures.self, from: fixture("money")).cases.filter { $0.style == "compact" }
    XCTAssertFalse(cases.isEmpty)
    for row in cases {
      let locale = row.locale == "pt-PT" ? portuguese : english
      XCTAssertEqual(MoneyFormatter.compact(row.value, currencyCode: row.currency, locale: locale), row.expected)
    }
  }

  func testOtherScreensKeepTheirFormats() {
    XCTAssertEqual(MetricValueFormat.percentFraction.string(0.231), 0.231.formatted(.percent.precision(.fractionLength(1))))
    XCTAssertEqual(MetricValueFormat.currencyCompact.string(1_240_000), 1_240_000.0.formatted(.number.notation(.compactName)))
  }

  // MARK: - Selection

  func testSelectionListsEveryCompanyAndADashForAGap() {
    let panel = panel([[1, 2, 3, 4, 5], [5, 4, nil, 2, 1]])
    let entries = panel.metricPoints().selectionEntries(
      at: "FY2023", series: ["AAPL", "MSFT"], format: panel.valueFormat, options: panel.chartOptions(locale: english)
    ) { _ in .primary }
    XCTAssertEqual(entries.map(\.series), ["AAPL", "MSFT"])
    XCTAssertEqual(entries.map(\.value), ["$3", "—"])
  }

  // MARK: - Colours

  func testACompanyKeepsItsColourInEveryPanel() {
    let chart = AIAssistantChart(
      id: "c", title: "T", periodLabel: "P", source: "FMP",
      panels: [
        panel([[1], [2]], symbols: ["AAPL", "MSFT"]),
        panel([[1], [2], [3]], symbols: ["GOOGL", "MSFT", "AMZN"]),
      ]
    )
    let colors = AssistantChartPalette.colors(for: chart)
    XCTAssertEqual(Set(colors.keys), ["AAPL", "MSFT", "GOOGL", "AMZN"])
    XCTAssertEqual(colors["AAPL"], AssistantChartPalette.series[0])
    XCTAssertEqual(colors["MSFT"], AssistantChartPalette.series[1])
    XCTAssertEqual(colors["GOOGL"], AssistantChartPalette.series[2])
    XCTAssertEqual(colors["AMZN"], AssistantChartPalette.series[3])
  }

  func testFourDistinctColoursAndNoGold() {
    for style in [UIUserInterfaceStyle.light, .dark] {
      let traits = UITraitCollection(userInterfaceStyle: style)
      let resolve = { (color: Color) in UIColor(color).resolvedColor(with: traits).cgColor.components ?? [] }
      let series = AssistantChartPalette.series.map(resolve)
      XCTAssertEqual(Set(series).count, 4)
      for gold in [AppTheme.Colors.tint, AppTheme.Colors.secondaryTint].map(resolve) {
        XCTAssertFalse(series.contains(gold))
      }
    }
  }

  // MARK: - VoiceOver

  func testSummaryNamesEachCompanysLatestValueAndPeriod() {
    let panel = panel([[1_000_000_000, 2_000_000_000, 3_000_000_000, 4_000_000_000, nil], [nil, nil, nil, nil, nil]])
    XCTAssertEqual(panel.spokenSummary(locale: english), "Revenue. AAPL: $4B, FY2024. MSFT: —.")
  }

  // MARK: - The reply's way to the screen

  func testGoldenChartSurvivesTheStreamedTurn() throws {
    let json = String(decoding: try fixture("assistant_chart_turn.golden"), as: UTF8.self)
    guard case let .turn(turn) = try AssistantStreamClient.decodePersistent(event: "turn", json: json) else {
      return XCTFail("not a turn")
    }
    XCTAssertEqual(turn.message.chart?.panels.count, 2)
    XCTAssertEqual(turn.message.chart?.panels[0].metricPoints().count, 5)
  }

  func testGoldenChartSurvivesTheEndpointsDecoder() throws {
    let data = try fixture("assistant_chart_turn.golden")
    let endpoint = CreateAssistantTurnEndpoint(id: "c", payload: AssistantMessagePayload(content: "q"))
    XCTAssertEqual(
      try endpoint.decoder.decode(AIAssistantTurnResponse.self, from: data).message.chart?.title,
      "Apple vs Microsoft"
    )
  }

  private func fixture(_ name: String) throws -> Data {
    let bundle = Bundle(for: AssistantChartMappingTests.self)
    let url = try XCTUnwrap(
      bundle.url(forResource: name, withExtension: "json")
        ?? bundle.url(forResource: name, withExtension: "json", subdirectory: "Fixtures")
    )
    return try Data(contentsOf: url)
  }
}
