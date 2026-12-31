import Foundation
import StockPlanShared

/// What the portfolio hero may honestly say (spec § 2.0 A1, A2, A5; § 5.5).
///
/// - The value is in the currency the data names, never the phone's.
/// - Holdings in more than one currency are shown as per-currency subtotals,
///   not summed: there is no conversion rate to add them with.
/// - The value is the live total. The line ends at it, now, and the change is
///   measured from the first point of the range to it, so the two add up. It
///   always carries its range ("1 month"), never "vs previous close".
/// - Without a price for a holding there is no change and no live end: the
///   recorded days still count it.
/// - A series whose last recorded point is more than four calendar days old
///   shows no change and no line, only "History until {date}".
/// - Fewer than three points shows no line: two points make a slope, not a
///   trend.
struct PortfolioHeroModel: Equatable {
  enum Direction: Equatable {
    case up
    case down
    case flat
  }

  /// Nil when holdings are in more than one currency; see `subtotalTexts`.
  let valueText: String?
  /// One finished money string per currency, sorted by code. Empty unless mixed.
  let subtotalTexts: [String]
  /// "+$3,432.05 (+7.6%)". Nil when the series can't support a change.
  let deltaText: String?
  /// "1 month", "since 26 Oct 2026". Nil whenever `deltaText` is nil.
  let basisText: String?
  let direction: Direction
  /// When the series is stale: "History until 11 Nov 2026" under a live value,
  /// "Prices as of 11 Nov 2026" under the last recorded one.
  let asOfText: String?
  /// Why there is no line, when the series is fresh but too short or empty.
  let historyCaption: String?
  /// The series to draw: empty when stale or shorter than three points.
  let points: [ChartDataPoint]
  /// The currency of `valueText`.
  let currencyCode: String?
  /// The currency of `points`: the series' base currency, for the chart's
  /// axis and tooltip. Not always the headline's.
  let seriesCurrencyCode: String?
  /// "Excludes 1 unpriced holding": the total leaves out holdings with no price.
  let unpricedCaption: String?
  /// True when the figures could not be loaded or trusted (a failed fetch, or
  /// mixed currencies with no subtotals). The view shows a retry, not zeros.
  var loadFailed = false
  /// A fresh series of one or two points. Today draws them as points with no
  /// line, fill or change (§ 5.5.6). Empty whenever `points` is not.
  var sparsePoints: [ChartDataPoint] = []
  /// False when no range could draw a line: a stale series or mixed currencies.
  var showsRangePicker = true

  static let fullChartHeight: CGFloat = 180
  /// One or two points need less room than a line.
  var chartHeight: CGFloat { sparsePoints.isEmpty ? Self.fullChartHeight : 64 }

  /// The note under a hero that kept its figures after a failed refresh.
  static var refreshFailedText: String {
    String(localized: "Could not refresh. Showing the last values.")
  }

  /// What VoiceOver says for the chart: "Portfolio up 10.0 percent over 1 month,
  /// from €100.00 to €110.00" (§ 5.6). Nil when there is no change to describe.
  var accessibilitySummary: String? {
    guard deltaText != nil, let basis = basisText, let first = points.first?.value,
      let last = points.last?.value, first > 0
    else { return nil }
    let locale = MoneyFormatter.defaultLocale
    let percent = MoneyFormatter.normalise(
      (abs(last - first) / first * 100).formatted(.number.precision(.fractionLength(1)).locale(locale)))
    let from = MoneyFormatter.string(first, currencyCode: currencyCode, locale: locale)
    let to = MoneyFormatter.string(last, currencyCode: currencyCode, locale: locale)
    switch direction {
    case .up: return String(localized: "Portfolio up \(percent) percent over \(basis), from \(from) to \(to)")
    case .down: return String(localized: "Portfolio down \(percent) percent over \(basis), from \(from) to \(to)")
    case .flat: return String(localized: "Portfolio unchanged over \(basis), from \(from) to \(to)")
    }
  }

  /// Fewer points than this is "too little history" for a line or a change.
  static let minimumTrendPoints = 3

  /// - Parameters:
  ///   - liveTotal: what the holdings are worth now, from the server's summary.
  ///     Nil when unknown: then the last recorded day is the value.
  ///   - subtotals: value per currency. One entry names the live total's
  ///     currency; several are shown instead of a total.
  ///   - unpricedCount: holdings the live total leaves out for want of a price.
  static func make(
    performance: PortfolioPerformanceResponse?,
    liveTotal: Double?,
    subtotals: [String: Double],
    range: PortfolioScreen.TimeRange,
    now: Date,
    locale: Locale,
    unpricedCount: Int = 0
  ) -> PortfolioHeroModel {
    let baseCurrency = MoneyFormatter.resolvedCode(performance?.baseCurrency)
    let recorded = parse(performance?.points ?? [])
    let byCurrency = subtotals.reduce(into: [String: Double]()) { result, entry in
      guard let code = MoneyFormatter.resolvedCode(entry.key) else { return }
      result[code, default: 0] += entry.value
    }

    // Judged on what was recorded: the live end must not hide an old series.
    let isStale = recorded.last.map { AsOf.isStale($0.date, now: now, calendar: utcCalendar) } ?? false
    // The series is in one base currency. Under per-currency subtotals a
    // change or an axis in it would imply a summed total, so mixed holdings
    // show neither.
    let isMixed = byCurrency.values.filter { $0 != 0 }.count > 1

    // Value and its currency.
    var valueText: String?
    var subtotalTexts: [String] = []
    var currencyCode = baseCurrency
    if isMixed {
      subtotalTexts = byCurrency.filter { $0.value != 0 }.sorted { $0.key < $1.key }.map { code, value in
        MoneyFormatter.string(value, currencyCode: code, locale: locale)
      }
    } else if let value = liveTotal ?? recorded.last?.value {
      if liveTotal != nil, byCurrency.count == 1, let code = byCurrency.keys.first { currencyCode = code }
      valueText = MoneyFormatter.string(value, currencyCode: currencyCode, locale: locale)
    }

    // The recorded days count a holding that has no price now, so against them
    // the live total would read as a loss. Nor does another currency compare.
    let isComparable = currencyCode == baseCurrency && (liveTotal == nil || unpricedCount == 0)
    let series = isComparable ? endingLive(recorded, at: liveTotal, now: now) : recorded
    let isDrawn = !isStale && !isMixed
    let hasTrend = isDrawn && series.count >= minimumTrendPoints

    // Change across the drawn series, so it adds up with the value above it.
    var deltaText: String?
    var basisText: String?
    var direction = Direction.flat
    if hasTrend, isComparable, let first = series.first, let last = series.last {
      let change = last.value - first.value
      direction = change > 0 ? .up : (change < 0 ? .down : .flat)
      let amount = MoneyFormatter.signed(change, currencyCode: baseCurrency, locale: locale)
      if first.value > 0 {
        let percent = MoneyFormatter.percentSigned(change / first.value, locale: locale)
        deltaText = "\(amount) (\(percent))"
      } else {
        deltaText = amount
      }
      basisText = basis(for: range, firstDate: first.date, locale: locale)
    }

    // Over a live value only the history is old, not the price.
    let hasLiveValue = isMixed || liveTotal != nil
    let asOfText: String? = isStale
      ? recorded.last.map {
        let day = dayText($0.date, locale: locale)
        return hasLiveValue ? String(localized: "History until \(day)") : String(localized: "Prices as of \(day)")
      }
      : nil

    let historyCaption: String?
    if isStale || hasTrend {
      historyCaption = nil
    } else if isMixed {
      historyCaption = String(localized: "No combined trend across currencies.")
    } else if performance == nil {
      // Nil performance means it has not loaded (or failed): say nothing yet.
      historyCaption = nil
    } else if series.isEmpty {
      historyCaption = String(localized: "No history yet. Your first snapshot is taken tonight.")
    } else {
      historyCaption = String(localized: "Too little history for a trend yet.")
    }

    let chartPoints = isDrawn ? series.map { ChartDataPoint(date: $0.date, value: $0.value) } : []
    return PortfolioHeroModel(
      valueText: valueText,
      subtotalTexts: subtotalTexts,
      deltaText: deltaText,
      basisText: basisText,
      direction: direction,
      asOfText: asOfText,
      historyCaption: historyCaption,
      points: hasTrend ? chartPoints : [],
      currencyCode: currencyCode,
      seriesCurrencyCode: baseCurrency,
      unpricedCaption: hasLiveValue ? unpricedText(unpricedCount) : nil,
      sparsePoints: hasTrend ? [] : chartPoints,
      showsRangePicker: isDrawn
    )
  }

  /// The recorded series ending at the live total, now, in place of a day
  /// recorded today. An empty series stays empty: one value is no history.
  private static func endingLive(_ recorded: [Point], at liveTotal: Double?, now: Date) -> [Point] {
    guard let liveTotal, !recorded.isEmpty else { return recorded }
    let today = utcCalendar.startOfDay(for: now)
    return recorded.filter { $0.date < today } + [Point(date: now, value: liveTotal)]
  }

  private static func unpricedText(_ count: Int) -> String? {
    count > 0 ? String(localized: "Excludes \(count) unpriced holdings") : nil
  }

  /// The holdings the summaries leave out for want of a price, each symbol once.
  static func unpricedCount(_ summaries: [PortfolioSummaryResponse]) -> Int {
    Set(summaries.flatMap { $0.unpriced ?? [] }.map { PortfolioViewModel.normalizedSymbol($0) }).count
  }

  /// Wealth's hero: the summary's total, in the summary's currency. The rows
  /// decide one thing only: holdings in more than one currency are shown as the
  /// rows' subtotals. Until the rows have a price that is not known, and the
  /// total waits.
  static func forWealth(
    performance: PortfolioPerformanceResponse?,
    summary: PortfolioSummaryResponse?,
    rows: Valuation,
    range: PortfolioScreen.TimeRange,
    now: Date,
    locale: Locale
  ) -> PortfolioHeroModel {
    let isMixed = rows.byCurrency.count > 1
    let live = rows.isLoaded && !isMixed ? summary : nil
    return make(
      performance: performance,
      liveTotal: live?.totalValue,
      subtotals: isMixed ? rows.byCurrency : live.map { [$0.baseCurrency: $0.totalValue] } ?? [:],
      range: range,
      now: now,
      locale: locale,
      unpricedCount: unpricedCount(summary.map { [$0] } ?? [])
    )
  }

  /// The range Home asks the backend for, so its change label is known
  /// rather than inferred from the server's default.
  static let homeRange = PortfolioScreen.TimeRange.month

  /// Home's hero: the stored series for `homeRange`, falling back to the
  /// reports' live holdings total when the series draws no line. The
  /// reports carry no currency, so that total is labelled with the series'
  /// base currency.
  static func forHome(
    performance: PortfolioPerformanceResponse?,
    reportTotal: Double?,
    now: Date,
    locale: Locale
  ) -> PortfolioHeroModel {
    let recorded = make(
      performance: performance, liveTotal: nil, subtotals: [:], range: homeRange, now: now, locale: locale)
    guard recorded.points.isEmpty else { return recorded }
    return make(
      performance: performance, liveTotal: reportTotal, subtotals: [:], range: homeRange, now: now, locale: locale)
  }

  /// Today's hero: the unscoped series for `range`, labelled with `account.code`
  /// (never `performance.baseCurrency`, which the backend always reports as USD).
  /// For `account.mixed` it carries `subtotals` (sorted by code), no chart and no
  /// delta. The value is the live total, the single entry of `subtotals` in
  /// `account.code` (D12); without it, the last recorded day.
  static func forToday(
    performance: PortfolioPerformanceResponse?,
    range: PortfolioScreen.TimeRange,
    account: AccountCurrency,
    subtotals: [String: Double],
    now: Date,
    locale: Locale,
    unpricedCount: Int = 0
  ) -> PortfolioHeroModel {
    if account.mixed {
      // Mixed is decided by the account alone. The unscoped series is in one
      // currency, so it never feeds a mixed hero: no chart, no change, no
      // series-derived headline. A zero subtotal is a subtotal, not a gap.
      let texts = subtotals.keys.compactMap { key in MoneyFormatter.resolvedCode(key) }.sorted().map { code in
        MoneyFormatter.string(subtotals[code] ?? 0, currencyCode: code, locale: locale)
      }
      return PortfolioHeroModel(
        valueText: nil, subtotalTexts: texts, deltaText: nil, basisText: nil, direction: .flat,
        asOfText: nil,
        historyCaption: String(localized: "Not converted. A combined total needs exchange rates (coming)."),
        points: [], currencyCode: nil, seriesCurrencyCode: nil,
        unpricedCaption: texts.isEmpty ? nil : unpricedText(unpricedCount), showsRangePicker: false)
    }
    let liveTotal = Self.liveTotal(subtotals, account: account)
    // Always relabelled (even with no series) so a zero live total still prints
    // in the account currency, never "0.00 —".
    let relabelled = PortfolioPerformanceResponse(
      baseCurrency: account.code ?? "", points: performance?.points ?? [], range: performance?.range,
      asOf: performance?.asOf, changes: performance?.changes)
    return make(
      performance: relabelled, liveTotal: liveTotal, subtotals: subtotals, range: range, now: now, locale: locale,
      unpricedCount: unpricedCount)
  }

  /// The one live total of an account. It exists only when every summed
  /// portfolio is in the account currency.
  nonisolated static func liveTotal(_ subtotals: [String: Double], account: AccountCurrency) -> Double? {
    guard let code = account.code, subtotals.count == 1 else { return nil }
    return subtotals[code]
  }

  /// One holding as the rows know it.
  struct Holding: Equatable {
    let symbol: String
    let shares: Double
    let costBasis: Double
  }

  /// The holdings' value per currency, worked out exactly as the rows do.
  struct Valuation: Equatable {
    /// Market value per instrument currency, priced holdings only.
    var byCurrency: [String: Double] = [:]
    var pricedCount = 0
    /// False until any P/L or quote has arrived for these holdings. True
    /// without holdings: there is nothing to wait for.
    var isLoaded = false
  }

  /// Values each symbol once through `HoldingRowModel`, so the subtotals match
  /// the rows and move with the quote refresh. The P/L is per symbol, so a
  /// symbol held in two lists is valued once, with its shares summed for the
  /// quote fallback. A holding with no price is left out, not valued at zero.
  static func valuation(
    _ holdings: [Holding],
    pnlBySymbol: [String: PnlBySymbol],
    quotes: [String: QuoteResponse]
  ) -> Valuation {
    var grouped: [String: (shares: Double, cost: Double)] = [:]
    for holding in holdings {
      let key = holding.symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
      grouped[key, default: (0, 0)].shares += holding.shares
      grouped[key, default: (0, 0)].cost += holding.costBasis
    }

    var valuation = Valuation(isLoaded: grouped.isEmpty)
    for (symbol, totals) in grouped {
      let row = HoldingRowModel.make(
        pnl: pnlBySymbol[symbol],
        quote: quotes[symbol],
        shares: totals.shares,
        costBasis: totals.cost,
        locale: MoneyFormatter.defaultLocale
      )
      valuation.isLoaded = valuation.isLoaded || row.isLoaded
      if let value = row.marketValue, let code = row.currencyCode {
        valuation.byCurrency[code, default: 0] += value
        valuation.pricedCount += 1
      }
    }
    return valuation
  }

  /// The words after a range change. Matches web `rangeBasis` (B2).
  static func basis(for range: PortfolioScreen.TimeRange, firstDate: Date, locale: Locale) -> String {
    switch range {
    case .week: String(localized: "1 week")
    case .month: String(localized: "1 month")
    case .threeMonths: String(localized: "3 months")
    case .year: String(localized: "1 year")
    case .day, .all: String(localized: "since \(dayText(firstDate, locale: locale))")
    }
  }

  // MARK: - Dates

  private struct Point {
    let date: Date
    let value: Double
  }

  /// The recorded points are UTC days.
  nonisolated static var utcCalendar: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC") ?? .gmt
    return calendar
  }

  private static func parse(_ points: [PerformancePoint]) -> [Point] {
    let formatter = DateFormatter()
    formatter.calendar = utcCalendar
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = utcCalendar.timeZone
    formatter.dateFormat = "yyyy-MM-dd"
    return points
      .compactMap { point in
        // Accept a full timestamp too; the day is the first ten characters.
        guard let date = formatter.date(from: String(point.date.prefix(10))) else { return nil }
        return Point(date: date, value: point.value)
      }
      .sorted { $0.date < $1.date }
  }

  /// "11 Nov 2026" (en), "11/11/2026" never: a fixed day-month-year order.
  static func dayText(_ date: Date, locale: Locale) -> String {
    let formatter = DateFormatter()
    formatter.calendar = utcCalendar
    formatter.timeZone = utcCalendar.timeZone
    formatter.locale = locale
    formatter.dateFormat = "d MMM yyyy"
    return formatter.string(from: date)
  }
}
