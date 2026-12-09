import Charts
import SwiftUI

/// Turns a metric chart into one that shows exactly what was reported: no line
/// over a missing value, every period on the axis, and one format for every
/// number. Without it (`nil`) the charts draw as the stock and macro screens do.
struct MetricChartOptions: Equatable {
    /// Every period in order, also those with no value.
    let xDomain: [String]
    /// Every series in order, also those with no value.
    let series: [String]
    /// The y-axis and the selection print in this language.
    let locale: Locale
    /// Fills under the lines of a trend chart.
    var fillsArea = false
    /// Off lets a line show its movement. Filled marks are read from zero.
    var includesZero = true
    var height: CGFloat = 180
    /// A tap selects a period instead of a drag, which a pager or a scroll view needs.
    var selectsOnTap = false
}

/// The axes, selection, legend and size of both metric charts.
struct MetricChartLayout: ViewModifier {
    let options: MetricChartOptions?
    let format: MetricValueFormat
    let seriesCount: Int
    @Binding var selection: String?

    func body(content: Content) -> some View {
        if let options {
            reported(content, options)
        } else {
            content
                .chartLegend(seriesCount > 1 ? .visible : .hidden)
                .chartXSelection(value: $selection)
                .chartYAxis { AxisMarks(position: .leading) }
                .frame(height: 240)
        }
    }

    private static func labelAnchor(at index: Int, of count: Int) -> UnitPoint {
        if count > 1, index == count - 1 { return .topTrailing }
        if count > 1, index == 0 { return .topLeading }
        return .top
    }

    private func reported(_ content: Content, _ options: MetricChartOptions) -> some View {
        content
            .chartLegend(.hidden)
            .chartXScale(domain: options.xDomain)
            .chartYScale(domain: .automatic(includesZero: options.includesZero))
            .chartXAxis {
                AxisMarks(values: options.xDomain) { value in
                    // All periods are on the axis. Labels that do not fit are left
                    // out, starting from the latest so that one always stays. The
                    // ends lean inwards, or the card would clip them.
                    AxisValueLabel(
                        anchor: Self.labelAnchor(at: value.index, of: value.count),
                        collisionResolution: .greedy(priority: Double(value.index), minimumSpacing: 8)
                    )
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
                    AxisGridLine()
                    AxisValueLabel {
                        if let number = value.as(Double.self) {
                            Text(verbatim: format.string(number, locale: options.locale))
                        }
                    }
                }
            }
            .modifier(MetricChartSelection(isTap: options.selectsOnTap, selection: $selection))
            .frame(height: options.height)
    }
}

private struct MetricChartSelection: ViewModifier {
    let isTap: Bool
    @Binding var selection: String?

    func body(content: Content) -> some View {
        if isTap {
            // A plain tap on a clear overlay: unlike `chartGesture`, it claims no
            // drag, so a swipe that starts on the plot still turns the page. The
            // tap's x is converted to the plot's own space before the lookup.
            content.chartOverlay { chart in
                GeometryReader { geometry in
                    Rectangle()
                        .fill(.clear)
                        .contentShape(Rectangle())
                        .onTapGesture { location in
                            guard let plot = chart.plotFrame else { return }
                            let x = location.x - geometry[plot].minX
                            let label = chart.value(atX: x, as: String.self)
                            selection = label == selection ? nil : label
                        }
                        .accessibilityHidden(true)
                }
            }
        } else {
            content.chartXSelection(value: $selection)
        }
    }
}

/// The rule and the values of the selected period.
struct MetricChartSelectionRule: ChartContent {
    let label: String
    let entries: [MetricChartSelectionEntry]
    let options: MetricChartOptions?

    var body: some ChartContent {
        RuleMark(x: .value("Period", label))
            .foregroundStyle(Color.secondary.opacity(0.25))
            .annotation(
                position: .top,
                overflowResolution: .init(x: .fit(to: .chart), y: options == nil ? .disabled : .fit(to: .chart))
            ) {
                MetricChartSelectionLabel(title: label, entries: entries, showsSeries: options != nil)
            }
    }
}

extension Array where Element == MetricSeriesPoint {
    /// The values at one period. With `options`, a series that reported none is
    /// listed with a dash.
    func selectionEntries(
        at label: String,
        series: [String],
        format: MetricValueFormat,
        options: MetricChartOptions?,
        color: (String) -> Color
    ) -> [MetricChartSelectionEntry] {
        let selected = filter { $0.label == label }
        guard let options else {
            return selected.map {
                MetricChartSelectionEntry(series: $0.series, color: color($0.series), value: format.string($0.value))
            }
        }
        return series.map { name in
            let value = selected.first { $0.series == name }?.value
            return MetricChartSelectionEntry(
                series: name,
                color: color(name),
                value: value.map { format.string($0, locale: options.locale) } ?? "\u{2014}"
            )
        }
    }

    /// The points that are alone in their run, so no line reaches them.
    var lonePointIDs: Set<String> {
        let runs = Dictionary(grouping: self, by: \.segment)
        return Set(runs.values.filter { $0.count == 1 }.map { $0[0].id })
    }
}
