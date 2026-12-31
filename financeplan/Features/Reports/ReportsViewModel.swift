import Foundation
import Factory
import Observation
import StockPlanShared

@Observable @MainActor
final class ReportsViewModel {
  nonisolated deinit {}

  var portfolioStatistics: ImportedStocksStatisticsDTO?
  var monthlySummaries: [BudgetMonthSummary] = []
  var yearlySummaries: [BudgetYearSummaryResponse] = []
  var latestMonthSummary: BudgetMonthSummary?
  var latestPillarSummaries: [PillarPlanningSummaryResponse] = []
  var cashFlow: [ReportsCashFlowPointResponse] = []
  var partnerDisplayName: String = "Partner"
  private var hasNamedPartner = false
  var isLoading = false
  var errorMessage: String?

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
  private var hasLoadedOnce = false

  private let dateFormatter: DateFormatter = {
      let formatter = DateFormatter()
      formatter.dateFormat = "yyyy-MM-dd"
      formatter.locale = Locale(identifier: "en_US_POSIX")
      formatter.timeZone = TimeZone(secondsFromGMT: 0)
      return formatter
  }()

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

    do {
      async let partnerTask = expensesService.getHouseholdPartner()
      async let reportTask = expensesService.getReportsOverview(from: nil, to: nil)
      // The report has no currency for budget amounts. Without the budgets it
      // still opens, and those amounts print " —".
      async let budgetsTask = try? expensesService.getSnapshots(year: nil, month: nil)
      let (partner, report) = try await (partnerTask, reportTask)
      let currencies = BudgetMonthCurrencies(await budgetsTask ?? [])

      self.portfolioStatistics = report.portfolioStatistics
      self.yearlySummaries = report.yearlySummaries
      self.latestPillarSummaries = report.latestPillarSummaries
      self.cashFlow = report.cashFlow
      self.partnerDisplayName = partner.displayName ?? "Partner"
      self.hasNamedPartner = partner.displayName?.isEmpty == false
      self.monthlySummaries = report.monthlySummaries.compactMap { mapMonthSummary($0, currencies) }.sorted { $0.monthStart > $1.monthStart }
      self.latestMonthSummary = report.latestMonthSummary.flatMap { mapMonthSummary($0, currencies) }
      hasLoadedOnce = true
    } catch {
      self.errorMessage = error.localizedDescription
    }

    isLoading = false
  }

  private func mapMonthSummary(
    _ report: BudgetMonthSummaryResponse,
    _ currencies: BudgetMonthCurrencies
  ) -> BudgetMonthSummary? {
      guard let monthStart = dateFormatter.date(from: report.monthStart) else { return nil }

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
