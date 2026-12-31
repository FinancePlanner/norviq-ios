import AnyAPI
import Foundation
import StockPlanShared

// Dip Finder. Contract: `GET /v1/dips`, StockPlanShared DipDTOs.

nonisolated struct DipsListEndpoint: Endpoint {
  typealias Response = DipListDTO
  var method: HTTPMethod { .get }
  var path: String { "/v1/dips" }
  var decoder: JSONDecoder { .stockPlanShared }
  func asParameters() throws -> Parameters { ["scope": "holdings"] }
}
