import Algorithms
import SwiftUI

/// A single plottable point shared by the reusable metric charts.
///
/// `label` is the categorical x-axis value (e.g. "Q1 2024"), `series`
/// distinguishes lines/bars within one chart (e.g. "Actual" vs "Estimate"),
/// and `value` is the magnitude. Points are expected to arrive already
/// sorted in display order — charts render categories in first-seen order.
struct MetricSeriesPoint: Identifiable, Equatable {
    /// Random by default. A caller that rebuilds its points while the chart is on
    /// screen passes a stable one, or every mark counts as new and is drawn again.
    let id: String
    let label: String
    let series: String
    /// The unbroken run of values this point belongs to, unique in its chart.
    /// Read only by charts with `MetricChartOptions`, which break between runs.
    let segment: Int
    let value: Double

    init(id: String = UUID().uuidString, label: String, series: String = "", segment: Int = 0, value: Double) {
        self.id = id
        self.label = label
        self.series = series
        self.segment = segment
        self.value = value
    }
}

/// One row in a scrub-selection annotation: a series swatch + formatted value.
struct MetricChartSelectionEntry: Identifiable {
    let id = UUID()
    let series: String
    let color: Color
    let value: String
}

/// How a metric value is rendered in axis-free annotations and labels.
enum MetricValueFormat: Equatable {
    case currencyCompact   // 1.2M
    case decimal(Int)      // 3.14
    case percentFraction   // 0.23 -> 23%
    case multiple(Int)     // 12.3x
    case compact           // 1.24M, a count or an amount of unknown currency
    case compactMoney(String) // €1.24M
    case money(String)     // €1.24

    /// In the device's language. A chart that follows the app's passes `locale`,
    /// and then also gets the spaces and the minus sign of `MoneyFormatter`.
    func string(_ value: Double, locale: Locale? = nil) -> String {
        let text = text(value, locale: locale ?? .autoupdatingCurrent)
        return locale == nil ? text : MoneyFormatter.normalise(text)
    }

    private func text(_ value: Double, locale: Locale) -> String {
        switch self {
        case .currencyCompact:
            return value.formatted(.number.notation(.compactName).locale(locale))
        case let .decimal(digits):
            return value.formatted(.number.precision(.fractionLength(digits)).locale(locale))
        case .percentFraction:
            return value.formatted(.percent.precision(.fractionLength(1)).locale(locale))
        case let .multiple(digits):
            return value.formatted(.number.precision(.fractionLength(digits)).locale(locale)) + "x"
        case .compact:
            return value.formatted(.number.notation(.compactName).precision(.fractionLength(0 ... 2)).locale(locale))
        case let .compactMoney(code):
            return MoneyFormatter.compact(value, currencyCode: code, locale: locale)
        case let .money(code):
            return MoneyFormatter.string(value, currencyCode: code, locale: locale)
        }
    }
}

extension Array where Element == MetricSeriesPoint {
    /// Unique series names in first-seen order.
    var orderedSeries: [String] {
        [String](map(\.series).uniqued())
    }

    /// Unique x-axis labels in first-seen order.
    var orderedLabels: [String] {
        [String](map(\.label).uniqued())
    }
}
