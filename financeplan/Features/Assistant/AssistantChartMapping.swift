import StockPlanShared
import SwiftUI

/// One panel of a Q chart as the shared metric charts draw it. The values are
/// the server's; nothing here computes one.
extension AIAssistantChartPanel {
  /// Each company's reported values. A missing one gives no point and starts a
  /// new run, so a line breaks there. The ids depend only on the place in the
  /// panel: the conversation reloads after a turn, and the same chart must not
  /// look like a new one.
  func metricPoints() -> [MetricSeriesPoint] {
    let labels = axisPeriods
    var points: [MetricSeriesPoint] = []
    var run = 0
    for (index, series) in series.enumerated() {
      run += 1
      for (position, (label, value)) in zip(labels, series.values).enumerated() {
        guard let value else {
          run += 1
          continue
        }
        points.append(MetricSeriesPoint(
          id: "\(index).\(position)", label: label, series: series.symbol, segment: run, value: value
        ))
      }
    }
    return points
  }

  /// `periods` as the categories of the axis. The server can repeat a label
  /// ("Q? 2024"); a repeat gets an invisible suffix and so keeps its own place.
  var axisPeriods: [String] {
    var seen: [String: Int] = [:]
    return periods.map { period in
      let repeats = seen[period, default: 0]
      seen[period] = repeats + 1
      return period + String(repeating: "\u{200B}", count: repeats)
    }
  }

  func chartOptions(locale: Locale) -> MetricChartOptions {
    MetricChartOptions(
      xDomain: axisPeriods,
      series: series.map(\.symbol),
      locale: locale,
      fillsArea: kind == .area,
      includesZero: kind != .line,
      // A tap selects a period. A drag selection fought the page swipe and
      // never showed its callout in the simulator, so the card uses taps.
      selectsOnTap: true
    )
  }

  /// The same formats as the web card. Money without a currency is a plain
  /// number, never dollars.
  var valueFormat: MetricValueFormat {
    let currency = MoneyFormatter.resolvedCode(currency)
    switch format {
    case .currency: return currency.map(MetricValueFormat.compactMoney) ?? .compact
    case .percent: return .percentFraction
    case .ratio: return .multiple(2)
    case .perShare: return currency.map(MetricValueFormat.money) ?? .decimal(2)
    case .shares: return .compact
    case .other: return .decimal(2)
    }
  }

  func text(_ value: Double?, locale: Locale) -> String {
    value.map { valueFormat.string($0, locale: locale) } ?? "\u{2014}"
  }

  /// The panel in words: its title, then each company's latest value and its
  /// period. Only payload text and numbers, so there is nothing to translate.
  func spokenSummary(locale: Locale) -> String {
    var sentences = ["\(title)."]
    for series in series {
      var latest = text(series.latest, locale: locale)
      if series.latest != nil, let last = zip(periods, series.values).reversed().first(where: { $0.1 != nil }) {
        latest += ", \(last.0)"
      }
      sentences.append("\(series.symbol): \(latest).")
    }
    return sentences.joined(separator: " ")
  }
}

/// The colours of the companies in one Q chart, the same as on the web: ink for
/// the first, then ocean, rust and violet. Lines cross, so every pair has to be
/// told apart, also by colour-blind readers, and no line is gold.
enum AssistantChartPalette {
  static let series: [Color] = [
    AppTheme.Colors.foreground,
    Color(red: 0x16 / 255, green: 0x89 / 255, blue: 0xB0 / 255),
    Color(red: 0x9D / 255, green: 0x56 / 255, blue: 0x2B / 255),
    Color(red: 0x7D / 255, green: 0x4D / 255, blue: 0xBE / 255),
  ]

  /// Keyed by symbol over the whole chart, so a company keeps its colour in every panel.
  static func colors(for chart: AIAssistantChart) -> [String: Color] {
    var colors: [String: Color] = [:]
    for symbol in chart.panels.flatMap(\.series).map(\.symbol) where colors[symbol] == nil {
      colors[symbol] = series[colors.count % series.count]
    }
    return colors
  }
}
