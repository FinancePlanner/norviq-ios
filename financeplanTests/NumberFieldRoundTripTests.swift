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
    0, 1, 10, 1_000, 1_234_567, 0.125, 1.234, 1_234.5, 0.000_000_01, 1_234_567.891, 12.5, 0.1, 99.999,
    0.000_05, 0.000_012_34, 0.123_456_78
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

  /// Coins are held in fractions that `String(Double)` writes as "5e-05",
  /// which the parser reads as 505 in every region. Quantity and price differ
  /// here so that one cannot stand in for the other.
  func testAnUntouchedCryptoHoldingKeepsItsQuantityAndPrice() throws {
    let amounts = [0.125, 0.000_05, 0.000_012_34, 0.123_456_78, 1_234.5]
    for locale in [portugal, unitedStates] {
      for quantity in amounts {
        for price in amounts {
          let fields = HoldingNumberFields(quantity: quantity, price: price, locale: locale)
          let saved = try XCTUnwrap(fields.parsed(locale: locale))

          XCTAssertEqual(saved.quantity, quantity, "quantity \"\(fields.quantity)\" in \(locale.identifier)")
          XCTAssertEqual(saved.price, price, "price \"\(fields.price)\" in \(locale.identifier)")
          XCTAssertFalse((fields.quantity + fields.price).lowercased().contains("e"), "\(fields)")
        }
      }
    }
  }

  func testCryptoPrefillShowsEveryDecimal() {
    let fields = HoldingNumberFields(quantity: 0.000_05, price: 0.123_456_78, locale: portugal)
    XCTAssertEqual(fields.quantity, "0,00005")
    XCTAssertEqual(fields.price, "0,12345678")
    XCTAssertEqual(HoldingNumberFields(quantity: 0.000_012_34, price: 1, locale: unitedStates).quantity, "0.00001234")
  }

  func testScreenshotAndReceiptRowsKeepTheirNumbers() {
    for locale in locales {
      for value in values {
        let row = ScreenshotImportViewModel.format(value, locale: locale)
        XCTAssertEqual(ScreenshotImportViewModel.parse(row, locale: locale), value, "\"\(row)\" in \(locale.identifier)")
        XCTAssertFalse(row.contains("e"), row)

        let line = ReceiptBatchImportViewModel.format(value, locale: locale)
        XCTAssertEqual(ReceiptBatchImportViewModel.parse(line, locale: locale), value, "\"\(line)\" in \(locale.identifier)")
      }
    }
    XCTAssertEqual(ScreenshotImportViewModel.parse("1.234,56", locale: portugal), 1_234.56)
    XCTAssertEqual(ReceiptBatchImportViewModel.parse("1.234,56", locale: portugal), 1_234.56)
    XCTAssertNil(ScreenshotImportViewModel.parse("", locale: portugal))
  }

  func testDecimalFieldsKeepTheirNumbers() throws {
    let amounts = try ["0", "0.125", "0.00005", "1234567.89", "5.5", "-3000.25"].map { try XCTUnwrap(Decimal(string: $0)) }
    for locale in locales {
      for amount in amounts {
        let text = MoneyInputParser.text(forDecimal: amount, locale: locale)
        XCTAssertEqual(MoneyInputParser.decimal(text, locale: locale), amount, "\"\(text)\" in \(locale.identifier)")
      }
    }
    XCTAssertEqual(MoneyInputParser.text(forDecimal: amounts[1], locale: portugal), "0,125")
    XCTAssertEqual(MoneyInputParser.decimal("1.234,56", locale: portugal), Decimal(string: "1234.56"))
    XCTAssertNil(MoneyInputParser.decimal("", locale: portugal))
  }

  /// Including a lot in the tax form fills in its remaining quantity.
  func testTaxLotQuantityKeepsItsNumber() throws {
    for text in ["12.345", "0.125", "1234.5", "10"] {
      let quantity = try XCTUnwrap(Decimal(string: text))
      for locale in locales {
        let prefill = TaxFundAnnualInputSheet.quantityText(quantity, locale: locale)
        XCTAssertEqual(MoneyInputParser.decimal(prefill, locale: locale), quantity, "\"\(prefill)\" in \(locale.identifier)")
      }
    }
  }

  func testTerminalPrefillKeepsSmallNumbersWithoutShowingRoundingNoise() {
    for locale in locales {
      for value in values where value > 0 {
        let input = TerminalNumberInput(value: value, usesUnits: false, locale: locale)
        XCTAssertEqual(input.value(locale: locale), value, "\"\(input.text)\" in \(locale.identifier)")
      }
    }
    XCTAssertEqual(TerminalNumberInput(value: 0.07 * 100, usesUnits: false, locale: unitedStates).text, "7")
  }

  func testSellFormReadsADecimalComma() throws {
    let request = try XCTUnwrap(
      SellStockSheet.request(sharesText: "0,125", sellPriceText: "12,50", sellDate: " 2026-12-24 ", locale: portugal)
    )
    XCTAssertEqual(request.sharesToSell, 0.125)
    XCTAssertEqual(request.sellPrice, 12.5)
    XCTAssertEqual(request.sellDate, "2026-12-24")
  }

  func testSellFormReadsAFractionWithEitherMark() throws {
    for locale in [portugal, unitedStates] {
      for text in ["0.125", "0,125"] {
        let request = try XCTUnwrap(
          SellStockSheet.request(sharesText: text, sellPriceText: "10", sellDate: "2026-12-24", locale: locale)
        )
        XCTAssertEqual(request.sharesToSell, 0.125, "\(text) in \(locale.identifier)")
      }
    }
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

  func testForecastAmountsReadADecimalComma() throws {
    let fields = ForecastAmountFields(income: "2500,50", spending: "12,50", target: "")
    let values = try fields.values(locale: portugal)
    XCTAssertEqual(values.income, 2_500.5)
    XCTAssertEqual(values.spending, 12.5)
    XCTAssertNil(values.target)
  }

  func testForecastAmountsSurviveAnUntouchedSave() throws {
    for locale in locales {
      let fields = ForecastAmountFields(income: 1.234, spending: nil, target: 1_234_567.891, locale: locale)
      let values = try fields.values(locale: locale)
      XCTAssertEqual(values.income, 1.234, locale.identifier)
      XCTAssertNil(values.spending, locale.identifier)
      XCTAssertEqual(values.target, 1_234_567.891, locale.identifier)
    }
  }

  func testSmartScreenThresholdKeepsItsValueAndSign() {
    for locale in locales {
      for value in [0.125, -0.125, -5, 1_234.5] {
        let wire = ScreenConditionWire(id: "c1", metric: "roe", comparison: "less_than", period: "annual", value: value)
        for unit in ["percent", "ratio", "currency"] {
          XCTAssertEqual(
            ScreenConditionDraft(wire, locale: locale).threshold(unit: unit, locale: locale), value,
            "\(value) \(unit) in \(locale.identifier)"
          )
        }
      }
    }
    XCTAssertEqual(ScreenConditionDraft(value: "12,50").threshold(unit: "currency", locale: portugal), 12.5)
    XCTAssertNil(ScreenConditionDraft(value: "").threshold(unit: "currency", locale: portugal))
    XCTAssertNil(ScreenConditionDraft(value: "12,,50").threshold(unit: "currency", locale: portugal))
  }

  /// "Growth above 1.125" is a rate; only a price or market cap is grouped.
  func testOnlyACurrencyThresholdReadsALoneDotAsGrouping() {
    let draft = ScreenConditionDraft(value: "1.125")
    XCTAssertEqual(draft.threshold(unit: "currency", locale: portugal), 1_125)
    XCTAssertEqual(draft.threshold(unit: "percent", locale: portugal), 1.125)
    XCTAssertEqual(draft.threshold(unit: "ratio", locale: portugal), 1.125)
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
    XCTAssertEqual(MoneyInputParser.decimal("250,50", locale: portugal), Decimal(string: "250.5"))
    XCTAssertEqual(MoneyInputParser.decimal("250.50", locale: unitedStates), Decimal(string: "250.5"))
    XCTAssertNil(MoneyInputParser.decimal("", locale: portugal))
  }

  func testTaxAlertMinimumSurvivesAnUntouchedSave() throws {
    for locale in locales {
      for raw in ["0.125", "250.1", "1234567.89", "0"] {
        let amount = try XCTUnwrap(Decimal(string: raw))
        let text = MoneyInputParser.text(forDecimal: amount, locale: locale)
        XCTAssertEqual(MoneyInputParser.decimal(text, locale: locale), amount, "\"\(text)\" in \(locale.identifier)")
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
