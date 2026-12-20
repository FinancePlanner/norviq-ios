import XCTest
import StockPlanShared
@testable import financeplan

final class CadenceZoneChartTests: XCTestCase {
  private func level(_ kind: CadenceZoneKind, _ price: Double) -> CadenceStockTabModel.Level {
    CadenceStockTabModel.Level(kind: kind, price: price, isUpper: kind == .extended || kind == .veryExtended)
  }

  /// 4x at 141 and 3x at 144 on a 100…200 chart sit 3% apart: their labels
  /// would overlap, so only the zone nearer the price keeps its label.
  func testCloseLevelsKeepOneLabel() {
    let levels = [level(.x4, 141), level(.x3, 144), level(.x2, 170)]
    let labelled = CadenceZoneChart.labelledKinds(levels, span: 100)
    XCTAssertEqual(labelled, [.x3, .x2])
  }

  func testLevelsFarApartAllKeepTheirLabels() {
    let levels = [level(.x4, 120), level(.x3, 140), level(.x2, 160), level(.extended, 190)]
    XCTAssertEqual(CadenceZoneChart.labelledKinds(levels, span: 100), [.x4, .x3, .x2, .extended])
  }

  /// The upper levels thin the same way: Very extended gives way to Extended.
  func testUpperLevelsGiveWayTowardsThePrice() {
    let levels = [level(.x2, 120), level(.extended, 180), level(.veryExtended, 184)]
    XCTAssertEqual(CadenceZoneChart.labelledKinds(levels, span: 100), [.x2, .extended])
  }

  func testNoSpanLabelsNothing() {
    XCTAssertEqual(CadenceZoneChart.labelledKinds([level(.x2, 10)], span: 0), [])
  }
}
