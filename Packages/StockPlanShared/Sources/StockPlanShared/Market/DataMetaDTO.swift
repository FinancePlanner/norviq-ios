import Foundation

// Where one section of data comes from and how fresh it is. It travels per
// section, not per response, and the server decides `stale`.

/// How often a source publishes. `unknown` absorbs any cadence a newer server
/// adds, so an older app never fails to decode.
public enum DataCadence: String, Codable, Sendable {
    case intraday
    case daily
    case twiceMonthly = "twice-monthly"
    case monthly
    case quarterly
    /// Data that does not change on a schedule.
    case fixed = "static"
    case unknown

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = DataCadence(rawValue: raw) ?? .unknown
    }
}

public struct DataMeta: Codable, Sendable, Equatable {
    public let source: String
    public let sourceUrl: String?
    /// The date the figures are for, `yyyy-MM-dd`.
    public let asOf: String
    /// When the server last refreshed them, RFC 3339.
    public let updatedAt: String
    public let cadence: DataCadence
    public private(set) var stale: Bool
    public let notice: String?

    public init(
        source: String, sourceUrl: String? = nil, asOf: String, updatedAt: String,
        cadence: DataCadence, stale: Bool, notice: String? = nil
    ) {
        self.source = source
        self.sourceUrl = sourceUrl
        self.asOf = asOf
        self.updatedAt = updatedAt
        self.cadence = cadence
        self.stale = stale
        self.notice = notice
    }

    /// For a refresh that failed while the last values stay on screen.
    public var asStale: DataMeta {
        var copy = self
        copy.stale = true
        return copy
    }
}
