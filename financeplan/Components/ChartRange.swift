import Foundation

/// The one chart-range vocabulary shown to the user (DS 2.0): `1D 1W 1M 3M YTD 1Y 5Y ALL`.
///
/// Each API keeps its own wire values. A chart offers only the ranges its data
/// supports, and converts a choice with the failable mappings below.
enum ChartRange: String, CaseIterable, Identifiable, Sendable {
    case oneDay = "1D"
    case oneWeek = "1W"
    case oneMonth = "1M"
    case threeMonths = "3M"
    case ytd = "YTD"
    case oneYear = "1Y"
    case fiveYears = "5Y"
    case all = "ALL"

    var id: Self { self }
    var title: String { rawValue }

    /// YTD stays hidden until the portfolio API serves it.
    static let portfolio: [ChartRange] = [.oneWeek, .oneMonth, .threeMonths, .oneYear, .all]
    /// `PriceChartRange` has no YTD or ALL.
    static let asset: [ChartRange] = [.oneDay, .oneWeek, .oneMonth, .threeMonths, .oneYear, .fiveYears]
    static let crypto: [ChartRange] = [.oneDay, .oneWeek, .oneMonth, .threeMonths, .ytd, .oneYear, .all]
    /// A stock's page, which cuts one daily series itself.
    static let stock: [ChartRange] = [.oneMonth, .threeMonths, .ytd, .oneYear, .fiveYears]
}

// MARK: - Ranges over a daily series

extension ChartRange {
    /// A series whose first day is this far after a range's start still covers it:
    /// weekends and holidays have no close.
    private static let startSlackDays = 7

    /// The stock ranges the series reaches back far enough to draw, with at
    /// least two points of its own: one is not a line.
    static func covered(_ points: [ChartDataPoint], now: Date) -> [ChartRange] {
        guard let first = points.first?.date else { return [] }
        return stock.filter { range in
            guard let start = range.start(now: now),
                  let latest = PortfolioHeroModel.utcCalendar.date(byAdding: .day, value: startSlackDays, to: start)
            else { return false }
            return first <= latest && range.cut(points, now: now).count >= 2
        }
    }

    /// The points of the range, from a series in date order. The year to date
    /// starts at the last close of the year before, when the series has it.
    func cut(_ points: [ChartDataPoint], now: Date) -> [ChartDataPoint] {
        guard let start = start(now: now) else { return points }
        if self == .ytd, let close = points.lastIndex(where: { $0.date <= start }) {
            return Array(points[close...])
        }
        return points.filter { $0.date >= start }
    }

    /// The first UTC day of the range, counted back from `now`. For the year to
    /// date that is 31 December. Nil for `all`.
    private func start(now: Date) -> Date? {
        let calendar = PortfolioHeroModel.utcCalendar
        let today = calendar.startOfDay(for: now)
        func back(_ component: Calendar.Component, _ count: Int) -> Date? {
            calendar.date(byAdding: component, value: -count, to: today)
        }
        switch self {
        case .oneDay: return back(.day, 1)
        case .oneWeek: return back(.day, 7)
        case .oneMonth: return back(.month, 1)
        case .threeMonths: return back(.month, 3)
        case .ytd:
            return calendar.dateInterval(of: .year, for: today)
                .flatMap { calendar.date(byAdding: .day, value: -1, to: $0.start) }
        case .oneYear: return back(.year, 1)
        case .fiveYears: return back(.year, 5)
        case .all: return nil
        }
    }
}

// MARK: - Display range -> wire range

extension PortfolioScreen.TimeRange {
    init?(_ range: ChartRange) {
        switch range {
        case .oneDay: self = .day
        case .oneWeek: self = .week
        case .oneMonth: self = .month
        case .threeMonths: self = .threeMonths
        case .oneYear: self = .year
        case .all: self = .all
        case .ytd, .fiveYears: return nil
        }
    }
}

extension PriceChartRange {
    init?(_ range: ChartRange) {
        switch range {
        case .oneDay: self = .oneDay
        case .oneWeek: self = .oneWeek
        case .oneMonth: self = .oneMonth
        case .threeMonths: self = .threeMonths
        case .oneYear: self = .oneYear
        case .fiveYears: self = .fiveYears
        case .ytd, .all: return nil
        }
    }
}

extension CryptoChartRange {
    init?(_ range: ChartRange) {
        switch range {
        case .oneDay: self = .day
        case .oneWeek: self = .week
        case .oneMonth: self = .month
        case .threeMonths: self = .quarter
        case .ytd: self = .ytd
        case .oneYear: self = .year
        case .all: self = .allTime
        case .fiveYears: return nil
        }
    }
}

// MARK: - Wire range -> display range

extension ChartRange {
    init?(_ range: PortfolioScreen.TimeRange) {
        switch range {
        case .day: self = .oneDay
        case .week: self = .oneWeek
        case .month: self = .oneMonth
        case .threeMonths: self = .threeMonths
        case .year: self = .oneYear
        case .all: self = .all
        }
    }

    /// `1H` is outside the DS 2.0 vocabulary, so it has no display range.
    init?(_ range: PriceChartRange) {
        switch range {
        case .oneHour: return nil
        case .oneDay: self = .oneDay
        case .oneWeek: self = .oneWeek
        case .oneMonth: self = .oneMonth
        case .threeMonths: self = .threeMonths
        case .oneYear: self = .oneYear
        case .fiveYears: self = .fiveYears
        }
    }

    init?(_ range: CryptoChartRange) {
        switch range {
        case .hour: return nil
        case .day: self = .oneDay
        case .week: self = .oneWeek
        case .month: self = .oneMonth
        case .quarter: self = .threeMonths
        case .ytd: self = .ytd
        case .year: self = .oneYear
        case .allTime: self = .all
        }
    }
}
