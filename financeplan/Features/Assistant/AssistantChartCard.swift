import StockPlanShared
import SwiftUI

/// The chart that goes with a Q reply, under its text. Every string from the
/// payload is shown as it came: no Markdown and no lookup in the catalog.
struct AssistantChartCard: View {
  let chart: AIAssistantChart

  var body: some View {
    // The conversation reloads after each turn and hands over an equal chart.
    // Equal means: do not draw it again, and stay on the page the reader is on.
    AssistantChartContent(chart: chart)
      .equatable()
      .id(chart.id)
  }
}

private struct AssistantChartContent: View, Equatable {
  let chart: AIAssistantChart
  @State private var page = 0
  @Environment(\.locale) private var locale

  nonisolated static func == (lhs: Self, rhs: Self) -> Bool { lhs.chart == rhs.chart }

  var body: some View {
    ChartCard(title: chart.title, subtitle: subtitle) {
      VStack(alignment: .leading, spacing: AppTheme.Spacing.md) {
        if chart.panels.count > 1 {
          pager
          AssistantChartPageDots(title: chart.title, count: chart.panels.count, page: $page)
        } else if let panel = chart.panels.first {
          panelView(panel)
        }
        footer
      }
    }
  }

  private var subtitle: String? {
    let parts = [chart.subtitle, chart.periodLabel].compactMap(\.self).filter { !$0.isEmpty }
    return parts.isEmpty ? nil : parts.joined(separator: " · ")
  }

  private var colors: [String: Color] { AssistantChartPalette.colors(for: chart) }

  private func panelView(_ panel: AIAssistantChartPanel) -> some View {
    AssistantChartPanelView(panel: panel, colors: colors, locale: moneyLocale).equatable()
  }

  private var moneyLocale: Locale { MoneyFormatter.locale(for: AppLanguage.from(locale.identifier)) }

  /// A paged `TabView` takes whatever height it gets, so the hidden copies of
  /// the headings give it the height of the tallest one. The card then keeps
  /// its size on every page and at every text size.
  private var pager: some View {
    VStack(spacing: AppTheme.Spacing.sm) {
      ZStack {
        ForEach(chart.panels.indices, id: \.self) { index in
          AssistantChartHeading(panel: chart.panels[index], colors: colors, locale: moneyLocale)
        }
      }
      Color.clear.frame(height: AssistantChartPanelView.plotHeight)
    }
    .hidden()
    .overlay {
      TabView(selection: $page) {
        ForEach(chart.panels.indices, id: \.self) { index in
          panelView(chart.panels[index]).tag(index)
        }
      }
      .tabViewStyle(.page(indexDisplayMode: .never))
    }
  }

  private var footer: some View {
    VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) {
      Text("Source: \(Text(verbatim: "\(chart.source) · Norviq"))")
      if let footnote = chart.footnote, !footnote.isEmpty {
        Text(verbatim: footnote)
      }
    }
    .typography(.caption)
    .foregroundStyle(AppTheme.Colors.secondaryText)
    .fixedSize(horizontal: false, vertical: true)
  }
}

/// One metric: its heading, then the plot at the bottom, so that plots line up
/// from page to page.
private struct AssistantChartPanelView: View, Equatable {
  static let plotHeight: CGFloat = 190

  let panel: AIAssistantChartPanel
  let colors: [String: Color]
  let locale: Locale

  nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.panel == rhs.panel && lhs.colors == rhs.colors && lhs.locale == rhs.locale
  }

  var body: some View {
    VStack(alignment: .leading, spacing: AppTheme.Spacing.sm) {
      AssistantChartHeading(panel: panel, colors: colors, locale: locale)
      Spacer(minLength: 0)
      plot.frame(height: Self.plotHeight)
    }
  }

  @ViewBuilder private var plot: some View {
    let points = panel.metricPoints()
    if points.isEmpty {
      Text(verbatim: "\u{2014}")
        .foregroundStyle(AppTheme.Colors.secondaryText)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityHidden(true)
    } else if panel.kind == .bar {
      MetricBarChart(points: points, format: panel.valueFormat, seriesColors: colors, options: options)
    } else {
      MetricTrendChart(points: points, format: panel.valueFormat, seriesColors: colors, options: options)
    }
  }

  private var options: MetricChartOptions {
    var options = panel.chartOptions(locale: locale)
    options.height = Self.plotHeight
    return options
  }
}

/// The panel's title over its large figure, or over a legend with each
/// company's latest value. VoiceOver reads it as one summary.
private struct AssistantChartHeading: View {
  let panel: AIAssistantChartPanel
  let colors: [String: Color]
  let locale: Locale
  @Environment(\.dynamicTypeSize) private var typeSize

  var body: some View {
    VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) {
      Text(verbatim: panel.title)
        .typography(.nano, weight: .semibold)
      if let headline = panel.headline {
        Text(verbatim: panel.text(headline.value, locale: locale))
          .typography(.metricNumber)
        Text(verbatim: headline.caption)
          .typography(.caption)
          .foregroundStyle(AppTheme.Colors.secondaryText)
      }
      if panel.headline == nil || panel.series.count > 1 {
        legend
      }
    }
    .fixedSize(horizontal: false, vertical: true)
    .frame(maxWidth: .infinity, alignment: .leading)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text(verbatim: panel.spokenSummary(locale: locale)))
  }

  private var legend: some View {
    let columns = typeSize.isAccessibilitySize || panel.series.count == 1 ? 1 : 2
    return LazyVGrid(
      columns: Array(repeating: GridItem(.flexible(), spacing: AppTheme.Spacing.lg), count: columns),
      spacing: AppTheme.Spacing.xs
    ) {
      ForEach(panel.series.indices, id: \.self) { index in
        let series = panel.series[index]
        HStack(spacing: AppTheme.Spacing.sm) {
          Circle()
            .fill(colors[series.symbol] ?? AppTheme.Colors.foreground)
            .frame(width: 8, height: 8)
          Text(verbatim: series.symbol)
            .foregroundStyle(AppTheme.Colors.secondaryText)
          Spacer(minLength: AppTheme.Spacing.xs)
          Text(verbatim: panel.text(series.latest, locale: locale))
            .fontWeight(.semibold)
        }
        .typography(.numericSmall)
        .lineLimit(1)
        .minimumScaleFactor(0.8)
      }
    }
  }
}

/// The system's page dots are white, so they would vanish on a light card.
private struct AssistantChartPageDots: View {
  let title: String
  let count: Int
  @Binding var page: Int

  var body: some View {
    HStack(spacing: AppTheme.Spacing.sm) {
      ForEach(0 ..< count, id: \.self) { index in
        Circle()
          .fill(index == page ? AppTheme.Colors.foreground : AppTheme.Colors.separator)
          .frame(width: 6, height: 6)
      }
    }
    .frame(maxWidth: .infinity)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text(verbatim: title))
    .accessibilityValue("Page \(page + 1) of \(count)")
    .accessibilityAdjustableAction { direction in
      switch direction {
      case .increment: page = min(page + 1, count - 1)
      case .decrement: page = max(page - 1, 0)
      @unknown default: break
      }
    }
  }
}
