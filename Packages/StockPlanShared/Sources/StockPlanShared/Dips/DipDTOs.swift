import Foundation

// Dip Finder (`GET /v1/dips`). Wire keys are camelCase already, so the shared
// decoder's convertFromSnakeCase leaves them as they are. Dates stay as the
// server's `yyyy-MM-dd` strings. An item's optional keys are left out; the list's
// `asOf` and every distance are sent as null.

/// The answer of `/v1/dips`.
public struct DipListDTO: Codable, Sendable, Equatable {
    /// The newest day among the items; nil when no item is ready.
    public let asOf: String?
    public let items: [DipItemDTO]

    public init(asOf: String?, items: [DipItemDTO]) {
        self.asOf = asOf
        self.items = items
    }
}

/// The state of a symbol's row. `unknown` absorbs any value a newer server
/// adds, so an older app never fails to decode.
public enum DipStatus: String, Codable, Sendable {
    case ready
    case stale
    case waiting
    case unknown

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = DipStatus(rawValue: raw) ?? .unknown
    }
}

/// One symbol of the list.
public struct DipItemDTO: Codable, Sendable, Equatable {
    public let symbol: String
    public let stockId: String?
    public let name: String?
    public let status: DipStatus
    /// The day of `close`.
    public let asOf: String?
    public let close: Double?
    public let currency: String?
    /// Sessions of price history.
    public let sessions: Int
    public let distances: DipDistancesDTO
    public let trend: [Double]
    public let cadenceZone: CadenceZoneKind?

    public init(
        symbol: String, stockId: String?, name: String?, status: DipStatus, asOf: String?,
        close: Double?, currency: String?, sessions: Int, distances: DipDistancesDTO,
        trend: [Double], cadenceZone: CadenceZoneKind?
    ) {
        self.symbol = symbol
        self.stockId = stockId
        self.name = name
        self.status = status
        self.asOf = asOf
        self.close = close
        self.currency = currency
        self.sessions = sessions
        self.distances = distances
        self.trend = trend
        self.cadenceZone = cadenceZone
    }
}

/// The close against each reference, as a fraction (-0.05 is 5% below).
/// Nil when the server has no value for that reference.
public struct DipDistancesDTO: Codable, Sendable, Equatable {
    public let sma200: Double?
    public let sma100: Double?
    public let sma50: Double?
    public let sma10: Double?
    public let high52w: Double?
    public let d1: Double?
    public let w1: Double?
    public let m1: Double?
    public let m3: Double?
    public let m6: Double?
    public let y1: Double?

    public init(
        sma200: Double?, sma100: Double?, sma50: Double?, sma10: Double?, high52w: Double?,
        d1: Double?, w1: Double?, m1: Double?, m3: Double?, m6: Double?, y1: Double?
    ) {
        self.sma200 = sma200
        self.sma100 = sma100
        self.sma50 = sma50
        self.sma10 = sma10
        self.high52w = high52w
        self.d1 = d1
        self.w1 = w1
        self.m1 = m1
        self.m3 = m3
        self.m6 = m6
        self.y1 = y1
    }
}
