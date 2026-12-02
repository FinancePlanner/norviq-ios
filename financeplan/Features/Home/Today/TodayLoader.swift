import Factory
import Foundation
import Observation
import OSLog
import StockPlanShared

private let todayLoaderLogger = Logger(
  subsystem: Bundle.main.bundleIdentifier ?? "financeplan", category: "TodayLoader")

/// Loads everything Today shows, in parallel. Each failure becomes nil in
/// `TodayRaw` (the hero keeps "failed" apart from "empty").
@MainActor @Observable final class TodayLoader {
  private(set) var state: TodayState?
  private(set) var isLoading = false
  var range: ChartRange = .oneMonth

  /// More portfolios than this: no live total and no subtotals (never a silently low one).
  static let maxSummaryPortfolios = 10
  /// A brief line longer than this is not a headline.
  static let maxHeadlineLength = 90

  private let reporting: any PortfolioReportingServicing
  private let stocks: any StockServicing
  private let goals: any GoalPlanningServicing
  private let rebalancing: any RebalancingServicing
  private let market: any MarketDataServicing
  private let expenses: any ExpensesServicing
  private let guided: GuidedStartCoordinator?
  private let budgetStore: BudgetPlannerViewModel?
  private let brief: MarketBriefViewModel?
  private let now: @MainActor () -> Date
  private let calendar: Calendar
  private var raw: TodayRaw?

  init(
    reporting: any PortfolioReportingServicing = Container.shared.portfolioReportingService(),
    stocks: any StockServicing = Container.shared.stockService(),
    goals: any GoalPlanningServicing = Container.shared.goalPlanningService(),
    rebalancing: any RebalancingServicing = Container.shared.rebalancingService(),
    market: any MarketDataServicing = Container.shared.marketDataService(),
    expenses: any ExpensesServicing = Container.shared.expensesService(),
    guided: GuidedStartCoordinator? = nil,
    budgetStore: BudgetPlannerViewModel? = nil,
    brief: MarketBriefViewModel? = nil,
    now: @MainActor @escaping () -> Date = { Date() },
    calendar: Calendar = .current
  ) {
    self.reporting = reporting
    self.stocks = stocks
    self.goals = goals
    self.rebalancing = rebalancing
    self.market = market
    self.expenses = expenses
    self.guided = guided
    self.budgetStore = budgetStore
    self.brief = brief
    self.now = now
    self.calendar = calendar
  }

  // Without this, releasing a MainActor class hops to the main executor through the
  // iOS 18.0 back-deployed isolated-deinit path, which aborts (malloc: pointer being
  // freed was not allocated) on the iOS 26 simulator.
  nonisolated deinit {}

  /// Everything, in parallel; each failure becomes nil.
  func load() async {
    isLoading = true
    defer { isLoading = false }
    let today = now()
    let wireRange = wireRange()
    let ymd = Self.dayString(today, calendar: calendar)
    let weekEnd = calendar.date(byAdding: .day, value: 7, to: today) ?? today
    let monthStart = Self.dayString(
      calendar.date(from: calendar.dateComponents([.year, .month], from: today)) ?? today,
      calendar: calendar)

    async let portfolios = fetchPortfolios()
    async let performance = fetchPerformance(range: wireRange)
    async let budgetReports = fetchBudgetSummaries(from: monthStart, to: ymd)
    async let overview = fetchGoals()
    async let alerts = fetchAlerts()
    async let earnings = fetchEarnings(from: ymd, to: Self.dayString(weekEnd, calendar: calendar))
    async let held = fetchHeldSymbols()

    let portfolioList = await portfolios
    let subtotals = await fetchSubtotals(portfolioList)

    var next = TodayRaw()
    next.baseCurrencies = portfolioList?.map { $0.baseCurrency }
    let perf = await performance
    next.performance = perf
    next.performanceFailed = perf == nil
    next.subtotals = subtotals
    next.budget = Self.currentMonthBudget(
      await budgetReports, today: today, calendar: calendar,
      currency: budgetStore?.budgetCurrencyCode)
    next.goals = await overview
    next.alerts = await alerts
    next.earnings = await earnings
    next.heldSymbols = await held
    next.guidedCardVisible = guided?.isCardVisible ?? false
    next.guidedDone = guided.map { $0.progress.completed.map(\.rawValue).sorted() } ?? []
    next.briefHeadline = Self.briefHeadline(brief?.latest)
    raw = next
    rebuild()
  }

  /// Performance only, for a range change.
  func reloadHero() async {
    guard var current = raw else { return }
    let perf = await fetchPerformance(range: wireRange())
    current.performance = perf
    current.performanceFailed = perf == nil
    raw = current
    rebuild()
  }

  private func rebuild() {
    guard let raw else { return }
    state = TodayState.make(
      raw, range: range, today: now(), calendar: calendar, locale: MoneyFormatter.defaultLocale)
  }

  private func wireRange() -> String {
    (PortfolioScreen.TimeRange(range) ?? .month).rawValue
  }

  // MARK: - Pure helpers

  /// The first `story`, else the first `highlight`, when it fits in 90 characters.
  static func briefHeadline(_ brief: MarketBriefResponse?) -> String? {
    guard let brief else { return nil }
    let item =
      brief.items.first { $0.kind == .story } ?? brief.items.first { $0.kind == .highlight }
    guard let text = item?.text.trimmingCharacters(in: .whitespacesAndNewlines),
      !text.isEmpty, text.count <= maxHeadlineLength
    else { return nil }
    return text
  }

  /// Today's calendar month from the reports, and only that month. The Budget
  /// tab can move `selectedMonth*`, so it is never read here.
  static func currentMonthBudget(
    _ summaries: [BudgetMonthSummaryResponse]?, today: Date, calendar: Calendar, currency: String?
  ) -> TodayRaw.Budget? {
    let month = String(dayString(today, calendar: calendar).prefix(7))
    guard let summary = summaries?.first(where: { $0.monthStart.prefix(7) == month }) else { return nil }
    return TodayRaw.Budget(
      spent: summary.actual, planned: summary.planned, currency: MoneyFormatter.resolvedCode(currency))
  }

  static func dayString(_ date: Date, calendar: Calendar) -> String {
    let parts = calendar.dateComponents([.year, .month, .day], from: date)
    return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
  }

  // MARK: - Fetches (each failure is nil)

  private func fetchPortfolios() async -> [Portfolio]? {
    do {
      return try await reporting.portfolios().filter { $0.archivedAt == nil }
    } catch {
      todayLoaderLogger.error("portfolios failed: \(error.localizedDescription, privacy: .public)")
      return nil
    }
  }

  private func fetchPerformance(range: String) async -> PortfolioPerformanceResponse? {
    do {
      return try await stocks.fetchPortfolioPerformance(portfolioListId: nil, range: range)
    } catch {
      todayLoaderLogger.error("performance failed: \(error.localizedDescription, privacy: .public)")
      return nil
    }
  }

  /// Summaries summed per currency (D12). Empty unless every portfolio's summary
  /// arrived, in that portfolio's own currency, and there are at most 10.
  private func fetchSubtotals(_ portfolios: [Portfolio]?) async -> [String: Double] {
    guard let portfolios, !portfolios.isEmpty, portfolios.count <= Self.maxSummaryPortfolios else { return [:] }
    let stocks = stocks
    do {
      let summaries = try await withThrowingTaskGroup(of: (String?, PortfolioSummaryResponse).self) { group in
        for portfolio in portfolios {
          group.addTask {
            let summary = try await stocks.fetchPortfolioSummary(portfolioListId: portfolio.id)
            return (MoneyFormatter.resolvedCode(portfolio.baseCurrency), summary)
          }
        }
        var all: [(String?, PortfolioSummaryResponse)] = []
        for try await item in group { all.append(item) }
        return all
      }
      var totals: [String: Double] = [:]
      for (portfolioCode, summary) in summaries {
        guard let code = MoneyFormatter.resolvedCode(summary.baseCurrency), code == portfolioCode else {
          return [:]
        }
        totals[code, default: 0] += summary.totalValue
      }
      return totals
    } catch {
      todayLoaderLogger.error("summaries failed: \(error.localizedDescription, privacy: .public)")
      return [:]
    }
  }

  private func fetchBudgetSummaries(from: String, to: String) async -> [BudgetMonthSummaryResponse]? {
    do {
      return try await expenses.getReportsOverview(from: from, to: to).monthlySummaries
    } catch {
      todayLoaderLogger.error("budget failed: \(error.localizedDescription, privacy: .public)")
      return nil
    }
  }

  private func fetchGoals() async -> [TodayRaw.Goal]? {
    do {
      return try await goals.overview().items
        .filter { $0.goal.status == .active }
        .map {
          TodayRaw.Goal(
            id: $0.goal.id, title: $0.goal.name, driftState: $0.progress.driftState.rawValue,
            percent: $0.progress.percentComplete)
        }
    } catch {
      todayLoaderLogger.error("goals failed: \(error.localizedDescription, privacy: .public)")
      return nil
    }
  }

  private func fetchAlerts() async -> [RebalancingAlert]? {
    try? await rebalancing.alerts()
  }

  private func fetchEarnings(from: String, to: String) async -> [EarningsEvent]? {
    try? await market.fetchEarningsCalendar(from: from, to: to)
  }

  /// The unscoped call covers the default portfolio only (accepted limitation, same on web).
  private func fetchHeldSymbols() async -> [String]? {
    do {
      return try await stocks.fetchPortfolio(portfolioListId: nil, cursor: nil, limit: 200).items.map(\.symbol)
    } catch {
      return nil
    }
  }
}
