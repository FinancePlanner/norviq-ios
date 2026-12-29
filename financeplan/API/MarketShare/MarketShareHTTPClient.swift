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
    var request = try await client.makeURLRequest(for: GetMarketShareImageEndpoint(card: card.rawValue, language: language))
    request.timeoutInterval = GetMarketShareImageEndpoint.timeout
    // The server lets an image be kept for minutes; the card may be newer by now.
    request.cachePolicy = .reloadRevalidatingCacheData
    let (data, response) = try await client.sendRequestWithResponse(request, errorType: MarketMoodHTTPClient.Error.self)
    return MarketShareFile(
      data: data,
      fileName: MarketBriefHTTPClient.fileName(from: response) ?? "norviq-\(card.rawValue).png"
    )
  }
}
