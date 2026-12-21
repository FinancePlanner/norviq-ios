import AnyAPI
import Foundation
import OSLog
import StockPlanShared

protocol OnboardingAnswersClientProtocol: Sendable {
  /// Stores the answers when the account has none, and otherwise returns the
  /// stored set untouched (the server's first-write-wins rule).
  func save(_ request: OnboardingAnswersRequest) async throws -> OnboardingAnswersDTO
}

nonisolated struct PutOnboardingAnswersEndpoint: Endpoint {
  typealias Response = OnboardingAnswersDTO

  let request: OnboardingAnswersRequest

  var method: HTTPMethod { .put }
  var path: String { "/v1/onboarding/answers" }
  var decoder: JSONDecoder { .stockPlanShared }

  /// `replace` is sent only when set, so the upload after sign-up can never
  /// carry an edit by accident.
  func asParameters() throws -> Parameters {
    var parameters: Parameters = [
      "painPoints": request.painPoints,
      "holdingsPreference": request.holdingsPreference,
      "spendingPreference": request.spendingPreference
    ]
    if let goal = request.goal { parameters["goal"] = goal }
    if let replace = request.replace { parameters["replace"] = replace }
    return parameters
  }
}

nonisolated struct OnboardingAnswersHTTPClient: OnboardingAnswersClientProtocol {
  /// Keeps the status of every failed response, so the uploader can tell a
  /// request the server will never accept (4xx) from one worth retrying.
  enum Error: HTTPClientError {
    case invalidResponse
    case status(Int)
    case transport(String)

    nonisolated var errorDescription: String? {
      switch self {
      case .invalidResponse: "Invalid server response."
      case let .status(code): "Request failed (\(code))."
      case let .transport(message): message
      }
    }

    nonisolated var statusCode: Int? {
      if case let .status(code) = self { return code }
      return nil
    }

    static func makeInvalidResponse() -> Error { .invalidResponse }
    static func makeInvalidStatus(_ code: Int) -> Error { .status(code) }
    static func makeUnauthorized(_: String?) -> Error { .status(401) }
    static func makeAPI(_ message: String) -> Error { .transport(message) }
    static func makeStatus(_ code: Int, message _: String?) -> Error { .status(code) }
  }

  private let client: BaseHTTPClient

  init(baseURL: URL, session: any HTTPClientSession = URLSession.shared, authTokenProvider: @escaping @Sendable () async -> String? = { nil }) {
    self.client = BaseHTTPClient(
      baseURL: baseURL,
      session: session,
      authTokenProvider: authTokenProvider,
      logger: Logger(subsystem: Bundle.main.bundleIdentifier ?? "financeplan", category: "OnboardingAnswersHTTPClient"),
      decoder: .stockPlanShared
    )
  }

  func save(_ request: OnboardingAnswersRequest) async throws -> OnboardingAnswersDTO {
    try await client.call(PutOnboardingAnswersEndpoint(request: request), errorType: Error.self)
  }
}
