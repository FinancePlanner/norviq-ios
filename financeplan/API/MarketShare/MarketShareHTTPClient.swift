import AnyAPI
import Foundation
import OSLog
import StockPlanShared

/// `GET /v1/market/share/{card}`: a Markets card as a PNG, as raw bytes.
nonisolated struct GetMarketShareImageEndpoint: Endpoint {
  typealias Response = Data
  /// A cold image reads fresh prices before it is drawn.
  static let timeout: TimeInterval = 30

  let card: MarketShareCard.RawValue
  /// The language of the texts on the image: `en` or `pt-PT`.
  let language: String

  var method: HTTPMethod { .get }
  var path: String { "/v1/market/share/\(card)" }
  func asParameters() throws -> Parameters { ["lang": language] }
}

/// `GET /v1/market/share/comparison`: two or three companies as a PNG.
nonisolated struct GetMarketComparisonImageEndpoint: Endpoint {
  typealias Response = Data

  let symbols: [String]
  let language: String

  var method: HTTPMethod { .get }
  var path: String { "/v1/market/share/comparison" }
  func asParameters() throws -> Parameters { ["symbols": symbols.joined(separator: ","), "lang": language] }
}

nonisolated enum MarketComparisonError: HTTPClientError {
  /// The backend has no complete figures for `symbol`, when it says which.
  case notCovered(symbol: String?)
  case unauthorized
  case invalidStatus(Int)
  case other(String)

  var statusCode: Int? {
    switch self {
    case .notCovered: 422
    case .unauthorized: 401
    case let .invalidStatus(code): code
    case .other: nil
    }
  }

  static func makeInvalidResponse() -> Self { .other("invalid response") }
  static func makeInvalidStatus(_ code: Int) -> Self { .invalidStatus(code) }
  static func makeUnauthorized(_: String?) -> Self { .unauthorized }
  static func makeAPI(_ message: String) -> Self { .other(message) }
  static func makeStatus(_ code: Int, message _: String?, body: Data) -> Self {
    guard code == 422 else { return .invalidStatus(code) }
    let answer = try? JSONSerialization.jsonObject(with: body) as? [String: Any]
    let details = answer?["details"] as? [String: Any]
    return .notCovered(symbol: details?["symbol"] as? String)
  }
}

nonisolated struct MarketShareHTTPClient: Sendable {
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
      logger: Logger(subsystem: Bundle.main.bundleIdentifier ?? "financeplan", category: "MarketShareHTTPClient"),
      decoder: .stockPlanShared
    )
  }

  func image(_ card: MarketShareCard, language: String) async throws -> MarketShareFile {
    try await file(
      GetMarketShareImageEndpoint(card: card.rawValue, language: language),
      errorType: MarketMoodHTTPClient.Error.self,
      fallbackName: "norviq-\(card.rawValue).png"
    )
  }

  func comparison(_ symbols: [String], language: String) async throws -> MarketShareFile {
    try await file(
      GetMarketComparisonImageEndpoint(symbols: symbols, language: language),
      errorType: MarketComparisonError.self,
      fallbackName: "norviq-comparison.png"
    )
  }

  private func file<E: Endpoint>(
    _ endpoint: E, errorType: (some HTTPClientError).Type, fallbackName: String
  ) async throws -> MarketShareFile where E.Response == Data {
    var request = try await client.makeURLRequest(for: endpoint)
    request.timeoutInterval = GetMarketShareImageEndpoint.timeout
    // The server lets an image be kept for minutes; the card may be newer by now.
    request.cachePolicy = .reloadRevalidatingCacheData
    let (data, response) = try await client.sendRequestWithResponse(request, errorType: errorType)
    return MarketShareFile(data: data, fileName: MarketBriefHTTPClient.fileName(from: response) ?? fallbackName)
  }
}
