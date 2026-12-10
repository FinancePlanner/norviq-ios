import Charts
import SwiftUI

/// A single- or multi-series, scrubbable line chart over a categorical
/// (period) x-axis. A gradient area fill is drawn when there is exactly one
/// series. Drag across the chart to reveal a value annotation per series.
/// `options` turns it into a chart that draws only reported values.
struct MetricTrendChart: View {
    let points: [MetricSeriesPoint]
    let format: MetricValueFormat
    /// Optional explicit colors keyed by series name. Falls back to theme tints.
    var seriesColors: [String: Color] = [:]
    var options: MetricChartOptions?

    @State private var selectedLabel: String?
    @Environment(\.colorScheme) private var colorScheme

    private var seriesNames: [String] { options?.series ?? points.orderedSeries }
    private var isSingleSeries: Bool { seriesNames.count <= 1 }

    private func color(for series: String) -> Color {
        if let color = seriesColors[series] { return color }
        let tints: [Color] = [
            AppTheme.Colors.tint(for: colorScheme),
            AppTheme.Colors.secondaryTint(for: colorScheme),
            AppTheme.Colors.warning,
            AppTheme.Colors.success,
            .purple,
            .pink,
            AppTheme.Colors.danger
        ]
        guard let index = seriesNames.firstIndex(of: series) else { return tints[0] }
        return tints[index % tints.count]
    }

    var body: some View {
        Chart {
            if let options {
                reportedMarks(fillsArea: options.fillsArea)
            } else {
                smoothMarks
            }

            if let selectedLabel {
                MetricChartSelectionRule(
                    label: selectedLabel,
                    entries: points.selectionEntries(
                        at: selectedLabel, series: seriesNames, format: format, options: options, color: color
                    ),
                    options: options
                )
            }
        }
        .chartForegroundStyleScale(
            domain: seriesNames,
            range: seriesNames.map { color(for: $0) }
        )
        .modifier(MetricChartLayout(
            options: options, format: format, seriesCount: seriesNames.count, selection: $selectedLabel
        ))
    }

    /// One smooth line per series through every point it has.
    @ChartContentBuilder private var smoothMarks: some ChartContent {
        ForEach(points) { point in
            LineMark(
                x: .value("Period", point.label),
                y: .value("Value", point.value)
            )
            .foregroundStyle(by: .value("Series", point.series))
            .interpolationMethod(.catmullRom)
            .lineStyle(.init(lineWidth: 2.5))
            .accessibilityLabel("\(point.label), \(point.series)")
            .accessibilityValue(format.string(point.value))

            if isSingleSeries {
                AreaMark(
                    x: .value("Period", point.label),
                    y: .value("Value", point.value)
                )
                .foregroundStyle(
                    LinearGradient(
                        colors: [color(for: point.series).opacity(0.22), .clear],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .interpolationMethod(.catmullRom)
            }
        }
    }

    /// Straight lines that stop where a value is missing. A value with a gap on
    /// both sides has no line to it, so it gets a dot.
    @ChartContentBuilder private func reportedMarks(fillsArea: Bool) -> some ChartContent {
        let lonePoints = points.lonePointIDs
        ForEach(points) { point in
            if fillsArea {
                AreaMark(
                    x: .value("Period", point.label),
                    y: .value("Value", point.value),
                    series: .value("Run", point.segment),
                    stacking: .unstacked
                )
                .foregroundStyle(color(for: point.series).opacity(0.14))
                .interpolationMethod(.linear)
                .accessibilityHidden(true)
            }

            LineMark(
                x: .value("Period", point.label),
                y: .value("Value", point.value),
                series: .value("Run", point.segment)
            )
            .foregroundStyle(by: .value("Series", point.series))
            .interpolationMethod(.linear)
            .lineStyle(.init(lineWidth: 2, lineCap: .round, lineJoin: .round))
            .accessibilityLabel(Text(verbatim: "\(point.label), \(point.series)"))
            .accessibilityValue(Text(verbatim: format.string(point.value, locale: options?.locale)))

            if lonePoints.contains(point.id) {
                PointMark(
                    x: .value("Period", point.label),
                    y: .value("Value", point.value)
                )
                .foregroundStyle(by: .value("Series", point.series))
                .symbolSize(40)
                .accessibilityHidden(true)
            }
        }
    }
}
