import Foundation
import StockPlanShared
import Testing
@testable import financeplan

@Suite("Texts under the rows on Budget")
@MainActor
struct BudgetRowsTextTests {
  private func dinner(_ split: ExpenseSplitMode) -> BudgetActivity {
    BudgetActivity(
      title: "Dinner", amount: 100, pillar: .fun, occurredOn: Date(timeIntervalSince1970: 1_796_990_400),
      splitMode: split, userSharePercent: 40)
  }

  @Test("A shared expense says what the user's part is, one of their own does not")
  func sharedPart() {
    let part = MoneyFormatter.string(40, currencyCode: "USD")
    let shared = BudgetSpendingSection.detail(dinner(.shared), category: "Eating out", currencyCode: "USD")
    let own = BudgetSpendingSection.detail(dinner(.personal), category: "Eating out", currencyCode: "USD")
    #expect(shared.contains(part))
    #expect(shared.contains("Eating out"))
    #expect(own.hasSuffix("Eating out"))
  }

  @Test("A due date reads as a day, in the reader's language", arguments: [
    ("2026-12-15", "en_US", "Dec 15"),
    ("2026-12-15T00:00:00Z", "en_US", "Dec 15"),
    ("2026-12-15", "pt_PT", "15/12"),
    ("2026-02-31", "en_US", "2026-02-31"),
    ("soon", "en_US", "soon")
  ])
  func dueDate(raw: String, locale: String, expected: String) {
    #expect(FinancingCommitmentsSection.dayText(raw, locale: Locale(identifier: locale)) == expected)
  }
}
