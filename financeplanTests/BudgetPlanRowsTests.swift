import Foundation
import StockPlanShared
import Testing
@testable import financeplan

@Suite("The plan as rows")
@MainActor
struct BudgetPlanRowsTests {
  private let names = SpendingCategoryNames([ExpenseCategoryResponse(id: "coffee", name: "Coffee")])
  private let groceries = BudgetPlanItem(title: "Groceries", plannedAmount: 320, pillar: .fundamentals)

  private func spend(
    _ title: String, _ amount: Double, on item: BudgetPlanItem? = nil, category: String? = nil,
    share: Double? = nil
  ) -> BudgetActivity {
    BudgetActivity(
      title: title, amount: amount, pillar: .fundamentals, occurredOn: .now, linkedPlanItemID: item?.id,
      categoryId: category, splitMode: share == nil ? .personal : .shared, userSharePercent: share ?? 100)
  }

  private func rows(_ items: [BudgetPlanItem], _ activities: [BudgetActivity]) -> [BudgetPlanRow] {
    BudgetPlanRow.rows(items: items, activities: activities, names: names)
  }

  @Test("A planned item says what is over, and only then")
  func overBy() throws {
    let within = try #require(rows([groceries], [spend("Lidl", 148.2, on: groceries)]).first)
    #expect(within.title == "Groceries" && within.itemID == groceries.id)
    #expect(within.spent == 148.2 && within.planned == 320)
    #expect(within.overBy == nil)

    let over = try #require(rows([groceries], [spend("Lidl", 412.6, on: groceries)]).first?.overBy)
    #expect(abs(over - 92.6) < 0.001)
    #expect(rows([groceries], [spend("Lidl", 320, on: groceries)]).first?.overBy == nil)
  }

  @Test("Spending outside the plan is one row for each category, after the plan")
  func unplanned() {
    let result = rows(
      [groceries],
      [spend("Espresso", 1, category: "coffee"), spend("Latte", 3, category: "coffee"), spend("groceries", 20)])
    #expect(result.map(\.title) == ["Groceries", "Coffee"])
    #expect(result.map(\.spent) == [20, 4])
    #expect(result.last?.planned == nil && result.last?.itemID == nil && result.last?.overBy == nil)
    #expect(Set(result.map(\.id)).count == 2)
  }

  @Test("Every row counts your share, and together they are what you spent")
  func addsUp() throws {
    let rent = BudgetPlanItem(
      title: "Rent", plannedAmount: 700, pillar: .fundamentals, splitMode: .shared, userSharePercent: 50)
    let twin = BudgetPlanItem(title: "groceries", plannedAmount: 50, pillar: .fundamentals)
    let gone = BudgetPlanItem(title: "Gone", plannedAmount: 1, pillar: .fundamentals)
    let activities = [
      spend("Rent", 705, on: rent, share: 50), spend("Espresso", 1, category: "coffee"),
      spend("Groceries", 30), spend("From a deleted item", 12, on: gone), spend("Refund", -5)
    ]
    let calendar = Calendar(identifier: .gregorian)
    let month = try #require(calendar.dateInterval(of: .month, for: .now)?.start)
    let viewModel = BudgetPlannerViewModel(
      monthlySnapshots: [MonthlyBudgetSnapshot(monthStart: month, netSalary: 2000, items: [rent, groceries, twin])],
      activities: activities)

    let result = rows([rent, groceries, twin], activities)
    #expect(result.first?.spent == 352.5 && result.first?.planned == 350)
    let total = result.map(\.spent).reduce(0, +)
    #expect(abs(total - viewModel.selectedMonthStanding.spent) < 0.001)
    #expect(abs(total - 390.5) < 0.001)
  }

  @Test("An item's category takes its spending, as in the server's alerts")
  func category() {
    let food = BudgetPlanItem(title: "Food at home", plannedAmount: 320, pillar: .fun, categoryId: "food")
    let coffee = BudgetPlanItem(title: "Espresso", plannedAmount: 10, pillar: .fundamentals)
    let result = rows(
      [food, coffee],
      [spend("Lidl", 96, category: "food"), spend("Espresso", 1, category: "coffee"), spend("Food at home", 5)])
    // A category comes before a name: the espresso has one that no item has.
    #expect(result.map(\.title) == ["Food at home", "Espresso", "Coffee", BudgetPillar.fundamentals.title])
    #expect(result.map(\.spent) == [96, 0, 1, 5])
  }

  @Test("Items with the same category share its spending by what they plan")
  func sharedCategory() {
    func item(_ title: String, _ planned: Double) -> BudgetPlanItem {
      BudgetPlanItem(title: title, plannedAmount: planned, pillar: .fundamentals, categoryId: "food")
    }
    let spending = [spend("Lidl", 100, category: "food")]
    #expect(rows([item("Market", 300), item("Bakery", 100)], spending).map(\.spent) == [75, 25])
    #expect(rows([item("Market", 0), item("Bakery", 0)], spending).map(\.spent) == [50, 50])
  }

  @Test("An item with linked expenses counts only those, as on the server")
  func linkedAndCategory() {
    let food = BudgetPlanItem(title: "Food", plannedAmount: 320, pillar: .fundamentals, categoryId: "coffee")
    let result = rows([food], [spend("Lidl", 30, on: food), spend("Latte", 3, category: "coffee")])
    #expect(result.map(\.spent) == [30, 3])
    #expect(result.map(\.planned) == [320, nil])
  }

  @Test("An empty plan has no planned rows")
  func emptyPlan() {
    #expect(rows([], []).isEmpty)
    #expect(rows([], [spend("Espresso", 1, category: "coffee")]).map(\.planned) == [nil])
  }
}
