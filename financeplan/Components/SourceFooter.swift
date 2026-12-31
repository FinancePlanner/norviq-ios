import StockPlanShared
import SwiftUI

/// The line under a module's data: source, as-of date, cadence. When the server
/// calls the data stale, "Out of date" follows the date, both in the warning
/// colour: colour alone would say nothing to VoiceOver or to many eyes.
///
/// It draws no card, background or outer padding: the module that holds it does.
struct SourceFooter: View {
  nonisolated struct Model: Equatable {
    let source: String
    /// Nil when `asOf` is not a date.
    let date: String?
    /// "Out of date" for stale data, nil for fresh.
    let staleNote: String?
    /// Nil for a cadence this version does not know.
    let cadence: String?
    let isStale: Bool
    /// Only an `https` source is a link.
    let url: URL?

    var text: String { parts.joined(separator: Self.separator) }

    /// Commas, so VoiceOver pauses instead of reading the dots.
    var accessibilityLabel: String { parts.joined(separator: ", ") }

    static let separator = " \u{00B7} "

    private var parts: [String] { [source, date, staleNote, cadence].compactMap { $0 } }

    static func make(_ meta: DataMeta, locale: Locale) -> Model {
      Model(
        source: meta.source,
        date: dateText(meta, locale: locale),
        staleNote: meta.stale ? String(localized: LocalizedStringResource("Out of date", locale: locale)) : nil,
        cadence: cadenceText(meta.cadence, locale: locale),
        isStale: meta.stale,
        url: link(meta.sourceUrl)
      )
    }

    /// `asOf` is a civil date: read and printed in UTC, so no device time zone
    /// can move it to the day before or after.
    private static func dateText(_ meta: DataMeta, locale: Locale) -> String? {
      var calendar = Calendar(identifier: .gregorian)
      calendar.timeZone = .gmt
      let parser = DateFormatter()
      parser.calendar = calendar
      parser.timeZone = calendar.timeZone
      parser.locale = Locale(identifier: "en_US_POSIX")
      parser.dateFormat = "yyyy-MM-dd"
      // The formatter rolls "2026-02-31" over into March, so the date it read
      // must print back as the same string.
      guard let date = parser.date(from: meta.asOf), parser.string(from: date) == meta.asOf else { return nil }

      let day = AsOf.label(date, locale: locale, calendar: calendar)
      return meta.cadence == .quarterly
        ? String(localized: LocalizedStringResource("Quarter to \(day)", locale: locale))
        : String(localized: LocalizedStringResource("As of \(day)", locale: locale))
    }

    private static func cadenceText(_ cadence: DataCadence, locale: Locale) -> String? {
      let label: LocalizedStringResource? = switch cadence {
      case .intraday: LocalizedStringResource("Intraday", locale: locale)
      case .daily: LocalizedStringResource("Daily", locale: locale)
      case .twiceMonthly: LocalizedStringResource("Twice a month", locale: locale)
      case .monthly: LocalizedStringResource("Monthly", locale: locale)
      case .quarterly: LocalizedStringResource("Quarterly", locale: locale)
      case .fixed: LocalizedStringResource("Fixed", locale: locale)
      case .unknown: nil
      }
      return label.map { String(localized: $0) }
    }

    private static func link(_ raw: String?) -> URL? {
      guard let raw, let url = URL(string: raw), url.scheme?.lowercased() == "https",
        url.host()?.isEmpty == false
      else { return nil }
      return url
    }
  }

  private let meta: DataMeta

  init(_ meta: DataMeta) {
    self.meta = meta
  }

  var body: some View {
    let model = Model.make(meta, locale: MoneyFormatter.defaultLocale)
    VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) {
      if let url = model.url {
        Link(destination: url) {
          // A taller tap area that takes no extra room in the layout.
          line(model)
            .padding(.vertical, AppTheme.Spacing.md)
            .contentShape(Rectangle())
            .padding(.vertical, -AppTheme.Spacing.md)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(model.accessibilityLabel)
      } else {
        line(model)
          .accessibilityLabel(model.accessibilityLabel)
      }
      if let notice = meta.notice, !notice.isEmpty {
        Text(verbatim: notice)
      }
    }
    .typography(.caption)
    .foregroundStyle(AppTheme.Colors.secondaryText)
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  /// One wrapping `Text`: the source underlined when it is a link, the date and
  /// the stale note in the warning colour.
  private func line(_ model: Model) -> some View {
    var source = AttributedString(model.source)
    if model.url != nil {
      source.underlineStyle = .single
    }
    var line = source
    if let date = model.date {
      var run = AttributedString(date)
      if model.isStale {
        run.foregroundColor = AppTheme.Colors.warning
      }
      line += AttributedString(Model.separator) + run
    }
    if let staleNote = model.staleNote {
      var run = AttributedString(staleNote)
      run.foregroundColor = AppTheme.Colors.warning
      line += AttributedString(Model.separator) + run
    }
    if let cadence = model.cadence {
      line += AttributedString(Model.separator + cadence)
    }
    return Text(line)
      .multilineTextAlignment(.leading)
      .fixedSize(horizontal: false, vertical: true)
  }
}
