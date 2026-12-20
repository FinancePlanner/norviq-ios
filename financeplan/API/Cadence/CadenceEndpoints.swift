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
