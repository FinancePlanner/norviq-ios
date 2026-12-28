import Foundation
import StockPlanShared

@MainActor
protocol AIInsightsServicing: Sendable {
    func generate(kind: AIInsightKind) async throws -> AIInsightCardResponse
    func viewSummary(scope: AIViewScope, refresh: Bool) async throws -> AIViewSummaryResponse
}

final class AIInsightsHTTPService: AIInsightsServicing {
    private let environmentManager: AppEnvironmentManager
    private let session: MarketDataURLSessionProtocol
    private let authSessionManager: AuthSessionManaging

    init(
        environmentManager: AppEnvironmentManager,
        session: MarketDataURLSessionProtocol = URLSession.shared,
        authSessionManager: AuthSessionManaging
    ) {
        self.environmentManager = environmentManager
        self.session = session
        self.authSessionManager = authSessionManager
    }

    func generate(kind: AIInsightKind) async throws -> AIInsightCardResponse {
        try await performAuthenticated { client in
            try await client.generate(kind: kind)
        }
    }

    func viewSummary(scope: AIViewScope, refresh: Bool) async throws -> AIViewSummaryResponse {
        try await performAuthenticated { client in
            try await client.viewSummary(scope: scope, refresh: refresh)
        }
    }

    private func performAuthenticated<T: Sendable>(
        _ operation: (AIInsightsHTTPClient) async throws -> T
    ) async throws -> T {
        try await authSessionManager.authorized(
            isRefused: { ($0 as? AIInsightsHTTPClient.Error)?.isUnauthorized == true }
        ) { token in
            try await operation(
                AIInsightsHTTPClient(
                    baseURL: environmentManager.current.apiBaseUrl,
                    session: session,
                    authTokenProvider: { token }
                )
            )
        }
    }
}
