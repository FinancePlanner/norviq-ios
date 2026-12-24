import Foundation
import StockPlanShared

protocol PushNotificationsServicing: Sendable {
  func registerDevice(
    deviceToken: String,
    apnsEnvironment: PushAPNSEnvironment,
    authorizationStatus: PushAuthorizationStatus
  )
    async throws -> PushDeviceRegistrationResponse
  func deactivateDevice(deviceToken: String) async throws
  func fetchEarningsPreferences() async throws -> EarningsNotificationPreferencesResponse
  func updateEarningsPreferences(enabled: Bool) async throws -> EarningsNotificationPreferencesResponse
}

struct PushNotificationsService: PushNotificationsServicing, @unchecked Sendable {
  /// Push kinds this build can open. The server sends a kind only to devices
  /// that list it, so older builds never get a push they would mis-route.
  static let deviceCapabilities = ["rebalance_drift_v1", "achievements_v1"]

  private let environmentManager: AppEnvironmentManager
  private let authSessionManager: AuthSessionManaging
  private let session: PushNotificationsURLSessionProtocol

  init(
    environmentManager: AppEnvironmentManager,
    authSessionManager: AuthSessionManaging,
    session: PushNotificationsURLSessionProtocol = URLSession.shared
  ) {
    self.environmentManager = environmentManager
    self.authSessionManager = authSessionManager
    self.session = session
  }

  func registerDevice(
    deviceToken: String,
    apnsEnvironment: PushAPNSEnvironment,
    authorizationStatus: PushAuthorizationStatus
  )
    async throws -> PushDeviceRegistrationResponse
  {
    let payload = PushDeviceRegistrationRequest(
      deviceToken: deviceToken,
      platform: .ios,
      apnsEnvironment: apnsEnvironment,
      authorizationStatus: authorizationStatus,
      capabilities: Self.deviceCapabilities
    )

    return try await performAuthenticated { client in
      try await client.registerDevice(payload)
    }
  }

  func deactivateDevice(deviceToken: String) async throws {
    let payload = PushDeviceDeactivateRequest(deviceToken: deviceToken)

    _ = try await performAuthenticated { client in
      try await client.deactivateDevice(payload)
    }
  }

  func fetchEarningsPreferences() async throws -> EarningsNotificationPreferencesResponse {
    try await performAuthenticated { client in
      try await client.fetchEarningsPreferences()
    }
  }

  func updateEarningsPreferences(enabled: Bool) async throws -> EarningsNotificationPreferencesResponse {
    let payload = UpdateEarningsNotificationPreferencesRequest(enabled: enabled)
    return try await performAuthenticated { client in
      try await client.updateEarningsPreferences(payload)
    }
  }

  private func performAuthenticated<T: Sendable>(
    _ operation: (PushNotificationsHTTPClient) async throws -> T
  )
    async throws -> T
  {
    try await authSessionManager.authorized(
      isRefused: { ($0 as? PushNotificationsHTTPClient.Error)?.isUnauthorized == true }
    ) { token in
      try await operation(
        PushNotificationsHTTPClient(
          baseURL: environmentManager.current.apiBaseUrl,
          session: session,
          authTokenProvider: { token }
        )
      )
    }
  }
}
