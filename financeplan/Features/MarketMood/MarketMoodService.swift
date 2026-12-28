import Factory
import Foundation
import StockPlanShared

protocol MarketMoodServicing: Sendable {
  func mood() async throws -> MarketMoodResponse
  func notificationPreferences() async throws -> MarketMoodNotificationPreferences
  func updateNotificationPreferences(enabled: Bool, language: String) async throws -> MarketMoodNotificationPreferences
}

struct DefaultMarketMoodService: MarketMoodServicing {
  private let client: MarketMoodHTTPClient

  init(environmentManager: AppEnvironmentManager, session: any HTTPClientSession = URLSession.shared) {
    self.client = MarketMoodHTTPClient(
      baseURL: environmentManager.current.apiBaseUrl,
      session: session,
      authTokenProvider: { await Container.shared.authSessionStore().authToken }
    )
  }

  func mood() async throws -> MarketMoodResponse { try await client.mood() }

  func notificationPreferences() async throws -> MarketMoodNotificationPreferences {
    try await client.notificationPreferences()
  }

  func updateNotificationPreferences(enabled: Bool, language: String) async throws -> MarketMoodNotificationPreferences {
    try await client.updateNotificationPreferences(enabled: enabled, language: language)
  }
}

extension Container {
  var marketMoodService: Factory<any MarketMoodServicing> {
    self { @MainActor in DefaultMarketMoodService(environmentManager: self.appEnvironment()) }
  }

  var marketMoodAlertsStore: Factory<MarketMoodAlertsStore> {
    self { @MainActor in MarketMoodAlertsStore() }.singleton
  }
}
