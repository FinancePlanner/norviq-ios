import XCTest
@testable import financeplan

@MainActor
final class ChartRangeTests: XCTestCase {
    func testPortfolioRangesMapToTimeRange() {
        for range in ChartRange.portfolio {
            XCTAssertNotNil(PortfolioScreen.TimeRange(range), "\(range)")
        }
        XCTAssertNil(PortfolioScreen.TimeRange(.ytd))
        XCTAssertNil(PortfolioScreen.TimeRange(.fiveYears))
    }

    func testAssetRangesMapToPriceChartRange() {
        for range in ChartRange.asset {
            XCTAssertNotNil(PriceChartRange(range), "\(range)")
        }
        XCTAssertNil(PriceChartRange(.ytd))
        XCTAssertNil(PriceChartRange(.all))
    }

    func testCryptoRangesMapToCryptoChartRange() {
        for range in ChartRange.crypto {
            XCTAssertNotNil(CryptoChartRange(range), "\(range)")
        }
        XCTAssertNil(CryptoChartRange(.fiveYears))
    }

    func testWireValuesAreUnchanged() {
        XCTAssertEqual(PriceChartRange(.oneWeek)?.rawValue, "1W")
        XCTAssertEqual(PortfolioScreen.TimeRange(.all)?.rawValue, "ALL")
        XCTAssertEqual(CryptoChartRange(.all), .allTime)
    }

    func testReverseMappingRoundTrips() {
        for range in ChartRange.asset {
            XCTAssertEqual(PriceChartRange(range).flatMap(ChartRange.init), range)
        }
        for range in ChartRange.crypto {
            XCTAssertEqual(CryptoChartRange(range).flatMap(ChartRange.init), range)
        }
        for range in ChartRange.portfolio {
            XCTAssertEqual(PortfolioScreen.TimeRange(range).flatMap(ChartRange.init), range)
        }
        XCTAssertNil(ChartRange(PriceChartRange.oneHour))
        XCTAssertNil(ChartRange(CryptoChartRange.hour))
    }

    func testDisplayVocabulary() {
        XCTAssertEqual(
            ChartRange.allCases.map(\.title),
            ["1D", "1W", "1M", "3M", "YTD", "1Y", "5Y", "ALL"]
        )
    }

    // MARK: - Ranges over a daily series

    private func day(_ text: String) -> Date {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.date(from: text) ?? .distantPast
    }

    private func points(_ days: [String]) -> [ChartDataPoint] {
        days.map { ChartDataPoint(date: day($0), value: 1) }
    }

    /// A point a day, both ends included.
    private func daily(_ first: String, _ last: String) -> [ChartDataPoint] {
        stride(from: day(first), through: day(last), by: 86_400).map { ChartDataPoint(date: $0, value: 1) }
    }

    /// Mid-afternoon, so the rules cannot depend on the hour.
    private var now: Date { day("2026-12-30").addingTimeInterval(15 * 3600) }

    func testStockRangesCoveredByTheSeries() {
        XCTAssertEqual(ChartRange.stock, [.oneMonth, .threeMonths, .ytd, .oneYear, .fiveYears])
        XCTAssertEqual(ChartRange.covered(daily("2021-12-30", "2026-12-30"), now: now), ChartRange.stock)
        XCTAssertEqual(ChartRange.covered(daily("2026-05-01", "2026-12-30"), now: now), [.oneMonth, .threeMonths])
        XCTAssertEqual(ChartRange.covered([], now: now), [])
    }

    func testAFirstPointUpToSevenDaysLateStillCoversARange() {
        // One month back is 30 November.
        XCTAssertEqual(ChartRange.covered(daily("2026-12-07", "2026-12-30"), now: now), [.oneMonth])
        XCTAssertEqual(ChartRange.covered(daily("2026-12-08", "2026-12-30"), now: now), [])
        // The year's range starts at the close of 31 December.
        XCTAssertTrue(ChartRange.covered(daily("2026-01-07", "2026-12-30"), now: now).contains(.ytd))
        XCTAssertFalse(ChartRange.covered(daily("2026-01-08", "2026-12-30"), now: now).contains(.ytd))
    }

    func testCutKeepsTheDaysOfTheRange() {
        let series = points(["2025-12-30", "2025-12-31", "2026-01-02", "2026-11-27", "2026-11-30", "2026-12-30"])
        func days(_ range: ChartRange) -> [Date] { range.cut(series, now: now).map(\.date) }

        XCTAssertEqual(days(.ytd).first, day("2025-12-31"))
        XCTAssertEqual(days(.ytd).count, 5)
        XCTAssertEqual(days(.oneMonth), [day("2026-11-30"), day("2026-12-30")])
        XCTAssertEqual(days(.all), series.map(\.date))
        // With no close before the new year, the line starts with what there is.
        XCTAssertEqual(ChartRange.ytd.cut(points(["2026-01-02"]), now: now).map(\.date), [day("2026-01-02")])
    }

    func testOnNewYearsDayTheYearToDateHasNothingToDrawYet() {
        let series = daily("2025-12-01", "2026-12-31")
        let newYear = day("2027-01-01").addingTimeInterval(15 * 3600)

        XCTAssertEqual(ChartRange.ytd.cut(series, now: newYear).map(\.date), [day("2026-12-31")])
        XCTAssertFalse(ChartRange.covered(series, now: newYear).contains(.ytd))
        XCTAssertTrue(ChartRange.covered(series, now: newYear).contains(.oneYear))

        // With the first close of the year there are two days, and a line.
        let later = day("2027-01-04")
        let longer = series + points(["2027-01-04"])
        XCTAssertEqual(ChartRange.ytd.cut(longer, now: later).map(\.date), [day("2026-12-31"), later])
        XCTAssertTrue(ChartRange.covered(longer, now: later).contains(.ytd))
    }

    func testAShareThatStoppedTradingCoversNothingItCannotDraw() {
        XCTAssertEqual(ChartRange.covered(daily("2020-01-02", "2024-03-01"), now: now), [.fiveYears])
    }
}
