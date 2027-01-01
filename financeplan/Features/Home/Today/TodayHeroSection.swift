import SwiftUI

/// The portfolio value, its change over the chosen range, and the chart.
///
/// States: loading (a redacted placeholder), failed (a retry, never zeros and
/// never "No history yet"), mixed currencies (per-currency subtotals, no chart,
/// no change) and the figure. After a failed refresh the last figure stays,
/// with a note. A range change redacts only the chart area.
struct TodayHeroSection: View {
  static let ranges = ChartRange.portfolio

  @Bindable var loader: TodayLoader
  @State private var isReloadingChart = false
  @State private var reloadTask: Task<Void, Never>?

  private var model: PortfolioHeroModel? { loader.state?.hero }
  private var refreshFailed: Bool { loader.state?.refreshFailed ?? false }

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
      Color.clear.frame(height: PortfolioHeroModel.fullChartHeight)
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
          if refreshFailed {
            Text(verbatim: PortfolioHeroModel.refreshFailedText)
              .typography(.caption)
              .foregroundStyle(.secondary)
          }
        }
        .padding(.horizontal, 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: Self.accessibilityText(model, refreshFailed: refreshFailed)))
        .accessibilityIdentifier("today.hero.figure")
        // Its own element: VoiceOver reads the line's summary and audio graph.
        chartArea(model)
      }

      if model.showsRangePicker {
        RangePicker(Self.ranges, selection: $loader.range, label: "Chart range")
          .accessibilityElement(children: .contain)
          .accessibilityIdentifier("today.hero.range")
      }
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
      if !model.sparsePoints.isEmpty {
        SparsePoints(values: model.sparsePoints.map(\.value), color: color(model.direction))
          .frame(height: model.chartHeight)
          .redacted(reason: isReloadingChart ? .placeholder : [])
      }
      if let caption = model.historyCaption {
        Text(verbatim: caption)
          .typography(.caption)
          .foregroundStyle(.secondary)
          .padding(.horizontal, 4)
          // The figure's label already says it.
          .accessibilityHidden(true)
      }
    } else {
      ValueLineChart(
        points: model.points, currencyCode: model.seriesCurrencyCode, summary: model.accessibilitySummary
      )
      .frame(height: model.chartHeight)
      .redacted(reason: isReloadingChart ? .placeholder : [])
      .accessibilityIdentifier("today.hero.chart")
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

  /// What VoiceOver reads for the figure block: the total, the change, then
  /// every caption the eye sees under it, as-of date included. With no line,
  /// the caption that says why (no history, too little, not converted). The
  /// sentence about the line itself is the chart's label.
  static func accessibilityText(_ model: PortfolioHeroModel, refreshFailed: Bool = false) -> String {
    let total = model.valueText ?? model.subtotalTexts.joined(separator: " + ")
    let change = [model.deltaText, model.basisText].compactMap { $0 }.joined(separator: " ")
    return [
      String(localized: "Portfolio value"), total, change.isEmpty ? nil : change,
      model.unpricedCaption, model.asOfText, refreshFailed ? PortfolioHeroModel.refreshFailedText : nil,
      model.points.isEmpty ? model.historyCaption : nil
    ]
    .compactMap { $0 }
    .filter { !$0.isEmpty }
    .joined(separator: ". ")
  }

  /// Where the dots of a one- or two-point series sit: spread across the width,
  /// higher value higher. One point, or equal values, sit on the middle line.
  static func dotPositions(_ values: [Double], in size: CGSize, inset: CGFloat) -> [CGPoint] {
    guard !values.isEmpty else { return [] }
    let width = max(size.width - 2 * inset, 0)
    let height = max(size.height - 2 * inset, 0)
    let low = values.min() ?? 0
    let span = (values.max() ?? 0) - low
    return values.enumerated().map { index, value in
      let x = values.count == 1 ? size.width / 2 : inset + width * CGFloat(index) / CGFloat(values.count - 1)
      let y = span > 0 ? inset + height * CGFloat(1 - (value - low) / span) : size.height / 2
      return CGPoint(x: x, y: y)
    }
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

/// One or two points, drawn as dots: too few for a line or a fill (§ 5.5.6).
/// Hidden from VoiceOver; the figure block's label carries the caption.
private struct SparsePoints: View {
  let values: [Double]
  let color: Color
  private static let diameter: CGFloat = 8

  var body: some View {
    Canvas { context, size in
      for point in TodayHeroSection.dotPositions(values, in: size, inset: Self.diameter * 2) {
        let dot = CGRect(
          x: point.x - Self.diameter / 2, y: point.y - Self.diameter / 2, width: Self.diameter, height: Self.diameter)
        context.fill(Path(ellipseIn: dot), with: .color(color))
      }
    }
    .accessibilityHidden(true)
  }
}
