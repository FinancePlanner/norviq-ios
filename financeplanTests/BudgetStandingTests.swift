import Foundation
import StockPlanShared
import Testing
@testable import financeplan

@Suite("Budget standing")
@MainActor
struct BudgetStandingTests {
  @Test("A month is in one of four states")
  func states() {
    #expect(BudgetStanding(budget: 0, planned: 0, spent: 706).state == .noBudget)
    #expect(BudgetStanding(budget: 0, planned: 500, spent: 0).state == .noBudget)
    #expect(BudgetStanding(budget: 2000, planned: 0, spent: 706).state == .noPlan)
    #expect(BudgetStanding(budget: 2000, planned: 1500, spent: 706).state == .withinBudget)
    #expect(BudgetStanding(budget: 2000, planned: 1500, spent: 2000).state == .withinBudget)
    #expect(BudgetStanding(budget: 2000, planned: 0, spent: 2001).state == .overBudget)
  }

  @Test("Saved and spent are rounded, and always make 100")
  func percentagesMakeAHundred() {
    let december = BudgetStanding(budget: 2000, planned: 0, spent: 706)
    #expect(december.leftPercent == 65)
    #expect(december.spentPercent == 35)

    for spent in stride(from: 0.0, through: 2600, by: 13) {
      let month = BudgetStanding(budget: 2000, planned: 0, spent: spent)
      #expect((month.leftPercent ?? 0) + (month.spentPercent ?? 0) == 100)
    }
  }

  @Test("Nothing to compare with gives no percentage, never 0%")
  func noWhole() {
    let month = BudgetStanding(budget: 0, planned: 0, spent: 706)
    #expect(month.spentPercent == nil)
    #expect(month.leftPercent == nil)
    #expect(month.planPercent == nil)
    #expect(month.overPlan == nil)
  }

  @Test("Over plan counts from the plan, not from the budget")
  func overPlan() {
    #expect(BudgetStanding(budget: 2000, planned: 500, spent: 706).overPlan == 206)
    #expect(BudgetStanding(budget: 2000, planned: 900, spent: 706).overPlan == 0)
  }

  @Test("A small part is not nothing, and nearly all is not all")
  func shareText() {
    #expect(BudgetStanding.shareText(1, of: 706) == "<1%")
    #expect(BudgetStanding.shareText(705, of: 706) == ">99%")
    #expect(BudgetStanding.shareText(706, of: 706) == "100%")
    #expect(BudgetStanding.shareText(0, of: 706) == "0%")
    #expect(BudgetStanding.shareText(1, of: 0) == nil)
  }

  @Test("A shared expense counts your part, and the partner's part is named apart")
  func yourShare() throws {
    let calendar = Calendar(identifier: .gregorian)
    let month = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 1)))
    func viewModel(_ split: ExpenseSplitMode) -> BudgetPlannerViewModel {
      BudgetPlannerViewModel(
        monthlySnapshots: [
          MonthlyBudgetSnapshot(
            monthStart: month, netSalary: 2000,
            items: [
              BudgetPlanItem(
                title: "Rent", plannedAmount: 700, pillar: .fundamentals, splitMode: split, userSharePercent: 50)
            ])
        ],
        activities: [
          BudgetActivity(
            title: "Rent", amount: 705, pillar: .fundamentals, occurredOn: month, splitMode: split,
            userSharePercent: 50),
          BudgetActivity(title: "Food", amount: 280.5, pillar: .fundamentals, occurredOn: month)
        ])
    }

    let shared = viewModel(.shared)
    #expect(shared.selectedMonthStanding == BudgetStanding(budget: 2000, planned: 350, spent: 633))
    #expect(shared.selectedMonthLeftAfterSpending == 1367)
    #expect(shared.selectedMonthPartnerPart == 352.5)

    let personal = viewModel(.personal)
    #expect(personal.selectedMonthStanding.spent == 985.5)
    #expect(personal.selectedMonthPartnerPart == nil)

    let refund = BudgetPlannerViewModel(monthlySnapshots: [], activities: [
      BudgetActivity(
        title: "Refund", amount: -10, pillar: .fundamentals, occurredOn: .now, splitMode: .shared, userSharePercent: 50)
    ])
    #expect(refund.selectedMonthPartnerPart == nil, "A partner does not pay a negative amount")
  }

  @Test("The arrows step to the month before and the month after")
  func monthSteps() throws {
    let calendar = Calendar(identifier: .gregorian)
    func month(_ year: Int, _ month: Int) throws -> Date {
      try #require(calendar.date(from: DateComponents(year: year, month: month, day: 1)))
    }
    let months = try [month(2026, 11), month(2026, 12), month(2027, 1)]
    let viewModel = BudgetPlannerViewModel(
      monthlySnapshots: months.map { MonthlyBudgetSnapshot(monthStart: $0, netSalary: 2000, items: []) },
      activities: []
    )

    viewModel.selectMonth(months[1])
    #expect(viewModel.earlierMonth == months[0])
    #expect(viewModel.laterMonth == months[2])

    viewModel.selectMonth(months[0])
    #expect(viewModel.earlierMonth == nil)
    viewModel.selectMonth(months[2])
    #expect(viewModel.laterMonth == nil)
  }

  /// Dollars were written into these cards, and other amounts took the phone's
  /// currency, so one report showed $, US$ and €.
  @Test("The budget cards in Reports print money one way")
  func reportCardsUseTheFormatter() throws {
    let features = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
      .appendingPathComponent("financeplan/Features")
    func source(_ path: String) throws -> String {
      try String(contentsOf: features.appendingPathComponent(path), encoding: .utf8)
    }
    let insights = String(try cardSource("SmartInsightsCard", in: source("Expenses/ExpensesComparisonScreen.swift")))
    let cards = [
      "BudgetUseCard": try source("Reports/Spending/BudgetUseCard.swift"),
      "PlannedAndSpentCard": try source("Reports/Spending/PlannedAndSpentCard.swift"),
      "CategoryBarsCard": try source("Reports/Spending/CategoryBarsCard.swift"),
      "SmartInsightsCard": insights
    ]
    for (card, body) in cards {
      for guess in ["\"USD\"", ".currency(code", ".currency)", "ompactCurrency"] {
        #expect(!body.contains(guess), "\(card) prints money with \(guess)")
      }
      // What is left counts the user's share, so what is spent must too: else
      // the two do not make the budget.
      for full in ["latest.actual", "summary.actual", "month.actual", ".pillarActuals"] {
        #expect(!body.contains(full), "\(card) counts a partner's part with \(full)")
      }
    }
  }

  private func cardSource(_ card: String, in source: String) throws -> Substring {
    let start = try #require(source.range(of: "private struct \(card): View"), "\(card) is not in the file")
    let rest = source[start.upperBound...]
    return rest[..<(rest.range(of: "\nprivate struct ")?.lowerBound ?? rest.endIndex)]
  }
}
