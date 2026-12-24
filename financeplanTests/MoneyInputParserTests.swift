import Foundation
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

  func testTheSignIsIgnoredAsBefore() {
    // Shared by many screens that don't check for a positive amount, so a
    // minus is dropped rather than producing a negative. Screens that must
    // refuse a minus check the raw text (see PilotFollowRules.capitalProblem(text:)).
    XCTAssertEqual(MoneyInputParser.parse("-500", locale: unitedStates), 500)
  }
}
