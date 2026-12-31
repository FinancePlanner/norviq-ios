import AnyAPI
import Foundation
import OSLog
import StockPlanShared

nonisolated struct CadenceHTTPClient: Sendable {
  enum Error: HTTPClientError {
    case invalidResponse
    case invalidStatus(Int)
    case unauthorized(String?)
    case api(String)
    /// A 4xx the Cadence UI must tell apart: 403 token scope, 404 Cadence off
    /// for this account (or an unknown route).
    case rejected(status: Int, message: String?)
    /// The request was cancelled (the screen went away). Not a failure to show.
    case cancelled

    nonisolated var errorDescription: String? {
      switch self {
      case .invalidResponse: return "Invalid server response."
      case let .invalidStatus(code): return "Request failed (\(code))."
      case let .unauthorized(message): return message ?? "Your session expired. Please sign in again."
      case let .api(message): return message
      case let .rejected(status, message): return message ?? "Request failed (\(status))."
      case .cancelled: return "The request was cancelled."
      }
    }

    nonisolated var statusCode: Int? {
      switch self {
      case let .invalidStatus(code): return code
      case let .rejected(status, _): return status
      default: return nil
      }
    }

    static func makeInvalidResponse() -> Error { .invalidResponse }
    static func makeInvalidStatus(_ code: Int) -> Error { .invalidStatus(code) }
    static func makeUnauthorized(_ message: String?) -> Error { .unauthorized(message) }
    static func makeAPI(_ message: String) -> Error { .api(message) }

    /// Keeps cancellation recognisable instead of turning it into `.api("cancelled")`.
    static func makeTransport(_ error: Swift.Error) -> Error {
      if error is CancellationError || (error as? URLError)?.code == .cancelled { return .cancelled }
      return .api((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
    }

    static func makeStatus(_ code: Int, message: String?) -> Error {
      if [403, 404].contains(code) { return .rejected(status: code, message: message) }
      if let message, !message.isEmpty { return .api(message) }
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
      logger: Logger(subsystem: Bundle.main.bundleIdentifier ?? "financeplan", category: "CadenceHTTPClient"),
      decoder: .stockPlanShared
    )
  }

  func status() async throws -> CadenceStatusResponse {
    try await client.call(CadenceStatusEndpoint(), errorType: Error.self)
  }

  func zones(scope: CadenceListScope) async throws -> [CadenceListItemDTO] {
    try await client.call(CadenceZonesEndpoint(scope: scope), errorType: Error.self)
  }

  func detail(symbol: String) async throws -> CadenceStockDetailDTO {
    try await client.call(CadenceZoneDetailEndpoint(symbol: symbol), errorType: Error.self)
  }

  func shareSet(symbols: [String], language: String) async throws -> CadenceShareSetDTO {
    try await client.call(CadenceShareSetEndpoint(symbols: symbols, language: language), errorType: Error.self)
  }

  func shareImage(symbol: String, shape: CadenceShareShape, language: String) async throws -> CadenceShareFile {
    try await image(
      CadenceShareStockImageEndpoint(symbol: symbol, shape: shape.rawValue, language: language),
      fallbackName: "norviq-cadence.png"
    )
  }

  func shareOverview(symbols: [String], shape: CadenceShareShape, language: String) async throws -> CadenceShareFile {
    try await image(
      CadenceShareOverviewEndpoint(symbols: symbols, shape: shape.rawValue, language: language),
      fallbackName: "norviq-cadence-overview.png"
    )
  }

  private func image<E: Endpoint>(
    _ endpoint: E, fallbackName: String
  ) async throws -> CadenceShareFile where E.Response: Codable & Sendable {
    var request = try await client.makeURLRequest(for: endpoint)
    // The server draws a few images at a time, so this one may have to wait.
    request.timeoutInterval = 30
    let (data, response) = try await client.sendRequestWithResponse(request, errorType: Error.self)
    return CadenceShareFile(data: data, fileName: MarketBriefHTTPClient.fileName(from: response) ?? fallbackName)
  }
}
