import Factory
import Foundation
import StockPlanShared

protocol CadenceServicing: Sendable {
  /// Succeeds when Cadence is on for this account; a 404 means it is off.
  func status() async throws
  func zones(scope: CadenceListScope) async throws -> [CadenceListItemDTO]
  func detail(symbol: String) async throws -> CadenceStockDetailDTO
}

struct DefaultCadenceService: CadenceServicing {
  let client: CadenceHTTPClient

  init(environmentManager: AppEnvironmentManager) {
    self.client = CadenceHTTPClient(
      baseURL: environmentManager.current.apiBaseUrl,
      session: URLSession.shared,
      authTokenProvider: { await Container.shared.authSessionStore().authToken }
    )
  }

  func status() async throws { _ = try await client.status() }
  func zones(scope: CadenceListScope) async throws -> [CadenceListItemDTO] { try await client.zones(scope: scope) }
  func detail(symbol: String) async throws -> CadenceStockDetailDTO { try await client.detail(symbol: symbol) }
}
