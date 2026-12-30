import AnyAPI
import Foundation
import StockPlanShared
import OSLog

protocol StockURLSessionProtocol: HTTPClientSession {
  func data(for request: URLRequest) async throws -> (Data, URLResponse)
}

extension URLSession: StockURLSessionProtocol {}

// MARK: - Client

nonisolated struct StockHTTPClient: Sendable {
  enum Error: HTTPClientError {
    case invalidResponse
    case invalidStatus(Int)
    case unauthorized(String?)
    case api(String)
    /// A 403 that refuses the request for the user's plan. The server's text
    /// ("Upgrade required. feature=… plan=…") is never shown.
    case upgradeRequired
    /// The same refusal for a paid plan that is at one of its own limits, so
    /// there is no upgrade to offer.
    case planLimitReached

    nonisolated var errorDescription: String? {
      switch self {
      case .invalidResponse:
        return "Invalid server response."
      case let .invalidStatus(code):
        return "Request failed (\(code))."
      case let .unauthorized(message):
        return message ?? "Your session expired. Please sign in again."
      case let .api(message):
        return message
      case .upgradeRequired:
        return String(localized: "This needs Norviq Pro.")
      case .planLimitReached:
        return String(localized: "You have reached the limit of your plan.")
      }
    }

    var isUnauthorized: Bool {
      if case .unauthorized = self {
        return true
      }
      return false
    }

    nonisolated var statusCode: Int? {
        switch self {
        case let .invalidStatus(code): return code
        case .upgradeRequired, .planLimitReached: return 403
        default: return nil
        }
    }

    nonisolated static func == (lhs: Error, rhs: Error) -> Bool {
        switch (lhs, rhs) {
        case (.invalidResponse, .invalidResponse): return true
        case let (.invalidStatus(l), .invalidStatus(r)): return l == r
        case let (.unauthorized(l), .unauthorized(r)): return l == r
        case let (.api(l), .api(r)): return l == r
        case (.upgradeRequired, .upgradeRequired): return true
        case (.planLimitReached, .planLimitReached): return true
        default: return false
        }
    }

    static func makeInvalidResponse() -> Error { .invalidResponse }
    static func makeInvalidStatus(_ code: Int) -> Error { .invalidStatus(code) }
    static func makeUnauthorized(_ message: String?) -> Error { .unauthorized(message) }
    static func makeAPI(_ message: String) -> Error { .api(message) }

    static func makeStatus(_ code: Int, message: String?) -> Error {
      guard let message, !message.isEmpty else { return .invalidStatus(code) }
      guard code == 403, message.contains("feature=") else { return .api(message) }
      // A free user at a free limit does need Pro; anyone else at a limit does not.
      let isPaidPlanLimit = message.contains("limit=") && !message.contains("plan=free")
      return isPaidPlanLimit ? .planLimitReached : .upgradeRequired
    }
  }

  private let client: BaseHTTPClient
  private let logger: Logger

  init(baseURL: URL, session: any HTTPClientSession = URLSession.shared, authTokenProvider: @escaping @Sendable () async -> String? = { nil }) {
    let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "financeplan", category: "StockHTTPClient")
    self.logger = logger
    self.client = BaseHTTPClient(
        baseURL: baseURL,
        session: session,
        authTokenProvider: authTokenProvider,
        requestLogger: { path, method, parameters in
            StockHTTPClient.logValuationRequestIfNeeded(logger: logger, path: path, method: method, parameters: parameters)
        },
        logger: logger,
        decoder: .stockPlanShared
    )
  }

  func call<E: Endpoint>(_ endpoint: E) async throws -> E.Response where E.Response: Codable & Sendable {
    if let bodyEndpoint = endpoint as? StockRequestBodyEndpoint,
       let body = try bodyEndpoint.bodyData() {
      let request = try await rawBodyRequest(for: endpoint, body: body)
      let data = try await client.sendRequest(request, errorType: Error.self)
      return try endpoint.decoder.decode(E.Response.self, from: data)
    }
    return try await client.call(endpoint, errorType: Error.self)
  }

  func callWithoutResponse<E: Endpoint>(_ endpoint: E) async throws where E.Response: Codable {
    return try await client.callWithoutResponse(endpoint, errorType: Error.self)
  }

  func callWithHeaders<E: Endpoint>(_ endpoint: E) async throws -> (response: E.Response, headers: HTTPURLResponse) where E.Response: Codable & Sendable {
    try await client.callWithHeaders(endpoint, errorType: Error.self)
  }

  // MARK: - Legacy / Special Methods
  
  func execute<E: Endpoint>(_ endpoint: E) async throws -> Data where E.Response: Codable {
    if let bodyEndpoint = endpoint as? StockRequestBodyEndpoint,
       let body = try bodyEndpoint.bodyData() {
      let request = try await rawBodyRequest(for: endpoint, body: body)
      return try await client.sendRequest(request, errorType: Error.self)
    }
    return try await client.execute(endpoint, errorType: Error.self)
  }

  private func rawBodyRequest<E: Endpoint>(for endpoint: E, body: Data) async throws -> URLRequest where E.Response: Codable {
    var request = try await client.makeURLRequest(for: endpoint)
    let parameters = try endpoint.asParameters()
    if !parameters.isEmpty, let url = request.url, var components = URLComponents(url: url, resolvingAgainstBaseURL: false) {
      components.queryItems = parameters.map { URLQueryItem(name: $0.key, value: String(describing: $0.value)) }
      request.url = components.url
    }
    request.httpBody = body
    return request
  }

  nonisolated private static func logValuationRequestIfNeeded(logger: Logger, path: String, method: HTTPMethod, parameters: Parameters) {
    guard path.contains("/stocks/symbol/"), path.contains("/valuation") else {
      return
    }

    let payloadDescription: String
    if let data = try? JSONSerialization.data(withJSONObject: parameters, options: [.sortedKeys]),
       let json = String(data: data, encoding: .utf8) {
        payloadDescription = json
    } else {
        payloadDescription = "\(parameters)"
    }

    logger.debug(
      "Stock request [\(path, privacy: .public)] method=\(method.rawValue, privacy: .public) body=\(payloadDescription, privacy: .public)"
    )
  }
}
