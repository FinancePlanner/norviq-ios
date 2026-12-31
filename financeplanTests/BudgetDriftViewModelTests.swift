import Foundation
import StockPlanShared
import Testing
@testable import financeplan

@Suite("Budget drift view model")
@MainActor
struct BudgetDriftViewModelTests {
  @Test("Preview request carries selected goal and portfolio")
  func previewRequestCarriesDestination() throws {
    let dashboard = BudgetDriftDashboardWire(
      snapshotId: "snapshot", monthStart: "2026-07-01", currencyCode: "EUR", revision: 4,
      totalTarget: 1_000, totalActual: 1_100, totalDriftAmount: 100, totalDriftPercent: 10,
      totalLevel: .red, investmentContributionTarget: 300, lostInvestmentCapital: 100,
      categories: []
    )
    let viewModel = BudgetDriftViewModel(dashboard: dashboard)
    viewModel.adjustments = ["dining": 60]
    viewModel.selectedFinancialGoalID = "goal"
    viewModel.selectedPortfolioListID = "portfolio"

    let request = try #require(viewModel.makePreviewRequest())
    #expect(request.snapshotId == "snapshot")
    #expect(request.expectedRevision == 4)
    #expect(request.adjustments == [BudgetReallocationAdjustmentWire(planItemId: "dining", amount: 60)])
    #expect(request.financialGoalId == "goal")
    #expect(request.portfolioListId == "portfolio")
  }

  @Test("Alert policy endpoint encodes every user control")
  func alertPolicyEndpointEncoding() throws {
    let endpoint = UpdateBudgetAlertPolicyEndpoint(
      snapshotId: "snapshot",
      policy: BudgetAlertPolicy(
        categoryThreshold: 20,
        totalThreshold: 8,
        alertsEnabled: false,
        alertOnUnbudgeted: true
      )
    )

    let parameters = try endpoint.asParameters()
    #expect(endpoint.path == "/v1/budget/snapshots/snapshot/alert-policy")
    #expect(parameters["categoryThreshold"] as? Double == 20)
    #expect(parameters["totalThreshold"] as? Double == 8)
    #expect(parameters["alertsEnabled"] as? Bool == false)
    #expect(parameters["alertOnUnbudgeted"] as? Bool == true)
  }

  @Test("Months within plan read as one sentence", arguments: [
    (5, 5, "Within plan in 5 of 5 months"),
    (0, 3, "Within plan in 0 of 3 months"),
    (1, 1, "Within plan in 1 of 1 month"),
    (0, 1, "Within plan in 0 of 1 month")
  ])
  func planMonthsSentence(compliant: Int, evaluated: Int, expected: String) {
    #expect(BudgetDriftDashboardCard.planMonthsText(Self.discipline(compliant, of: evaluated)) == expected)
  }

  @Test("No sentence before the first month has finished")
  func planMonthsHiddenWithoutFinishedMonths() {
    #expect(BudgetDriftDashboardCard.planMonthsText(Self.discipline(0, of: 0)) == nil)
  }

  @Test("The sentence is translated", arguments: [
    ("Within plan in %lld of 1 month", "Dentro do plano em %lld de 1 mês"),
    ("Within plan in %lld of %lld months", "Dentro do plano em %1$lld de %2$lld meses")
  ])
  func planMonthsInPortuguese(key: String, expected: String) throws {
    let path = try #require(Bundle.main.path(forResource: "pt-PT", ofType: "lproj"))
    let bundle = try #require(Bundle(path: path))
    #expect(bundle.localizedString(forKey: key, value: nil, table: nil) == expected)
  }

  private static func discipline(_ compliant: Int, of evaluated: Int) -> BudgetDisciplineSummaryWire {
    BudgetDisciplineSummaryWire(
      currentScore: 80, completedMonthStreak: 1, compliantMonths: compliant, evaluatedMonths: evaluated, months: []
    )
  }
}
