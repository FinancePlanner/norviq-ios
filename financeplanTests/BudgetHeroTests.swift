import Testing
@testable import financeplan

@Suite("The top of Budget")
@MainActor
struct BudgetHeroTests {
  private func label(_ budget: Double, _ spent: Double, _ when: BudgetPace.When) -> String {
    BudgetHero.label(BudgetStanding(budget: budget, planned: 0, spent: spent), when: when, monthName: "November")
  }

  @Test("The label says what the amount is, and of which time")
  func labels() {
    #expect(label(2000, 706, .current) == "Left this month")
    #expect(label(2000, 706, .past) == "Left at the end of November")
    #expect(label(2000, 0, .future) == "Left in November")
    #expect(label(2000, 2100, .current) == "Over budget")
    #expect(label(2000, 2100, .past) == "Over budget")
    #expect(label(0, 706, .current) == "Spent this month")
    #expect(label(0, 706, .past) == "Spent in November")
  }

  @Test("Refunds above the spending are not a negative percentage")
  func refunds() {
    #expect(BudgetHero.spentPercent(BudgetStanding(budget: 2000, planned: 0, spent: 706)) == 35)
    #expect(BudgetHero.spentPercent(BudgetStanding(budget: 2000, planned: 0, spent: -60)) == 0)
  }
}
