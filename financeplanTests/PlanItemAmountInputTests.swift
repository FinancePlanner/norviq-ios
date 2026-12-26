import Foundation
import XCTest
@testable import financeplan

/// The amount field of a plan item, used by the sheet and by the row editor.
@MainActor
final class PlanItemAmountInputTests: XCTestCase {
  private let portugal = Locale(identifier: "pt_PT")
  private let unitedStates = Locale(identifier: "en_US")

  func testUntouchedTextGivesTheStoredAmount() {
    for locale in [portugal, unitedStates] {
      for stored in [416.625, 0, 0.1 + 0.2, 1_234.567_891, 1_000_000] {
        XCTAssertEqual(PlanItemAmountInput(stored: stored, locale: locale).amount(locale: locale), stored)
      }
    }
    XCTAssertEqual(PlanItemAmountInput(stored: 416.625, locale: portugal).text, "416,625")
    XCTAssertEqual(PlanItemAmountInput(stored: 416.625, locale: unitedStates).text, "416.625")
    XCTAssertEqual(PlanItemAmountInput(stored: 0, locale: portugal).text, "0")
  }

  func testTypedTextWinsExactlyHoweverCloseItIs() {
    for (text, value) in [("416,63", 416.63), ("416,62", 416.62), ("450", 450), ("0", 0)] {
      var input = PlanItemAmountInput(stored: 416.625, locale: portugal)
      input.text = text
      XCTAssertEqual(input.amount(locale: portugal), value, text)
    }
  }

  func testABlankOrUnreadableAmountIsNotSaved() {
    XCTAssertNil(PlanItemAmountInput().amount(locale: portugal), "a new item needs an amount")
    for text in ["", "  ", "abc", ",", "-5"] {
      var input = PlanItemAmountInput(stored: 416.625, locale: portugal)
      input.text = text
      XCTAssertNil(input.amount(locale: portugal), "\"\(text)\"")
    }
  }
}
