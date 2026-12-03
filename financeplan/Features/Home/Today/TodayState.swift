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

  struct Budget: Sendable, Equatable {
    var spent: Double
    var planned: Double
    var currency: String?
  }

  struct Goal: Sendable, Equatable {
    var id: String
    var title: String
    var driftState: String
    /// `percentComplete` as the backend sends it: a 0–1 fraction, not a percent.
    var fraction: Double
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
      range: timeRange, account: account, subtotals: raw.subtotals, now: today, locale: locale)
    let mixedWithoutSubtotals = account.mixed && raw.subtotals.isEmpty
    // A mixed hero has no chart, so a failed performance fetch does not fail it.
    hero.loadFailed =
      raw.baseCurrencies == nil || mixedWithoutSubtotals || (!account.mixed && raw.performanceFailed)

    let ymd = dayString(today, calendar: calendar)
    return TodayState(
      summary: summary(raw, hero: hero, account: account, todayYMD: ymd, locale: locale),
      hero: hero,
      focusInput: focusInput(raw),
      thisMonth: thisMonth(raw, today: today, calendar: calendar))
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
    _ raw: TodayRaw, hero: PortfolioHeroModel, account: AccountCurrency, todayYMD: String,
    locale: Locale
  ) -> String? {
    var clauses: [String] = []
    let stale = hero.asOfText != nil
    let day = raw.performance?.changes?.day
    if !account.mixed, !stale, !hero.loadFailed, let day, day.toDate.prefix(10) == todayYMD {
      clauses.append(portfolioClause(day.percent, locale: locale))
    }
    var terminated = true
    if let headline = raw.briefHeadline?.trimmingCharacters(in: .whitespacesAndNewlines), !headline.isEmpty {
      clauses.append(headline)
      terminated = headline.last.map { ".!?".contains($0) } ?? true
    }
    guard !clauses.isEmpty else { return nil }
    return clauses.joined(separator: " ") + (terminated ? "" : ".")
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

  private static func dayString(_ date: Date, calendar: Calendar) -> String {
    let parts = calendar.dateComponents([.year, .month, .day], from: date)
    return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
  }
}
