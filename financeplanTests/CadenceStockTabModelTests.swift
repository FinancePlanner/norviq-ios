import Foundation
import StockPlanShared
import XCTest
@testable import financeplan

final class CadenceStockTabModelTests: XCTestCase {
  private let enUS = Locale(identifier: "en_US")

  // MARK: Builders

  private func reading(
    zone: CadenceZoneKind = .x2,
    capped: CadenceZoneKind? = nil,
    percentile: Double? = 0.18,
    basis: String? = "valuation",
    sampleCount: Int = 120,
    guardReason: String? = nil,
    guardChecked: Bool = true,
    trendZone: CadenceZoneKind? = .steady,
    asOf: String = "2026-12-01",
    shortHistory: Bool? = nil,
    historyMonths: Int? = nil
  ) -> CadenceZoneDTO {
    CadenceZoneDTO(
      zone: zone, cappedZone: capped ?? zone, multiplier: 2, guardReason: guardReason,
      guardChecked: guardChecked, periodEnd: "2026-12-31", asOf: asOf, close: 300, trend: 280,
      distance: 0.07, percentile: percentile, sampleCount: sampleCount, touchZone: nil, ruleVersion: 2,
      basis: basis, trendZone: trendZone, trendPercentile: 0.6, valuationZone: zone,
      valuationPercentile: percentile, shortHistory: shortHistory, historyMonths: historyMonths
    )
  }

  private func multiple(
    _ metric: String = "pe",
    status: String = "valid",
    value: Double? = 19.8,
    median: Double? = 80.1,
    percentile: Double? = 0.02,
    quarterEnd: String? = "2026-09-30"
  ) -> CadenceMultipleDTO {
    CadenceMultipleDTO(
      metric: metric, status: status, value: value, median: median, percentile: percentile,
      quarterEnd: quarterEnd
    )
  }

  private func valuation(
    multiples: [CadenceMultipleDTO]? = nil,
    disagree: Bool = false,
    levels: CadencePriceLevelsDTO = CadencePriceLevelsDTO(
      x4: nil, x3: 310.5, x2: 355.2, extended: 612, veryExtended: 640.75
    )
  ) -> CadenceValuationDTO {
    CadenceValuationDTO(
      asOf: "2026-12-01", disagree: disagree, multiples: multiples ?? [multiple()], priceLevels: levels
    )
  }

  private func point(_ day: String, _ zone: CadenceZoneKind = .x2) -> CadenceHistoryPointDTO {
    CadenceHistoryPointDTO(periodEnd: day, close: 300, trend: 280, zone: zone, touchZone: nil, basis: "valuation")
  }

  private func detail(
    status: String = "ready",
    timeframe: String = "M",
    confirmed: CadenceZoneDTO? = nil,
    forming: CadenceZoneDTO?,
    history: [CadenceHistoryPointDTO]? = nil,
    valuation: CadenceValuationDTO? = nil,
    priceLevels: CadencePriceLevelsDTO? = nil,
    locked: Bool = false
  ) -> CadenceStockDetailDTO {
    let tf = CadenceTimeframeDTO(
      locked: locked, confirmed: confirmed, forming: forming,
      history: history ?? [point("2026-10-31"), point("2026-11-30")], valuation: valuation,
      priceLevels: priceLevels
    )
    return CadenceStockDetailDTO(
      symbol: "AAPL", status: status, timeframes: [timeframe: tf],
      rules: CadenceRulesDTO(version: 2, x4: 0.03, x3: 0.1, x2: 0.25, extended: 0.9, veryExtended: 0.97, lens: "valuation")
    )
  }

  private func model(_ detail: CadenceStockDetailDTO, timeframe: String = "M", calendar: Calendar = .current)
    -> CadenceStockTabModel {
    CadenceStockTabModel(detail: detail, timeframe: timeframe, locale: enUS, calendar: calendar)
  }

  // MARK: Headline wording

  func testValuationLowPercentileReadsLowerThan() {
    let m = model(detail(forming: reading(percentile: 0.18)))
    XCTAssertEqual(m.headline?.comparison, "Lower than 82% of the last 10 years on valuation")
    XCTAssertEqual(m.headline?.basisLabel, "On valuation")
  }

  func testValuationHighPercentileReadsHigherThan() {
    let m = model(detail(forming: reading(zone: .extended, percentile: 0.86)))
    XCTAssertEqual(m.headline?.comparison, "Higher than 86% of the last 10 years on valuation")
  }

  func testTrendBasisUsesFifteenYearsAndTrendWording() {
    let m = model(detail(forming: reading(percentile: 0.18, basis: "trend", sampleCount: 180)))
    XCTAssertEqual(m.headline?.comparison, "Lower than 82% of the last 15 years against its price trend")
    XCTAssertEqual(m.headline?.basisLabel, "Based on price trend")
  }

  func testYearsComeFromTheSampleCount() {
    let monthly = model(detail(forming: reading(percentile: 0.18, sampleCount: 110)))
    XCTAssertEqual(monthly.headline?.comparison, "Lower than 82% of the last 9 years on valuation")
    // The 10-year window holds about 119-120 month-ends; that is ten years.
    let mature = model(detail(forming: reading(percentile: 0.18, sampleCount: 119)))
    XCTAssertEqual(mature.headline?.comparison, "Lower than 82% of the last 10 years on valuation")
    let weekly = model(
      detail(timeframe: "W", forming: reading(percentile: 0.18, basis: "trend", sampleCount: 520)),
      timeframe: "W"
    )
    XCTAssertEqual(weekly.headline?.comparison, "Lower than 82% of the last 10 years against its price trend")
  }

  func testPercentileEdges() {
    XCTAssertEqual(
      model(detail(forming: reading(percentile: 0.5))).headline?.comparison,
      "Higher than 50% of the last 10 years on valuation"
    )
    XCTAssertEqual(
      model(detail(forming: reading(zone: .x4, percentile: 0))).headline?.comparison,
      "Lowest of the last 10 years on valuation"
    )
    XCTAssertEqual(
      model(detail(forming: reading(zone: .veryExtended, percentile: 1))).headline?.comparison,
      "Highest of the last 10 years on valuation"
    )
    XCTAssertNil(model(detail(forming: reading(percentile: nil))).headline?.comparison)
  }

  func testExplanationSaysWhatEachZoneMeansAndNamesTheLens() {
    let zones: [CadenceZoneKind] = [.x4, .x3, .x2, .steady, .extended, .veryExtended]
    XCTAssertEqual(
      zones.map { model(detail(forming: reading(zone: $0, basis: "trend"))).headline?.explanation },
      [
        "Very low against its own price trend", "Low against its own price trend",
        "A little low against its own price trend", "In its usual range",
        "High against its own price trend", "Very high against its own price trend"
      ]
    )
    XCTAssertEqual(
      zones.map { model(detail(forming: reading(zone: $0))).headline?.explanation },
      [
        "Very low against its own past valuation", "Low against its own past valuation",
        "A little low against its own past valuation", "In its usual range",
        "High against its own past valuation", "Very high against its own past valuation"
      ]
    )
  }

  /// Held at Steady from 3x is not "in its usual range"; the guard note says why.
  func testNoExplanationForAGuardedOrUnrankedReading() {
    let guarded = reading(zone: .x3, capped: .steady, guardReason: "fundamentals_weakening")
    XCTAssertNil(model(detail(forming: guarded)).headline?.explanation)
    XCTAssertNotNil(model(detail(forming: guarded)).headline?.guardNote)
    XCTAssertNil(model(detail(forming: reading(percentile: nil))).headline?.explanation)
    XCTAssertNil(model(detail(forming: reading(zone: .insufficient))).headline?.explanation)
    XCTAssertNil(model(detail(forming: reading(zone: .unknown))).headline?.explanation)
  }

  func testUnknownZoneGetsTheNoHistoryStyleAndNoGold() {
    let m = model(detail(forming: reading(zone: .unknown)))
    XCTAssertEqual(m.headline?.kind, .unknown)
    XCTAssertEqual(m.headline?.isGolden, false)
  }

  // MARK: Short history (rule version 3)

  private func short(_ percentile: Double?, basis: String = "trend", months: Int? = 54) -> CadenceZoneDTO {
    reading(
      zone: .x3, percentile: percentile, basis: basis, sampleCount: 40, shortHistory: true, historyMonths: months
    )
  }

  func testShortHistoryRanksAgainstItsOwnYears() {
    let m = model(detail(forming: short(0.22)))
    XCTAssertEqual(m.headline?.comparison, "Lower than 78% of its 4.5 years of history against its price trend")
    XCTAssertEqual(m.headline?.basisLabel, "Based on price trend · Short history")
    XCTAssertEqual(m.headline?.isShortHistory, true)
  }

  func testShortHistoryEveryWording() {
    XCTAssertEqual(
      model(detail(forming: short(0))).headline?.comparison,
      "Lowest of its 4.5 years of history against its price trend"
    )
    XCTAssertEqual(
      model(detail(forming: short(0.8))).headline?.comparison,
      "Higher than 80% of its 4.5 years of history against its price trend"
    )
    XCTAssertEqual(
      model(detail(forming: short(1))).headline?.comparison,
      "Highest of its 4.5 years of history against its price trend"
    )
    let valuation = model(detail(forming: short(0.22, basis: "valuation")))
    XCTAssertEqual(valuation.headline?.comparison, "Lower than 78% of its 4.5 years of history on valuation")
    XCTAssertEqual(valuation.headline?.basisLabel, "On valuation · Short history")
    XCTAssertNil(model(detail(forming: short(nil))).headline?.comparison)
  }

  func testShortHistoryYearsUseOneDecimalAndTheLocale() {
    XCTAssertEqual(CadenceStockTabModel.historyYears(months: 29, locale: enUS), "2.4")
    XCTAssertEqual(CadenceStockTabModel.historyYears(months: 60, locale: enUS), "5.0")
    XCTAssertEqual(CadenceStockTabModel.historyYears(months: 54, locale: Locale(identifier: "pt_PT")), "4,5")
  }

  func testShortHistoryWithoutMonthsKeepsTheWindowWordingButStillSaysShort() {
    let m = model(detail(forming: short(0.22, months: nil)))
    XCTAssertEqual(m.headline?.comparison, "Lower than 78% of the last 3 years against its price trend")
    XCTAssertEqual(m.headline?.basisLabel, "Based on price trend · Short history")
  }

  func testFullHistoryIsNotShort() {
    let m = model(detail(forming: reading(percentile: 0.18, shortHistory: false, historyMonths: 200)))
    XCTAssertEqual(m.headline?.comparison, "Lower than 82% of the last 10 years on valuation")
    XCTAssertEqual(m.headline?.basisLabel, "On valuation")
    XCTAssertEqual(m.headline?.isShortHistory, false)
  }

  // MARK: Under the floor

  func testMonthlyUnderTheFloorSaysHowMuchHistoryThereIs() {
    let m = model(detail(forming: reading(zone: .insufficient, percentile: nil, historyMonths: 18)))
    XCTAssertEqual(m.state, .noReading)
    XCTAssertEqual(m.noReadingNote, "AAPL has 18 months of price history. Cadence places a stock after 24.")
    XCTAssertNil(m.headline)
  }

  /// A gap in the prices can leave a long-listed stock insufficient; it
  /// must never read "has 120 months … after 24".
  func testInsufficientAtOrAboveTheFloorKeepsTheOldReading() {
    for months in [24, 120] {
      let m = model(detail(forming: reading(zone: .insufficient, percentile: nil, historyMonths: months)))
      XCTAssertEqual(m.state, .ready, "\(months) months")
      XCTAssertNil(m.noReadingNote)
    }
    XCTAssertEqual(
      model(detail(forming: reading(zone: .insufficient, percentile: nil, historyMonths: 23))).state, .noReading
    )
  }

  func testInsufficientWithoutMonthsKeepsTheOldReading() {
    let m = model(detail(forming: reading(zone: .insufficient, percentile: nil)))
    XCTAssertEqual(m.state, .ready)
    XCTAssertNil(m.noReadingNote)
  }

  func testOtherTimeframesNeverGetTheMonthlyFloorLine() {
    let m = model(
      detail(timeframe: "W", forming: reading(zone: .insufficient, percentile: nil, historyMonths: 18)),
      timeframe: "W"
    )
    XCTAssertEqual(m.state, .ready)
    XCTAssertNil(m.noReadingNote)
  }

  func testNoReadingWithoutAReadingKeepsTheGenericLine() {
    let m = model(detail(forming: nil))
    XCTAssertEqual(m.state, .noReading)
    XCTAssertNil(m.noReadingNote)
  }

  // MARK: Which reading leads

  func testFormingLeadsAndTheCappedZoneDrivesTheBadge() {
    let m = model(
      detail(
        confirmed: reading(zone: .x2),
        forming: reading(zone: .x4, capped: .steady, guardReason: "fundamentals_weakening")
      )
    )
    XCTAssertEqual(m.headline?.kind, .steady)
    XCTAssertEqual(m.headline?.isGolden, false)
    XCTAssertEqual(m.headline?.previousNote, "Last month closed in 2x")
  }

  func testConfirmedLeadsWhenNothingIsForming() {
    let m = model(detail(confirmed: reading(zone: .x3), forming: nil))
    XCTAssertEqual(m.headline?.kind, .x3)
    XCTAssertEqual(m.headline?.isGolden, true)
    XCTAssertNil(m.headline?.previousNote)
  }

  func testNoPreviousNoteWhenTheZoneIsTheSame() {
    let m = model(detail(confirmed: reading(zone: .x2), forming: reading(zone: .x2)))
    XCTAssertNil(m.headline?.previousNote)
  }

  func testOtherTimeframesUseTheirOwnPeriodWord() {
    let m = model(
      detail(timeframe: "Q", confirmed: reading(zone: .x3), forming: reading(zone: .x2)),
      timeframe: "Q"
    )
    XCTAssertEqual(m.headline?.previousNote, "Last quarter closed in 3x")
  }

  // MARK: Guards

  func testGuardReasonsReadAsSentencesNotKeys() {
    let weak = model(detail(forming: reading(zone: .x3, capped: .steady, guardReason: "fundamentals_weakening")))
    XCTAssertEqual(weak.headline?.guardNote, "Held at Steady: revenue and free cash flow are both falling.")
    let bull = model(detail(forming: reading(zone: .x3, capped: .steady, guardReason: "above_bull_range")))
    XCTAssertEqual(bull.headline?.guardNote, "Held at Steady: the price is above your bull case.")
    let future = model(detail(forming: reading(zone: .x3, capped: .steady, guardReason: "some_new_guard")))
    XCTAssertEqual(future.headline?.guardNote, "Held at Steady by a safety check.")
    XCTAssertNil(model(detail(forming: reading())).headline?.guardNote)
  }

  func testUncheckedGuardIsSaidOnlyWhereItCouldHaveCapped() {
    let golden = model(detail(forming: reading(zone: .x4, guardChecked: false)))
    XCTAssertEqual(golden.headline?.guardUncheckedNote, "The revenue and free cash flow check couldn't run for this stock.")
    XCTAssertEqual(golden.headline?.isGolden, true)
    let extended = model(detail(forming: reading(zone: .extended, guardChecked: false)))
    XCTAssertNil(extended.headline?.guardUncheckedNote)
  }

  // MARK: States

  func testPendingSymbolIsNotCovered() {
    let pending = detail(status: "pending", forming: nil, history: [])
    XCTAssertEqual(model(pending).state, .notCovered)
    XCTAssertNil(model(pending).headline)
  }

  func testMissingTimeframeOrEmptyReadingsHaveNoReading() {
    let noMonth = detail(timeframe: "W", forming: reading())
    XCTAssertEqual(model(noMonth, timeframe: "M").state, .noReading)
    let empty = detail(forming: nil)
    XCTAssertEqual(model(empty).state, .noReading)
  }

  /// Second-lowest of 780 weeks rounds to 100%, but it is not the lowest:
  /// only the very bottom and top get the superlative.
  func testOnlyTheVeryBottomOrTopIsLowestOrHighest() {
    XCTAssertEqual(
      model(detail(forming: reading(zone: .x4, percentile: 0.001))).headline?.comparison,
      "Lower than 99% of the last 10 years on valuation"
    )
    XCTAssertEqual(
      model(detail(forming: reading(zone: .veryExtended, percentile: 0.999))).headline?.comparison,
      "Higher than 99% of the last 10 years on valuation"
    )
  }

  func testAMultipleNearItsLowIsCheaperThan99Percent() {
    let m = model(detail(forming: reading(), valuation: valuation(multiples: [multiple(percentile: 0.002)])))
    XCTAssertEqual(m.reasons.first?.text, "19.8 · 10-year median 80.1 · cheaper than 99%")
  }

  /// The server names a guard whenever it fires, even when the zone was
  /// already Steady or above; the note only belongs where it held the zone.
  func testGuardNoteOnlyWhereTheGuardChangedTheZone() {
    let extended = model(detail(forming: reading(zone: .extended, guardReason: "above_bull_range")))
    XCTAssertNil(extended.headline?.guardNote)
    let steady = model(detail(forming: reading(zone: .steady, guardReason: "fundamentals_weakening")))
    XCTAssertNil(steady.headline?.guardNote)
  }

  /// A new Pro user whose cached answer still says locked waits for the
  /// plan to update instead of being offered Pro again.
  func testLockedTimeframeForAProUserIsUpdatingThePlan() {
    let m = CadenceStockTabModel(
      detail: detail(timeframe: "W", forming: nil, locked: true), timeframe: "W", isPro: true, locale: enUS
    )
    XCTAssertEqual(m.state, .updatingPlan)
    XCTAssertNil(m.headline)
  }

  func testLockedTimeframe() {
    let m = model(detail(timeframe: "W", forming: nil, locked: true), timeframe: "W")
    XCTAssertTrue(m.isLocked)
    XCTAssertEqual(m.state, .locked)
    XCTAssertNil(m.headline)
  }

  // MARK: Valuation blocks

  /// The valuation levels hold only on a valuation basis; without the
  /// timeframe's own levels (an older server) a trend reading has none.
  func testTrendBasisHidesReasonsValuationLevelsAndTheTrendBadge() {
    let m = model(detail(forming: reading(basis: "trend", sampleCount: 180), valuation: valuation()))
    XCTAssertTrue(m.reasons.isEmpty)
    XCTAssertTrue(m.levels.isEmpty)
    XCTAssertNil(m.trendBadge)
    XCTAssertNil(m.disagreeNote)
  }

  func testValuationBasisShowsTheTrendBadge() {
    let m = model(detail(forming: reading(trendZone: .steady), valuation: valuation()))
    XCTAssertEqual(m.trendBadge, .steady)
  }

  func testValidMultipleText() {
    let m = model(
      detail(
        forming: reading(),
        valuation: valuation(multiples: [multiple(), multiple("ps", value: 7.26, median: 6, percentile: 0.7)])
      )
    )
    XCTAssertEqual(m.reasons.map(\.label), ["P/E", "P/S"])
    XCTAssertEqual(m.reasons.first?.text, "19.8 · 10-year median 80.1 · cheaper than 98%")
    XCTAssertEqual(m.reasons.last?.text, "7.3 · 10-year median 6.0 · pricier than 70%")
  }

  func testUndefinedMultipleReadsAsPricey() {
    let m = model(
      detail(
        forming: reading(),
        valuation: valuation(multiples: [multiple("pfcf", status: "undefined", value: nil, median: 25, percentile: 1)])
      )
    )
    XCTAssertEqual(m.reasons.first?.label, "P/FCF")
    XCTAssertEqual(m.reasons.first?.text, "Not meaningful now (counted as pricey)")
  }

  func testUnknownMetricKeepsItsName() {
    let m = model(detail(forming: reading(), valuation: valuation(multiples: [multiple("peg")])))
    XCTAssertEqual(m.reasons.first?.label, "PEG")
  }

  func testStaleMultipleShowsItsQuarter() {
    let m = model(
      detail(
        forming: reading(),
        valuation: valuation(multiples: [multiple(quarterEnd: "2026-03-31"), multiple("ps", quarterEnd: "2026-09-30")])
      )
    )
    XCTAssertEqual(m.reasons.first?.staleNote, "Last quarter: Mar 2026")
    XCTAssertNil(m.reasons.last?.staleNote)
  }

  func testDisagreementNote() {
    let m = model(detail(forming: reading(), valuation: valuation(disagree: true)))
    XCTAssertEqual(m.disagreeNote, "The multiples disagree. Read each one.")
  }

  func testNilLevelsAreDropped() {
    let m = model(detail(forming: reading(), valuation: valuation()))
    XCTAssertEqual(m.levels.map(\.kind), [.x3, .x2, .extended, .veryExtended])
    XCTAssertEqual(m.levels.map(\.isUpper), [false, false, true, true])
    XCTAssertEqual(m.levels.first?.price, 310.5)
  }

  func testTrendBasisShowsTheTimeframeLevels() {
    let m = model(
      detail(
        forming: reading(basis: "trend", sampleCount: 180),
        valuation: valuation(),
        priceLevels: CadencePriceLevelsDTO(x4: 240, x3: 255.5, x2: 270, extended: 330.25, veryExtended: 350)
      )
    )
    XCTAssertEqual(m.levels.map(\.kind), [.x4, .x3, .x2, .extended, .veryExtended])
    XCTAssertEqual(m.levels.map(\.price), [240, 255.5, 270, 330.25, 350])
    XCTAssertTrue(m.reasons.isEmpty)
  }

  func testTimeframeLevelsBeatTheValuationOnes() {
    let m = model(
      detail(
        forming: reading(),
        valuation: valuation(),
        priceLevels: CadencePriceLevelsDTO(x4: nil, x3: 301, x2: 340, extended: nil, veryExtended: nil)
      )
    )
    XCTAssertEqual(m.levels.map(\.kind), [.x3, .x2])
    XCTAssertEqual(m.levels.map(\.price), [301, 340])
  }

  func testAllNilTimeframeLevelsShowNone() {
    let m = model(
      detail(
        forming: reading(basis: "trend", sampleCount: 180),
        priceLevels: CadencePriceLevelsDTO(x4: nil, x3: nil, x2: nil, extended: nil, veryExtended: nil)
      )
    )
    XCTAssertTrue(m.levels.isEmpty)
  }

  // MARK: Chart

  func testChartNeedsTwoPoints() {
    XCTAssertEqual(model(detail(forming: reading(), history: [])).chartState, .empty)
    XCTAssertEqual(model(detail(forming: reading(), history: [point("2026-11-30")])).chartState, .empty)
    XCTAssertEqual(model(detail(forming: reading())).chartState, .ready)
  }

  /// History carries the raw zone; a guard-capped reading must not show 4x
  /// on the chart while the headline says Steady.
  func testChartUsesTheCappedZoneForTheCurrentReadings() throws {
    let capped = reading(zone: .x4, capped: .steady, guardReason: "fundamentals_weakening")
    let m = model(
      detail(forming: capped, history: [point("2026-11-30", .x2), point("2026-12-31", .x4)])
    )
    XCTAssertEqual(m.chartPoints.map(\.zone), [.x2, .steady])
  }

  func testHistoryDatesStayOnTheirCalendarDay() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
    let m = model(detail(forming: reading(), history: [point("2026-11-30"), point("2026-10-31")]), calendar: calendar)
    let first = try XCTUnwrap(m.chartPoints.first)
    XCTAssertEqual(calendar.component(.month, from: first.date), 10)
    XCTAssertEqual(calendar.component(.day, from: first.date), 31)
  }
}
