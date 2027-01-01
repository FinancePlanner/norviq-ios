import Charts
import SwiftUI
import UIKit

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
  /// The values with a line across the chart: multiples of 1, 2 or 5 times a
  /// power of ten, about five of them.
  let ticks: [Double]
  private let step: Double

  private static let padding = 0.08
  private static let oneDay: TimeInterval = 86_400
  private static let sweepTicks = 12
  private static let labelGap: CGFloat = 12
  /// How far Charts moves the two end labels in from their dates.
  private static let endInset: CGFloat = 4
  /// A span smaller than this share of its values is rounding, not movement.
  private static let flat = 1e-9
  /// Room between the callout and its point.
  private static let dotClearance: CGFloat = 6
  /// Room the time axis leaves at both ends of the plot, so no dot is cut off.
  static let plotPadding: CGFloat = AppTheme.Spacing.xs

  init(points: [ChartDataPoint], marker: Double? = nil) {
    let values = points.map(\.value)
    let low = values.min() ?? 0
    let high = values.max() ?? 1
    // A flat line has no span to take a share of, so its value gives the room.
    let span = high - low
    let moves = span > max(abs(low), abs(high)) * Self.flat
    let pad = moves ? span * Self.padding : (high != 0 ? abs(high) * Self.padding : 1)
    // Money that was never below zero gets no axis below zero.
    let bottom = low >= 0 ? max(0, low - pad) : low - pad
    let domain = bottom...(high + pad)
    let step = Self.step(for: domain)
    self.points = points
    self.domain = domain
    self.marker = marker.flatMap { domain.contains($0) ? $0 : nil }
    self.step = step
    self.ticks = points.isEmpty ? [] : Self.multiples(of: step, in: domain)
  }

  private static func step(for domain: ClosedRange<Double>) -> Double {
    let fifth = (domain.upperBound - domain.lowerBound) / 5
    let power = pow(10, log10(fifth).rounded(.down))
    let steps = [0.5, 1, 2, 5, 10].map { $0 * power }
    // The step that comes closest to five lines; fewer lines win a tie.
    func rank(_ step: Double) -> (Int, Int) {
      let count = multiples(of: step, in: domain).count
      return (abs(count - 5), count)
    }
    return steps.min { rank($0) < rank($1) } ?? fifth
  }

  private static func multiples(of step: Double, in domain: ClosedRange<Double>) -> [Double] {
    let first = (domain.lowerBound / step).rounded(.up)
    let last = (domain.upperBound / step).rounded(.down)
    guard first <= last else { return [] }
    // Rounded to the step's own decimals, so that 3 x 0.1 is 0.3.
    let scale = pow(10, Double(decimals(of: step)))
    return stride(from: first, through: last, by: 1).map { ($0 * step * scale).rounded() / scale }
  }

  /// How many decimals it takes to write `step` out.
  private static func decimals(of step: Double) -> Int {
    (0...8).first { digits in
      let scaled = step * pow(10, Double(digits))
      return scaled >= 0.5 && abs(scaled - scaled.rounded()) < 0.000_001
    } ?? 8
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

  /// The first day, the day nearest the middle of the time between and the last
  /// day: every one the date of a point, so no label sits under another day.
  var axisDates: [Date] {
    guard let first = points.first?.date, let last = points.last?.date else { return [] }
    guard first < last else { return [first] }
    let middle = first.addingTimeInterval(last.timeIntervalSince(first) / 2)
    guard let date = nearest(to: middle)?.date, first < date, date < last else { return [first, last] }
    return [first, date, last]
  }

  func nearest(to date: Date) -> ChartDataPoint? {
    points.min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }
  }

  /// A date as the time axis writes it. The ends say the year when the line
  /// crosses New Year, and the middle too once the line is longer than a year.
  func axisLabel(for date: Date, locale: Locale) -> String {
    let isEnd = date == points.first?.date || date == points.last?.date
    return isEnd || yearAfterFirst.map { lastDay > $0 } == true
      ? label(for: date, locale: locale)
      : Self.dayLabel(date, locale: locale)
  }

  /// The same day a year after the line starts.
  private var yearAfterFirst: Date? {
    let calendar = PortfolioHeroModel.utcCalendar
    return points.first.flatMap { calendar.date(byAdding: .year, value: 1, to: calendar.startOfDay(for: $0.date)) }
  }

  private var lastDay: Date {
    PortfolioHeroModel.utcCalendar.startOfDay(for: points.last?.date ?? .now)
  }

  /// Which side of its date a label is written from.
  enum LabelEdge { case leading, center, trailing }

  struct AxisLabel: Equatable {
    let date: Date
    let text: String
    let edge: LabelEdge
    /// Where it lies across the plot.
    let span: ClosedRange<CGFloat>
  }

  /// The dates to write under a plot of this width, never closer than the gap.
  /// The middle one goes first. Ends that still touch lose the year while no day
  /// of the line comes twice, and otherwise the first end goes. While the width
  /// is not known yet, only the ends.
  func axisLabels(plotWidth: CGFloat?, locale: Locale, width: (String) -> CGFloat) -> [AxisLabel] {
    let dates = axisDates
    func label(_ index: Int, _ text: String) -> AxisLabel {
      let edge: LabelEdge = index == 0 ? .leading : (index == dates.count - 1 ? .trailing : .center)
      let size = width(text)
      let plot = max((plotWidth ?? 0) - 2 * Self.plotPadding, 0)
      let centre = Self.plotPadding + CGFloat(fraction(of: dates[index])) * plot
      let start: CGFloat = switch edge {
      case .leading: centre + Self.endInset
      case .center: centre - size / 2
      case .trailing: centre - Self.endInset - size
      }
      return AxisLabel(date: dates[index], text: text, edge: edge, span: start...(start + size))
    }
    func apart(_ left: AxisLabel, _ right: AxisLabel) -> Bool {
      right.span.lowerBound - left.span.upperBound >= Self.labelGap
    }

    var labels = dates.indices.map { label($0, axisLabel(for: dates[$0], locale: locale)) }
    guard labels.count > 1 else { return labels }
    guard plotWidth != nil else { return [labels[0], labels[labels.count - 1]] }
    var endsFit = apart(labels[0], labels[labels.count - 1])
    if !endsFit, let yearAfterFirst, lastDay < yearAfterFirst {
      for index in [0, labels.count - 1] {
        labels[index] = label(index, Self.dayLabel(dates[index], locale: locale))
      }
      endsFit = apart(labels[0], labels[labels.count - 1])
    }
    if labels.count == 3 {
      // With the first end gone, the middle one must still start inside the plot.
      let clearOnTheLeft = endsFit ? apart(labels[0], labels[1]) : labels[1].span.lowerBound >= 0
      let fits = apart(labels[1], labels[2]) && clearOnTheLeft
      if !fits { labels.remove(at: 1) }
    }
    if !endsFit { labels.removeFirst() }
    return labels
  }

  /// How far along the time axis a date lies, from 0 to 1.
  private func fraction(of date: Date) -> Double {
    let range = dateDomain
    return date.timeIntervalSince(range.lowerBound) / range.upperBound.timeIntervalSince(range.lowerBound)
  }

  /// Whether a day's callout goes before its rule: the side with more room.
  func calloutLeads(_ date: Date) -> Bool {
    fraction(of: date) > 0.5
  }

  /// Where the callout goes, from the plot's top left corner: at the top, on the
  /// asked side of the point. Without room there it moves inward, and drops to
  /// the bottom when that would put it over the point.
  static func calloutOrigin(size: CGSize, point: CGPoint, plot: CGSize, leads: Bool) -> CGPoint {
    let preferred = leads ? point.x - AppTheme.Spacing.sm - size.width : point.x + AppTheme.Spacing.sm
    let x = min(max(preferred, 0), max(plot.width - size.width, 0))
    let besideThePoint = point.x < x - dotClearance || point.x > x + size.width + dotClearance
    let belowIt = point.y > size.height + dotClearance
    return CGPoint(x: x, y: besideThePoint || belowIt ? 0 : max(plot.height - size.height, 0))
  }

  /// Changes about a dozen times from one end of the line to the other, for the
  /// haptic of a drag.
  func hapticBucket(for point: ChartDataPoint) -> Int {
    let index = points.firstIndex { $0.id == point.id } ?? 0
    return index / max(1, (points.count + Self.sweepTicks - 1) / Self.sweepTicks)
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

  /// A value on the axis, written exactly and as short as that allows. All the
  /// lines of one chart are written the same way.
  func axisMoney(_ value: Double, currencyCode: String?, locale: Locale = MoneyFormatter.defaultLocale) -> String {
    axisMoneyFormat(currencyCode: currencyCode, locale: locale)(value)
  }

  /// `axisMoney` for a whole axis: what the labels share is worked out once.
  func axisMoneyFormat(
    currencyCode: String?, locale: Locale = MoneyFormatter.defaultLocale
  ) -> (Double) -> String {
    let largest = ticks.map { abs($0) }.max() ?? 0
    if largest >= 1_000, ticks.allSatisfy(Self.isExactInCompact) {
      return { MoneyFormatter.compact($0, currencyCode: currencyCode, locale: locale) }
    }
    let digits = Self.decimals(of: step)
    guard digits > 0 else {
      return { MoneyFormatter.whole($0, currencyCode: currencyCode, locale: locale) }
    }
    // At least the currency's own decimals, which the yen has none of.
    let shown = max(digits, Self.currencyDecimals(currencyCode))
    return { MoneyFormatter.precise($0, currencyCode: currencyCode, fractionDigits: shown, locale: locale) }
  }

  private static func currencyDecimals(_ currencyCode: String?) -> Int {
    guard let code = MoneyFormatter.resolvedCode(currencyCode) else { return 2 }
    let formatter = NumberFormatter()
    formatter.numberStyle = .currency
    formatter.currencyCode = code
    return formatter.maximumFractionDigits
  }

  /// Compact money keeps two decimals of its unit.
  private static func isExactInCompact(_ value: Double) -> Bool {
    let size = abs(value)
    let unit: Double = size >= 1e12 ? 1e12 : size >= 1e9 ? 1e9 : size >= 1e6 ? 1e6 : size >= 1e3 ? 1e3 : 1
    let hundredths = size / unit * 100
    return abs(hundredths - hundredths.rounded()) < 0.000_001
  }
}

/// One line of money over time, in the text colour. A sideways drag, or a finger
/// held still and then moved, picks a day and shows its value.
struct ValueLineChart: View {
  private let model: ValueLineModel
  private let currencyCode: String?
  private let markerLabel: String?
  private let summary: String?

  /// The largest text in the plot: past it the labels would not fit.
  private static let largestText = DynamicTypeSize.xxxLarge

  @State private var selectedDate: Date?
  @State private var plotWidth: CGFloat?
  @State private var calloutSize = CGSize.zero
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize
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
    // No points, no chart: axes around nothing would show made-up values.
    if model.points.isEmpty {
      Color.clear.accessibilityHidden(true)
    } else {
      chart
    }
  }

  private var chart: some View {
    let locale = MoneyFormatter.defaultLocale
    return Chart {
      if let marker = model.marker {
        RuleMark(y: .value("Level", marker))
          .foregroundStyle(AppTheme.Colors.secondaryText)
          .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
          .annotation(position: .top, alignment: .leading) {
            if let markerLabel {
              axisText(markerLabel)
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
        dot(selected)
      }
    }
    .chartXScale(domain: model.dateDomain, range: .plotDimension(padding: ValueLineModel.plotPadding))
    .chartYScale(domain: model.domain)
    .chartXAxis { timeAxis(locale: locale) }
    .chartYAxis { valueAxis(locale: locale) }
    .chartOverlay { proxy in dragArea(proxy, locale: locale) }
    .sensoryFeedback(.selection, trigger: selected.map(model.hapticBucket(for:))) { _, new in new != nil }
    // A new range replaces the line at once when motion is reduced.
    .transaction { transaction in
      if reduceMotion { transaction.animation = nil }
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text(verbatim: spokenSummary))
    .accessibilityChartDescriptor(
      ValueLineDescriptor(model: model, currencyCode: currencyCode, summary: spokenSummary))
  }

  private func timeAxis(locale: Locale) -> some AxisContent {
    let font = TypographyStyle(.nano).uiFont(
      compatibleWith: UITraitCollection(
        preferredContentSizeCategory: UIContentSizeCategory(min(dynamicTypeSize, Self.largestText))))
    let labels = model.axisLabels(plotWidth: plotWidth, locale: locale) { text in
      (text as NSString).size(withAttributes: [.font: font]).width
    }
    return AxisMarks(values: labels.map(\.date)) { value in
      // By position: the date that comes back need not equal the one given.
      if labels.indices.contains(value.index) {
        let label = labels[value.index]
        // The end labels sit inside the plot so neither is cut off.
        AxisValueLabel(anchor: anchor(label.edge), collisionResolution: .disabled) {
          axisText(label.text)
        }
      }
    }
  }

  private func anchor(_ edge: ValueLineModel.LabelEdge) -> UnitPoint {
    switch edge {
    case .leading: .topLeading
    case .center: .top
    case .trailing: .topTrailing
    }
  }

  private func valueAxis(locale: Locale) -> some AxisContent {
    let money = model.axisMoneyFormat(currencyCode: currencyCode, locale: locale)
    return AxisMarks(position: .trailing, values: model.ticks) { value in
      AxisGridLine()
      AxisValueLabel {
        if let amount = value.as(Double.self) {
          axisText(money(amount))
        }
      }
    }
  }

  /// Picks a day by touch. Not `chartXSelection`: its gesture also takes the
  /// swipes that should scroll the page.
  private func dragArea(_ proxy: ChartProxy, locale: Locale) -> some View {
    GeometryReader { geometry in
      let plot = proxy.plotFrame.map { geometry[$0] }
      ZStack(alignment: .topLeading) {
        ScrubArea { x in
          guard let x, let plot else {
            selectedDate = nil
            return
          }
          selectedDate = proxy.value(atX: x - plot.minX)
        }
        if let selected, let plot,
           let x = proxy.position(forX: selected.date), let y = proxy.position(forY: selected.value) {
          let origin = ValueLineModel.calloutOrigin(
            size: calloutSize, point: CGPoint(x: x, y: y), plot: plot.size,
            leads: model.calloutLeads(selected.date))
          callout(selected, locale: locale)
            .onGeometryChange(for: CGSize.self) { $0.size } action: { calloutSize = $0 }
            // Not before its size is known: it would show in the wrong place.
            .opacity(calloutSize == .zero ? 0 : 1)
            .offset(x: plot.minX + origin.x, y: plot.minY + origin.y)
            .allowsHitTesting(false)
        }
      }
      .onChange(of: plot?.width, initial: true) { plotWidth = plot?.width }
    }
  }

  private func dot(_ point: ChartDataPoint) -> some ChartContent {
    PointMark(x: .value("Date", point.date), y: .value("Value", point.value))
      .foregroundStyle(AppTheme.Colors.foreground)
      .symbolSize(60)
  }

  private func axisText(_ text: String) -> some View {
    Text(verbatim: text)
      .font(TypographyStyle(.nano).font(upTo: Self.largestText))
      .foregroundStyle(AppTheme.Colors.secondaryText)
  }

  private func callout(_ point: ChartDataPoint, locale: Locale) -> some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(verbatim: model.label(for: point.date, locale: locale))
        .font(TypographyStyle(.nano).font(upTo: Self.largestText))
        .foregroundStyle(AppTheme.Colors.secondaryText)
      Text(verbatim: MoneyFormatter.string(point.value, currencyCode: currencyCode, locale: locale))
        .font(TypographyStyle(.caption, weight: .semibold).font(upTo: Self.largestText))
        .foregroundStyle(AppTheme.Colors.foreground)
    }
    .fixedSize()
    .padding(AppTheme.Spacing.xs)
    .background(AppTheme.Colors.pageBackground, in: RoundedRectangle(cornerRadius: AppTheme.Radius.control))
  }
}

/// The plot's touch surface, in UIKit so that the page keeps its swipes. A drag
/// that starts sideways picks a day at once; a finger held still picks one after
/// a moment and may then move any way. An up or down swipe begins neither.
private struct ScrubArea: UIViewRepresentable {
  /// The finger's x in the view while it picks, nil when it lifts.
  let onChange: (CGFloat?) -> Void

  private static let holdDuration: TimeInterval = 0.2

  func makeCoordinator() -> Coordinator { Coordinator(onChange: onChange) }

  func makeUIView(context: Context) -> UIView {
    let view = UIView()
    view.backgroundColor = .clear
    let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.scrub))
    pan.maximumNumberOfTouches = 1
    pan.delegate = context.coordinator
    view.addGestureRecognizer(pan)
    let hold = UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.scrub))
    hold.minimumPressDuration = Self.holdDuration
    view.addGestureRecognizer(hold)
    return view
  }

  func updateUIView(_: UIView, context: Context) {
    context.coordinator.onChange = onChange
  }

  final class Coordinator: NSObject, UIGestureRecognizerDelegate {
    var onChange: (CGFloat?) -> Void

    init(onChange: @escaping (CGFloat?) -> Void) {
      self.onChange = onChange
    }

    nonisolated deinit {}

    @objc func scrub(_ recognizer: UIGestureRecognizer) {
      switch recognizer.state {
      case .began, .changed: onChange(recognizer.location(in: recognizer.view).x)
      default: onChange(nil)
      }
    }

    func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
      guard let pan = recognizer as? UIPanGestureRecognizer else { return true }
      let velocity = pan.velocity(in: pan.view)
      return abs(velocity.x) > abs(velocity.y)
    }
  }
}

/// The line as VoiceOver's audio graph reads it: days at their real distance.
struct ValueLineDescriptor: AXChartDescriptorRepresentable {
  let model: ValueLineModel
  let currencyCode: String?
  let summary: String

  private static let oneDay: TimeInterval = 86_400

  func makeChartDescriptor() -> AXChartDescriptor {
    let locale = MoneyFormatter.defaultLocale
    let first = model.points.first?.date ?? .now
    let offsets = model.points.map { $0.date.timeIntervalSince(first) / Self.oneDay }
    let labelled = model
    let xAxis = AXNumericDataAxisDescriptor(
      title: String(localized: "Date"), range: 0...max(offsets.last ?? 0, 1), gridlinePositions: []
    ) { labelled.label(for: first.addingTimeInterval($0 * Self.oneDay), locale: locale) }
    let currency = currencyCode
    let yAxis = AXNumericDataAxisDescriptor(
      title: String(localized: "Value"), range: model.domain, gridlinePositions: []
    ) { MoneyFormatter.string($0, currencyCode: currency, locale: locale) }
    let series = AXDataSeriesDescriptor(
      name: String(localized: "Value"),
      isContinuous: true,
      dataPoints: zip(offsets, model.points).map { AXDataPoint(x: $0, y: $1.value) })
    return AXChartDescriptor(
      title: String(localized: "Value over time"), summary: summary,
      xAxis: xAxis, yAxis: yAxis, additionalAxes: [], series: [series])
  }
}
