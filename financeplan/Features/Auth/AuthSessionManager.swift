import Foundation
import StockPlanShared

extension Notification.Name {
  nonisolated static let authSessionWillInvalidate = Notification.Name("authSessionWillInvalidate")
  nonisolated static let authSessionDidInvalidate = Notification.Name("authSessionDidInvalidate")
  nonisolated static let authSessionStorageFailure = Notification.Name("authSessionStorageFailure")
}

enum AuthSessionError: LocalizedError, Equatable {
  case notAuthenticated
  case sessionExpired

  var errorDescription: String? {
    switch self {
    case .notAuthenticated, .sessionExpired:
      return "Your session expired. Please sign in again."
    }
  }
}

protocol AuthSessionManaging: Sendable {
  func restoreSessionIfNeeded() async -> Bool
  func validAccessToken() async throws -> String?
  /// A new access token to replace one the server refused. Throws, and leaves
  /// the session alone, when `rejected` belongs to someone who has since
  /// signed out: their request must not go out again as the next account.
  func refreshAccessToken(rejected: String) async throws -> String?
  func logout() async
  /// Signs out whoever is signed in.
  func invalidateSession() async
  /// Signs out if `rejected` is still the session's access token.
  func invalidateSession(rejected: String) async
}

extension AuthSessionManaging {
  /// Sends a request with the session's access token, and once more with a new
  /// one if the server refuses the first. A second refusal ends the session.
  func authorized<T: Sendable>(
    endsSession: Bool = true,
    isRefused: (any Error) -> Bool,
    _ request: (_ token: String) async throws -> T
  ) async throws -> T {
    let token = try await usable(validAccessToken())
    do {
      return try await request(token)
    } catch where isRefused(error) {
      let renewed = try await usable(refreshAccessToken(rejected: token))
      do {
        return try await request(renewed)
      } catch where isRefused(error) && endsSession {
        await invalidateSession(rejected: renewed)
        throw error
      }
    }
  }

  private func usable(_ token: String?) throws -> String {
    guard let token, !token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      throw AuthSessionError.notAuthenticated
    }
    return token
  }
}

final class AuthSessionManager: AuthSessionManaging, @unchecked Sendable {
  private let authService: AuthServicing
  private let sessionStore: AuthSessionStoring
  private let nowProvider: @Sendable () -> Date
  private let refreshLeeway: TimeInterval

  private var refreshTask: Task<String?, Error>?
  private var refreshTaskID: UUID?
  private var refreshTaskToken: String?
  /// The refresh token of the session that `logout` is ending. A refresh that
  /// completes meanwhile replaces it.
  private var endingRefreshToken: String?

  init(
    authService: AuthServicing,
    sessionStore: AuthSessionStoring,
    nowProvider: @escaping @Sendable () -> Date = Date.init,
    refreshLeeway: TimeInterval = 10
  ) {
    self.authService = authService
    self.sessionStore = sessionStore
    self.nowProvider = nowProvider
    self.refreshLeeway = refreshLeeway
  }

  func restoreSessionIfNeeded() async -> Bool {
    do {
      let token = try await validAccessToken()
      return !(token?.isEmpty ?? true)
    } catch {
      // A refresh that failed for lack of a connection leaves the session in
      // place, so the user is still signed in. A rejected one has cleared it.
      return await hasUsableRefreshToken(now: nowProvider())
    }
  }

  func validAccessToken() async throws -> String? {
    let now = nowProvider()
    let storedToken = await sessionStore.authToken
    let token = trimmed(storedToken)

    if !token.isEmpty {
      await syncClaimsIfPossible(from: token)

      guard let expiry = await accessTokenExpiry(for: token) else {
        return token
      }

      let remainingLifetime = expiry.timeIntervalSince(now)
      if remainingLifetime > refreshLeeway {
        return token
      }

      if remainingLifetime > 0 {
        guard await hasUsableRefreshToken(now: now) else {
          return token
        }

        do {
          return try await refreshAccessToken(clearSessionOnFailure: false)
        } catch {
          return token
        }
      }

      if await hasUsableRefreshToken(now: now) {
        return try await refreshAccessToken(clearSessionOnFailure: true)
      }

      if await sessionStore.clearSession(ifAccessTokenIs: storedToken) {
        announceSignOut()
      }
      throw AuthSessionError.sessionExpired
    }

    if await hasUsableRefreshToken(now: now) {
      return try await refreshAccessToken(clearSessionOnFailure: true)
    }

    let unusableRefreshToken = await sessionStore.refreshToken
    if !trimmed(unusableRefreshToken).isEmpty {
      if await sessionStore.clearSession(ifRefreshTokenIs: unusableRefreshToken) {
        announceSignOut()
      }
      throw AuthSessionError.sessionExpired
    }

    return nil
  }

  func refreshAccessToken(rejected: String) async throws -> String? {
    let now = nowProvider()
    // Read before the check: if the account changes after it, this token is no
    // longer the stored one, and the refresh below neither stores nor clears.
    let refreshToken = await sessionStore.refreshToken
    let current = trimmed(await sessionStore.authToken)
    if current != trimmed(rejected) {
      guard await isCurrentUser(of: rejected) else {
        throw AuthSessionError.notAuthenticated
      }
      // Another call has renewed it since.
      if !current.isEmpty, await accessTokenExpiry(for: current).map({ $0 > now }) ?? true {
        return current
      }
    }
    return try await refreshAccessToken(using: refreshToken, clearSessionOnFailure: true)
  }

  private func refreshAccessToken(clearSessionOnFailure: Bool) async throws -> String? {
    try await refreshAccessToken(using: sessionStore.refreshToken, clearSessionOnFailure: clearSessionOnFailure)
  }

  private func refreshAccessToken(using refreshToken: String, clearSessionOnFailure: Bool) async throws -> String? {
    guard await hasUsableRefreshToken(now: nowProvider()) else {
      if clearSessionOnFailure, await sessionStore.clearSession(ifRefreshTokenIs: refreshToken) {
        announceSignOut()
      }
      throw AuthSessionError.notAuthenticated
    }

    // Shared by every call of this session, but not with the next account.
    if let task = refreshTask, refreshTaskToken == refreshToken {
      return try await task.value
    }

    let refreshID = UUID()
    let task = Task<String?, Error> {
      let response = try await self.authService.refresh(refreshToken: self.trimmed(refreshToken))
      guard let token = await self.sessionStore.store(authResponse: response, replacing: refreshToken) else {
        // The caller asked for a session that is gone. It must not carry on
        // with the token of whoever signed in since.
        throw AuthSessionError.notAuthenticated
      }
      if self.endingRefreshToken == refreshToken {
        self.endingRefreshToken = response.refreshToken
      }
      return self.trimmed(token)
    }

    refreshTask = task
    refreshTaskID = refreshID
    refreshTaskToken = refreshToken
    
    defer {
      if refreshTaskID == refreshID {
        refreshTask = nil
        refreshTaskID = nil
        refreshTaskToken = nil
      }
    }

    do {
      return try await task.value
    } catch {
      // Only the server refusing the token ends the session. Offline, timeouts
      // and server faults say nothing about it, and the next call tries again.
      if clearSessionOnFailure, (error as? AuthHTTPClient.RefreshError)?.isRejection == true,
         await sessionStore.clearSession(ifRefreshTokenIs: refreshToken) {
        announceSignOut()
      }
      throw error
    }
  }

  func logout() async {
    NotificationCenter.default.post(name: .authSessionWillInvalidate, object: nil)
    let refreshToken = await sessionStore.refreshToken
    endingRefreshToken = refreshToken
    await authService.logout(refreshToken: refreshToken)

    // The wait is long enough for the user to have signed in again, and for a
    // refresh to have replaced the token.
    let lastRefreshToken = endingRefreshToken ?? refreshToken
    if await sessionStore.clearSession(ifRefreshTokenIs: lastRefreshToken) {
      announceSignOut()
    }
    if lastRefreshToken != refreshToken {
      await authService.logout(refreshToken: lastRefreshToken)
    }
  }

  func invalidateSession() async {
    NotificationCenter.default.post(name: .authSessionWillInvalidate, object: nil)
    await sessionStore.clearSession()
    announceSignOut()
  }

  func invalidateSession(rejected: String) async {
    let current = await sessionStore.authToken
    guard trimmed(current) == trimmed(rejected) else { return }
    NotificationCenter.default.post(name: .authSessionWillInvalidate, object: nil)
    if await sessionStore.clearSession(ifAccessTokenIs: current) {
      announceSignOut()
    }
  }

  /// False when the token's user cannot be read.
  private func isCurrentUser(of token: String) async -> Bool {
    guard let userID = JWTTokenInspector.userID(in: token) else { return false }
    return UUID(uuidString: trimmed(await sessionStore.currentUserID)) == userID
  }

  private func accessTokenExpiry(for token: String) async -> Date? {
    if let expiry = JWTTokenInspector.expirationDate(in: token) {
      return expiry
    }
    return await sessionStore.authTokenExpiresAt
  }

  private func hasUsableRefreshToken(now: Date) async -> Bool {
    let refreshToken = trimmed(await sessionStore.refreshToken)
    guard !refreshToken.isEmpty else {
      return false
    }

    guard let expiry = await sessionStore.refreshTokenExpiresAt else {
      return true
    }

    return expiry > now
  }

  private func syncClaimsIfPossible(from token: String) async {
    if await sessionStore.currentUserID.isEmpty,
       let userID = JWTTokenInspector.userID(in: token) {
      await sessionStore.setCurrentUserID(userID.uuidString)
    }

    if await sessionStore.authTokenExpiresAt == nil,
       let expiry = JWTTokenInspector.expirationDate(in: token) {
      await sessionStore.setAuthTokenExpiresAt(expiry)
    }
  }

  private func announceSignOut() {
    NotificationCenter.default.post(name: .authSessionDidInvalidate, object: nil)
  }

  private func trimmed(_ value: String) -> String {
    value.trimmingCharacters(in: .whitespacesAndNewlines)
  }
}
