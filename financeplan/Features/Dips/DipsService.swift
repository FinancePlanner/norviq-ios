import Factory
import Foundation
import StockPlanShared

protocol DipsServicing: Sendable {
  func holdings() async throws -> DipListDTO
}

struct DefaultDipsService: DipsServicing {
  let client: DipsHTTPClient

  init(environmentManager: AppEnvironmentManager) {
    self.client = DipsHTTPClient(
      baseURL: environmentManager.current.apiBaseUrl,
      session: URLSession.shared,
      authTokenProvider: { await Container.shared.authSessionStore().authToken }
    )
  }

  func holdings() async throws -> DipListDTO { try await client.holdings() }
}
