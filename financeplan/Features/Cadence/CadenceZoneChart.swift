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
  /// The share card draws it shorter.
  var height: CGFloat = 220

  @State private var selectedDate: Date?
  @Environment(\.colorScheme) private var colorScheme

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

  /// Labels closer than this share of the chart's height would overlap.
  static let labelGap = 0.08

  /// The levels that keep a label. Walking outwards from the price (lower
  /// zones down, upper zones up), a level too close to the last labelled one
  /// keeps its line but loses its label: the zone nearer the price wins, and
  /// the list below names them all.
  nonisolated static func labelledKinds(_ levels: [CadenceStockTabModel.Level], span: Double) -> [CadenceZoneKind] {
    guard span > 0 else { return [] }
    let minGap = span * labelGap
    func thin(_ ordered: [CadenceStockTabModel.Level]) -> [CadenceStockTabModel.Level] {
      var kept: [CadenceStockTabModel.Level] = []
      for level in ordered where kept.last.map({ abs($0.price - level.price) >= minGap }) ?? true {
        kept.append(level)
      }
      return kept
    }
    let lower = thin(levels.filter { !$0.isUpper }.sorted { $0.price > $1.price })
    let upper = thin(levels.filter(\.isUpper).sorted { $0.price < $1.price })
    return (lower + upper).sorted { $0.price < $1.price }.map(\.kind)
  }

  private var labelled: Set<CadenceZoneKind> {
    Set(Self.labelledKinds(visibleLevels, span: domain.upperBound - domain.lowerBound))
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

  /// 12% everywhere, except gold on the dark page: at 12% it mixes with the
  /// navy into brown, so the golden zones get a stronger wash there.
  private func bandOpacity(_ zone: CadenceZoneKind) -> Double {
    colorScheme == .dark && CadenceZoneStyle.of(zone).isGolden ? 0.22 : 0.12
  }

  /// Years for long histories; under two years years would repeat, and
  /// under four months so would months.
  private var axisFormat: Date.FormatStyle {
    guard let first = points.first?.date, let last = points.last?.date else { return .dateTime.year() }
    let days = last.timeIntervalSince(first) / 86_400
    if days > 730 { return .dateTime.year() }
    if days > 120 { return .dateTime.month(.abbreviated).year(.twoDigits) }
    return .dateTime.day().month(.abbreviated)
  }

  private var selectedPoint: CadenceStockTabModel.ChartPoint? {
    guard let selectedDate else { return nil }
    return points.min { abs($0.date.timeIntervalSince(selectedDate)) < abs($1.date.timeIntervalSince(selectedDate)) }
  }

  private var chart: some View {
    Chart {
      ForEach(bands, id: \.end) { band in
        RectangleMark(xStart: .value("Start", band.start), xEnd: .value("End", band.end))
          .foregroundStyle(CadenceZoneStyle.of(band.zone).color.opacity(bandOpacity(band.zone)))
          // The chart speaks one summary; the bands would each be read as a
          // bare date range.
          .accessibilityHidden(true)
      }
      ForEach(visibleLevels, id: \.kind) { level in
        RuleMark(y: .value("Level", level.price))
          .foregroundStyle(CadenceZoneStyle.of(level.kind).color)
          .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
          .accessibilityHidden(true)
          .annotation(position: .overlay, alignment: .leading) {
            if labelled.contains(level.kind) {
              Text(verbatim: CadenceZoneStyle.of(level.kind).title)
                .typography(.nano)
                .foregroundStyle(AppTheme.Colors.secondaryText)
                .padding(.horizontal, AppTheme.Spacing.xs)
                .background(AppTheme.Colors.cardBackground, in: Capsule())
            }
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
      AxisMarks(values: .automatic(desiredCount: 4)) { value in
        AxisGridLine()
        // Labels end at their tick, so the newest is never cut off. The first
        // tick sits near the left edge, where its label is either cut off or
        // runs into the next one, so it goes unlabelled. Under two years of
        // history, years alone would repeat.
        if value.index > 0 {
          AxisValueLabel(format: axisFormat, anchor: .topTrailing)
        }
      }
    }
    .chartXSelection(value: $selectedDate)
    .frame(height: height)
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
