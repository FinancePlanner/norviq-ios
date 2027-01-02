import Foundation

/// What the forecast assumes about a stock, by the same rules as the API.
nonisolated enum ForecastAssumptions {
    /// The P/E that projected prices are worked out with: a tenth around the
    /// P/E on expected earnings. The trailing one is far higher after a weak
    /// year, so it stands in only where there is no expected one.
    static func peRange(forward: Double?, trailing: Double?) -> (low: Double, high: Double) {
        let pe = [forward, trailing].compactMap(\.self).first { $0 > 0 } ?? 20
        let low = max(pe * 0.9, 8)
        return (low, max(pe * 1.1, low + 1))
    }

    /// The same range in a better or worse case.
    static func peRange(_ range: (low: Double, high: Double), shiftedBy shift: Double) -> (low: Double, high: Double) {
        let low = max(range.low + shift, 8)
        return (low, max(range.high + shift, low + 1))
    }

    /// The margin the forecast starts from. A loss counts as a small profit:
    /// prices cannot be worked out from one.
    static func baseNetMargin(reported: Double?, firstProjected: Double) -> Double {
        max(reported ?? firstProjected, 0.05)
    }

    /// The net margin some years ahead: a point more each year, up to the
    /// terminal margin. A company that earns more than that keeps its margin.
    static func netMargin(current: Double, terminal: Double, yearsAhead: Int) -> Double {
        min(current + Double(yearsAhead) * 0.01, max(terminal, 0.08, current))
    }
}
