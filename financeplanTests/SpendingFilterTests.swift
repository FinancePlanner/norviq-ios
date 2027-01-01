import Foundation
import StockPlanShared
import Testing
@testable import financeplan

@Suite("Searching and filtering a month's spending")
@MainActor
struct SpendingFilterTests {
  private let names = SpendingCategoryNames([
    ExpenseCategoryResponse(id: "food", name: "Café & groceries"),
    ExpenseCategoryResponse(id: "bus", name: "Transport")
  ])

  private func spend(_ title: String, _ category: String? = nil, _ pillar: BudgetPillar = .fun) -> BudgetActivity {
    BudgetActivity(title: title, amount: 1, pillar: pillar, occurredOn: .now, categoryId: category)
  }

  @Test("Search ignores case, accents and spaces around it")
  func searchIsForgiving() {
    let bakery = spend("Padaria São João", "food")
    #expect(SpendingFilter(search: "sao joao").matches(bakery, in: names))
    #expect(SpendingFilter(search: " PADARIA ").matches(bakery, in: names))
    #expect(!SpendingFilter(search: "rent").matches(bakery, in: names))
    #expect(SpendingFilter(search: "  ").matches(bakery, in: names))
  }

  @Test("Search also finds the category's name")
  func searchFindsTheCategory() {
    #expect(SpendingFilter(search: "cafe").matches(spend("Lidl", "food"), in: names))
    #expect(!SpendingFilter(search: "cafe").matches(spend("Metro", "bus"), in: names))
  }

  @Test("A category and a search both count")
  func categoryAndSearch() {
    let filter = SpendingFilter(search: "li", categoryKey: "food")
    #expect(filter.matches(spend("Lidl", "food"), in: names))
    #expect(!filter.matches(spend("Lidl", "bus"), in: names))
    #expect(!filter.matches(spend("Aldi shop", "food"), in: names))
  }

  @Test("Chips come in order of first appearance, each once")
  func chips() {
    let month = [
      spend("Metro", "bus"), spend("Lidl", "food"), spend("Bus", "bus"), spend("Cinema"),
      spend("Old one", "deleted"), spend("Rent", nil, .fundamentals)
    ]
    let chips = names.chips(for: month)
    #expect(chips.map(\.title) == ["Transport", "Café & groceries", BudgetPillar.fun.title, BudgetPillar.fundamentals.title])
    #expect(Set(chips.map(\.key)).count == 4)
  }

  @Test("An expense without a category that exists is filed under its pillar")
  func pillarWhenThereIsNoCategory() {
    #expect(names.title(for: spend("Old one", "deleted")) == BudgetPillar.fun.title)
    #expect(names.key(for: spend("Old one", "deleted")) == names.key(for: spend("Cinema")))
    #expect(names.key(for: spend("Cinema")) != names.key(for: spend("Rent", nil, .fundamentals)))
  }

  @Test("Another month starts without the search, and keeps a category it has")
  func anotherMonthClearsTheSearch() {
    var filter = SpendingFilter(search: "xyz", categoryKey: "food")
    filter.startMonth(with: [spend("Lidl", "food")], names: names)
    #expect(filter == SpendingFilter(search: "", categoryKey: "food"))
    filter.startMonth(with: [spend("Metro", "bus")], names: names)
    #expect(filter == SpendingFilter())
  }

  @Test("A deleted category no longer filters")
  func deletedCategory() {
    var filter = SpendingFilter(categoryKey: "food")
    filter.keepCategory(presentIn: [spend("Lidl", "food")], names: SpendingCategoryNames([]))
    #expect(filter.categoryKey == nil)
  }

  @Test("A change in the month keeps the category only when it has it")
  func anotherMonth() {
    var filter = SpendingFilter(search: "li", categoryKey: "food")
    filter.keepCategory(presentIn: [spend("Lidl", "food")], names: names)
    #expect(filter == SpendingFilter(search: "li", categoryKey: "food"))
    filter.keepCategory(presentIn: [spend("Metro", "bus")], names: names)
    #expect(filter.categoryKey == nil)
  }
}
