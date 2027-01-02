import Foundation
import StockPlanShared

/// What each close is compared with: an average, the 52-week high or an earlier close.
nonisolated enum DipReference: String, CaseIterable, Sendable {
  case sma200, sma100, sma50, sma10, high52w, d1, w1, m1, m3, m6, y1

  /// An earlier close, worded as a change: "Fell", "down".
  var isChange: Bool {
    switch self {
    case .sma200, .sma100, .sma50, .sma10, .high52w: false
    case .d1, .w1, .m1, .m3, .m6, .y1: true
    }
  }

  fileprivate func distance(in distances: DipDistancesDTO) -> Double? {
    switch self {
    case .sma200: distances.sma200
    case .sma100: distances.sma100
    case .sma50: distances.sma50
    case .sma10: distances.sma10
    case .high52w: distances.high52w
    case .d1: distances.d1
    case .w1: distances.w1
    case .m1: distances.m1
    case .m3: distances.m3
    case .m6: distances.m6
    case .y1: distances.y1
    }
  }
}

/// The Dip Finder list: stocks ordered by how far each close sits from one
/// reference, with those without a ranking listed apart. Pure, so the sorting
/// and wording rules are unit-tested. The web says the same things
/// (`dips/model.ts`).
nonisolated struct DipListModel: Equatable, Sendable {
  /// A ranked stock.
  struct Row: Equatable, Sendable, Identifiable {
    var id: String { symbol }
    let symbol: String
    /// Nil when there is no stock page to open.
    let stockID: String?
    let name: String?
    let price: String
    /// Signed: "−15.6%".
    let distance: String
    /// The distance in words, for VoiceOver: "15.6% below", "down 12.3%".
    let spoken: String
    /// The distance's size against the largest in the list, 0 to 1.
    let barShare: Double
    let isBelow: Bool
    /// Closes scaled to 0...1 for `SparklineShape`; empty under two closes.
    let trend: [CGFloat]
    /// The line's part of its box, 0 to 1: a history under six months takes its
    /// own share and still ends at the right.
    let trendShare: CGFloat
    let zone: CadenceZoneKind?
    /// The row's own day; nil when it is the list's.
    let ownDate: String?
  }

  /// A stock listed apart from the ranking.
  struct Aside: Equatable, Sendable, Identifiable {
    var id: String { symbol }
    let symbol: String
    let stockID: String?
    let price: String
    let note: String
  }

  private struct Ranked {
    let item: DipItemDTO
    let close: Double
    let distance: Double
  }

  /// The newest day among the stocks; nil when none is ready.
  let asOf: String?
  /// Empty while every stock waits for prices.
  let summary: String
  let belowTitle: String
  let aboveTitle: String
  let below: [Row]
  let above: [Row]
  /// No figure for the chosen comparison: a short history or missing days.
  let tooFew: [Aside]
  /// No recent close.
  let old: [Aside]
  let waiting: [String]
  /// The answer holds no stocks.
  let isEmpty: Bool

  init(list: DipListDTO, reference: DipReference, locale: Locale) {
    let listDay = Self.day(list.asOf, locale: locale)
    var ranked: [Ranked] = []
    var tooFew: [Aside] = []
    var old: [Aside] = []
    var waiting: [String] = []

    for item in list.items {
      guard item.status == .ready || item.status == .stale, let close = item.close else {
        waiting.append(item.symbol)
        continue
      }
      let aside = { (note: String) in
        Aside(
          symbol: item.symbol, stockID: item.stockId,
          price: CadenceStockTab.price(close, currencyCode: item.currency, locale: locale), note: note
        )
      }
      if item.status == .stale {
        let note = Self.day(item.asOf, locale: locale).map { Self.text("Close of \($0)", locale) }
        old.append(aside(note ?? ""))
      } else if let distance = reference.distance(in: item.distances) {
        ranked.append(Ranked(item: item, close: close, distance: distance))
      } else {
        let note: LocalizedStringResource =
          item.sessions == 1 ? "1 trading day" : "\(item.sessions) trading days"
        tooFew.append(aside(Self.text(note, locale)))
      }
    }

    ranked.sort { ($0.distance, $0.item.symbol) < ($1.distance, $1.item.symbol) }
    let largest = ranked.map { abs($0.distance) }.max() ?? 0
    let rows = ranked.map { entry in
      let item = entry.item
      // In percent points as printed: a figure that prints as zero has no direction.
      let points = MoneyFormatter.roundedPoints(entry.distance * 100, fractionDigits: 1)
      let ownDay = Self.day(item.asOf, locale: locale)
      return Row(
        symbol: item.symbol,
        stockID: item.stockId,
        name: item.name,
        price: CadenceStockTab.price(entry.close, currencyCode: item.currency, locale: locale),
        distance: MoneyFormatter.percentPointsSigned(points, locale: locale),
        spoken: Self.spoken(points: points, reference: reference, locale: locale),
        barShare: largest > 0 ? abs(entry.distance) / largest : 0,
        isBelow: points < 0,
        trend: Self.scaled(item.trend),
        trendShare: min(1, CGFloat(max(0, item.trend.count - 1)) / CGFloat(Self.sixMonths - 1)),
        zone: item.cadenceZone.flatMap { $0 == .unknown || $0 == .insufficient ? nil : $0 },
        ownDate: ownDay == listDay ? nil : ownDay
      )
    }
    let below = rows.filter(\.isBelow)

    asOf = listDay
    let sentence = Self.summary(reference, below: below.count, of: rows.count)
    summary =
      if !rows.isEmpty {
        Self.text(below.count == 1 ? sentence.one : sentence.many, locale)
      } else if !tooFew.isEmpty || !old.isEmpty {
        Self.text("None of these can be compared yet", locale)
      } else {
        ""
      }
    belowTitle = Self.text(reference.isChange ? "Fell" : "Below", locale)
    aboveTitle = Self.text(reference.isChange ? "Unchanged or up" : "At or above", locale)
    self.below = below
    above = rows.filter { !$0.isBelow }
    self.tooFew = tooFew.sorted { $0.symbol < $1.symbol }
    self.old = old.sorted { $0.symbol < $1.symbol }
    self.waiting = waiting.sorted()
    isEmpty = list.items.isEmpty
  }

  // MARK: Words

  /// In the app's own language, which can differ from the phone's until a restart.
  static func text(_ resource: LocalizedStringResource, _ locale: Locale) -> String {
    var resource = resource
    resource.locale = locale
    return String(localized: resource)
  }

  /// Whole sentences per reference, for one stock and for any other count:
  /// Portuguese words around the reference differ.
  private static func summary(
    _ reference: DipReference, below: Int, of total: Int
  ) -> (one: LocalizedStringResource, many: LocalizedStringResource) {
    switch reference {
    case .sma200:
      ("1 of \(total) is below its 200-day average", "\(below) of \(total) are below their 200-day average")
    case .sma100:
      ("1 of \(total) is below its 100-day average", "\(below) of \(total) are below their 100-day average")
    case .sma50:
      ("1 of \(total) is below its 50-day average", "\(below) of \(total) are below their 50-day average")
    case .sma10:
      ("1 of \(total) is below its 10-day average", "\(below) of \(total) are below their 10-day average")
    case .high52w:
      ("1 of \(total) is below its 52-week high", "\(below) of \(total) are below their 52-week high")
    case .d1:
      ("1 of \(total) fell over 1 day", "\(below) of \(total) fell over 1 day")
    case .w1:
      ("1 of \(total) fell over 1 week", "\(below) of \(total) fell over 1 week")
    case .m1:
      ("1 of \(total) fell over 1 month", "\(below) of \(total) fell over 1 month")
    case .m3:
      ("1 of \(total) fell over 3 months", "\(below) of \(total) fell over 3 months")
    case .m6:
      ("1 of \(total) fell over 6 months", "\(below) of \(total) fell over 6 months")
    case .y1:
      ("1 of \(total) fell over 1 year", "\(below) of \(total) fell over 1 year")
    }
  }

  /// Averages and the high are places, earlier closes are changes.
  private static func spoken(points: Double, reference: DipReference, locale: Locale) -> String {
    guard points != 0 else {
      return text(
        reference.isChange ? LocalizedStringResource("dips.spoken.unchanged", defaultValue: "unchanged") : "level",
        locale
      )
    }
    let size = MoneyFormatter.normalise(
      (abs(points) / 100).formatted(.percent.precision(.fractionLength(1)).locale(locale))
    )
    // "down %@" and "up %@" already mean something else in the catalog, so the
    // words for a change have keys of their own.
    let words: LocalizedStringResource =
      switch (reference.isChange, points < 0) {
      case (true, true): LocalizedStringResource("dips.spoken.down", defaultValue: "down \(size)")
      case (true, false): LocalizedStringResource("dips.spoken.up", defaultValue: "up \(size)")
      case (false, true): "\(size) below"
      case (false, false): "\(size) above"
      }
    return text(words, locale)
  }

  // MARK: Days and trend

  /// The server's `yyyy-MM-dd` is a calendar day: read and written in one fixed
  /// time zone, so it is the same day everywhere.
  private static func day(_ raw: String?, locale: Locale) -> String? {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .gmt
    return raw
      .flatMap { CadenceStockTabModel.day($0, calendar: calendar) }
      .map { AsOf.label($0, locale: locale, calendar: calendar) }
  }

  /// The server sends every third close of six months: 42 when the history is that long.
  private static let sixMonths = 42

  private static func scaled(_ values: [Double]) -> [CGFloat] {
    guard values.count >= 2, let low = values.min(), let high = values.max() else { return [] }
    return values.map { high > low ? CGFloat(($0 - low) / (high - low)) : 0.5 }
  }
}
