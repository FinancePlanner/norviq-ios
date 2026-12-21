import Foundation

// Cadence zones (`/v1/cadence/*`). Fields mirror the backend's
// internal/features/cadence/dto.go. Wire keys are camelCase already, so the
// shared decoder's convertFromSnakeCase leaves them as they are. Dates stay
// as the server's `yyyy-MM-dd` strings.

/// A Cadence zone. `unknown` absorbs any value a newer server adds, so an
/// older app never fails to decode.
public enum CadenceZoneKind: String, Codable, Sendable, CaseIterable {
    case x4
    case x3
    case x2
    case steady
    case extended
    case veryExtended = "very_extended"
    case insufficient
    case unknown

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = CadenceZoneKind(rawValue: raw) ?? .unknown
    }
}

/// One stored reading of one timeframe.
public struct CadenceZoneDTO: Codable, Sendable, Equatable {
    public let zone: CadenceZoneKind
    /// The zone after the fundamentals guard; what the app shows.
    public let cappedZone: CadenceZoneKind
    public let multiplier: Double
    public let guardReason: String?
    public let guardChecked: Bool
    public let periodEnd: String
    public let asOf: String
    public let close: Double
    public let trend: Double?
    public let distance: Double?
    public let percentile: Double?
    public let sampleCount: Int
    public let touchZone: CadenceZoneKind?
    public let ruleVersion: Int
    /// `valuation` or `trend`: which lens decided `zone`.
    public let basis: String?
    public let trendZone: CadenceZoneKind?
    public let trendPercentile: Double?
    public let valuationZone: CadenceZoneKind?
    public let valuationPercentile: Double?
    /// Rule version 3: a monthly reading on about 2 to 5.8 years of prices,
    /// its zone capped at 3x or Extended. Absent from older servers.
    public let shortHistory: Bool?
    /// Months of monthly price history behind the reading, also set on an
    /// insufficient one. Absent from older servers.
    public let historyMonths: Int?

    /// False when the server doesn't say.
    public var isShortHistory: Bool { shortHistory == true }

    public init(
        zone: CadenceZoneKind, cappedZone: CadenceZoneKind, multiplier: Double,
        guardReason: String?, guardChecked: Bool, periodEnd: String, asOf: String,
        close: Double, trend: Double?, distance: Double?, percentile: Double?,
        sampleCount: Int, touchZone: CadenceZoneKind?, ruleVersion: Int, basis: String?,
        trendZone: CadenceZoneKind?, trendPercentile: Double?,
        valuationZone: CadenceZoneKind?, valuationPercentile: Double?,
        shortHistory: Bool? = nil, historyMonths: Int? = nil
    ) {
        self.zone = zone
        self.cappedZone = cappedZone
        self.multiplier = multiplier
        self.guardReason = guardReason
        self.guardChecked = guardChecked
        self.periodEnd = periodEnd
        self.asOf = asOf
        self.close = close
        self.trend = trend
        self.distance = distance
        self.percentile = percentile
        self.sampleCount = sampleCount
        self.touchZone = touchZone
        self.ruleVersion = ruleVersion
        self.basis = basis
        self.trendZone = trendZone
        self.trendPercentile = trendPercentile
        self.valuationZone = valuationZone
        self.valuationPercentile = valuationPercentile
        self.shortHistory = shortHistory
        self.historyMonths = historyMonths
    }
}

/// A symbol in `/v1/cadence/zones`: its newest confirmed and forming monthly readings.
public struct CadenceListItemDTO: Codable, Sendable, Equatable, Identifiable {
    public var id: String { symbol }
    public let symbol: String
    public let status: String
    public let confirmed: CadenceZoneDTO?
    public let forming: CadenceZoneDTO?

    public init(symbol: String, status: String, confirmed: CadenceZoneDTO?, forming: CadenceZoneDTO?) {
        self.symbol = symbol
        self.status = status
        self.confirmed = confirmed
        self.forming = forming
    }
}

public struct CadenceHistoryPointDTO: Codable, Sendable, Equatable {
    public let periodEnd: String
    public let close: Double
    public let trend: Double?
    public let zone: CadenceZoneKind
    public let touchZone: CadenceZoneKind?
    public let basis: String?

    public init(
        periodEnd: String,
        close: Double,
        trend: Double?,
        zone: CadenceZoneKind,
        touchZone: CadenceZoneKind?,
        basis: String?
    ) {
        self.periodEnd = periodEnd
        self.close = close
        self.trend = trend
        self.zone = zone
        self.touchZone = touchZone
        self.basis = basis
    }
}

/// One valuation multiple behind a monthly reading.
public struct CadenceMultipleDTO: Codable, Sendable, Equatable {
    /// `pe`, `ps`, `pfcf` or `evEbitda`.
    public let metric: String
    /// `valid` or `undefined` (an undefined multiple ranks as most expensive).
    public let status: String
    public let value: Double?
    public let median: Double?
    public let percentile: Double?
    public let quarterEnd: String?

    public init(
        metric: String,
        status: String,
        value: Double?,
        median: Double?,
        percentile: Double?,
        quarterEnd: String?
    ) {
        self.metric = metric
        self.status = status
        self.value = value
        self.median = median
        self.percentile = percentile
        self.quarterEnd = quarterEnd
    }
}

/// Prices where each zone starts; nil when the zone is out of reach.
public struct CadencePriceLevelsDTO: Codable, Sendable, Equatable {
    public let x4: Double?
    public let x3: Double?
    public let x2: Double?
    public let extended: Double?
    public let veryExtended: Double?

    public init(x4: Double?, x3: Double?, x2: Double?, extended: Double?, veryExtended: Double?) {
        self.x4 = x4
        self.x3 = x3
        self.x2 = x2
        self.extended = extended
        self.veryExtended = veryExtended
    }
}

public struct CadenceValuationDTO: Codable, Sendable, Equatable {
    public let asOf: String?
    /// The multiples point in different directions.
    public let disagree: Bool
    public let multiples: [CadenceMultipleDTO]
    public let priceLevels: CadencePriceLevelsDTO

    public init(asOf: String?, disagree: Bool, multiples: [CadenceMultipleDTO], priceLevels: CadencePriceLevelsDTO) {
        self.asOf = asOf
        self.disagree = disagree
        self.multiples = multiples
        self.priceLevels = priceLevels
    }
}

/// One timeframe of the detail. A locked timeframe (a Pro one, for a free
/// user) carries only `locked == true`.
public struct CadenceTimeframeDTO: Codable, Sendable, Equatable {
    public let locked: Bool
    public let confirmed: CadenceZoneDTO?
    public let forming: CadenceZoneDTO?
    public let history: [CadenceHistoryPointDTO]?
    public let valuation: CadenceValuationDTO?
    /// Where each zone starts for the current reading, under whichever lens
    /// leads it. Absent from older servers.
    public let priceLevels: CadencePriceLevelsDTO?

    public init(
        locked: Bool,
        confirmed: CadenceZoneDTO?,
        forming: CadenceZoneDTO?,
        history: [CadenceHistoryPointDTO]?,
        valuation: CadenceValuationDTO?,
        priceLevels: CadencePriceLevelsDTO? = nil
    ) {
        self.locked = locked
        self.confirmed = confirmed
        self.forming = forming
        self.history = history
        self.valuation = valuation
        self.priceLevels = priceLevels
    }
}

/// The cut-offs in force, as percentiles (0.03 is the 3rd).
public struct CadenceRulesDTO: Codable, Sendable, Equatable {
    public let version: Int
    public let x4: Double
    public let x3: Double
    public let x2: Double
    public let extended: Double
    public let veryExtended: Double
    /// `valuation` or `trend`: the lens that leads.
    public let lens: String?

    public init(
        version: Int,
        x4: Double,
        x3: Double,
        x2: Double,
        extended: Double,
        veryExtended: Double,
        lens: String?
    ) {
        self.version = version
        self.x4 = x4
        self.x3 = x3
        self.x2 = x2
        self.extended = extended
        self.veryExtended = veryExtended
        self.lens = lens
    }
}

/// `/v1/cadence/zones/:symbol`. `status` is `pending` for a symbol the job
/// has not covered yet.
public struct CadenceStockDetailDTO: Codable, Sendable, Equatable {
    public let symbol: String
    public let status: String
    /// Keyed `W`, `M`, `Q`, `Y`.
    public let timeframes: [String: CadenceTimeframeDTO]
    public let rules: CadenceRulesDTO

    public init(symbol: String, status: String, timeframes: [String: CadenceTimeframeDTO], rules: CadenceRulesDTO) {
        self.symbol = symbol
        self.status = status
        self.timeframes = timeframes
        self.rules = rules
    }
}
