import Factory
import Foundation
import StockPlanShared

protocol BankServicing: Sendable {
  func createLinkSession() async throws -> BankLinkSessionResponse
  func exchange(publicToken: String, institutionId: String?, institutionName: String?) async throws -> BankConnectionResponse
  func listInstitutions(country: String) async throws -> [BankInstitutionResponse]
  /// Runs the GoCardless hosted-link flow: opens the hosted consent page and
  /// returns once the bank redirects back. The backend creates the connection
  /// via its own callback, so the caller just reloads afterward.
  @MainActor
  func connectGoCardless(institutionId: String) async throws
  func listConnections() async throws -> [BankConnectionResponse]
  func disconnect(connectionId: String) async throws
  func sync(connectionId: String) async throws -> BankSyncResponse
  func listSuggestedTransactions() async throws -> [BankTransactionResponse]
  func importTransaction(transactionId: String, pillar: BudgetPillar, categoryId: String?, titleOverride: String?) async throws -> ExpenseResponse
  func dismiss(transactionId: String) async throws
}

struct BankService: BankServicing {
  private let environmentManager: AppEnvironmentManager
  private let authSessionManager: AuthSessionManaging
  private let session: any HTTPClientSession
  private let webAuthenticator: OAuthWebAuthenticating

  init(
    environmentManager: AppEnvironmentManager,
    authSessionManager: AuthSessionManaging,
    session: any HTTPClientSession = URLSession.shared,
    webAuthenticator: OAuthWebAuthenticating = OAuthWebAuthenticator()
  ) {
    self.environmentManager = environmentManager
    self.authSessionManager = authSessionManager
    self.session = session
    self.webAuthenticator = webAuthenticator
  }

  func createLinkSession() async throws -> BankLinkSessionResponse {
    try await performAuthenticated { try await $0.createLinkSession() }
  }

  func listInstitutions(country: String) async throws -> [BankInstitutionResponse] {
    try await performAuthenticated { try await $0.listInstitutions(country: country) }
  }

  @MainActor
  func connectGoCardless(institutionId: String) async throws {
    let scheme = oauthCallbackScheme()
    let redirectURI = "\(scheme)://oauth/bank-callback"
    let session = try await performAuthenticated {
      try await $0.createHostedLink(institutionId: institutionId, redirectURI: redirectURI)
    }
    guard let hosted = session.hostedURL, let url = URL(string: hosted) else {
      throw BankHTTPClient.Error.api("Bank did not return a link.")
    }
    // Backend confirms the requisition on its callback, then redirects to the
    // app scheme; completing this session means the connection is ready.
    _ = try await webAuthenticator.authenticate(url: url, callbackScheme: scheme)
  }

  private func oauthCallbackScheme() -> String {
    let configured = (Bundle.main.object(forInfoDictionaryKey: "OAuthCallbackScheme") as? String)?
      .trimmingCharacters(in: .whitespacesAndNewlines)
    if let configured, !configured.isEmpty {
      return configured
    }
    return "norviqa"
  }

  func exchange(publicToken: String, institutionId: String?, institutionName: String?) async throws -> BankConnectionResponse {
    try await performAuthenticated { try await $0.exchange(publicToken: publicToken, institutionId: institutionId, institutionName: institutionName) }
  }

  func listConnections() async throws -> [BankConnectionResponse] {
    try await performAuthenticated { try await $0.listConnections() }
  }

  func disconnect(connectionId: String) async throws {
    try await performAuthenticated { try await $0.disconnect(connectionId: connectionId) }
  }

  func sync(connectionId: String) async throws -> BankSyncResponse {
    try await performAuthenticated { try await $0.sync(connectionId: connectionId) }
  }

  func listSuggestedTransactions() async throws -> [BankTransactionResponse] {
    try await performAuthenticated { try await $0.listTransactions(status: BankTransactionStatus.suggested.rawValue) }
  }

  func importTransaction(transactionId: String, pillar: BudgetPillar, categoryId: String?, titleOverride: String?) async throws -> ExpenseResponse {
    try await performAuthenticated { try await $0.importTransaction(transactionId: transactionId, pillar: pillar, categoryId: categoryId, titleOverride: titleOverride) }
  }

  func dismiss(transactionId: String) async throws {
    try await performAuthenticated { try await $0.dismiss(transactionId: transactionId) }
  }

  private func performAuthenticated<T: Sendable>(
    _ operation: @Sendable (BankHTTPClient) async throws -> T
  ) async throws -> T {
    try await authSessionManager.authorized(
      isRefused: { ($0 as? BankHTTPClient.Error)?.isUnauthorized == true }
    ) { token in
      try await operation(
        BankHTTPClient(
          baseURL: environmentManager.current.apiBaseUrl,
          session: session,
          authTokenProvider: { token }
        )
      )
    }
  }
}
