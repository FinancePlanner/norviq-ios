import StockPlanShared
import SwiftUI

/// The line under a module's data: source, as-of date, cadence. When the server
/// calls the data stale, "Out of date" follows the date, both in the warning
/// colour: colour alone would say nothing to VoiceOver or to many eyes.
///
/// It draws no card, background or outer padding: the module that holds it does.
struct SourceFooter: View {
  nonisolated enum Role {
    case plain, link, warning
  }

  nonisolated struct Part: Equatable {
    let text: String
    let role: Role
  }

  nonisolated struct Model: Equatable {
    /// Source, date, "Out of date", cadence, in this order. The line draws
    /// these and nothing else. A date that is not a date and a cadence this
    /// version does not know are left out.
    let parts: [Part]
    /// Only an `https` source is a link.
    let url: URL?

    var text: String { parts.map(\.text).joined(separator: Self.separator) }

    /// Commas, so VoiceOver pauses instead of reading the dots.
    var accessibilityLabel: String { parts.map(\.text).joined(separator: ", ") }

    static let separator = " \u{00B7} "

    static func make(_ meta: DataMeta, locale: Locale) -> Model {
      let url = link(meta.sourceUrl)
      let staleNote = meta.stale ? String(localized: LocalizedStringResource("Out of date", locale: locale)) : nil
      let parts = [
        Part(text: meta.source, role: url == nil ? .plain : .link),
        dateText(meta, locale: locale).map { Part(text: $0, role: meta.stale ? .warning : .plain) },
        staleNote.map { Part(text: $0, role: .warning) },
        cadenceText(meta.cadence, locale: locale).map { Part(text: $0, role: .plain) }
      ]
      return Model(parts: parts.compactMap { $0 }, url: url)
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
    // The link's own room is the space above the notice.
    VStack(alignment: .leading, spacing: model.url == nil ? AppTheme.Spacing.xs : 0) {
      if let url = model.url {
        Link(destination: url) {
          // Real room in the layout: a tap area that reached out of it would lie
          // over the notice or over the body above.
          line(model)
            .padding(.vertical, AppTheme.Spacing.md)
            .frame(minHeight: Self.linkHeight)
            .contentShape(Rectangle())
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

  private static let linkHeight: CGFloat = 44

  /// The text of `model`, each part in the style of its role: a link is
  /// underlined, a warning has the warning colour.
  nonisolated static func line(_ model: Model) -> AttributedString {
    var line = AttributedString()
    for (index, part) in model.parts.enumerated() {
      if index > 0 {
        line += AttributedString(Model.separator)
      }
      var run = AttributedString(part.text)
      switch part.role {
      case .plain: break
      case .link: run.swiftUI.underlineStyle = .single
      case .warning: run.swiftUI.foregroundColor = AppTheme.Colors.warning
      }
      line += run
    }
    return line
  }

  private func line(_ model: Model) -> some View {
    Text(Self.line(model))
      .multilineTextAlignment(.leading)
      .fixedSize(horizontal: false, vertical: true)
  }
}
