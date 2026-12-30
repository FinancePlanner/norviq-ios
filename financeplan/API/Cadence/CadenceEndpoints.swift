import AnyAPI
import Foundation
import StockPlanShared

// Cadence zones. Contract: StockPlanShared CadenceZoneDTOs; routes in the
// backend's internal/features/cadence/feature.go. Every route answers 404
// while Cadence is off, or for an account outside CADENCE_USER_ALLOWLIST.

/// The two lists `/v1/cadence/zones` serves.
enum CadenceListScope: String, Codable, Sendable, CaseIterable {
  case holdings
  case watchlist
}

nonisolated struct CadenceStatusResponse: Codable, Sendable {
  let enabled: Bool
}

nonisolated struct CadenceStatusEndpoint: Endpoint {
  typealias Response = CadenceStatusResponse
  var method: HTTPMethod { .get }
  var path: String { "/v1/cadence/status" }
  var decoder: JSONDecoder { .stockPlanShared }
  func asParameters() throws -> Parameters { [:] }
}

nonisolated struct CadenceZonesEndpoint: Endpoint {
  typealias Response = [CadenceListItemDTO]
  let scope: CadenceListScope
  var method: HTTPMethod { .get }
  var path: String { "/v1/cadence/zones" }
  var decoder: JSONDecoder { .stockPlanShared }
  func asParameters() throws -> Parameters { ["scope": scope.rawValue] }
}

nonisolated struct CadenceZoneDetailEndpoint: Endpoint {
  typealias Response = CadenceStockDetailDTO
  let symbol: String
  var method: HTTPMethod { .get }
  var path: String { "/v1/cadence/zones/\(Self.escape(symbol))" }
  var decoder: JSONDecoder { .stockPlanShared }
  func asParameters() throws -> Parameters { [:] }

  /// One path segment: a symbol never adds a path level or a query.
  static func escape(_ symbol: String) -> String {
    var allowed = CharacterSet.urlPathAllowed
    allowed.remove(charactersIn: "/?#")
    return symbol.addingPercentEncoding(withAllowedCharacters: allowed) ?? symbol
  }
}

/// The posts of several stocks: a text and, from the next two, an image each.
nonisolated struct CadenceShareSetEndpoint: Endpoint {
  typealias Response = CadenceShareSetDTO
  let symbols: [String]
  /// The language of the texts: `en` or `pt-PT`.
  let language: String
  var method: HTTPMethod { .get }
  var path: String { "/v1/cadence/share" }
  var decoder: JSONDecoder { .stockPlanShared }
  func asParameters() throws -> Parameters { ["symbols": symbols.joined(separator: ","), "lang": language] }
}

/// One stock's image, as PNG bytes.
nonisolated struct CadenceShareStockImageEndpoint: Endpoint {
  typealias Response = Data
  let symbol: String
  let shape: String
  let language: String
  var method: HTTPMethod { .get }
  var path: String { "/v1/cadence/share/stocks/\(CadenceZoneDetailEndpoint.escape(symbol))" }
  func asParameters() throws -> Parameters { ["shape": shape, "lang": language] }
}

/// One image with every stock of the set, as PNG bytes.
nonisolated struct CadenceShareOverviewEndpoint: Endpoint {
  typealias Response = Data
  let symbols: [String]
  let shape: String
  let language: String
  var method: HTTPMethod { .get }
  var path: String { "/v1/cadence/share/overview" }
  func asParameters() throws -> Parameters {
    ["symbols": symbols.joined(separator: ","), "shape": shape, "lang": language]
  }
}
