import Foundation
import Testing
@testable import financeplan

@Suite("The cards in Reports, Spending")
@MainActor
struct SpendingReportCardsTests {
  @Test("The ring shows what is left, and is full once the budget is passed", arguments: [
    (706.0, 65, "65%", 0.65), (0, 100, "100%", 1), (-20, 100, "100%", 1), (2000, 0, "0%", 0), (1999, 0, "<1%", 0),
    (2001, 0, "<1%", 1), (2300, 15, "15%", 1)
  ])
  func ring(spent: Double, percent: Int, text: String, fraction: Double) {
    let standing = BudgetStanding(budget: 2000, planned: 0, spent: spent)
    #expect(BudgetUseCard.ringPercent(standing) == percent)
    #expect(BudgetUseCard.ringText(standing) == text)
    #expect(BudgetUseCard.ringFraction(standing) == fraction)
  }

  @Test("A touched bar says its entries, its part of the plan and what is outside it")
  func detail() {
    func text(_ amount: Double, entries: Int?, covered: Double = 0, planned: Double? = nil) -> String {
      CategoryBarsCard.detail(
        CategorySpending(
          id: "food", title: "Groceries", amount: amount, entries: entries, covered: covered, planned: planned),
        currencyCode: "USD")
    }
    #expect(text(148.2, entries: 2, covered: 148.2, planned: 320) == "2 entries, 46% of plan")
    #expect(text(148.2, entries: 1) == "1 entry, not in plan")
    #expect(text(148.2, entries: nil, covered: 148.2, planned: 100) == "148% of plan")
    #expect(text(1, entries: 1, covered: 1, planned: 320) == "1 entry, <1% of plan")
    let rest = MoneyFormatter.string(300, currencyCode: "USD")
    #expect(text(1005, entries: 2, covered: 705, planned: 700) == "2 entries, 101% of plan, \(rest) not in plan")
  }

  @Test("Only the current month names a day")
  func monthText() throws {
    let calendar = Calendar(identifier: .gregorian)
    let month = BudgetMonthSummary(
      monthStart: try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 1))), planned: 0,
      actual: 0, salary: 0, pillarActuals: [:], pillarPlans: [:])
    let during = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 12)))
    let after = try #require(calendar.date(from: DateComponents(year: 2027, month: 1, day: 1)))
    #expect(ExpensesComparisonScreen.monthText(month, today: during) == month.longLabel + ", day 12 of 31")
    #expect(ExpensesComparisonScreen.monthText(month, today: after) == month.longLabel)
  }

  @Test("The names cards are saved under on phones stay")
  func savedNames() throws {
    let saved = Data(#"["Spending","Savings Rate","Budget Tracking","Net Worth","Cash Flow"]"#.utf8)
    #expect(try JSONDecoder().decode([ReportCard].self, from: saved) == [.spending, .savings, .budget, .netWorth, .cashFlow])
  }

  @Test("The order for a new phone has every card once")
  func defaultOrder() {
    #expect(ReportCard.defaultOrder.count == ReportCard.allCases.count)
    #expect(Set(ReportCard.defaultOrder) == Set(ReportCard.allCases))
  }
}
