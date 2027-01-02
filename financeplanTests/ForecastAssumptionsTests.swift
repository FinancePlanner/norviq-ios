import XCTest
@testable import financeplan

final class ForecastAssumptionsTests: XCTestCase {
    func testPERangeFollowsExpectedEarnings() {
        // 108 is the P/E on a weak year, 40 the one on expected earnings.
        let range = ForecastAssumptions.peRange(forward: 40, trailing: 108)
        XCTAssertEqual(range.low, 36, accuracy: 0.0001)
        XCTAssertEqual(range.high, 44, accuracy: 0.0001)
    }

    func testPERangeWithoutExpectedEarnings() {
        XCTAssertEqual(ForecastAssumptions.peRange(forward: nil, trailing: 30).high, 33, accuracy: 0.0001)
        XCTAssertEqual(ForecastAssumptions.peRange(forward: -12, trailing: 30).low, 27, accuracy: 0.0001)
        XCTAssertEqual(ForecastAssumptions.peRange(forward: nil, trailing: nil).low, 18, accuracy: 0.0001)
    }

    func testPERangeNeverCloses() {
        let range = ForecastAssumptions.peRange(forward: 4, trailing: nil)
        XCTAssertEqual(range.low, 8, accuracy: 0.0001)
        XCTAssertEqual(range.high, 9, accuracy: 0.0001)

        let worse = ForecastAssumptions.peRange(range, shiftedBy: -2)
        XCTAssertEqual(worse.low, 8, accuracy: 0.0001)
        XCTAssertEqual(worse.high, 9, accuracy: 0.0001)
    }

    func testBaseNetMargin() {
        XCTAssertEqual(ForecastAssumptions.baseNetMargin(reported: 0.17, firstProjected: 0.3), 0.17, accuracy: 0.0001)
        XCTAssertEqual(ForecastAssumptions.baseNetMargin(reported: nil, firstProjected: 0.124), 0.124, accuracy: 0.0001)
        XCTAssertEqual(ForecastAssumptions.baseNetMargin(reported: -0.1, firstProjected: 0.3), 0.05, accuracy: 0.0001)
    }

    func testNetMarginGrowsToTheTerminalOne() {
        XCTAssertEqual(ForecastAssumptions.netMargin(current: 0.17, terminal: 0.22, yearsAhead: 2), 0.19, accuracy: 0.0001)
        XCTAssertEqual(ForecastAssumptions.netMargin(current: 0.20, terminal: 0.22, yearsAhead: 5), 0.22, accuracy: 0.0001)
    }

    func testNetMarginAboveTheTerminalOneStays() {
        XCTAssertEqual(ForecastAssumptions.netMargin(current: 0.62, terminal: 0.22, yearsAhead: 3), 0.62, accuracy: 0.0001)
    }
}
