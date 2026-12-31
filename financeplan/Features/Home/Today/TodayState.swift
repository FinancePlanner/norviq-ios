import Foundation
import StockPlanShared

/// Everything the loader fetched, each piece nil (or empty) when its call failed.
nonisolated struct TodayRaw: Sendable {
  /// nil = `portfolios()` failed.
  var baseCurrencies: [String?]?
  var performance: PortfolioPerformanceResponse?
  /// True when the performance fetch threw. Distinct from a successful response
  /// with no points, which is the empty state.
  var performanceFailed = false
  /// Per-portfolio summaries summed per currency (at most 10 portfolios): the
  /// mixed subtotals and the D12 live total. Empty when any summary failed,
  /// was in another currency than its portfolio, or there were too many
  /// portfolios: never a silently low total.
  var subtotals: [String: Double] = [:]
  /// The same summaries' change from the previous close. nil when one lacks it,
  /// or when there is no single live total.
  var dayChange: Double?
  /// Holdings those summaries leave out for want of a price.
  var unpricedCount = 0
  /// True when a summary call threw. Distinct from having no portfolios.
  var summariesFailed = false
  /// Today's calendar month only. nil both when the month has no budget and
  /// when the fetch failed; `budgetFailed` tells them apart.
  var budget: Budget?
  var budgetFailed = false
  /// nil = the goals fetch failed; [] = no active goals.
  var goals: [Goal]?
  var alerts: [RebalancingAlert]?
  var earnings: [EarningsEvent]?
  var heldSymbols: [String]?
  /// nil = the onboarding progress is unknown (never read): no setup item.
  var guided: FocusInput.Setup?
  var briefHeadline: String?
  /// True when a refresh failed and figures of an earlier load are kept.
  var refreshFailed = false
  /// True when another range could not be fetched and the last series stays.
  /// Apart from `refreshFailed`: a new series does not make a kept total new.
  var seriesRefreshFailed = false

  /// Nothing honest to show in the hero. Without the portfolios call the
  /// currency is unknown. A mixed hero has no chart, so a failed performance
  /// fetch does not fail it, but missing subtotals do.
  var heroFailed: Bool {
    guard let baseCurrencies else { return true }
    return AccountCurrency.from(baseCurrencies).mixed ? subtotals.isEmpty : performanceFailed
  }

  /// After a failed refresh the last good figures stay: this takes each piece
  /// that failed now and was good in `last`. The hero's inputs move as one, so
  /// its value and its line are from the same load; returns whether they stayed.
  mutating func keepGoodFigures(of last: TodayRaw, sameMonth: Bool) -> Bool {
    var keepsHero = false
    var keepsOthers = false
    let lostLiveTotal = summariesFailed && !last.subtotals.isEmpty
    if heroFailed || lostLiveTotal, !last.heroFailed {
      baseCurrencies = last.baseCurrencies
      performance = last.performance
      performanceFailed = last.performanceFailed
      subtotals = last.subtotals
      dayChange = last.dayChange
      unpricedCount = last.unpricedCount
      summariesFailed = last.summariesFailed
      keepsHero = true
    }
    if budgetFailed, !last.budgetFailed, sameMonth {
      budget = last.budget
      budgetFailed = false
      keepsOthers = true
    }
    if goals == nil, let lastGoals = last.goals {
      goals = lastGoals
      keepsOthers = true
    }
    // Focus only: no figure on screen, so no note about them.
    alerts = alerts ?? last.alerts
    earnings = earnings ?? last.earnings
    heldSymbols = heldSymbols ?? last.heldSymbols
    refreshFailed = keepsHero || keepsOthers
    return keepsHero
  }

  struct Budget: Sendable, Equatable {
    var spent: Double
    var planned: Double
    var currency: String?
  }

  struct Goal: Sendable, Equatable {
    var id: String
    var title: String
    var driftState: String
  }
}

// Declared at file scope (and aliased inside `ThisMonth`) to keep nesting to one level.
nonisolated struct TodayThisMonthSpending: Sendable, Equatable {
  var spent: Double
  var planned: Double
  var remaining: Double
  var daysLeft: Int
  var currency: String?
}

nonisolated struct TodayThisMonthGoals: Sendable, Equatable {
  var active: Int
  var behind: Int
}

nonisolated struct TodayState: Sendable {
  /// "Your portfolio rose 1.2% today." + " " + headline.
  var summary: String?
  var hero: PortfolioHeroModel
  var focusInput: FocusInput
  var thisMonth: ThisMonth
  /// Some of the figures are from an earlier load, because the refresh failed.
  var refreshFailed = false

  nonisolated struct ThisMonth: Sendable, Equatable {
    /// "yyyy-MM" of today.
    var month: String
    /// nil = no budget: "Set your {Month} budget".
    var spending: Spending?
    /// nil = no goals: "No goals yet".
    var goals: Goals?
    /// The budget fetch failed: a retry, never "Set your … budget".
    var spendingFailed = false
    /// The goals fetch failed: a retry, never "No goals yet".
    var goalsFailed = false

    typealias Spending = TodayThisMonthSpending  // swiftlint:disable:this nesting
    typealias Goals = TodayThisMonthGoals  // swiftlint:disable:this nesting
  }

  @MainActor static func make(
    _ raw: TodayRaw, range: ChartRange, today: Date, calendar: Calendar, locale: Locale
  ) -> TodayState {
    let account = AccountCurrency.from(raw.baseCurrencies ?? [])
    let timeRange = PortfolioScreen.TimeRange(range) ?? .month

    // Without the portfolios call the currency is unknown: show no figure at all
    // rather than one labelled with a guessed currency.
    var hero = PortfolioHeroModel.forToday(
      performance: raw.baseCurrencies == nil ? nil : raw.performance,
      range: timeRange, account: account, subtotals: raw.subtotals, now: today, locale: locale,
      unpricedCount: raw.unpricedCount)
    hero.loadFailed = raw.heroFailed

    return TodayState(
      summary: summary(raw, hero: hero, account: account, today: today, locale: locale),
      hero: hero,
      focusInput: focusInput(raw),
      thisMonth: thisMonth(raw, today: today, calendar: calendar),
      refreshFailed: raw.refreshFailed || raw.seriesRefreshFailed)
  }

  // MARK: - Focus input

  private static func focusInput(_ raw: TodayRaw) -> FocusInput {
    var seen: Set<String> = []
    let held = (raw.heldSymbols ?? []).compactMap { symbol -> String? in
      let upper = symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
      return upper.isEmpty || !seen.insert(upper).inserted ? nil : upper
    }
    return FocusInput(
      budget: raw.budget.map { .init(spent: $0.spent, planned: $0.planned) },
      goals: (raw.goals ?? []).map { .init(id: $0.id, title: $0.title, driftState: $0.driftState) },
      alerts: (raw.alerts ?? []).map {
        .init(
          id: $0.id, scopeName: $0.scopeName, driftBasisPoints: $0.driftBasisPoints,
          thresholdBasisPoints: $0.thresholdBasisPoints, status: $0.status.rawValue)
      },
      earnings: (raw.earnings ?? []).map { .init(symbol: $0.symbol, date: $0.date) },
      heldSymbols: held,
      setup: raw.guided)
  }

  // MARK: - This month

  private static func thisMonth(_ raw: TodayRaw, today: Date, calendar: Calendar) -> ThisMonth {
    let ymd = dayString(today, calendar: calendar)
    var spending: ThisMonth.Spending?
    if let budget = raw.budget, budget.planned > 0 {
      let monthLength = calendar.range(of: .day, in: .month, for: today)?.count ?? 30
      let day = calendar.component(.day, from: today)
      spending = .init(
        spent: budget.spent, planned: budget.planned, remaining: budget.planned - budget.spent,
        daysLeft: max(0, monthLength - day + 1), currency: budget.currency)
    }
    var goals: ThisMonth.Goals?
    if let list = raw.goals, !list.isEmpty {
      goals = .init(active: list.count, behind: list.filter { $0.driftState == "behind" }.count)
    }
    return ThisMonth(
      month: String(ymd.prefix(7)), spending: spending, goals: goals,
      spendingFailed: raw.budgetFailed, goalsFailed: raw.goals == nil)
  }

  // MARK: - Summary (D13)

  private static func summary(
    _ raw: TodayRaw, hero: PortfolioHeroModel, account: AccountCurrency, today: Date,
    locale: Locale
  ) -> String? {
    var clauses: [String] = []
    let stale = hero.asOfText != nil
    if !account.mixed, !stale, !hero.loadFailed,
      let fraction = dayFraction(raw, account: account, today: today) {
      clauses.append(portfolioClause(fraction, locale: locale))
    }
    var terminated = true
    if let headline = raw.briefHeadline?.trimmingCharacters(in: .whitespacesAndNewlines), !headline.isEmpty {
      clauses.append(headline)
      terminated = headline.last.map { ".!?".contains($0) } ?? true
    }
    guard !clauses.isEmpty else { return nil }
    return clauses.joined(separator: " ") + (terminated ? "" : ".")
  }

  /// Today's change as a fraction, or nil for no sentence. Beside a live total it
  /// comes from the same live prices, against the previous close: a recorded day
  /// is written near the open, so measuring from one can span two sessions.
  /// Without a live total it is the recorded change.
  private static func dayFraction(_ raw: TodayRaw, account: AccountCurrency, today: Date) -> Double? {
    // Recorded days are UTC days.
    guard let day = raw.performance?.changes?.day,
      day.toDate.prefix(10) == dayString(today, calendar: PortfolioHeroModel.utcCalendar)
    else { return nil }
    guard let live = PortfolioHeroModel.liveTotal(raw.subtotals, account: account) else { return day.percent }
    // An unpriced holding would read as a loss, as it would in the hero.
    guard raw.unpricedCount == 0, let change = raw.dayChange, live - change > 0 else { return nil }
    return change / (live - change)
  }

  private static func portfolioClause(_ fraction: Double, locale: Locale) -> String {
    let percent = MoneyFormatter.normalise(
      abs(fraction).formatted(.percent.precision(.fractionLength(1)).locale(locale)))
    // A move that rounds to 0.0% is flat, not "rose 0.0%".
    if abs(fraction) < 0.0005 { return String(localized: "Your portfolio was flat today.") }
    return fraction > 0
      ? String(localized: "Your portfolio rose \(percent) today.")
      : String(localized: "Your portfolio fell \(percent) today.")
  }

  /// "yyyy-MM-dd" in `calendar`'s time zone.
  static func dayString(_ date: Date, calendar: Calendar) -> String {
    let parts = calendar.dateComponents([.year, .month, .day], from: date)
    return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
  }
}
