import Foundation
import StockPlanShared
import XCTest
@testable import financeplan

/// The separator a user types is only meaningful next to their locale: "4,123"
/// is four-and-a-bit in Lisbon and four thousand in Chicago. These pin both
/// readings rather than guessing from the digit count.
@MainActor
final class MoneyInputParserTests: XCTestCase {
  private let portugal = Locale(identifier: "pt_PT")
  private let unitedStates = Locale(identifier: "en_US")

  func testThreeDecimalsAreDecimalsWhenTheSeparatorIsTheLocaleDecimalSeparator() {
    XCTAssertEqual(MoneyInputParser.parse("4,123", locale: portugal), 4.123)
    XCTAssertEqual(MoneyInputParser.parse("4.123", locale: unitedStates), 4.123)
  }

  func testThreeDigitsAfterTheGroupingSeparatorAreThousands() {
    XCTAssertEqual(MoneyInputParser.parse("1.234", locale: portugal), 1234)
    XCTAssertEqual(MoneyInputParser.parse("1,234", locale: unitedStates), 1234)
  }

  func testUpToThreeDigitsBeforeTheGroupingSeparatorAreThousands() {
    XCTAssertEqual(MoneyInputParser.parse("12.345", locale: portugal), 12_345)
    XCTAssertEqual(MoneyInputParser.parse("123.456", locale: portugal), 123_456)
    XCTAssertEqual(MoneyInputParser.parse("12,345", locale: unitedStates), 12_345)
    XCTAssertEqual(MoneyInputParser.parse("123,456", locale: unitedStates), 123_456)
  }

  /// No one groups a number that starts with zero: "0.125" is an eighth on a
  /// Portuguese phone too.
  func testAGroupNeverStartsWithZero() {
    for locale in [portugal, unitedStates] {
      XCTAssertEqual(MoneyInputParser.parse("0.125", locale: locale), 0.125, locale.identifier)
      XCTAssertEqual(MoneyInputParser.parse("0,125", locale: locale), 0.125, locale.identifier)
      XCTAssertEqual(MoneyInputParser.parse("00.125", locale: locale), 0.125, locale.identifier)
      XCTAssertEqual(MoneyInputParser.parse("012,345", locale: locale), 12.345, locale.identifier)
      XCTAssertEqual(MoneyInputParser.parse("0.000", locale: locale), 0, locale.identifier)
    }
  }

  func testMoreThanThreeDigitsBeforeALoneSeparatorMakeItADecimalMark() {
    for locale in [portugal, unitedStates] {
      XCTAssertEqual(MoneyInputParser.parse("1234.567", locale: locale), 1234.567, locale.identifier)
      XCTAssertEqual(MoneyInputParser.parse("1234,567", locale: locale), 1234.567, locale.identifier)
    }
  }

  func testBothSeparatorsTogetherReadAsGroupingThenDecimal() {
    XCTAssertEqual(MoneyInputParser.parse("1.234,56", locale: portugal), 1234.56)
    XCTAssertEqual(MoneyInputParser.parse("1,234.56", locale: unitedStates), 1234.56)
  }

  func testTwoDecimalsStayDecimalsInEitherLocale() {
    XCTAssertEqual(MoneyInputParser.parse("4,12", locale: portugal), 4.12)
    XCTAssertEqual(MoneyInputParser.parse("4.12", locale: unitedStates), 4.12)
  }

  func testPlainIntegersParse() {
    XCTAssertEqual(MoneyInputParser.parse("4", locale: portugal), 4)
    XCTAssertEqual(MoneyInputParser.parse("4", locale: unitedStates), 4)
  }

  func testJunkIsRejected() {
    XCTAssertNil(MoneyInputParser.parse("", locale: portugal))
    XCTAssertNil(MoneyInputParser.parse("   ", locale: portugal))
    XCTAssertNil(MoneyInputParser.parse(",", locale: portugal))
    XCTAssertNil(MoneyInputParser.parse("abc", locale: portugal))
  }

  func testTheSameSeparatorRepeatedIsGroupingInEitherLocale() {
    XCTAssertEqual(MoneyInputParser.parse("10,000,000", locale: unitedStates), 10_000_000)
    XCTAssertEqual(MoneyInputParser.parse("10.000.000", locale: portugal), 10_000_000)
    XCTAssertEqual(MoneyInputParser.parse("10,000,000", locale: portugal), 10_000_000)
    XCTAssertEqual(MoneyInputParser.parse("1.000.000", locale: unitedStates), 1_000_000)
  }

  func testMixedSeparatorsStillReadTheLastAsDecimal() {
    XCTAssertEqual(MoneyInputParser.parse("1,234,567.89", locale: unitedStates), 1_234_567.89)
    XCTAssertEqual(MoneyInputParser.parse("1.234.567,89", locale: portugal), 1_234_567.89)
  }

  // MARK: - Malformed text

  /// Dropping what does not fit turned "12,,50" into 1250 and "1e5" into 15.
  func testMalformedTextIsNotANumber() {
    let malformed = [
      // A separator that is neither one decimal mark nor thousands groups.
      "0,5,", "12,,50", "12.50.", "1,2,3", "12,34,56", "1234,567,890", "1.234.56", "1,234,5678",
      "1.234,567.89", "1,234.56,78", "1.234,567,890", ",,", ".,", "0,125,000",
      // A minus that does not lead.
      "10-5", "5-", "--5", "-", "$-5", "5 -",
      // Anything that is not part of a number.
      "1e5", "5abc", "12,50 EUR", "50%", "1/2", "\u{00BD}", "\u{2463}", "\u{4E94}", "+5", "(5)", "0x10", "1_000",
      // Spaces and apostrophes group, so they follow the same rule.
      "12 50", "1 2 3", "1'23", "1 234'567", "1,5 234",
      // Currency signs belong at one end, once.
      "5$0", "$5$", "$"
    ]
    for text in malformed {
      for locale in [portugal, unitedStates] {
        XCTAssertNil(MoneyInputParser.parse(text, locale: locale), "\"\(text)\" in \(locale.identifier)")
        XCTAssertNil(MoneyInputParser.parseSigned(text, locale: locale), "\"\(text)\" in \(locale.identifier)")
        XCTAssertNil(MoneyInputParser.parseRate(text, locale: locale), "\"\(text)\" in \(locale.identifier)")
        XCTAssertNil(MoneyInputParser.decimal(text, locale: locale), "\"\(text)\" in \(locale.identifier)")
      }
    }
  }

  func testWellFormedNumbersStillRead() {
    let numbers: [(String, Double)] = [
      ("10,000,000", 10_000_000), ("1,23,456", 123_456), ("1.234.567,89", 1_234_567.89), ("1,234,567.89", 1_234_567.89),
      ("1 234,5", 1_234.5), ("1\u{00A0}234,5", 1_234.5), ("1\u{202F}234\u{202F}567,5", 1_234_567.5), ("1 234", 1_234),
      ("1'234.5", 1_234.5), ("1\u{2019}234.5", 1_234.5), ("1 234.567", 1_234.567),
      ("$1,234.50", 1_234.5), ("1.234,50 \u{20AC}", 1_234.5), ("\u{20AC} 5", 5), (" 12 ", 12),
      ("5,", 5), ("5.", 5), (",5", 0.5), ("007", 7)
    ]
    for (text, value) in numbers {
      for locale in [portugal, unitedStates] {
        XCTAssertEqual(MoneyInputParser.parse(text, locale: locale), value, "\"\(text)\" in \(locale.identifier)")
      }
    }
    XCTAssertEqual(MoneyInputParser.parseSigned("-$5", locale: unitedStates), -5)
    XCTAssertEqual(MoneyInputParser.parseSigned("- 5", locale: unitedStates), -5)
  }

  func testDigitsAndMarksOfOtherScriptsAreRead() {
    for locale in [portugal, unitedStates, Locale(identifier: "ar_EG"), Locale(identifier: "fa_IR")] {
      XCTAssertEqual(MoneyInputParser.parse("\u{0661}\u{0662}\u{066B}\u{0665}", locale: locale), 12.5, locale.identifier)
      XCTAssertEqual(
        MoneyInputParser.parse("\u{0661}\u{066C}\u{0662}\u{0663}\u{0664}\u{066B}\u{0665}", locale: locale), 1_234.5, locale.identifier
      )
      XCTAssertEqual(MoneyInputParser.parse("\u{06F1}\u{06F2}", locale: locale), 12, locale.identifier)
      XCTAssertEqual(MoneyInputParser.parse("\u{0967}\u{0968}.\u{096B}", locale: locale), 12.5, locale.identifier)
      XCTAssertEqual(MoneyInputParser.parse("\u{FF11}\u{FF12}", locale: locale), 12, locale.identifier)
      XCTAssertNil(MoneyInputParser.parse("1\u{066B}5\u{066B}2", locale: locale), locale.identifier)
      XCTAssertNil(MoneyInputParser.parse("1\u{066C}5", locale: locale), locale.identifier)
    }
  }

  /// The filter must not strip a mark the parser reads: 12.5 would become 125.
  func testTypingKeepsTheMarksOfOtherScripts() {
    XCTAssertEqual(
      MoneyInputParser.filtered("\u{0661}\u{0662}\u{066B}\u{0665}\u{0660}\u{0660}", locale: Locale(identifier: "ar_EG")),
      "\u{0661}\u{0662}\u{066B}\u{0665}\u{0660}"
    )
  }

  // MARK: - Rates

  func testALoneSeparatorInARateIsTheDecimalMark() {
    for locale in [portugal, unitedStates] {
      for (text, value) in [
        ("1.085", 1.085), ("1,085", 1.085), ("0.125", 0.125), ("12,345", 12.345), ("-1.085", -1.085), ("4", 4), ("4,5", 4.5),
        ("1.234,56", 1_234.56), ("1,234.56", 1_234.56)
      ] {
        XCTAssertEqual(MoneyInputParser.parseRate(text, locale: locale), value, "\"\(text)\" in \(locale.identifier)")
      }
      XCTAssertEqual(MoneyInputParser.decimalRate("1.085", locale: locale), Decimal(string: "1.085"), locale.identifier)
      XCTAssertEqual(SpreadsheetExchangeRateRow.rate("1.085", locale: locale), 1.085, locale.identifier)
      XCTAssertEqual(SpreadsheetExchangeRateRow.rate("1,085", locale: locale), 1.085, locale.identifier)
      for refused in ["", "abc", "0", "-1", "1..085"] {
        XCTAssertNil(SpreadsheetExchangeRateRow.rate(refused, locale: locale), refused)
      }
    }
  }

  func testAPrefilledRateReadsBackAsTheSameRate() {
    for locale in [portugal, unitedStates] {
      for value in [1.085, 0.125, 16_250.5, 1_500, 1_234.567, -5_000, 0.000_012_34] {
        let text = MoneyInputParser.text(for: value, locale: locale)
        XCTAssertEqual(MoneyInputParser.parseRate(text, locale: locale), value, "\"\(text)\" in \(locale.identifier)")
      }
    }
  }

  func testEveryPercentageFieldUsesTheRateRule() throws {
    XCTAssertEqual(try parseScenarioScopedShock(target: "NVDA", percentage: "-1.085", locale: portugal).1 ?? 0, -0.01085, accuracy: 1e-12)

    var tax = TaxProfileNumberFields()
    tax.estimatedIncome = "50.000"
    tax.primaryRate = "28.125"
    let values = try XCTUnwrap(tax.values(for: .portugal, locale: portugal))
    XCTAssertEqual(values.primaryRate, Decimal(string: "0.28125"))
    XCTAssertEqual(values.estimatedIncome, 50_000, "an income is money")

    let autobuy = AutobuyEditorModel(currency: "EUR", service: MockTerminalPositionsService(), locale: portugal)
    autobuy.inputs.cadence = .percentOfContribution
    autobuy.inputs.percent.text = "12.125"
    XCTAssertEqual(try XCTUnwrap(autobuy.percentFraction), 0.12125, accuracy: 1e-12)
    autobuy.inputs.amount.text = "1.500"
    XCTAssertEqual(autobuy.inputs.amount.value(locale: portugal), 1_500, "the monthly base is money")
  }

  func testTheSignIsIgnoredAsBefore() {
    // Shared by many screens that don't check for a positive amount, so a
    // minus is dropped rather than producing a negative. Screens that must
    // refuse a minus check the raw text (see PilotFollowRules.capitalProblem(text:)).
    XCTAssertEqual(MoneyInputParser.parse("-500", locale: unitedStates), 500)
  }
}
