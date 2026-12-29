import Factory
import OSLog
import StockPlanShared
import SwiftUI

private let todayActivityLogger = Logger(
  subsystem: Bundle.main.bundleIdentifier ?? "financeplan", category: "TodayActivity")

/// A screen only Today pushes, onto its own stack.
nonisolated enum TodayRoute: Hashable, CaseIterable, Sendable {
  /// Recent activity's "See all": the full feed.
  case activity
}

/// The full activity feed: every loaded row, recent spend and the Financial
/// Health score, which Today's five-row "Recent activity" leaves out.
struct TodayActivityScreen: View {
  let activityViewModel: ActivityViewModel
  @Bindable var budgetStore: BudgetPlannerViewModel
  /// The portfolio's currency, for holding activity.
  let portfolioCurrencyCode: String?
  @State private var health: DashboardFinancialHealthDTO?
  @State private var isHealthLoading = true
  @State private var healthFailed = false

  private let dashboardService: any DashboardServicing = Container.shared.dashboardService()

  var body: some View {
    ScrollView {
      UnifiedActivityFeed(
        viewModel: activityViewModel,
        recentExpenses: budgetStore.recentExpenseActivities,
        financialHealth: health,
        isFinancialHealthLoading: isHealthLoading,
        financialHealthUnavailable: healthFailed,
        portfolioCurrencyCode: portfolioCurrencyCode,
        spendingCurrencyCode: budgetStore.currentMonthCurrencyCode,
        expenseCurrencyCode: budgetStore.currencyCode(for:),
        limit: nil
      )
      .padding(.horizontal, 16)
      .padding(.vertical, 20)
      .maxContentWidth(regularSizeClass: ContentWidth.dense)
    }
    .accessibilityIdentifier("today.activity.all")
    .vigilScreenBackground()
    .navigationTitle("Activity")
    .navigationBarTitleDisplayMode(.inline)
    .task { await loadHealth() }
    .refreshable {
      async let activities: Void = activityViewModel.loadActivities()
      async let score: Void = loadHealth()
      _ = await (activities, score)
    }
  }

  private func loadHealth() async {
    isHealthLoading = true
    do {
      health = try await dashboardService.getInsights().financialHealth
      healthFailed = false
    } catch {
      todayActivityLogger.error("insights failed: \(error.localizedDescription, privacy: .public)")
      healthFailed = true
    }
    isHealthLoading = false
  }
}
