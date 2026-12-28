import AnyAPI
import Foundation
import OSLog
import StockPlanShared

nonisolated struct GetMarketMoodEndpoint: Endpoint {
  typealias Response = MarketMoodResponse
  var method: HTTPMethod { .get }
  var path: String { "/v1/market/mood" }
  var decoder: JSONDecoder { .stockPlanShared }
  func asParameters() throws -> Parameters { [:] }
}

nonisolated struct GetMarketMoodNotificationsEndpoint: Endpoint {
  typealias Response = MarketMoodNotificationPreferences
  var method: HTTPMethod { .get }
  var path: String { "/v1/market/mood/notifications" }
  var decoder: JSONDecoder { .stockPlanShared }
  func asParameters() throws -> Parameters { [:] }
}

nonisolated struct UpdateMarketMoodNotificationsEndpoint: Endpoint {
  typealias Response = MarketMoodNotificationPreferences
  let enabled: Bool
  /// The language the pushes are written in: `en` or `pt-PT`.
  let language: String

  var method: HTTPMethod { .put }
  var path: String { "/v1/market/mood/notifications" }
  var decoder: JSONDecoder { .stockPlanShared }
  func asParameters() throws -> Parameters { ["enabled": enabled, "language": language] }
}

/// `/v1/market/mood` and its notification preferences.
nonisolated struct MarketMoodHTTPClient: Sendable {
  enum Error: HTTPClientError {
    case invalidResponse
    case invalidStatus(Int)
    case unauthorized(String?)
    case api(String)

    nonisolated var errorDescription: String? {
      switch self {
      case .invalidResponse: return "Invalid server response."
      case let .invalidStatus(code): return "Request failed (\(code))."
      case let .unauthorized(message): return message ?? String(localized: "Your session expired.")
      case let .api(message): return message
      }
    }

    nonisolated var statusCode: Int? {
      if case let .invalidStatus(code) = self { return code }
      return nil
    }

    static func makeInvalidResponse() -> Error { .invalidResponse }
    static func makeInvalidStatus(_ code: Int) -> Error { .invalidStatus(code) }
    static func makeUnauthorized(_ message: String?) -> Error { .unauthorized(message) }
    static func makeAPI(_ message: String) -> Error { .api(message) }

    /// A 404 means the feature is off, so it keeps its code even with a message.
    static func makeStatus(_ code: Int, message: String?) -> Error {
      if code != 404, let message, !message.isEmpty { return .api(message) }
      return .invalidStatus(code)
    }
  }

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
      logger: Logger(subsystem: Bundle.main.bundleIdentifier ?? "financeplan", category: "MarketMoodHTTPClient"),
      decoder: .stockPlanShared
    )
  }

  /// Skips the URL cache: the answer allows five minutes, and a tapped alert or
  /// a pull to refresh must show the reading behind it.
  func mood() async throws -> MarketMoodResponse {
    try await client.call(GetMarketMoodEndpoint(), errorType: Error.self, cachePolicy: .reloadIgnoringLocalCacheData)
  }

  func notificationPreferences() async throws -> MarketMoodNotificationPreferences {
    try await client.call(GetMarketMoodNotificationsEndpoint(), errorType: Error.self)
  }

  func updateNotificationPreferences(enabled: Bool, language: String) async throws -> MarketMoodNotificationPreferences {
    try await client.call(
      UpdateMarketMoodNotificationsEndpoint(enabled: enabled, language: language),
      errorType: Error.self
    )
  }
}
