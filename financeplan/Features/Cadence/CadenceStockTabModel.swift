import Foundation
import StockPlanShared

/// Everything the Cadence tab shows for one stock and one timeframe, worked
/// out from the server's detail. Pure, so the copy rules are unit-tested.
nonisolated struct CadenceStockTabModel: Equatable, Sendable {
  enum State: Equatable, Sendable {
    /// The sweep hasn't read this symbol (it is neither held nor watched).
    case notCovered
    /// A Pro timeframe for a free user.
    case locked
    /// A Pro user, but the answer still says locked: the purchase hasn't
    /// reached the server (or the cached answer) yet.
    case updatingPlan
    /// Covered, but no reading for this timeframe yet, or a monthly one on
    /// too little history to place (see `noReadingNote`).
    case noReading
    case ready
  }

  enum ChartState: Equatable, Sendable {
    case empty
    case ready
  }

  struct Headline: Equatable, Sendable {
    /// From `cappedZone`: the guard decides the badge and the gold.
    let kind: CadenceZoneKind
    /// What the zone word means, in one line: "High against its own price
    /// trend". Nil when unranked, and when a guard moved the zone (the guard
    /// note explains that one).
    let explanation: String?
    /// "Lower than 82% of the last 10 years on valuation"; nil when unranked.
    /// On short history: "Lower than 78% of its 4.5 years of history …".
    let comparison: String?
    /// "On valuation", plus " · Short history" when it applies.
    let basisLabel: String
    let isShortHistory: Bool
    /// "Last month closed in 2x" when the forming zone differs.
    let previousNote: String?
    /// The reading's `asOf`, a local calendar day.
    let asOf: Date?
    let close: Double
    let isGolden: Bool
    let guardNote: String?
    let guardUncheckedNote: String?
  }

  struct Level: Equatable, Sendable {
    let kind: CadenceZoneKind
    let price: Double
    /// Extended and Very extended start above their price; the others below.
    let isUpper: Bool
  }

  struct Reason: Equatable, Sendable {
    let label: String
    let text: String
    let staleNote: String?
  }

  struct ChartPoint: Equatable, Sendable, Identifiable {
    var id: Date { date }
    let date: Date
    let close: Double
    let zone: CadenceZoneKind
  }

  let timeframe: String
  let state: State
  /// Replaces the generic no-reading line when the server says how much
  /// history a monthly reading had: "RKLB has 18 months of price history. …"
  let noReadingNote: String?
  let headline: Headline?
  let levels: [Level]
  let reasons: [Reason]
  let disagreeNote: String?
  /// What the price trend says, shown beside a valuation reading.
  let trendBadge: CadenceZoneKind?
  let isValuation: Bool
  let chartPoints: [ChartPoint]

  var isLocked: Bool { state == .locked }
  var chartState: ChartState { chartPoints.count >= 2 ? .ready : .empty }

  /// Valuation ranks against 10 years of month-ends; trend against 15 years.
  static let valuationYears = 10
  static let trendYears = 15
  /// A quarter is usable 60 days after it ends, so the newest one can be up
  /// to about 152 days old. Older than this means a newer one is missing.
  static let staleQuarterDays = 155
  /// The monthly floor in months listed (rule version 3), as the
  /// under-floor sentence says it.
  static let floorMonths = 24

  init(
    detail: CadenceStockDetailDTO,
    timeframe: String,
    isPro: Bool = false,
    locale: Locale = MoneyFormatter.defaultLocale,
    calendar: Calendar = .current
  ) {
    self.timeframe = timeframe
    let tf = detail.timeframes[timeframe]
    let reading = tf?.forming ?? tf?.confirmed

    // A monthly reading under the floor says how much history there is;
    // that sentence beats a "Not enough history" badge on an empty chart.
    // An insufficient reading on more history than the floor (a gap in the
    // prices) keeps the old reading: the sentence would contradict itself.
    let underFloorMonths = timeframe == "M" && reading?.cappedZone == .insufficient
      ? reading?.historyMonths.flatMap { $0 < Self.floorMonths ? $0 : nil } : nil

    let state: State
    if detail.status == "pending" {
      state = .notCovered
    } else if tf?.locked == true {
      state = isPro ? .updatingPlan : .locked
    } else if reading == nil || underFloorMonths != nil {
      state = .noReading
    } else {
      state = .ready
    }
    self.state = state
    noReadingNote = state == .noReading
      ? underFloorMonths.map { Self.underFloorNote(symbol: detail.symbol, months: $0) }
      : nil

    guard state == .ready, let tf, let reading else {
      headline = nil
      levels = []
      reasons = []
      disagreeNote = nil
      trendBadge = nil
      isValuation = false
      chartPoints = []
      return
    }

    let isValuation = reading.basis == "valuation"
    self.isValuation = isValuation
    headline = Self.headline(
      reading: reading, confirmed: tf.forming == nil ? nil : tf.confirmed,
      timeframe: timeframe, isValuation: isValuation, locale: locale, calendar: calendar
    )
    trendBadge = isValuation ? reading.trendZone : nil

    // The timeframe's own levels follow whichever lens leads, so a
    // trend-led reading has prices too; an older server only sends the
    // valuation ones, which hold on a valuation basis.
    levels = (tf.priceLevels ?? (isValuation ? tf.valuation?.priceLevels : nil)).map(Self.levels) ?? []

    if isValuation, let valuation = tf.valuation {
      let asOf = valuation.asOf.flatMap { Self.day($0, calendar: calendar) }
      reasons = valuation.multiples.map { Self.reason($0, asOf: asOf, locale: locale, calendar: calendar) }
      disagreeNote = valuation.disagree ? String(localized: "The multiples disagree. Read each one.") : nil
    } else {
      reasons = []
      disagreeNote = nil
    }

    // History carries the raw zone; the periods of the current readings
    // show their capped zone, as the headline does.
    var capped: [String: CadenceZoneKind] = [:]
    for r in [tf.confirmed, tf.forming].compactMap({ $0 }) {
      capped[r.periodEnd] = r.cappedZone
    }
    chartPoints = (tf.history ?? [])
      .compactMap { point in
        Self.day(point.periodEnd, calendar: calendar).map {
          ChartPoint(date: $0, close: point.close, zone: capped[point.periodEnd] ?? point.zone)
        }
      }
      .sorted { $0.date < $1.date }
  }

  // MARK: Headline

  private static func headline(
    reading: CadenceZoneDTO,
    confirmed: CadenceZoneDTO?,
    timeframe: String,
    isValuation: Bool,
    locale: Locale,
    calendar: Calendar
  ) -> Headline {
    let kind = reading.cappedZone
    var previousNote: String?
    if let confirmed, confirmed.cappedZone != kind {
      previousNote = closedIn(CadenceZoneStyle.of(confirmed.cappedZone).title, timeframe: timeframe)
    }
    let basis = isValuation ? String(localized: "On valuation") : String(localized: "Based on price trend")
    let isShort = reading.isShortHistory
    let shortYears = isShort ? reading.historyMonths.map { historyYears(months: $0, locale: locale) } : nil
    return Headline(
      kind: kind,
      explanation: explanation(reading, isValuation: isValuation),
      comparison: shortYears.map { shortComparison(reading, years: $0, isValuation: isValuation) }
        ?? comparison(reading, timeframe: timeframe, isValuation: isValuation),
      basisLabel: isShort ? "\(basis) · \(String(localized: "Short history"))" : basis,
      isShortHistory: isShort,
      previousNote: previousNote,
      asOf: day(reading.asOf, calendar: calendar),
      close: reading.close,
      isGolden: CadenceZoneStyle.of(kind).isGolden,
      // The server names a guard whenever it fires, even when the zone was
      // already Steady or above; the note belongs only where it held the zone.
      guardNote: reading.cappedZone != reading.zone ? reading.guardReason.map(guardNote) : nil,
      guardUncheckedNote: !reading.guardChecked && [.x4, .x3, .x2].contains(reading.zone)
        ? String(localized: "The revenue and free cash flow check couldn't run for this stock.")
        : nil
    )
  }

  /// Names the lens every time: a stock at a record price can still be low
  /// against its trend, so a bare "low" would mislead.
  private static func explanation(_ reading: CadenceZoneDTO, isValuation: Bool) -> String? {
    guard reading.percentile != nil, reading.cappedZone == reading.zone else { return nil }
    switch reading.cappedZone {
    case .x4:
      return isValuation
        ? String(localized: "Very low against its own past valuation")
        : String(localized: "Very low against its own price trend")
    case .x3:
      return isValuation
        ? String(localized: "Low against its own past valuation")
        : String(localized: "Low against its own price trend")
    case .x2:
      return isValuation
        ? String(localized: "A little low against its own past valuation")
        : String(localized: "A little low against its own price trend")
    case .steady:
      return String(localized: "In its usual range")
    case .extended:
      return isValuation
        ? String(localized: "High against its own past valuation")
        : String(localized: "High against its own price trend")
    case .veryExtended:
      return isValuation
        ? String(localized: "Very high against its own past valuation")
        : String(localized: "Very high against its own price trend")
    case .insufficient, .unknown:
      return nil
    }
  }

  /// Weekly readings rank week-ends; the rest rank month-ends.
  private static func years(sampleCount: Int, timeframe: String, cap: Int) -> Int {
    let perYear = timeframe == "W" ? 52 : 12
    // Rounded: a full window holds one sample fewer than whole years.
    return max(1, min(cap, Int((Double(sampleCount) / Double(perYear)).rounded())))
  }

  private static func comparison(_ reading: CadenceZoneDTO, timeframe: String, isValuation: Bool) -> String? {
    guard let p = reading.percentile else { return nil }
    let years = years(
      sampleCount: reading.sampleCount, timeframe: timeframe, cap: isValuation ? valuationYears : trendYears
    )
    if p < 0.5 {
      // Only the very bottom is "lowest": a near-bottom rank that rounds to
      // 100 says 99.
      let pct = percent(1 - p)
      if p == 0 {
        return isValuation
          ? String(localized: "Lowest of the last \(years) years on valuation")
          : String(localized: "Lowest of the last \(years) years against its price trend")
      }
      return isValuation
        ? String(localized: "Lower than \(pct)% of the last \(years) years on valuation")
        : String(localized: "Lower than \(pct)% of the last \(years) years against its price trend")
    }
    let pct = percent(p)
    if p == 1 {
      return isValuation
        ? String(localized: "Highest of the last \(years) years on valuation")
        : String(localized: "Highest of the last \(years) years against its price trend")
    }
    return isValuation
      ? String(localized: "Higher than \(pct)% of the last \(years) years on valuation")
      : String(localized: "Higher than \(pct)% of the last \(years) years against its price trend")
  }

  /// "4.5": years of history to one decimal, in the reader's locale.
  static func historyYears(months: Int, locale: Locale) -> String {
    (Double(months) / 12).formatted(.number.precision(.fractionLength(1)).locale(locale))
  }

  /// The short-history wording: ranked against all the stock's history, not
  /// a fixed window. `years` is already formatted ("4.5").
  private static func shortComparison(_ reading: CadenceZoneDTO, years: String, isValuation: Bool) -> String? {
    guard let p = reading.percentile else { return nil }
    if p < 0.5 {
      if p == 0 {
        return isValuation
          ? String(localized: "Lowest of its \(years) years of history on valuation")
          : String(localized: "Lowest of its \(years) years of history against its price trend")
      }
      let pct = percent(1 - p)
      return isValuation
        ? String(localized: "Lower than \(pct)% of its \(years) years of history on valuation")
        : String(localized: "Lower than \(pct)% of its \(years) years of history against its price trend")
    }
    if p == 1 {
      return isValuation
        ? String(localized: "Highest of its \(years) years of history on valuation")
        : String(localized: "Highest of its \(years) years of history against its price trend")
    }
    let pct = percent(p)
    return isValuation
      ? String(localized: "Higher than \(pct)% of its \(years) years of history on valuation")
      : String(localized: "Higher than \(pct)% of its \(years) years of history against its price trend")
  }

  /// The floor is 15 monthly samples on a 10-month trend: about 24 months
  /// listed (rule version 3). A reading needs the trend, so `months` is at
  /// least 10 and the sentence is always plural.
  static func underFloorNote(symbol: String, months: Int) -> String {
    String(localized: "\(symbol) has \(months) months of price history. Cadence places a stock after 24.")
  }

  /// A share as a whole percent, 100 only when it is exactly all.
  private static func percent(_ share: Double) -> Int {
    share >= 1 ? 100 : min(99, Int((share * 100).rounded()))
  }

  static func closedIn(_ zone: String, timeframe: String) -> String {
    switch timeframe {
    case "W": String(localized: "Last week closed in \(zone)")
    case "Q": String(localized: "Last quarter closed in \(zone)")
    case "Y": String(localized: "Last year closed in \(zone)")
    default: String(localized: "Last month closed in \(zone)")
    }
  }

  /// Guard keys are fixed server strings; never show one raw.
  private static func guardNote(_ reason: String) -> String {
    switch reason {
    case "fundamentals_weakening": String(localized: "Held at Steady: revenue and free cash flow are both falling.")
    case "above_bull_range": String(localized: "Held at Steady: the price is above your bull case.")
    default: String(localized: "Held at Steady by a safety check.")
    }
  }

  // MARK: Levels and valuation

  static func levels(_ l: CadencePriceLevelsDTO) -> [Level] {
    let below: [(CadenceZoneKind, Double?)] = [(.x4, l.x4), (.x3, l.x3), (.x2, l.x2)]
    let above: [(CadenceZoneKind, Double?)] = [(.extended, l.extended), (.veryExtended, l.veryExtended)]
    return below.compactMap { kind, price in price.map { Level(kind: kind, price: $0, isUpper: false) } }
      + above.compactMap { kind, price in price.map { Level(kind: kind, price: $0, isUpper: true) } }
  }

  static func metricLabel(_ metric: String) -> String {
    switch metric {
    case "pe": "P/E"
    case "ps": "P/S"
    case "pfcf": "P/FCF"
    case "evEbitda": "EV/EBITDA"
    default: metric.uppercased()
    }
  }

  private static func reason(_ m: CadenceMultipleDTO, asOf: Date?, locale: Locale, calendar: Calendar) -> Reason {
    let label = metricLabel(m.metric)
    var staleNote: String?
    if let asOf, let quarter = m.quarterEnd.flatMap({ day($0, calendar: calendar) }),
      let age = calendar.dateComponents([.day], from: quarter, to: asOf).day, age > staleQuarterDays {
      var style = Date.FormatStyle(date: .omitted, time: .omitted).month(.abbreviated).year().locale(locale)
      style.timeZone = calendar.timeZone
      staleNote = String(localized: "Last quarter: \(quarter.formatted(style))")
    }
    guard m.status == "valid", let value = m.value else {
      return Reason(label: label, text: String(localized: "Not meaningful now (counted as pricey)"), staleNote: staleNote)
    }
    let number = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(1)).locale(locale)
    var parts = [value.formatted(number)]
    if let median = m.median {
      parts.append(String(localized: "10-year median \(median.formatted(number))"))
    }
    if let p = m.percentile {
      parts.append(
        p < 0.5
          ? String(localized: "cheaper than \(percent(1 - p))%")
          : String(localized: "pricier than \(percent(p))%")
      )
    }
    return Reason(label: label, text: parts.joined(separator: " · "), staleNote: staleNote)
  }

  // MARK: Dates

  /// A server `yyyy-MM-dd` as that day in `calendar`, so a month-end never
  /// shows as the day before west of UTC.
  static func day(_ string: String, calendar: Calendar) -> Date? {
    let parts = string.split(separator: "-").compactMap { Int($0) }
    guard parts.count == 3 else { return nil }
    return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
  }
}
