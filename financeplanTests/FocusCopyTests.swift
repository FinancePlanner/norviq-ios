import Foundation
import XCTest

@testable import financeplan

@MainActor
final class FocusCopyTests: XCTestCase {
  private let en = Locale(identifier: "en_US")
  private let pt = Locale(identifier: "pt_PT")

  private func item(_ kind: FocusKind, _ params: FocusParams) -> FocusItem {
    FocusItem(kind: kind, key: "k", params: params)
  }

  private func budget(state: String, spent: Double, planned: Double, daysLeft: Int = 11) -> FocusItem {
    item(
      .budget,
      FocusParams(
        state: state, month: "2026-11", spent: spent, planned: planned, remaining: planned - spent,
        daysLeft: daysLeft))
  }

  func testBudgetNear() {
    let near = budget(state: "near", spent: 1588, planned: 2000)
    XCTAssertEqual(
      FocusCopy.text(near, locale: en, currency: "EUR"), "November budget: €412.00 left · 11 days")
  }

  func testBudgetNearOneDay() {
    let near = budget(state: "near", spent: 1588, planned: 2000, daysLeft: 1)
    XCTAssertEqual(
      FocusCopy.text(near, locale: en, currency: "EUR"), "November budget: €412.00 left · 1 day")
  }

  func testBudgetNearPortuguese() {
    let near = budget(state: "near", spent: 1588, planned: 2000)
    XCTAssertEqual(
      FocusCopy.text(near, locale: pt, currency: "EUR"), "Orçamento de novembro: 412,00\u{00A0}€ restantes · 11 dias")
  }

  func testBudgetOver() {
    let over = budget(state: "over", spent: 2100, planned: 2000)
    XCTAssertEqual(FocusCopy.text(over, locale: en, currency: "EUR"), "November budget: €100.00 over")
  }

  func testBudgetWithoutCurrencyPrintsDash() {
    let over = budget(state: "over", spent: 2100, planned: 2000)
    XCTAssertEqual(FocusCopy.text(over, locale: en, currency: nil), "November budget: 100.00\u{00A0}\u{2014} over")
  }

  func testGoals() {
    XCTAssertEqual(
      FocusCopy.text(item(.goals, FocusParams(count: 2, goalId: "g", title: "House")), locale: en, currency: nil),
      "2 goals behind plan")
    XCTAssertEqual(
      FocusCopy.text(item(.goals, FocusParams(count: 1, goalId: "g", title: "House")), locale: en, currency: nil),
      "House is behind plan")
  }

  func testRebalance() {
    let params = FocusParams(
      alertId: "a", scopeName: "Main", driftBasisPoints: -620, thresholdBasisPoints: 500)
    XCTAssertEqual(
      FocusCopy.text(item(.rebalance, params), locale: en, currency: nil), "Rebalance Main: 6.2% off target")
  }

  func testEarnings() {
    XCTAssertEqual(
      FocusCopy.text(
        item(.earnings, FocusParams(symbols: ["NVDA", "AMD"], date: "2026-11-21")), locale: en, currency: nil),
      "Review 2 upcoming earnings: NVDA, AMD")
    XCTAssertEqual(
      FocusCopy.text(
        item(.earnings, FocusParams(symbols: ["NVDA"], date: "2026-11-21")), locale: en, currency: nil),
      "Earnings this week: NVDA")
  }

  func testSetup() {
    XCTAssertEqual(
      FocusCopy.text(item(.setup, FocusParams(step: "set_budget")), locale: en, currency: nil), "Set your budget")
    XCTAssertEqual(
      FocusCopy.text(item(.setup, FocusParams(step: "set_budget")), locale: pt, currency: nil),
      "Definir o seu orçamento")
  }
}
