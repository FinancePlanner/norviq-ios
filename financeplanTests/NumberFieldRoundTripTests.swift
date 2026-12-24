import Foundation
import StockPlanShared
import XCTest
@testable import financeplan

/// A number field is prefilled by one function and read back by another. These
/// pin the pair: opening a form and saving it untouched must never change the
/// number, whatever the phone's region.
@MainActor
final class NumberFieldRoundTripTests: XCTestCase {
  private let portugal = Locale(identifier: "pt_PT")
  private let unitedStates = Locale(identifier: "en_US")
  private let germany = Locale(identifier: "de_DE")

  private var locales: [Locale] {
    [portugal, unitedStates, germany]
  }

  private let values: [Double] = [
    0, 1, 10, 1_000, 1_234_567, 0.125, 1.234, 1_234.5, 0.000_000_01, 1_234_567.891, 12.5, 0.1, 99.999
  ]

  // MARK: - Parser and formatter

  func testPrefillThenParseReturnsTheSameNumber() {
    for locale in locales {
      for value in values {
        let text = MoneyInputParser.text(for: value, locale: locale)
        XCTAssertEqual(
          MoneyInputParser.parse(text, locale: locale), value, "\(value) prefilled as \"\(text)\" in \(locale.identifier)"
        )
      }
    }
  }

  func testPrefillThenParseReturnsTheSameNumberForAnyValue() {
    var generator = SystemRandomNumberGenerator()
    for _ in 0 ..< 500 {
      let value = Double.random(in: 0 ..< 1, using: &generator) * pow(10, Double.random(in: -9 ... 12, using: &generator))
      for locale in locales {
        let text = MoneyInputParser.text(for: value, locale: locale)
        XCTAssertEqual(
          MoneyInputParser.parse(text, locale: locale), value, "\(value) prefilled as \"\(text)\" in \(locale.identifier)"
        )
      }
    }
  }

  /// The region is the user's, not ours: no locale may turn 0.125 into 125.
  func testPrefillThenParseReturnsTheSameNumberInEveryLocale() {
    for identifier in Locale.availableIdentifiers {
      let locale = Locale(identifier: identifier)
      for value in [0.125, 1_234.5, 1_234_567.891] {
        let text = MoneyInputParser.text(for: value, locale: locale)
        XCTAssertEqual(MoneyInputParser.parse(text, locale: locale), value, "\(value) as \"\(text)\" in \(identifier)")
      }
    }
  }

  func testPrefillUsesTheLocaleDecimalMarkAndNoGrouping() {
    XCTAssertEqual(MoneyInputParser.text(for: 1_234.5, locale: portugal), "1234,5")
    XCTAssertEqual(MoneyInputParser.text(for: 1_234.5, locale: germany), "1234,5")
    XCTAssertEqual(MoneyInputParser.text(for: 1_234.5, locale: unitedStates), "1234.5")
    XCTAssertEqual(MoneyInputParser.text(for: 10, locale: portugal), "10")
    XCTAssertEqual(MoneyInputParser.text(for: 0, locale: portugal), "0")
    XCTAssertEqual(MoneyInputParser.text(for: 0.000_000_01, locale: portugal), "0,00000001")
    XCTAssertEqual(MoneyInputParser.text(for: 1e21, locale: unitedStates), "1000000000000000000000")
  }

  func testPrefillOfAValueThatIsNotANumberIsBlank() {
    XCTAssertEqual(MoneyInputParser.text(for: .nan, locale: portugal), "")
    XCTAssertEqual(MoneyInputParser.text(for: .infinity, locale: portugal), "")
  }

  func testSignedFieldsKeepTheMinus() {
    for locale in locales {
      for value in values.flatMap({ [$0, -$0] }) {
        let text = MoneyInputParser.text(for: value, locale: locale)
        XCTAssertEqual(MoneyInputParser.parseSigned(text, locale: locale), value, "\"\(text)\" in \(locale.identifier)")
      }
    }
    XCTAssertEqual(MoneyInputParser.parseSigned("\u{2212}12,5", locale: portugal), -12.5)
    XCTAssertNil(MoneyInputParser.parseSigned("-", locale: portugal))
    XCTAssertNil(MoneyInputParser.parseSigned("", locale: portugal))
  }

  // MARK: - Typing filter

  /// The filter runs on every keystroke, so it is fed one character at a time.
  private func type(_ keys: String, locale: Locale) -> String {
    keys.reduce(into: "") { text, key in
      text = MoneyInputParser.filtered(text + String(key), locale: locale)
    }
  }

  func testTypingADecimalCommaKeepsIt() {
    XCTAssertEqual(type("12,50", locale: portugal), "12,50")
    XCTAssertEqual(MoneyInputParser.parse(type("12,50", locale: portugal), locale: portugal), 12.5)
    XCTAssertEqual(MoneyInputParser.parse(type("12.50", locale: unitedStates), locale: unitedStates), 12.5)
  }

  func testTypingKeepsTwoDecimalsAtMost() {
    XCTAssertEqual(type("12,509", locale: portugal), "12,50")
    XCTAssertEqual(type("12.509", locale: unitedStates), "12.50")
    XCTAssertEqual(type("$1,234.567", locale: unitedStates), "1,234.56")
  }

  func testTypingGroupingMarksDoesNotChangeTheNumber() {
    XCTAssertEqual(MoneyInputParser.parse(type("1,234", locale: unitedStates), locale: unitedStates), 1_234)
    XCTAssertEqual(MoneyInputParser.parse(type("1.234,56", locale: germany), locale: germany), 1_234.56)
    XCTAssertEqual(MoneyInputParser.parse(type("12.50", locale: portugal), locale: portugal), 12.5)
  }

  // MARK: - Forms

  func testAnUntouchedPositionKeepsItsNumbers() throws {
    for locale in locales {
      for value in values {
        let fields = HoldingNumberFields(quantity: value, price: value, locale: locale)
        let read = try XCTUnwrap(fields.parsed(locale: locale))
        XCTAssertEqual(read.quantity, value, "\"\(fields.quantity)\" in \(locale.identifier)")
        XCTAssertEqual(read.price, value, "\"\(fields.price)\" in \(locale.identifier)")
      }
    }
  }

  func testSellFormReadsADecimalComma() throws {
    let request = try XCTUnwrap(
      SellStockSheet.request(sharesText: "0,125", sellPriceText: "12,50", sellDate: " 2026-12-24 ", locale: portugal)
    )
    XCTAssertEqual(request.sharesToSell, 0.125)
    XCTAssertEqual(request.sellPrice, 12.5)
    XCTAssertEqual(request.sellDate, "2026-12-24")
  }

  /// A minus must reach the form's "greater than 0" check, not sell 5 shares.
  func testSellFormDoesNotDropAMinus() throws {
    let request = try XCTUnwrap(
      SellStockSheet.request(sharesText: "-5", sellPriceText: "10", sellDate: "2026-12-24", locale: unitedStates)
    )
    XCTAssertEqual(request.sharesToSell, -5)
  }

  func testSellFormPrefillsAPriceItCanRead() {
    for locale in locales {
      for value in values {
        let request = SellStockSheet.request(
          sharesText: "1",
          sellPriceText: SellStockSheet.prefilledPrice(buyPrice: value, locale: locale),
          sellDate: "2026-12-24",
          locale: locale
        )
        XCTAssertEqual(request?.sellPrice, value, "\(value) in \(locale.identifier)")
      }
    }
  }

  func testValuationRangeSurvivesAnUntouchedSave() {
    for locale in locales {
      let range = EditStockValuationView.priceRange(
        lowText: EditStockValuationView.stringValue(1.234, locale: locale),
        highText: EditStockValuationView.stringValue(1_234_567.891, locale: locale),
        locale: locale
      )
      XCTAssertEqual(range?.low, 1.234, locale.identifier)
      XCTAssertEqual(range?.high, 1_234_567.891, locale.identifier)
    }
    let typed = EditStockValuationView.priceRange(lowText: "12,50", highText: "13,75", locale: portugal)
    XCTAssertEqual(typed?.low, 12.5)
    XCTAssertEqual(typed?.high, 13.75)
    XCTAssertEqual(EditStockValuationView.stringValue(nil, locale: portugal), "")
  }

  func testManualImportReadsADecimalComma() {
    let viewModel = ManualImportViewModel(
      bulkCreateStocks: { _ in BulkStockResponse(created: 0, failed: 0, results: []) }
    )
    viewModel.entries = [
      ManualEntry(symbol: "AAPL", quantity: "12,50", price: "0,125"),
      ManualEntry(symbol: "MSFT", quantity: "-5", price: "10")
    ]
    let positions = viewModel.buildPositions(locale: portugal)
    XCTAssertEqual(positions.map(\.symbol), ["AAPL"], "a negative quantity is not a position")
    XCTAssertEqual(positions.first?.quantity, 12.5)
    XCTAssertEqual(positions.first?.price, 0.125)
  }

  func testPriceAlertPrefillKeepsThePrice() {
    for locale in locales {
      for value in values where value > 0 {
        let text = PortfolioTargetAlertSheet.priceText(value, locale: locale)
        XCTAssertEqual(MoneyInputParser.parse(text, locale: locale), value, "\"\(text)\" in \(locale.identifier)")
      }
    }
    XCTAssertEqual(PortfolioTargetAlertSheet.priceText(0, locale: portugal), "")
  }

  // MARK: - Automation

  func testForecastAmountsReadADecimalComma() {
    let fields = ForecastAmountFields(income: "2500,50", spending: "12,50", target: "")
    XCTAssertEqual(fields.incomeValue(locale: portugal), 2_500.5)
    XCTAssertEqual(fields.spendingValue(locale: portugal), 12.5)
    XCTAssertNil(fields.targetValue(locale: portugal))
  }

  func testForecastAmountsSurviveAnUntouchedSave() {
    for locale in locales {
      let fields = ForecastAmountFields(income: 1.234, spending: nil, target: 1_234_567.891, locale: locale)
      XCTAssertEqual(fields.incomeValue(locale: locale), 1.234, locale.identifier)
      XCTAssertNil(fields.spendingValue(locale: locale), locale.identifier)
      XCTAssertEqual(fields.targetValue(locale: locale), 1_234_567.891, locale.identifier)
    }
  }

  func testSmartScreenThresholdKeepsItsValueAndSign() {
    for locale in locales {
      for value in [0.125, -0.125, -5, 1_234.5] {
        let wire = ScreenConditionWire(id: "c1", metric: "roe", comparison: "less_than", period: "annual", value: value)
        XCTAssertEqual(
          ScreenConditionDraft(wire, locale: locale).threshold(locale: locale), value, "\(value) in \(locale.identifier)"
        )
      }
    }
    XCTAssertEqual(ScreenConditionDraft(value: "12,50").threshold(locale: portugal), 12.5)
    XCTAssertNil(ScreenConditionDraft(value: "").threshold(locale: portugal))
  }

  /// The targets are one text field in a fixed format where the comma separates
  /// entries, so the weights keep a dot in every region.
  func testRebalancingTargetsStayInAFixedFormat() throws {
    let targets = [
      RebalanceTargetWire(id: "1", kind: "symbol", symbol: "AAPL", targetWeight: 0.33333),
      RebalanceTargetWire(id: "2", kind: "symbol", symbol: "MSFT", targetWeight: 0.07),
      RebalanceTargetWire(id: "3", kind: "cash", symbol: nil, targetWeight: 0.59667)
    ]
    let text = RebalanceTargetsParser.text(for: targets)
    XCTAssertEqual(text, "AAPL:33.333, MSFT:7, cash:59.667")
    let read = try RebalanceTargetsParser.parse(text)
    XCTAssertEqual(read.map(\.symbol), ["AAPL", "MSFT", nil])
    for (target, original) in zip(read, targets) {
      XCTAssertEqual(target.targetWeight, original.targetWeight, accuracy: 0.000_000_1)
    }
  }

  // MARK: - Tax and scenarios

  func testTaxAlertMinimumReadsADecimalComma() {
    XCTAssertEqual(TaxSettingsSheet.minimumBenefit(from: "250,50", locale: portugal), Decimal(string: "250.5"))
    XCTAssertEqual(TaxSettingsSheet.minimumBenefit(from: "250.50", locale: unitedStates), Decimal(string: "250.5"))
    XCTAssertNil(TaxSettingsSheet.minimumBenefit(from: "", locale: portugal))
  }

  func testTaxAlertMinimumSurvivesAnUntouchedSave() throws {
    for locale in locales {
      for raw in ["0.125", "250.1", "1234567.89", "0"] {
        let amount = try XCTUnwrap(Decimal(string: raw))
        let text = TaxSettingsSheet.minimumBenefitText(amount, locale: locale)
        XCTAssertEqual(TaxSettingsSheet.minimumBenefit(from: text, locale: locale), amount, "\"\(text)\" in \(locale.identifier)")
      }
    }
  }

  func testScenarioShockReadsADecimalCommaAndKeepsItsSign() throws {
    let shock = try parseScenarioScopedShock(target: "Technology", percentage: "-12,5", locale: portugal)
    XCTAssertEqual(shock.0, "Technology")
    XCTAssertEqual(shock.1, -0.125)
    XCTAssertThrowsError(try parseScenarioScopedShock(target: "Technology", percentage: "abc", locale: portugal))
  }
}
