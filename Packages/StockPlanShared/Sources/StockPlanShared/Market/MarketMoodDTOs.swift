import Foundation

// Market mood (`/v1/market/mood`): a 0-100 fear and greed reading of the US
// stock market, one per session. Fields mirror the backend's
// internal/features/marketmood/feature.go; its `history` is not read here.

/// `unknown` absorbs any band a newer server adds, so an older app never
/// fails to decode.
public enum MarketMoodBand: String, Codable, Sendable, CaseIterable {
    case extremeFear = "extreme_fear"
    case fear
    case neutral
    case greed
    case extremeGreed = "extreme_greed"
    case unknown

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = MarketMoodBand(rawValue: raw) ?? .unknown
    }
}

public struct MarketMoodResponse: Codable, Sendable, Equatable {
    /// `ready`, or `pending` with every other field absent.
    public let status: String
    public let score: Int?
    public let band: MarketMoodBand?
    /// The session the score is for, `yyyy-MM-dd`.
    public let asOf: String?
    public let comparisons: [MarketMoodComparison]?
    public let inputs: [MarketMoodInput]?

    public init(
        status: String, score: Int? = nil, band: MarketMoodBand? = nil, asOf: String? = nil,
        comparisons: [MarketMoodComparison]? = nil, inputs: [MarketMoodInput]? = nil
    ) {
        self.status = status
        self.score = score
        self.band = band
        self.asOf = asOf
        self.comparisons = comparisons
        self.inputs = inputs
    }
}

/// An earlier reading. One the server does not have is left out of the list.
public struct MarketMoodComparison: Codable, Sendable, Equatable {
    /// `previous_close`, `week`, `month` or `year`.
    public let period: String
    public let score: Int
    public let band: MarketMoodBand

    public init(period: String, score: Int, band: MarketMoodBand) {
        self.period = period
        self.score = score
        self.band = band
    }
}

/// One input, ranked 0-100 against its own last three years.
public struct MarketMoodInput: Codable, Sendable, Equatable {
    /// `trend`, `volatility`, `breadth`, `treasuries` or `junk`.
    public let key: String
    public let score: Int

    public init(key: String, score: Int) {
        self.key = key
        self.score = score
    }
}

/// `GET`/`PUT /v1/market/mood/notifications`.
public struct MarketMoodNotificationPreferences: Codable, Sendable, Equatable {
    public let enabled: Bool
    /// `en` or `pt-PT`.
    public let language: String

    public init(enabled: Bool, language: String) {
        self.enabled = enabled
        self.language = language
    }
}
