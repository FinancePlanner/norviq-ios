import Charts
import SwiftUI

struct ChartDataPoint: Identifiable, Equatable {
  let id = UUID()
  let date: Date
  let value: Double
}

/// What a value line needs besides its points: the axes, the marker and the
/// wording of its labels. The series' dates are UTC days or instants, oldest
/// first.
struct ValueLineModel: Equatable {
  let points: [ChartDataPoint]
  /// The value axis. It follows the line and does not start at zero.
  let domain: ClosedRange<Double>
  /// A level to draw across the line, such as a buy price. Nil when it lies
  /// outside `domain`: far from the line it would only flatten it.
  let marker: Double?

  private static let padding = 0.08
  private static let oneDay: TimeInterval = 86_400

  init(points: [ChartDataPoint], marker: Double? = nil) {
    let values = points.map(\.value)
    let low = values.min() ?? 0
    let high = values.max() ?? 1
    // A flat line has no span to take a share of, so its value gives the room.
    let span = high - low
    let pad = span > 0 ? span * Self.padding : max(abs(high) * Self.padding, 1)
    let domain = (low - pad)...(high + pad)
    self.points = points
    self.domain = domain
    self.marker = marker.flatMap { domain.contains($0) ? $0 : nil }
  }

  /// The time axis, so that days without a point keep their room. A single
  /// point gets a day on each side.
  var dateDomain: ClosedRange<Date> {
    let first = points.first?.date ?? .now
    let last = points.last?.date ?? first
    guard first < last else {
      return first.addingTimeInterval(-Self.oneDay)...first.addingTimeInterval(Self.oneDay)
    }
    return first...last
  }

  /// The first day, the middle of the time between and the last day.
  var axisDates: [Date] {
    guard let first = points.first?.date, let last = points.last?.date else { return [] }
    let span = last.timeIntervalSince(first)
    if span >= 2 * Self.oneDay { return [first, first.addingTimeInterval(span / 2), last] }
    return span > 0 ? [first, last] : [first]
  }

  func nearest(to date: Date) -> ChartDataPoint? {
    points.min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }
  }

  /// A day on this line: with its year when the line crosses New Year.
  func label(for date: Date, locale: Locale) -> String {
    let calendar = PortfolioHeroModel.utcCalendar
    let range = dateDomain
    guard calendar.component(.year, from: range.lowerBound) != calendar.component(.year, from: range.upperBound)
    else { return Self.dayLabel(date, locale: locale) }
    return date.formatted(Self.dayStyle(locale: locale).year())
  }

  /// "Nov 1": the UTC day, in the app's language rather than the device region.
  static func dayLabel(_ date: Date, locale: Locale) -> String {
    date.formatted(dayStyle(locale: locale))
  }

  private static func dayStyle(locale: Locale) -> Date.FormatStyle {
    Date.FormatStyle(locale: locale, timeZone: PortfolioHeroModel.utcCalendar.timeZone)
      .month()
      .day()
  }

  /// A value on the axis: as short as it can be without two ticks reading alike.
  func axisMoney(_ value: Double, currencyCode: String?, locale: Locale = MoneyFormatter.defaultLocale) -> String {
    let span = domain.upperBound - domain.lowerBound
    let magnitude = max(abs(domain.lowerBound), abs(domain.upperBound))
    // Compact keeps two decimals of its unit, and ticks are about an eighth of
    // the span apart at the closest.
    let unit: Double = magnitude >= 1e9 ? 1e9 : magnitude >= 1e6 ? 1e6 : magnitude >= 1e3 ? 1e3 : 1
    if unit > 1, span / 8 >= unit / 100 {
      return MoneyFormatter.compact(value, currencyCode: currencyCode, locale: locale)
    }
    if span >= 8 {
      return MoneyFormatter.whole(value, currencyCode: currencyCode, locale: locale)
    }
    return MoneyFormatter.string(value, currencyCode: currencyCode, locale: locale)
  }
}

/// One line of money over time, in the text colour. A horizontal drag picks a
/// day and shows its value.
struct ValueLineChart: View {
  private let model: ValueLineModel
  private let currencyCode: String?
  private let markerLabel: String?
  private let summary: String?

  @State private var selectedDate: Date?
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  init(
    points: [ChartDataPoint],
    currencyCode: String?,
    marker: Double? = nil,
    markerLabel: String? = nil,
    summary: String?
  ) {
    self.model = ValueLineModel(points: points, marker: marker)
    self.currencyCode = currencyCode
    self.markerLabel = markerLabel
    self.summary = summary
  }

  private var selected: ChartDataPoint? { selectedDate.flatMap(model.nearest(to:)) }

  private var spokenSummary: String { summary ?? String(localized: "Value over time") }

  var body: some View {
    let locale = MoneyFormatter.defaultLocale
    Chart {
      if let marker = model.marker {
        RuleMark(y: .value("Level", marker))
          .foregroundStyle(AppTheme.Colors.secondaryText)
          .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
          .annotation(position: .top, alignment: .leading) {
            if let markerLabel {
              Text(verbatim: markerLabel)
                .typography(.nano)
                .foregroundStyle(AppTheme.Colors.secondaryText)
            }
          }
      }
      ForEach(model.points) { point in
        LineMark(x: .value("Date", point.date), y: .value("Value", point.value))
          .foregroundStyle(AppTheme.Colors.foreground)
          .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
      }
      if let last = model.points.last {
        dot(last)
      }
      if let selected {
        RuleMark(x: .value("Date", selected.date))
          .foregroundStyle(AppTheme.Colors.secondaryText.opacity(0.5))
          .annotation(position: .top, overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
            callout(selected, locale: locale)
          }
        dot(selected)
      }
    }
    .chartXScale(domain: model.dateDomain, range: .plotDimension(padding: AppTheme.Spacing.xs))
    .chartYScale(domain: model.domain)
    .chartXAxis { timeAxis(model.axisDates, locale: locale) }
    .chartYAxis { valueAxis(locale: locale) }
    .chartOverlay { proxy in dragArea(proxy) }
    .sensoryFeedback(.selection, trigger: selected?.date) { _, new in new != nil }
    // A new range replaces the line at once when motion is reduced.
    .transaction { transaction in
      if reduceMotion { transaction.animation = nil }
    }
    // The axis labels share a fixed plot; past this size they collide.
    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text(verbatim: spokenSummary))
    .accessibilityChartDescriptor(
      ValueLineDescriptor(model: model, currencyCode: currencyCode, summary: spokenSummary))
  }

  private func timeAxis(_ dates: [Date], locale: Locale) -> some AxisContent {
    AxisMarks(values: dates) { value in
      // The end labels sit inside the plot so neither is cut off.
      AxisValueLabel(anchor: Self.anchor(value.index, of: dates.count), collisionResolution: .disabled) {
        if let date = value.as(Date.self) {
          axisText(model.label(for: date, locale: locale))
        }
      }
    }
  }

  private static func anchor(_ index: Int, of count: Int) -> UnitPoint {
    if index == 0 { return .topLeading }
    return index == count - 1 ? .topTrailing : .top
  }

  private func valueAxis(locale: Locale) -> some AxisContent {
    AxisMarks(position: .trailing, values: .automatic(desiredCount: 4)) { value in
      AxisGridLine()
      AxisValueLabel {
        if let amount = value.as(Double.self) {
          axisText(model.axisMoney(amount, currencyCode: currencyCode, locale: locale))
        }
      }
    }
  }

  /// Picks a day by a sideways drag. Not `chartXSelection`: its gesture also
  /// takes the swipes that should scroll the page.
  private func dragArea(_ proxy: ChartProxy) -> some View {
    GeometryReader { geometry in
      Color.clear
        .contentShape(Rectangle())
        .gesture(
          HorizontalDrag { x in
            guard let x, let plot = proxy.plotFrame else {
              selectedDate = nil
              return
            }
            selectedDate = proxy.value(atX: x - geometry[plot].minX)
          })
    }
  }

  private func dot(_ point: ChartDataPoint) -> some ChartContent {
    PointMark(x: .value("Date", point.date), y: .value("Value", point.value))
      .foregroundStyle(AppTheme.Colors.foreground)
      .symbolSize(60)
  }

  private func axisText(_ text: String) -> some View {
    Text(verbatim: text)
      .typography(.nano)
      .foregroundStyle(AppTheme.Colors.secondaryText)
  }

  private func callout(_ point: ChartDataPoint, locale: Locale) -> some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(verbatim: model.label(for: point.date, locale: locale))
        .typography(.nano)
        .foregroundStyle(AppTheme.Colors.secondaryText)
      Text(verbatim: MoneyFormatter.string(point.value, currencyCode: currencyCode, locale: locale))
        .typography(.caption, weight: .semibold)
        .foregroundStyle(AppTheme.Colors.foreground)
    }
    .padding(AppTheme.Spacing.xs)
    .background(AppTheme.Colors.pageBackground, in: RoundedRectangle(cornerRadius: AppTheme.Radius.control))
  }
}

/// A drag that starts sideways. An up or down swipe never begins it, so it stays
/// with the scroll view around the chart.
private struct HorizontalDrag: UIGestureRecognizerRepresentable {
  /// The finger's x in the view while it drags, nil when it lifts.
  let onChange: (CGFloat?) -> Void

  func makeCoordinator(converter _: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

  func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
    let pan = UIPanGestureRecognizer()
    pan.maximumNumberOfTouches = 1
    pan.delegate = context.coordinator
    return pan
  }

  func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
    switch recognizer.state {
    case .began, .changed: onChange(context.converter.localLocation.x)
    default: onChange(nil)
    }
  }

  final class Coordinator: NSObject, UIGestureRecognizerDelegate {
    nonisolated deinit {}

    func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
      guard let pan = recognizer as? UIPanGestureRecognizer else { return false }
      let velocity = pan.velocity(in: pan.view)
      return abs(velocity.x) > abs(velocity.y)
    }
  }
}

/// The line as VoiceOver's audio graph reads it.
private struct ValueLineDescriptor: AXChartDescriptorRepresentable {
  let model: ValueLineModel
  let currencyCode: String?
  let summary: String

  func makeChartDescriptor() -> AXChartDescriptor {
    let locale = MoneyFormatter.defaultLocale
    let days = model.points.map { model.label(for: $0.date, locale: locale) }
    let xAxis = AXCategoricalDataAxisDescriptor(title: String(localized: "Date"), categoryOrder: days)
    let currency = currencyCode
    let yAxis = AXNumericDataAxisDescriptor(
      title: String(localized: "Value"), range: model.domain, gridlinePositions: []
    ) { MoneyFormatter.string($0, currencyCode: currency, locale: locale) }
    let series = AXDataSeriesDescriptor(
      name: String(localized: "Value"),
      isContinuous: true,
      dataPoints: zip(days, model.points).map { AXDataPoint(x: $0, y: $1.value) })
    return AXChartDescriptor(
      title: summary, summary: summary, xAxis: xAxis, yAxis: yAxis, additionalAxes: [], series: [series])
  }
}
