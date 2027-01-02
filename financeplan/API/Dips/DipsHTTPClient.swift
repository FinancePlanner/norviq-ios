import AnyAPI
import Foundation
import OSLog
import StockPlanShared

nonisolated struct DipsHTTPClient: Sendable {
  /// Cadence's rules suit this route too: a 403 or 404 keeps its status, and a
  /// cancelled request stays recognisable.
  typealias Error = CadenceHTTPClient.Error

  private let client: BaseHTTPClient

  init(
    baseURL: URL,
    session: any HTTPClientSession = URLSession.shared,
    authTokenProvider: @escaping @Sendable () async -> String? = { nil }
  ) {
    self.client = BaseHTTPClient(
      baseURL: baseURL,
      session: session,
      authTokenProvider: authTokenProvider,
      logger: Logger(subsystem: Bundle.main.bundleIdentifier ?? "financeplan", category: "DipsHTTPClient"),
      decoder: .stockPlanShared
    )
  }

  func holdings() async throws -> DipListDTO {
    try await client.call(DipsListEndpoint(), errorType: Error.self)
  }
}
