import Accessibility
import Foundation
import UIKit
import XCTest
@testable import financeplan

@MainActor
final class ValueLineModelTests: XCTestCase {
  private let unitedStates = Locale(identifier: "en_US")

  private func day(_ text: String) -> Date {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = TimeZone(identifier: "UTC")
    formatter.dateFormat = "yyyy-MM-dd"
    return formatter.date(from: text) ?? .distantPast
  }

  private func series(_ values: [(String, Double)]) -> [ChartDataPoint] {
    values.map { ChartDataPoint(date: day($0.0), value: $0.1) }
  }

  private var line: [ChartDataPoint] {
    series([("2026-12-01", 118), ("2026-12-02", 243), ("2026-12-03", 180)])
  }

  func testDomainPadsTheLineByEightPercentAndDoesNotStartAtZero() {
    let model = ValueLineModel(points: series([("2026-12-01", 17_000), ("2026-12-02", 19_000)]))

    XCTAssertEqual(model.domain.lowerBound, 16_840, accuracy: 0.001)
    XCTAssertEqual(model.domain.upperBound, 19_160, accuracy: 0.001)
    XCTAssertFalse(model.domain.contains(0))
  }

  func testAFlatSeriesIsPaddedByAShareOfItsValue() {
    func domain(_ value: Double) -> ClosedRange<Double> {
      ValueLineModel(points: series([("2026-12-01", value), ("2026-12-02", value)])).domain
    }

    XCTAssertEqual(domain(500).lowerBound, 460, accuracy: 0.001)
    XCTAssertEqual(domain(500).upperBound, 540, accuracy: 0.001)
    XCTAssertEqual(domain(0.003).lowerBound, 0.00276, accuracy: 0.000001)
    XCTAssertEqual(domain(0.003).upperBound, 0.00324, accuracy: 0.000001)
    XCTAssertEqual(domain(-20).lowerBound, -21.6, accuracy: 0.001)
    XCTAssertEqual(domain(-20).upperBound, -18.4, accuracy: 0.001)
    XCTAssertEqual(domain(0), 0...1)
  }

  func testTheAxisStaysAboveZeroWhenNoValueIsBelowIt() {
    XCTAssertEqual(ValueLineModel(points: series([("2026-12-01", 0.001), ("2026-12-02", 10)])).domain.lowerBound, 0)
    XCTAssertLessThan(ValueLineModel(points: series([("2026-12-01", -1), ("2026-12-02", 10)])).domain.lowerBound, -1)
  }

  func testTheMiddleDateIsADayOfTheSeries() {
    // A week of midnights and the live value in the evening.
    var points = series((24...30).map { ("2026-12-\($0)", Double($0)) })
    points.append(ChartDataPoint(date: day("2026-12-31").addingTimeInterval(19 * 3600 + 24 * 60), value: 31))
    let model = ValueLineModel(points: points)

    XCTAssertEqual(model.axisDates.count, 3)
    for date in model.axisDates {
      XCTAssertTrue(points.contains { $0.date == date }, "\(date) has no point")
    }
    XCTAssertEqual(model.axisDates[1], day("2026-12-28"))
  }

  func testAWeekendTakesItsRoomOnTheAxis() {
    // Thursday, Friday, Monday.
    let model = ValueLineModel(points: series([("2026-12-03", 1), ("2026-12-04", 2), ("2026-12-07", 3)]))
    let axis = model.dateDomain
    let friday = day("2026-12-04").timeIntervalSince(axis.lowerBound)

    XCTAssertEqual(friday / axis.upperBound.timeIntervalSince(axis.lowerBound), 0.25, accuracy: 0.0001)
  }

  func testOnePointSitsInsideTheDateAxis() {
    let model = ValueLineModel(points: series([("2026-12-03", 1)]))

    XCTAssertLessThan(model.dateDomain.lowerBound, day("2026-12-03"))
    XCTAssertGreaterThan(model.dateDomain.upperBound, day("2026-12-03"))
    XCTAssertEqual(model.axisDates, [day("2026-12-03")])
  }

  func testNearestPicksTheCloserDay() {
    let model = ValueLineModel(points: series([("2026-12-04", 1), ("2026-12-07", 2)]))

    XCTAssertEqual(model.nearest(to: day("2026-12-05"))?.value, 1)
    XCTAssertEqual(model.nearest(to: day("2026-12-06"))?.value, 2)
    XCTAssertEqual(model.nearest(to: day("2026-11-01"))?.value, 1)
    XCTAssertEqual(model.nearest(to: day("2027-02-01"))?.value, 2)
    XCTAssertNil(ValueLineModel(points: []).nearest(to: day("2026-12-05")))
  }

  func testMarkerStaysOnlyNearTheLine() {
    XCTAssertEqual(ValueLineModel(points: line, marker: 210).marker, 210)
    XCTAssertNil(ValueLineModel(points: line, marker: 1_200).marker)
    XCTAssertNil(ValueLineModel(points: line, marker: 20).marker)
    XCTAssertNil(ValueLineModel(points: line).marker)
  }

  func testLabelsCarryTheYearOnlyWhenTheLineCrossesNewYear() {
    let oneYear = ValueLineModel(points: series([("2026-01-05", 1), ("2026-12-30", 2)]))
    let twoYears = ValueLineModel(points: series([("2025-12-30", 1), ("2026-12-30", 2)]))

    XCTAssertEqual(oneYear.label(for: day("2026-12-30"), locale: unitedStates), "Dec 30")
    XCTAssertEqual(twoYears.label(for: day("2025-12-30"), locale: unitedStates), "Dec 30, 2025")
    XCTAssertEqual(twoYears.axisDates.first, day("2025-12-30"))
    XCTAssertEqual(twoYears.axisDates.last, day("2026-12-30"))
    XCTAssertEqual(twoYears.axisDates.count, 2)
  }

  func testOnlyTheEndsOfTheAxisCarryTheYear() {
    let model = ValueLineModel(points: series([("2025-12-30", 1), ("2026-06-30", 2), ("2026-12-30", 3)]))

    XCTAssertEqual(
      model.axisDates.map { model.axisLabel(for: $0, locale: unitedStates) },
      ["Dec 30, 2025", "Jun 30", "Dec 30, 2026"])
  }

  private func textWidth(_ size: UIContentSizeCategory) -> (String) -> CGFloat {
    let font = TypographyStyle(.nano).uiFont(compatibleWith: UITraitCollection(preferredContentSizeCategory: size))
    return { ($0 as NSString).size(withAttributes: [.font: font]).width }
  }

  func testDateLabelsNeverOverlapOnANarrowPhone() {
    let model = ValueLineModel(points: series([("2025-12-30", 17_000), ("2026-06-30", 18_000), ("2026-12-30", 19_000)]))
    let sizes: [UIContentSizeCategory] = [
      .large, .extraLarge, .extraExtraLarge, .extraExtraExtraLarge
    ]
    for locale in [unitedStates, Locale(identifier: "pt_PT")] {
      for size in sizes {
        let width = textWidth(size)
        // 375 points less the page's and the card's padding, and the money axis.
        let money = width(model.axisMoney(18_500, currencyCode: "USD", locale: locale))
        let plot = 375 - 64 - money - 8
        let labels = model.axisLabels(plotWidth: plot, locale: locale, width: width)
        XCTAssertEqual(labels.first?.date, model.axisDates.first, "\(locale.identifier) \(size.rawValue)")
        XCTAssertEqual(labels.last?.date, model.axisDates.last, "\(locale.identifier) \(size.rawValue)")
        for (left, right) in zip(labels, labels.dropFirst()) {
          XCTAssertLessThan(left.span.upperBound, right.span.lowerBound, "\(locale.identifier) \(size.rawValue)")
        }
      }
    }
  }

  func testTheMiddleDateGoesWhenItDoesNotFit() {
    let model = ValueLineModel(points: series([("2026-12-01", 1), ("2026-12-02", 2), ("2026-12-30", 3)]))
    let tenEach: (String) -> CGFloat = { _ in 40 }

    // The nearest day to the middle is the second, right next to the first.
    XCTAssertEqual(model.axisLabels(plotWidth: 300, locale: unitedStates, width: tenEach).count, 2)
    let even = ValueLineModel(points: series([("2026-12-01", 1), ("2026-12-15", 2), ("2026-12-30", 3)]))
    XCTAssertEqual(even.axisLabels(plotWidth: 300, locale: unitedStates, width: tenEach).count, 3)
    XCTAssertEqual(even.axisLabels(plotWidth: 100, locale: unitedStates, width: tenEach).count, 2)
    XCTAssertEqual(even.axisLabels(plotWidth: nil, locale: unitedStates, width: tenEach).count, 2)
  }

  func testTheCalloutSitsOnTheSideWithMoreRoom() {
    let model = ValueLineModel(points: series([("2026-12-01", 1), ("2026-12-10", 2), ("2026-12-30", 3)]))

    XCTAssertFalse(model.calloutLeads(day("2026-12-10")))
    XCTAssertTrue(model.calloutLeads(day("2026-12-30")))
  }

  func testASweepTicksAtMostTwelveTimes() {
    for count in [3, 12, 23, 30, 250, 1_300] {
      let points = (0..<count).map {
        ChartDataPoint(date: day("2020-01-01").addingTimeInterval(Double($0) * 86_400), value: 1)
      }
      let model = ValueLineModel(points: points)
      let ticks = Set(points.map(model.hapticBucket(for:))).count
      XCTAssertLessThanOrEqual(ticks, 12, "\(count) points")
      XCTAssertGreaterThanOrEqual(ticks, min(count, 6), "\(count) points")
    }
  }

  func testTheAudioGraphHasAShortTitleAndRealDistancesInTime() throws {
    let model = ValueLineModel(points: series([("2026-12-04", 1), ("2026-12-07", 2), ("2026-12-08", 3)]))
    let graph = ValueLineDescriptor(model: model, currencyCode: "USD", summary: "Up over a month")
      .makeChartDescriptor()

    XCTAssertEqual(graph.title, String(localized: "Value over time"))
    XCTAssertEqual(graph.summary, "Up over a month")
    XCTAssertTrue(graph.xAxis is AXNumericDataAxisDescriptor)
    XCTAssertEqual(graph.series.first?.dataPoints.map { ($0.xValue as NSObject).value(forKey: "number") as? Double }, [0, 3, 4])
  }

  func testDayLabelsDoNotMoveWithThePhonesTimeZone() {
    let saved = NSTimeZone.default
    defer { NSTimeZone.default = saved }

    for zone in ["America/Los_Angeles", "Pacific/Auckland"] {
      NSTimeZone.default = TimeZone(identifier: zone) ?? saved
      let midnight = day("2026-11-01")
      XCTAssertEqual(ValueLineModel.dayLabel(midnight, locale: unitedStates), "Nov 1", zone)
      XCTAssertEqual(ValueLineModel.dayLabel(midnight.addingTimeInterval(23 * 3600), locale: unitedStates), "Nov 1", zone)
    }
  }

  private func moneyAxis(_ low: Double, _ high: Double, currency: String? = "USD") -> (ticks: [Double], labels: [String]) {
    let model = ValueLineModel(points: series([("2026-12-01", low), ("2026-12-02", high)]))
    return (model.ticks, model.ticks.map { model.axisMoney($0, currencyCode: currency, locale: unitedStates) })
  }

  func testAxisLinesSitOnRoundStepsAndSayTheirValueExactly() {
    XCTAssertEqual(moneyAxis(17_000, 19_000).labels, ["$17K", "$17.5K", "$18K", "$18.5K", "$19K"])
    XCTAssertEqual(moneyAxis(100, 110).labels, ["$100", "$102", "$104", "$106", "$108", "$110"])
    XCTAssertEqual(moneyAxis(0.002, 0.004).labels, ["$0.0020", "$0.0025", "$0.0030", "$0.0035", "$0.0040"])
    XCTAssertEqual(moneyAxis(-50, 50).labels, ["\u{2212}$40", "\u{2212}$20", "$0", "$20", "$40"])
    XCTAssertEqual(moneyAxis(1_000_000, 1_500_000).labels, ["$1M", "$1.1M", "$1.2M", "$1.3M", "$1.4M", "$1.5M"])
    XCTAssertEqual(moneyAxis(101, 103).labels, ["$101.00", "$101.50", "$102.00", "$102.50", "$103.00"])
    XCTAssertEqual(
      moneyAxis(17_000, 19_000, currency: nil).labels.first, "17K\u{00A0}\u{2014}")
  }

  func testAxisStepsAreOneTwoOrFiveTimesATenAndGiveFourToSixLines() {
    for (low, high) in [(17_000.0, 19_000.0), (100, 110), (0.002, 0.004), (-50, 50), (1_000_000, 1_500_000)] {
      let ticks = moneyAxis(low, high).ticks
      XCTAssertTrue((4...6).contains(ticks.count), "\(low) to \(high): \(ticks)")
      guard ticks.count > 1 else { continue }
      let step = ticks[1] - ticks[0]
      let leading = step / pow(10, floor(log10(step) + 0.000001))
      XCTAssertTrue([1.0, 2, 5].contains { abs($0 - leading) < 0.0001 }, "step \(step)")
    }
    XCTAssertEqual(ValueLineModel(points: []).ticks, [])
  }
}
