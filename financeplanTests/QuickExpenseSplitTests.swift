import StockPlanShared
import XCTest

@testable import financeplan

@MainActor
final class QuickExpenseSplitTests: XCTestCase {
  nonisolated deinit {}

  func testAnUntouchedSplitTakesTheLoadedShare() {
    var split = QuickExpenseSplit(defaultPercent: 100)
    split.shareDidLoad(40)

    XCTAssertEqual(split.userPercent, 40)
    split.mode = .shared
    XCTAssertEqual(split.savedPercent, 40)
  }

  func testAShareThatLoadsAfterSharedWasChosenIsNotTaken() {
    var split = QuickExpenseSplit(defaultPercent: 100)
    split.mode = .shared
    split.shareDidLoad(40)

    XCTAssertEqual(split.savedPercent, 100)
  }

  func testGoingBackToPersonalStillCountsAsAChoice() {
    var split = QuickExpenseSplit(defaultPercent: 100)
    split.mode = .shared
    split.mode = .personal
    split.shareDidLoad(40)
    split.mode = .shared

    XCTAssertEqual(split.savedPercent, 100)
  }

  func testASliderMovedAndReturnedKeepsItsValue() {
    var split = QuickExpenseSplit(defaultPercent: 100)
    split.userPercent = 70
    split.userPercent = 100
    split.shareDidLoad(40)

    XCTAssertEqual(split.userPercent, 100)
  }

  func testAShareLoadedBeforeOpeningIsTheStart() {
    var split = QuickExpenseSplit(defaultPercent: 40)
    split.mode = .shared

    XCTAssertEqual(split.savedPercent, 40)
  }

  func testAPersonalExpenseIsAllTheUsers() {
    XCTAssertEqual(QuickExpenseSplit(defaultPercent: 40).savedPercent, 100)
  }
}
