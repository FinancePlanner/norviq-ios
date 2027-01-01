import Foundation
import StockPlanShared
import Testing
@testable import financeplan

@Suite("A month's spending by category")
@MainActor
struct CategorySpendingTests {
  private let names = SpendingCategoryNames([
    ExpenseCategoryResponse(id: "food", name: "Groceries"), ExpenseCategoryResponse(id: "coffee", name: "Coffee")
  ])

  private func spend(
    _ title: String, _ amount: Double, category: String? = nil, on item: BudgetPlanItem? = nil, share: Double? = nil
  ) -> BudgetActivity {
    BudgetActivity(
      title: title, amount: amount, pillar: .fundamentals, occurredOn: .now, linkedPlanItemID: item?.id,
      categoryId: category, splitMode: share == nil ? .personal : .shared, userSharePercent: share ?? 100)
  }

  private func rows(_ activities: [BudgetActivity], _ items: [BudgetPlanItem] = []) -> [CategorySpending] {
    CategorySpending.rows(activities: activities, items: items, names: names)
  }

  @Test("The largest comes first, and an expense without a category goes under its pillar")
  func order() {
    let result = rows([
      spend("Espresso", 1, category: "coffee"), spend("Lidl", 52.1, category: "food"), spend("Rent", 705),
      spend("Lidl", 96.1, category: "food"), spend("Old", 3, category: "deleted")
    ])
    #expect(result.map(\.title) == [BudgetPillar.fundamentals.title, "Groceries", "Coffee"])
    #expect(result.map(\.amount) == [708, 148.2, 1])
    #expect(result.map(\.entries) == [2, 2, 1])
  }

  @Test("A shared expense counts your share")
  func share() {
    #expect(rows([spend("Rent", 705, share: 50)]).map(\.amount) == [352.5])
  }

  @Test("A category's plan is what its items plan, by Budget's own rule")
  func planned() {
    let byCategory = BudgetPlanItem(title: "Food at home", plannedAmount: 320, pillar: .fundamentals, categoryId: "food")
    let byLink = BudgetPlanItem(title: "Flat", plannedAmount: 700, pillar: .fundamentals)
    let unused = BudgetPlanItem(title: "Gym", plannedAmount: 30, pillar: .fundamentals)
    let result = rows(
      [spend("Rent", 705, on: byLink), spend("Lidl", 148.2, category: "food"), spend("Espresso", 1, category: "coffee")],
      [byCategory, byLink, unused])
    #expect(result.map(\.planned) == [700, 320, nil])
  }

  @Test("An item that covers two categories is the plan of both")
  func plannedInTwo() {
    let out = BudgetPlanItem(title: "Out", plannedAmount: 50, pillar: .fundamentals)
    let result = rows([spend("Lunch", 30, category: "food", on: out), spend("Latte", 3, category: "coffee", on: out)], [out])
    #expect(result.map(\.planned) == [50, 50])
    #expect(result.map(\.covered) == [30, 3])
  }

  @Test("What no item covers stays apart from what the plan covers")
  func partlyPlanned() {
    let flat = BudgetPlanItem(title: "Flat", plannedAmount: 700, pillar: .fundamentals)
    let result = rows([spend("Rent", 705, on: flat), spend("Dentist", 300)], [flat])
    #expect(result.map(\.amount) == [1005])
    #expect(result.map(\.covered) == [705])
    #expect(result.map(\.planned) == [700])
  }

  @Test("A category's plan has all of its items, also one without spending yet")
  func allItems() {
    let market = BudgetPlanItem(title: "Market", plannedAmount: 300, pillar: .fundamentals, categoryId: "food")
    let bakery = BudgetPlanItem(title: "Bakery", plannedAmount: 100, pillar: .fundamentals, categoryId: "food")
    let result = rows([spend("Lidl", 200, category: "food", on: market)], [market, bakery])
    #expect(result.map(\.planned) == [400])
  }

  @Test("Rows that are not what the month spent are not shown")
  func matching() {
    let result = rows([spend("Lidl", 0.1, category: "food"), spend("Latte", 0.2, category: "coffee")])
    #expect(CategorySpending.matching(result, spent: 0.3) == result)
    #expect(CategorySpending.matching(result, spent: 0.31) == nil)
    #expect(CategorySpending.matching([], spent: 0) == [])
  }

  @Test("The pillar totals count your share and leave out the empty ones")
  func pillars() {
    let month = BudgetMonthSummary(
      monthStart: .now, planned: 1000, actual: 900, salary: 2000, pillarActuals: [.fun: 900], pillarPlans: [:],
      myPillarActuals: [.fun: 100, .fundamentals: 350, .futureYou: 0], myPillarPlans: [.fundamentals: 500, .fun: 0])
    let result = CategorySpending.pillars(of: month)
    #expect(result.map(\.title) == [BudgetPillar.fundamentals.title, BudgetPillar.fun.title])
    #expect(result.map(\.amount) == [350, 100])
    #expect(result.map(\.planned) == [500, nil])
    #expect(result.allSatisfy { $0.entries == nil })
  }

  @Test("Shared spending has its full amount and your part")
  func shared() {
    #expect(SharedSpending([spend("Rent", 705)]) == nil)
    let shared = SharedSpending([spend("Rent", 705, share: 50), spend("Power", 100, share: 30), spend("Latte", 3)])
    #expect(shared?.total == 805 && shared?.mine == 382.5)
  }

  @Test("A month's days come from the server's own date", arguments: [
    ("2026-12-01", "2026-12-31"), ("2028-02-01", "2028-02-29"), ("2027-02-01", "2027-02-28")
  ])
  func days(first: String, last: String) {
    #expect(BudgetDay.month(of: first)?.first == first)
    #expect(BudgetDay.month(of: first)?.last == last)
  }
}
