import Foundation

/// One line of a post. `kind` is `title`, `zone`, `price`, `amount`, `share`,
/// `averagePrice`, `why` or `footer`; a newer server may send others.
public struct CadenceShareLineDTO: Codable, Sendable, Equatable {
    public let kind: String
    public let text: String
    /// The user's own figure: shown only once they ask for it.
    public let isPrivate: Bool

    public init(kind: String, text: String, isPrivate: Bool) {
        self.kind = kind
        self.text = text
        self.isPrivate = isPrivate
    }

    private enum CodingKeys: String, CodingKey {
        case kind, text
        case isPrivate = "private"
    }
}

/// One stock of the set, with the lines of its post in printing order.
public struct CadenceShareItemDTO: Codable, Sendable, Equatable {
    public let symbol: String
    public let name: String?
    public let zone: String
    /// `YYYY-MM-DD`.
    public let asOf: String
    public let lines: [CadenceShareLineDTO]

    public init(symbol: String, name: String?, zone: String, asOf: String, lines: [CadenceShareLineDTO]) {
        self.symbol = symbol
        self.name = name
        self.zone = zone
        self.asOf = asOf
        self.lines = lines
    }
}

/// A stock left out of the set. `reason` is `pending` or `unranked`.
public struct CadenceShareSkippedDTO: Codable, Sendable, Equatable {
    public let symbol: String
    public let reason: String

    public init(symbol: String, reason: String) {
        self.symbol = symbol
        self.reason = reason
    }
}

/// `GET /v1/cadence/share?symbols=A,B&lang=`.
public struct CadenceShareSetDTO: Codable, Sendable, Equatable {
    public let items: [CadenceShareItemDTO]
    public let skipped: [CadenceShareSkippedDTO]

    public init(items: [CadenceShareItemDTO], skipped: [CadenceShareSkippedDTO]) {
        self.items = items
        self.skipped = skipped
    }
}
