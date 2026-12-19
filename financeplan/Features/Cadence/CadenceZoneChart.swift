import Charts
import StockPlanShared
import SwiftUI

/// Closing prices with each period tinted by the zone it closed in, and
/// dashed lines where each zone starts today. The tint bands are history;
/// the lines are today's levels, so the two need not line up.
struct CadenceZoneChart: View {
  let points: [CadenceStockTabModel.ChartPoint]
  let levels: [CadenceStockTabModel.Level]
  let isGolden: Bool
  let currencyCode: String?

  @State private var selectedDate: Date?

  /// A level further than this from the price range is left to the list
  /// below the chart, so the price line is not squashed flat.
  static let levelReach = 0.3

  var body: some View {
    if points.count < 2 {
      VStack(spacing: AppTheme.Spacing.sm) {
        Image(systemName: "chart.xyaxis.line")
          .imageScale(.large)
          .foregroundStyle(AppTheme.Colors.secondaryText)
          .accessibilityHidden(true)
        Text("Not enough price history to draw yet.")
          .typography(.caption)
          .foregroundStyle(AppTheme.Colors.secondaryText)
      }
      .frame(maxWidth: .infinity, minHeight: 160)
      .accessibilityElement(children: .combine)
    } else {
      chart
    }
  }

  private var domain: ClosedRange<Double> {
    let closes = points.map(\.close)
    let lo = closes.min() ?? 0
    let hi = closes.max() ?? 1
    let inReach = visibleLevels.map(\.price)
    let low = min(lo, inReach.min() ?? lo)
    let high = max(hi, inReach.max() ?? hi)
    let pad = max((high - low) * 0.06, high * 0.01)
    return max(0, low - pad)...(high + pad)
  }

  private var visibleLevels: [CadenceStockTabModel.Level] {
    let closes = points.map(\.close)
    guard let lo = closes.min(), let hi = closes.max() else { return [] }
    return levels.filter { $0.price >= lo * (1 - Self.levelReach) && $0.price <= hi * (1 + Self.levelReach) }
  }

  /// Each period's band runs from the previous point to its own close.
  /// Steady and unranked periods stay untinted: only zones that change the
  /// contribution draw the eye.
  private struct Band {
    let start: Date
    let end: Date
    let zone: CadenceZoneKind
  }

  private var bands: [Band] {
    zip(points, points.dropFirst())
      .map { Band(start: $0.date, end: $1.date, zone: $1.zone) }
      .filter { ![.steady, .insufficient, .unknown].contains($0.zone) }
  }

  private var spansYears: Bool {
    guard let first = points.first?.date, let last = points.last?.date else { return true }
    return last.timeIntervalSince(first) > 2 * 365 * 86_400
  }

  private var selectedPoint: CadenceStockTabModel.ChartPoint? {
    guard let selectedDate else { return nil }
    return points.min { abs($0.date.timeIntervalSince(selectedDate)) < abs($1.date.timeIntervalSince(selectedDate)) }
  }

  private var chart: some View {
    Chart {
      ForEach(bands, id: \.end) { band in
        RectangleMark(xStart: .value("Start", band.start), xEnd: .value("End", band.end))
          .foregroundStyle(CadenceZoneStyle.of(band.zone).color.opacity(0.12))
      }
      ForEach(visibleLevels, id: \.kind) { level in
        RuleMark(y: .value("Level", level.price))
          .foregroundStyle(CadenceZoneStyle.of(level.kind).color)
          .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
          .annotation(position: .overlay, alignment: .leading) {
            Text(verbatim: CadenceZoneStyle.of(level.kind).title)
              .typography(.nano)
              .foregroundStyle(AppTheme.Colors.secondaryText)
              .padding(.horizontal, AppTheme.Spacing.xs)
              .background(AppTheme.Colors.cardBackground, in: Capsule())
          }
      }
      ForEach(points) { point in
        LineMark(x: .value("Date", point.date), y: .value("Close", point.close))
          .foregroundStyle(AppTheme.Colors.foreground)
          .lineStyle(StrokeStyle(lineWidth: 2))
      }
      if isGolden, let last = points.last {
        PointMark(x: .value("Date", last.date), y: .value("Close", last.close))
          .foregroundStyle(AppTheme.Colors.secondaryTint)
          .symbolSize(80)
      }
      if let selected = selectedPoint {
        RuleMark(x: .value("Selected", selected.date))
          .foregroundStyle(AppTheme.Colors.secondaryText.opacity(0.5))
          .annotation(position: .top, overflowResolution: .init(x: .fit(to: .chart), y: .disabled)) {
            VStack(alignment: .leading, spacing: 2) {
              Text(selected.date, format: .dateTime.month(.abbreviated).year())
                .typography(.nano)
              Text(verbatim: CadenceStockTab.price(selected.close, currencyCode: currencyCode))
                .typography(.caption, weight: .semibold)
              CadenceZoneBadge(kind: selected.zone, size: .small, allowsGold: false)
            }
            .padding(AppTheme.Spacing.xs)
            .background(AppTheme.Colors.pageBackground, in: RoundedRectangle(cornerRadius: AppTheme.Radius.control))
          }
      }
    }
    .chartYScale(domain: domain)
    .chartXAxis {
      AxisMarks(values: .automatic(desiredCount: 4)) { _ in
        AxisGridLine()
        // Right-aligned to its tick, so the newest label is never cut off.
        // Under two years of history, years alone would repeat.
        AxisValueLabel(format: spansYears ? .dateTime.year() : .dateTime.month(.abbreviated).year(.twoDigits),
                       anchor: .topTrailing)
      }
    }
    .chartXSelection(value: $selectedDate)
    .frame(height: 220)
    // Axis labels share a fixed plot; past this size they collide. The chart
    // speaks its summary to VoiceOver, and the levels are listed below it.
    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text(verbatim: summary))
    .accessibilityIdentifier("cadence.chart")
  }

  private var summary: String {
    guard let last = points.last, let first = points.first else { return "" }
    let from = first.date.formatted(.dateTime.month(.abbreviated).year())
    let close = CadenceStockTab.price(last.close, currencyCode: currencyCode)
    let zone = CadenceZoneStyle.of(last.zone).title
    return String(localized: "Price history since \(from). Last close \(close), in \(zone).")
  }
}
