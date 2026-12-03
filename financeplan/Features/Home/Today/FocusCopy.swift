import Foundation

/// Looks a string up in the catalog for an explicit locale, so copy can be
/// rendered (and tested) in a language other than the one the process runs in.
/// The key is the English text, which is also the fallback.
nonisolated enum TodayCopy {
  static func string(_ key: String, locale: Locale, _ args: CVarArg...) -> String {
    let template = bundle(for: locale).localizedString(forKey: key, value: key, table: nil)
    return args.isEmpty ? template : String(format: template, locale: locale, arguments: args)
  }

  /// "2026-11" as the month's name in `locale`: "November", "novembro".
  static func monthName(_ month: String, locale: Locale) -> String {
    let parts = month.split(separator: "-").compactMap { Int($0) }
    guard parts.count >= 2 else { return month }
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC") ?? .gmt
    guard let date = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: 1)) else {
      return month
    }
    let formatter = DateFormatter()
    formatter.locale = locale
    formatter.calendar = calendar
    formatter.timeZone = calendar.timeZone
    formatter.setLocalizedDateFormatFromTemplate("LLLL")
    return formatter.string(from: date)
  }

  private static func bundle(for locale: Locale) -> Bundle {
    let language = locale.identifier.lowercased().hasPrefix("pt") ? "pt-PT" : "en"
    guard let path = Bundle.main.path(forResource: language, ofType: "lproj"),
      let bundle = Bundle(path: path)
    else { return .main }
    return bundle
  }
}

/// The words of a Today focus item. Mirrors the web copy table (`focus-copy.ts`),
/// string for string; the rules and keys live in `TodayFocus`.
nonisolated enum FocusCopy {
  /// `currency` is the budget's. A missing one prints " —" through `MoneyFormatter`.
  static func text(_ item: FocusItem, locale: Locale, currency: String?) -> String {
    let p = item.params
    switch item.kind {
    case .budget:
      let month = TodayCopy.monthName(p.month ?? "", locale: locale)
      if p.state == "over" {
        let over = MoneyFormatter.string((p.spent ?? 0) - (p.planned ?? 0), currencyCode: currency, locale: locale)
        return TodayCopy.string("%@ budget: %@ over", locale: locale, month, over)
      }
      let left = MoneyFormatter.string(p.remaining ?? 0, currencyCode: currency, locale: locale)
      let days = p.daysLeft ?? 0
      return days == 1
        ? TodayCopy.string("%@ budget: %@ left · 1 day", locale: locale, month, left)
        : TodayCopy.string("%@ budget: %@ left · %lld days", locale: locale, month, left, days)
    case .goals:
      let count = p.count ?? 0
      return count == 1
        ? TodayCopy.string("%@ is behind plan", locale: locale, p.title ?? "")
        : TodayCopy.string("%lld goals behind plan", locale: locale, count)
    case .rebalance:
      let drift = MoneyFormatter.normalise(
        (Double(abs(p.driftBasisPoints ?? 0)) / 10_000)
          .formatted(.percent.precision(.fractionLength(1)).locale(locale)))
      return TodayCopy.string("Rebalance %@: %@ off target", locale: locale, p.scopeName ?? "", drift)
    case .earnings:
      let symbols = p.symbols ?? []
      let joined = symbols.joined(separator: ", ")
      return symbols.count == 1
        ? TodayCopy.string("Earnings this week: %@", locale: locale, joined)
        : TodayCopy.string("Review %lld upcoming earnings: %@", locale: locale, symbols.count, joined)
    case .setup:
      switch p.step {
      case "add_holding": return TodayCopy.string("Add a holding", locale: locale)
      case "set_goal": return TodayCopy.string("Set a goal", locale: locale)
      default: return TodayCopy.string("Set your budget", locale: locale)
      }
    }
  }
}
