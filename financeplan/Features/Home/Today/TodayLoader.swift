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

  /// Every network call the loader makes. Injected so tests can order overlapping
  /// loads; `live()` wires the app's services.
  private let fetches: Fetches
  /// Settable: the shell creates the coordinator after Today first appears.
  /// Call `refreshContext()` after setting it.
  var guided: GuidedStartCoordinator?
  private let budgetStore: BudgetPlannerViewModel?
  private let brief: MarketBriefViewModel?
  private let now: @MainActor () -> Date
  private let calendar: Calendar
  private var raw: TodayRaw?
  /// The range `raw.performance` was fetched for; the hero is built with this, not the live `range`.
  private(set) var fetchedRange: ChartRange = .oneMonth
  /// The "yyyy-MM" `raw.budget` is about.
  private var loadedMonth: String?
  /// Bumped per performance request (load or hero reload); only the newest response is committed.
  private var heroGeneration = 0
  /// Bumped per `load()`. Only the newest load commits and clears `isLoading`;
  /// an older one that finishes later drops its results.
  private var loadToken = 0

  init(
    fetches: Fetches = .live(),
    guided: GuidedStartCoordinator? = nil,
    budgetStore: BudgetPlannerViewModel? = nil,
    brief: MarketBriefViewModel? = nil,
    now: @MainActor @escaping () -> Date = { Date() },
    calendar: Calendar = .current
  ) {
    self.fetches = fetches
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

  /// Everything, in parallel; each failure becomes nil. After a good load, what
  /// fails keeps its last values (`TodayState.refreshFailed`). Only the newest load
  /// commits; a cancelled one commits nothing. A range picked while it ran is
  /// fetched right after it commits.
  func load() async {
    loadToken += 1
    let token = loadToken
    isLoading = true
    let today = now()
    let fetched = range
    let wireRange = Self.wireRange(fetched)
    heroGeneration += 1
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
    let portfolioSummaries = await fetchSummaries(portfolioList)

    var next = TodayRaw()
    next.baseCurrencies = portfolioList?.map { $0.baseCurrency }
    let perf = await performance
    next.performance = perf
    next.performanceFailed = perf == nil
    next.subtotals = Self.subtotals(
      portfolioCurrencies: portfolioList?.map(\.baseCurrency) ?? [], summaries: portfolioSummaries)
    next.summariesFailed = portfolioSummaries.contains { $0 == nil }
    if !next.subtotals.isEmpty {
      let summed = portfolioSummaries.compactMap { $0 }
      next.unpricedCount = PortfolioHeroModel.unpricedCount(summed)
      // Changes in two currencies do not add up.
      next.dayChange = next.subtotals.count == 1 ? Self.dayChange(summed) : nil
    }
    let summaries = await budgetReports
    next.budgetFailed = summaries == nil
    next.budget = Self.currentMonthBudget(
      summaries, today: today, calendar: calendar,
      currency: budgetStore?.currentMonthCurrencyCode)
    next.goals = await overview
    next.alerts = await alerts
    next.earnings = await earnings
    next.heldSymbols = await held
    next.guided = Self.setup(from: guided)
    next.briefHeadline = Self.briefHeadline(brief?.latest)

    // A newer load owns the state and the loading flag.
    guard token == loadToken else { return }
    isLoading = false
    // A cancelled load's nils are not failures: drop them.
    guard !Task.isCancelled else { return }
    let month = String(ymd.prefix(7))
    let keptHero = raw.map { next.keepGoodFigures(of: $0, sameMonth: month == loadedMonth) } ?? false
    raw = next
    loadedMonth = month
    // A kept series still belongs to the range it was fetched for.
    if !keptHero { fetchedRange = fetched }
    rebuild()
    // The picker moved while this load ran: fetch what it shows now.
    if range != fetchedRange { await reloadHero() }
  }

  /// Performance only, for a range change. While a load runs it does nothing:
  /// that load fetches the current range when it commits. Overlapping reloads
  /// keep only the newest response. When it fails, a good hero stays as it is
  /// and the picker goes back to the range of its line.
  func reloadHero() async {
    guard !isLoading else { return }
    guard var current = raw else { return }
    let requested = range
    heroGeneration += 1
    let generation = heroGeneration
    // The picker is back on the range on screen: nothing to fetch.
    guard requested != fetchedRange || current.heroFailed else { return }
    let perf = await fetchPerformance(range: Self.wireRange(requested))
    guard !Task.isCancelled, generation == heroGeneration else { return }
    current = raw ?? current
    if perf == nil, !current.heroFailed {
      current.seriesRefreshFailed = true
      raw = current
      if range == requested { range = fetchedRange }
      rebuild()
      return
    }
    current.seriesRefreshFailed = false
    current.performance = perf
    current.performanceFailed = perf == nil
    raw = current
    fetchedRange = requested
    rebuild()
  }

  /// Re-reads what Today takes from objects that load on their own (the guided
  /// coordinator, the brief, the budget's currency) and rebuilds without a
  /// network call. A value that arrives after `load()` still reaches the page.
  func refreshContext() {
    guard var current = raw else { return }
    current.guided = Self.setup(from: guided)
    current.briefHeadline = Self.briefHeadline(brief?.latest)
    if let budgetStore { current.budget?.currency = MoneyFormatter.resolvedCode(budgetStore.currentMonthCurrencyCode) }
    raw = current
    rebuild()
  }

  /// The portfolio a rebalancing alert belongs to, so Rebalancing opens on it.
  func portfolioID(forAlert id: String) -> String? {
    raw?.alerts?.first { $0.id == id }?.portfolioId
  }

  private func rebuild() {
    guard let raw else { return }
    state = TodayState.make(
      raw, range: fetchedRange, today: now(), calendar: calendar, locale: MoneyFormatter.defaultLocale)
  }

  private static func wireRange(_ range: ChartRange) -> String {
    (PortfolioScreen.TimeRange(range) ?? .month).rawValue
  }

  // MARK: - Pure helpers

  /// The guided setup for the focus rules; nil while the onboarding progress
  /// is unknown (no coordinator yet, or its state was never read).
  static func setup(from guided: GuidedStartCoordinator?) -> FocusInput.Setup? {
    guard let guided, guided.isProgressKnown else { return nil }
    let progress = guided.progress
    return FocusInput.Setup(
      cardVisible: guided.isCardVisible, done: progress.completed.map(\.rawValue).sorted(),
      order: progress.steps.map(\.rawValue))
  }

  /// The portfolios Today's figures count: owned by the user, actual (not a
  /// hypothetical clone) and not archived. The unscoped snapshot series covers
  /// exactly these (backend ActualPortfolioListIDs), so the account currency,
  /// the live total and the mixed subtotals count the same set. Ownership is
  /// `ownerUserId`, not `currentUserRole`, which a membership can also set to
  /// owner. Ids compare case-insensitively (the backend upper-cases them).
  static func countedPortfolios(_ items: [Portfolio], userID: String) -> [Portfolio] {
    let me = userID.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    guard !me.isEmpty else { return [] }
    return items.filter {
      $0.ownerUserId.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() == me
        && $0.mode == .actual && $0.archivedAt == nil
    }
  }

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
  /// tab can move `selectedMonth*`, so it is never read here. Spending is the
  /// user's share against the month's income, so "left" is the same as on Budget.
  static func currentMonthBudget(
    _ summaries: [BudgetMonthSummaryResponse]?, today: Date, calendar: Calendar, currency: String?
  ) -> TodayRaw.Budget? {
    let month = String(dayString(today, calendar: calendar).prefix(7))
    guard let summary = summaries?.first(where: { $0.monthStart.prefix(7) == month }) else { return nil }
    return TodayRaw.Budget(
      spent: summary.myActual, planned: summary.salary, currency: MoneyFormatter.resolvedCode(currency))
  }

  /// "yyyy-MM-dd" in `calendar`'s time zone (one implementation, in `TodayState`).
  static func dayString(_ date: Date, calendar: Calendar) -> String {
    TodayState.dayString(date, calendar: calendar)
  }

  // MARK: - Fetches (each failure is nil)

  private func fetchPortfolios() async -> [Portfolio]? {
    do {
      let items = try await fetches.portfolios()
      let userID = await fetches.currentUserID()
      // Without the user the owned set is unknown: a failure (retry), never "no portfolios".
      guard !userID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
        todayLoaderLogger.error("portfolios: no current user ID")
        return nil
      }
      return Self.countedPortfolios(items, userID: userID)
    } catch {
      todayLoaderLogger.error("portfolios failed: \(error.localizedDescription, privacy: .public)")
      return nil
    }
  }

  private func fetchPerformance(range: String) async -> PortfolioPerformanceResponse? {
    do {
      return try await fetches.performance(range)
    } catch {
      todayLoaderLogger.error("performance failed: \(error.localizedDescription, privacy: .public)")
      return nil
    }
  }

  /// One summary per portfolio, in their order (a failed one is nil). None for
  /// more than `maxSummaryPortfolios`.
  private func fetchSummaries(_ portfolios: [Portfolio]?) async -> [PortfolioSummaryResponse?] {
    guard let portfolios, !portfolios.isEmpty, portfolios.count <= Self.maxSummaryPortfolios else { return [] }
    let summary = fetches.summary
    return await withTaskGroup(of: (Int, PortfolioSummaryResponse?).self) { group in
      for (index, portfolio) in portfolios.enumerated() {
        let id = portfolio.id
        group.addTask { (index, try? await summary(id)) }
      }
      var all = [PortfolioSummaryResponse?](repeating: nil, count: portfolios.count)
      for await (index, summary) in group { all[index] = summary }
      return all
    }
  }

  /// Summaries summed per currency: the mixed subtotals and the D12 live total.
  /// Empty (never a silently low total) when there are no portfolios or more than
  /// 10, when any summary failed (nil), or when a summary is in another currency
  /// than its portfolio. `summaries[i]` belongs to `portfolioCurrencies[i]`.
  static func subtotals(portfolioCurrencies: [String?], summaries: [PortfolioSummaryResponse?]) -> [String: Double] {
    guard !portfolioCurrencies.isEmpty, portfolioCurrencies.count <= maxSummaryPortfolios,
      summaries.count == portfolioCurrencies.count
    else { return [:] }
    var totals: [String: Double] = [:]
    for (portfolioCurrency, summary) in zip(portfolioCurrencies, summaries) {
      guard let summary, let code = MoneyFormatter.resolvedCode(summary.baseCurrency),
        code == MoneyFormatter.resolvedCode(portfolioCurrency)
      else { return [:] }
      totals[code, default: 0] += summary.totalValue
    }
    return totals
  }

  /// The summaries' change from the previous close, summed. Nil when one lacks
  /// it: a sum without it would belong to another total.
  static func dayChange(_ summaries: [PortfolioSummaryResponse]) -> Double? {
    let changes = summaries.compactMap(\.dayChange)
    guard !changes.isEmpty, changes.count == summaries.count else { return nil }
    return changes.reduce(0, +)
  }

  private func fetchBudgetSummaries(from: String, to: String) async -> [BudgetMonthSummaryResponse]? {
    do {
      return try await fetches.budgetSummaries(from, to)
    } catch {
      todayLoaderLogger.error("budget failed: \(error.localizedDescription, privacy: .public)")
      return nil
    }
  }

  private func fetchGoals() async -> [TodayRaw.Goal]? {
    do {
      return try await fetches.goals()
    } catch {
      todayLoaderLogger.error("goals failed: \(error.localizedDescription, privacy: .public)")
      return nil
    }
  }

  private func fetchAlerts() async -> [RebalancingAlert]? {
    try? await fetches.alerts()
  }

  private func fetchEarnings(from: String, to: String) async -> [EarningsEvent]? {
    try? await fetches.earnings(from, to)
  }

  private func fetchHeldSymbols() async -> [String]? {
    try? await fetches.heldSymbols()
  }
}

// MARK: - Injected fetches

extension TodayLoader {
  /// The calls behind Today, one closure each. A thrown error becomes nil in `TodayRaw`.
  struct Fetches {
    var portfolios: @MainActor () async throws -> [Portfolio]
    var currentUserID: @MainActor () async -> String
    /// The unscoped performance series for a wire range ("1M").
    var performance: @MainActor (_ range: String) async throws -> PortfolioPerformanceResponse
    /// One portfolio's summary, by portfolio ID.
    var summary: @MainActor (_ portfolioID: String) async throws -> PortfolioSummaryResponse
    /// Monthly budget summaries between two "yyyy-MM-dd" days.
    var budgetSummaries: @MainActor (_ from: String, _ to: String) async throws -> [BudgetMonthSummaryResponse]
    /// Active goals only.
    var goals: @MainActor () async throws -> [TodayRaw.Goal]
    var alerts: @MainActor () async throws -> [RebalancingAlert]
    var earnings: @MainActor (_ from: String, _ to: String) async throws -> [EarningsEvent]
    /// The unscoped call covers the default portfolio only (accepted limitation, same on web).
    var heldSymbols: @MainActor () async throws -> [String]

    /// The app's services.
    static func live(
      reporting: any PortfolioReportingServicing = Container.shared.portfolioReportingService(),
      stocks: any StockServicing = Container.shared.stockService(),
      goals: any GoalPlanningServicing = Container.shared.goalPlanningService(),
      rebalancing: any RebalancingServicing = Container.shared.rebalancingService(),
      market: any MarketDataServicing = Container.shared.marketDataService(),
      expenses: any ExpensesServicing = Container.shared.expensesService()
    ) -> Fetches {
      Fetches(
        portfolios: { try await reporting.portfolios() },
        currentUserID: { await Container.shared.authSessionStore().currentUserID },
        performance: { try await stocks.fetchPortfolioPerformance(portfolioListId: nil, range: $0) },
        summary: { try await stocks.fetchPortfolioSummary(portfolioListId: $0) },
        budgetSummaries: { try await expenses.getReportsOverview(from: $0, to: $1).monthlySummaries },
        goals: {
          try await goals.overview().items
            .filter { $0.goal.status == .active }
            .map { TodayRaw.Goal(id: $0.goal.id, title: $0.goal.name, driftState: $0.progress.driftState.rawValue) }
        },
        alerts: { try await rebalancing.alerts() },
        earnings: { try await market.fetchEarningsCalendar(from: $0, to: $1) },
        heldSymbols: {
          try await stocks.fetchPortfolio(portfolioListId: nil, cursor: nil, limit: 200).items.map(\.symbol)
        })
    }
  }
}
