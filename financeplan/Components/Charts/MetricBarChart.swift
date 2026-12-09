import Charts
import SwiftUI

/// A grouped, scrubbable bar chart over a categorical (period) x-axis.
///
/// Supports any number of grouped series. Drag across the
/// chart to reveal a rule line and a value annotation for the selected period.
struct MetricBarChart: View {
    let points: [MetricSeriesPoint]
    let format: MetricValueFormat
    /// Optional explicit colors keyed by series name. Falls back to theme tints.
    var seriesColors: [String: Color] = [:]
    var options: MetricChartOptions?

    @State private var selectedLabel: String?
    @Environment(\.colorScheme) private var colorScheme

    private var seriesNames: [String] { options?.series ?? points.orderedSeries }

    private func color(for series: String) -> Color {
        if let color = seriesColors[series] { return color }
        let palette: [Color] = [
            AppTheme.Colors.tint(for: colorScheme),
            AppTheme.Colors.secondaryTint(for: colorScheme),
            AppTheme.Colors.warning,
            AppTheme.Colors.success,
            .purple,
            .pink,
            AppTheme.Colors.danger
        ]
        guard let index = seriesNames.firstIndex(of: series) else { return palette[0] }
        return palette[index % palette.count]
    }

    /// Other screens keep their catalog key. Q's payload text is read as it came.
    private func accessibilityLabel(_ point: MetricSeriesPoint) -> Text {
        options == nil
            ? Text("\(point.label), \(point.series)")
            : Text(verbatim: "\(point.label), \(point.series)")
    }

    var body: some View {
        Chart {
            ForEach(points) { point in
                BarMark(
                    x: .value("Period", point.label),
                    y: .value("Value", point.value)
                )
                .position(by: .value("Series", point.series))
                .foregroundStyle(by: .value("Series", point.series))
                .accessibilityLabel(accessibilityLabel(point))
                .accessibilityValue(format.string(point.value, locale: options?.locale))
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
}

/// Small floating label shown above the scrub rule line.
struct MetricChartSelectionLabel: View {
    let title: String
    let entries: [MetricChartSelectionEntry]
    var showsSeries = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .typography(.nano, weight: .semibold)
                .foregroundStyle(.secondary)

            ForEach(entries) { entry in
                HStack(spacing: 6) {
                    if !entry.series.isEmpty {
                        Circle()
                            .fill(entry.color)
                            .frame(width: 7, height: 7)
                    }
                    if showsSeries {
                        Text(verbatim: entry.series)
                            .typography(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Text(entry.value)
                        .typography(.caption, weight: .bold)
                        .monospacedDigit()
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
    }
}
