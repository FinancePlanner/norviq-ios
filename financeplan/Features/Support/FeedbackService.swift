import Factory
import Foundation
import StockPlanShared

protocol FeedbackServicing: Sendable {
  func submitFeedback(topic: String, message: String) async throws -> FeedbackResponse
}

final class FeedbackService: FeedbackServicing, @unchecked Sendable {
  private let environmentManager: AppEnvironmentManager
  private let session: StockURLSessionProtocol
  private let authSessionManager: AuthSessionManaging

  init(
    environmentManager: AppEnvironmentManager,
    session: StockURLSessionProtocol = URLSession.shared,
    authSessionManager: AuthSessionManaging
  ) {
    self.environmentManager = environmentManager
    self.session = session
    self.authSessionManager = authSessionManager
  }

  func submitFeedback(topic: String, message: String) async throws -> FeedbackResponse {
    let response = try await performAuthenticated { client in
      let payload = FeedbackRequest(topic: topic, message: message)
      let endpoint = SubmitFeedbackEndpoint(payload: payload)
      return try await client.call(endpoint)
    }

    // Someone who just wrote to us is mid-conversation, not mid-delight. Asking them to
    // rate the app in the days after this is how a neutral user becomes a one-star.
    let userID = await Container.shared.authSessionStore().currentUserID
    if !userID.isEmpty {
      await MainActor.run {
        Container.shared.reviewPromptCoordinator()
          .noteFriction(.feedbackSubmitted, userID: userID)
      }
    }

    return response
  }

  private func performAuthenticated<T: Sendable>(
    _ operation: (StockHTTPClient) async throws -> T
  ) async throws -> T {
    try await authSessionManager.authorized(
      isRefused: { ($0 as? StockHTTPClient.Error)?.isUnauthorized == true }
    ) { token in
      try await operation(
        StockHTTPClient(
          baseURL: environmentManager.current.apiBaseUrl,
          session: session,
          authTokenProvider: { token }
        )
      )
    }
  }
}
