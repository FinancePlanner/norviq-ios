import Foundation
import Factory
import Observation
import OSLog
import StockPlanShared

@Observable @MainActor
final class ReportsViewModel {
  nonisolated deinit {}

  var portfolioStatistics: ImportedStocksStatisticsDTO?
  var monthlySummaries: [BudgetMonthSummary] = []
  var yearlySummaries: [BudgetYearSummaryResponse] = []
  var latestMonthSummary: BudgetMonthSummary?
  /// What the latest month's spending went to, nil when its expenses could not
  /// be loaded or are not what the month's total says was spent.
  private(set) var latestCategorySpending: [CategorySpending]?
  /// Shared spending of the latest month, for the partner row.
  private(set) var latestShared: SharedSpending?
  /// True while the latest month's expenses are still on their way.
  private(set) var isLoadingSpending = false
  var cashFlow: [ReportsCashFlowPointResponse] = []
  var partnerDisplayName: String = "Partner"
  private var hasNamedPartner = false
  var isLoading = false
  var errorMessage: String?

  /// Nil until a partner's name was saved.
  var partnerName: String? { hasNamedPartner ? partnerDisplayName : nil }

  /// "Partner" is only a placeholder name. Reports splits a month between two
  /// people when a partner was saved, or already has a part in that month.
  var hasPartner: Bool {
    hasNamedPartner || latestMonthSummary?.involvesPartner == true
  }

  /// The comparison of past months also shows a partner who has left since.
  var hasPartnerHistory: Bool {
    hasPartner || monthlySummaries.contains(where: \.involvesPartner)
  }

  private let expensesService: any ExpensesServicing
  private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "financeplan", category: "Reports")
  private var hasLoadedOnce = false
  private var loads = 0

  init(
    expensesService: any ExpensesServicing = Container.shared.expensesService()
  ) {
    self.expensesService = expensesService
  }

  func load(force: Bool = false) async {
    if !force, hasLoadedOnce { return }
    guard !isLoading else { return }
    isLoading = true
    errorMessage = nil
    loads += 1
    let thisLoad = loads

    do {
      async let partnerTask = expensesService.getHouseholdPartner()
      async let reportTask = expensesService.getReportsOverview(from: nil, to: nil)
      // The report has no currency for budget amounts. Without the budgets it
      // still opens, and those amounts print " —".
      async let budgetsTask = try? expensesService.getSnapshots(year: nil, month: nil)
      let (partner, report) = try await (partnerTask, reportTask)
      let budgets = await budgetsTask ?? []
      let currencies = BudgetMonthCurrencies(budgets)
      let latestMonth = report.latestMonthSummary.flatMap { mapMonthSummary($0, currencies) }

      self.portfolioStatistics = report.portfolioStatistics
      self.yearlySummaries = report.yearlySummaries
      self.cashFlow = report.cashFlow
      self.partnerDisplayName = partner.displayName ?? "Partner"
      self.hasNamedPartner = partner.displayName?.isEmpty == false
      self.monthlySummaries = report.monthlySummaries.compactMap { mapMonthSummary($0, currencies) }.sorted { $0.monthStart > $1.monthStart }
      showLatestMonth(latestMonth)
      hasLoadedOnce = true
      isLoading = false

      // Only one card needs the expenses, so the others do not wait for them.
      let spending = await loadSpending(of: report.latestMonthSummary, budgets: budgets)
      guard thisLoad == loads else { return }
      isLoadingSpending = false
      guard let spending, let latestMonth else { return }
      if let rows = CategorySpending.matching(spending.rows, spent: latestMonth.standing.spent) {
        latestCategorySpending = rows
        latestShared = spending.shared
      } else {
        logger.warning("The month's expenses are not its total; showing pillars")
      }
    } catch {
      self.errorMessage = error.localizedDescription
      isLoading = false
      isLoadingSpending = false
    }
  }

  /// The rows on screen stay until the new ones are here, unless they are
  /// already wrong for this month.
  private func showLatestMonth(_ month: BudgetMonthSummary?) {
    let stillRight = month.flatMap { month in
      month.monthStart == latestMonthSummary?.monthStart
        ? latestCategorySpending.flatMap { CategorySpending.matching($0, spent: month.standing.spent) } : nil
    } != nil
    latestMonthSummary = month
    if !stillRight {
      latestCategorySpending = nil
      latestShared = nil
    }
    isLoadingSpending = month != nil
  }

  /// The month's own expenses. Reports still opens without them, on the pillar
  /// totals that come with the month.
  private func loadSpending(
    of month: BudgetMonthSummaryResponse?, budgets: [BudgetSnapshotResponse]
  ) async -> (rows: [CategorySpending], shared: SharedSpending?)? {
    // The server reports only months with a budget, so without one here the
    // budgets failed to load, and nothing would read as planned.
    guard let month, let days = BudgetDay.month(of: month.monthStart),
      let budget = budgets.first(where: { $0.monthStart.prefix(7) == month.monthStart.prefix(7) })
    else { return nil }
    do {
      async let expensesTask = expensesService.getAllExpenses(from: days.first, to: days.last)
      async let categoriesTask = expensesService.getCategories()
      async let itemsTask = expensesService.getSnapshotItems(snapshotId: budget.id)
      let (expenses, categories, items) = try await (expensesTask, categoriesTask, itemsTask)
      let activities = expenses.compactMap { BudgetActivity($0) }
      let rows = CategorySpending.rows(
        activities: activities, items: items.compactMap { BudgetPlanItem($0) },
        names: SpendingCategoryNames(categories))
      return (rows, SharedSpending(activities))
    } catch {
      return nil
    }
  }

  private func mapMonthSummary(
    _ report: BudgetMonthSummaryResponse,
    _ currencies: BudgetMonthCurrencies
  ) -> BudgetMonthSummary? {
      guard let monthStart = BudgetDay.date(report.monthStart) else { return nil }

      var mappedActuals: [BudgetPillar: Double] = [:]
      for (key, value) in report.pillarActuals {
          if let pillar = BudgetPillar(rawValue: key) { mappedActuals[pillar] = value }
      }

      var mappedPlans: [BudgetPillar: Double] = [:]
      for (key, value) in report.pillarPlans {
          if let pillar = BudgetPillar(rawValue: key) { mappedPlans[pillar] = value }
      }

      return BudgetMonthSummary(
          monthStart: monthStart,
          planned: report.planned,
          actual: report.actual,
          salary: report.salary,
          myPlanned: report.myPlanned,
          partnerPlanned: report.partnerPlanned,
          myActual: report.myActual,
          partnerActual: report.partnerActual,
          pillarActuals: mappedActuals,
          pillarPlans: mappedPlans,
          myPillarActuals: mapPillarValues(report.myPillarActuals),
          partnerPillarActuals: mapPillarValues(report.partnerPillarActuals),
          myPillarPlans: mapPillarValues(report.myPillarPlans),
          partnerPillarPlans: mapPillarValues(report.partnerPillarPlans),
          currencyCode: currencies.code(forMonth: report.monthStart)
      )
  }

  private func mapPillarValues(_ values: [String: Double]) -> [BudgetPillar: Double] {
    var mapped: [BudgetPillar: Double] = [:]
    for (key, value) in values {
      if let pillar = BudgetPillar(rawValue: key) {
        mapped[pillar] = value
      }
    }
    return mapped
  }
}

/// Each month's budget currency, by the rule Budget uses: the month's own
/// budget, else the latest one that names a currency.
nonisolated struct BudgetMonthCurrencies: Sendable {
  private let byMonth: [String: String]
  private let latest: String?

  init(_ budgets: [BudgetSnapshotResponse]) {
    var byMonth: [String: String] = [:]
    for budget in budgets {
      byMonth[Self.key(budget.monthStart)] = MoneyFormatter.resolvedCode(budget.currencyCode)
    }
    self.byMonth = byMonth
    latest = byMonth.max { $0.key < $1.key }?.value
  }

  /// - Parameter monthStart: `yyyy-MM-dd`, as the server sends it.
  func code(forMonth monthStart: String) -> String? {
    byMonth[Self.key(monthStart)] ?? latest
  }

  private static func key(_ monthStart: String) -> String {
    String(monthStart.prefix(7))
  }
}
