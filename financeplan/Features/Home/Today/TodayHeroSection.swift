import SwiftUI

/// The portfolio value, its change over the chosen range, and the chart.
///
/// States: loading (a redacted placeholder), failed (a retry, never zeros and
/// never "No history yet"), mixed currencies (per-currency subtotals, no chart,
/// no change) and the figure. A range change redacts only the chart area.
struct TodayHeroSection: View {
  static let ranges = ChartRange.portfolio
  private static let chartHeight: CGFloat = 180

  @Bindable var loader: TodayLoader
  @State private var isReloadingChart = false
  @State private var reloadTask: Task<Void, Never>?

  private var model: PortfolioHeroModel? { loader.state?.hero }

  var body: some View {
    GlassCard(cornerRadius: AppTheme.Radius.hero) {
      if let model {
        if model.loadFailed {
          ErrorRetryView(message: String(localized: "Portfolio value could not be loaded.")) {
            Task { await loader.load() }
          }
        } else {
          content(model)
        }
      } else {
        placeholder
      }
    }
    .foregroundStyle(.primary)
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("today.hero")
    .onChange(of: loader.range) { reload() }
  }

  // MARK: - States

  private var placeholder: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("Portfolio value")
        .typography(.small, weight: .semibold)
        .foregroundStyle(.secondary)
      Text(verbatim: "000,000.00")
        .typography(.displayNumber)
      Color.clear.frame(height: Self.chartHeight)
    }
    .redacted(reason: .placeholder)
    .accessibilityHidden(true)
  }

  private func content(_ model: PortfolioHeroModel) -> some View {
    VStack(alignment: .leading, spacing: 16) {
      VStack(alignment: .leading, spacing: 12) {
        VStack(alignment: .leading, spacing: 4) {
          Text("Portfolio value")
            .typography(.small, weight: .semibold)
            .foregroundStyle(.secondary)
          total(model)
          delta(model)
          if let unpriced = model.unpricedCaption {
            Text(verbatim: unpriced)
              .typography(.caption)
              .foregroundStyle(.secondary)
          }
          if let asOf = model.asOfText {
            Text(verbatim: asOf)
              .typography(.caption)
              .foregroundStyle(AppTheme.Colors.warning)
          }
        }
        .padding(.horizontal, 4)
        chartArea(model)
      }
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(Text(verbatim: accessibilityText(model)))

      RangePicker(Self.ranges, selection: $loader.range, label: "Chart range")
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("today.hero.range")
    }
  }

  @ViewBuilder
  private func total(_ model: PortfolioHeroModel) -> some View {
    if let valueText = model.valueText {
      Text(verbatim: valueText)
        .typography(.displayNumber)
        .lineLimit(1)
        .minimumScaleFactor(0.6)
    } else if !model.subtotalTexts.isEmpty {
      // No rate to add currencies with: each keeps its own subtotal.
      Text(verbatim: model.subtotalTexts.joined(separator: " + "))
        .typography(.metricNumber)
        .lineLimit(2)
        .minimumScaleFactor(0.6)
    }
  }

  @ViewBuilder
  private func delta(_ model: PortfolioHeroModel) -> some View {
    if let deltaText = model.deltaText {
      HStack(spacing: 4) {
        Text(verbatim: glyph(model.direction))
          .accessibilityHidden(true)
        Text(verbatim: deltaText)
          .monospacedDigit()
        if let basis = model.basisText {
          Text(verbatim: basis)
            .foregroundStyle(.secondary)
        }
      }
      .font(.subheadline.weight(.semibold))
      .foregroundStyle(color(model.direction))
    }
  }

  @ViewBuilder
  private func chartArea(_ model: PortfolioHeroModel) -> some View {
    if model.points.isEmpty {
      // Not shown while the figure is a failure: that state never reaches here.
      if let caption = model.historyCaption {
        Text(verbatim: caption)
          .typography(.caption)
          .foregroundStyle(.secondary)
          .padding(.horizontal, 4)
      }
    } else {
      InteractiveLineChart(
        data: model.points, color: color(model.direction), currencyCode: model.seriesCurrencyCode
      )
      .frame(height: Self.chartHeight)
      .padding(.horizontal, -12)
      .redacted(reason: isReloadingChart ? .placeholder : [])
    }
  }

  // MARK: - Helpers

  private func reload() {
    reloadTask?.cancel()
    isReloadingChart = true
    reloadTask = Task {
      await loader.reloadHero()
      // A newer range change owns the flag now.
      if !Task.isCancelled { isReloadingChart = false }
    }
  }

  private func accessibilityText(_ model: PortfolioHeroModel) -> String {
    let total = model.valueText ?? model.subtotalTexts.joined(separator: " + ")
    return [String(localized: "Portfolio value"), total, model.accessibilitySummary ?? model.deltaText, model.unpricedCaption]
      .compactMap { $0 }
      .filter { !$0.isEmpty }
      .joined(separator: ". ")
  }

  private func glyph(_ direction: PortfolioHeroModel.Direction) -> String {
    switch direction {
    case .up: "\u{25B2}"
    case .down: "\u{25BC}"
    case .flat: "\u{2013}"
    }
  }

  private func color(_ direction: PortfolioHeroModel.Direction) -> Color {
    switch direction {
    case .up: AppTheme.Colors.gain
    case .down: AppTheme.Colors.loss
    case .flat: AppTheme.Colors.flat
    }
  }
}
