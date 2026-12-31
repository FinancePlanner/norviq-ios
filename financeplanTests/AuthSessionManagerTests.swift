import Foundation
import Security
import StockPlanShared
import XCTest
@testable import financeplan

@MainActor
final class AuthSessionManagerTests: XCTestCase {
  private final class AuthServiceMock: AuthServicing, @unchecked Sendable {
    var refreshCalls = 0
    var logoutCalls = 0
    var lastRefreshToken: String?
    var lastLogoutRefreshToken: String?
    var refreshResult: Result<AuthResponse, Error> = .failure(MockError.notConfigured)

    func login(email: String, password: String) async throws -> AuthLoginOutcomePayload {
      throw MockError.notConfigured
    }

    func signup(
      username: String,
      email: String,
      password: String,
      confirmPassword: String,
      dateOfBirth: Date
    ) async throws {
      throw MockError.notConfigured
    }

    func forgotPassword(email: String) async throws -> AuthForgotPasswordResponse {
      throw MockError.notConfigured
    }

    func verifyMFA(challengeId _: UUID, code _: String) async throws -> AuthResponse {
      throw MockError.notConfigured
    }

    func resendMFA(challengeId _: UUID) async throws -> AuthMFAChallengeResponsePayload {
      throw MockError.notConfigured
    }

    func refresh(refreshToken: String) async throws -> AuthResponse {
      refreshCalls += 1
      lastRefreshToken = refreshToken
      return try refreshResult.get()
    }

    func logout(refreshToken: String) async {
      logoutCalls += 1
      lastLogoutRefreshToken = refreshToken
    }

    @MainActor
    func oauthSignIn(provider _: OAuthProviderKind) async throws -> AuthLoginOutcomePayload {
      throw MockError.notConfigured
    }
  }

  private final class SessionStoreMock: AuthSessionStoring, @unchecked Sendable {
    var authToken = ""
    var refreshToken = ""
    var authTokenExpiresAt: Date?
    var refreshTokenExpiresAt: Date?
    var loginIsSignup = true
    var currentUserID = ""
    var currentUsername = ""

    func setAuthToken(_ value: String) async { authToken = value }
    func setRefreshToken(_ value: String) async { refreshToken = value }
    func setAuthTokenExpiresAt(_ value: Date?) async { authTokenExpiresAt = value }
    func setRefreshTokenExpiresAt(_ value: Date?) async { refreshTokenExpiresAt = value }
    func setLoginIsSignup(_ value: Bool) async { loginIsSignup = value }
    func setCurrentUserID(_ value: String) async { currentUserID = value }
    func setCurrentUsername(_ value: String) async { currentUsername = value }

    func store(authResponse: AuthResponse) async {
      authToken = authResponse.token
      refreshToken = authResponse.refreshToken
      currentUserID = authResponse.userId.uuidString
      currentUsername = authResponse.username
      authTokenExpiresAt = JWTTokenInspector.expirationDate(in: authResponse.token)
      refreshTokenExpiresAt = Date().addingTimeInterval(TimeInterval(authResponse.refreshExpiresIn))
    }

    func clearSession() async {
      authToken = ""
      refreshToken = ""
      authTokenExpiresAt = nil
      refreshTokenExpiresAt = nil
      currentUserID = ""
      currentUsername = ""
    }

    func hasCompletedInitialStockImport(for userID: String) -> Bool { false }
    func markInitialStockImportCompleted(for userID: String) {}
    func hasCompletedOnboardingQuestionnaire(for userID: String) -> Bool { false }
    func markOnboardingQuestionnaireCompleted(for userID: String) {}
    func requiresOnboardingQuestionnaire(for userID: String) -> Bool { false }
    func markOnboardingQuestionnaireRequired(for userID: String) {}
    func markPendingOnboardingAfterSignup(email: String) {}
    func hasPendingOnboardingAfterSignup(email: String) -> Bool { false }
    func clearPendingOnboardingAfterSignup(email: String) {}
  }

  private enum MockError: Error {
    case notConfigured
  }

  func testValidAccessToken_UsesUnexpiredJWTWithoutRefreshing() async throws {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let userID = UUID(uuidString: "11111111-1111-1111-1111-111111111111")!
    let service = AuthServiceMock()
    let store = SessionStoreMock()
    store.authToken = makeJWT(userID: userID, expiresAt: now.addingTimeInterval(600))

    let manager = AuthSessionManager(
      authService: service,
      sessionStore: store,
      nowProvider: { now },
      refreshLeeway: 60
    )

    let token = try await manager.validAccessToken()

    XCTAssertEqual(token, store.authToken)
    XCTAssertEqual(store.currentUserID, userID.uuidString)
    XCTAssertEqual(service.refreshCalls, 0)
  }

  func testValidAccessToken_WhenLocalExpiryCannotBeResolved_ReturnsTokenWithoutRefreshing() async throws {
    let service = AuthServiceMock()
    let store = SessionStoreMock()
    store.authToken = "opaque-access-token"
    store.refreshToken = "refresh-123"

    let manager = AuthSessionManager(
      authService: service,
      sessionStore: store,
      nowProvider: { Date(timeIntervalSince1970: 1_800_000_000) },
      refreshLeeway: 10
    )

    let token = try await manager.validAccessToken()

    XCTAssertEqual(token, "opaque-access-token")
    XCTAssertEqual(service.refreshCalls, 0)
  }

  func testValidAccessToken_WhenTokenIsStillValidAndRefreshFails_UsesCurrentToken() async throws {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let userID = UUID(uuidString: "11111111-1111-1111-1111-111111111111")!
    let service = AuthServiceMock()
    let store = SessionStoreMock()
    let currentToken = makeJWT(userID: userID, expiresAt: now.addingTimeInterval(5))
    store.authToken = currentToken
    store.refreshToken = "refresh-123"
    store.refreshTokenExpiresAt = now.addingTimeInterval(3600)
    service.refreshResult = .failure(MockError.notConfigured)

    let manager = AuthSessionManager(
      authService: service,
      sessionStore: store,
      nowProvider: { now },
      refreshLeeway: 10
    )

    let token = try await manager.validAccessToken()

    XCTAssertEqual(token, currentToken)
    XCTAssertEqual(store.authToken, currentToken)
    XCTAssertEqual(service.refreshCalls, 1)
  }

  func testValidAccessToken_WhenExpiredJWTAndRefreshIsValid_RefreshesSession() async throws {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let userID = UUID(uuidString: "11111111-1111-1111-1111-111111111111")!
    let refreshedToken = makeJWT(userID: userID, expiresAt: now.addingTimeInterval(3600))
    let service = AuthServiceMock()
    let store = SessionStoreMock()
    store.authToken = makeJWT(userID: userID, expiresAt: now.addingTimeInterval(-10))
    store.refreshToken = "refresh-123"
    store.refreshTokenExpiresAt = now.addingTimeInterval(7200)
    service.refreshResult = .success(
      AuthResponse(
        token: refreshedToken,
        userId: userID,
        expiresIn: 3600,
        refreshToken: "refresh-456",
        refreshExpiresIn: 86_400,
        username: "valid_user",
        email: "user@example.com",
        dateOfBirth: Date(timeIntervalSince1970: 946684800)
      )
    )

    let manager = AuthSessionManager(
      authService: service,
      sessionStore: store,
      nowProvider: { now },
      refreshLeeway: 60
    )

    let token = try await manager.validAccessToken()

    XCTAssertEqual(token, refreshedToken)
    XCTAssertEqual(store.authToken, refreshedToken)
    XCTAssertEqual(store.refreshToken, "refresh-456")
    XCTAssertEqual(service.refreshCalls, 1)
    XCTAssertEqual(service.lastRefreshToken, "refresh-123")
  }

  func testValidAccessToken_WhenSessionExpired_ClearsStoredSession() async {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let userID = UUID(uuidString: "11111111-1111-1111-1111-111111111111")!
    let service = AuthServiceMock()
    let store = SessionStoreMock()
    store.authToken = makeJWT(userID: userID, expiresAt: now.addingTimeInterval(-10))
    store.refreshToken = "refresh-123"
    store.refreshTokenExpiresAt = now.addingTimeInterval(-5)
    store.currentUserID = userID.uuidString
    store.currentUsername = "valid_user"

    let manager = AuthSessionManager(
      authService: service,
      sessionStore: store,
      nowProvider: { now },
      refreshLeeway: 60
    )

    do {
      _ = try await manager.validAccessToken()
      XCTFail("Expected session expiration")
    } catch let error as AuthSessionError {
      XCTAssertEqual(error, .sessionExpired)
    } catch {
      XCTFail("Unexpected error: \(error)")
    }

    XCTAssertEqual(store.authToken, "")
    XCTAssertEqual(store.refreshToken, "")
    XCTAssertEqual(store.currentUserID, "")
    XCTAssertEqual(store.currentUsername, "")
  }

  func testLogout_CallsServiceAndClearsSession() async {
    let service = AuthServiceMock()
    let store = SessionStoreMock()
    store.authToken = "access"
    store.refreshToken = "refresh-123"
    store.currentUserID = "user-123"

    let manager = AuthSessionManager(authService: service, sessionStore: store)
    await manager.logout()

    XCTAssertEqual(service.logoutCalls, 1)
    XCTAssertEqual(service.lastLogoutRefreshToken, "refresh-123")
    XCTAssertEqual(store.authToken, "")
    XCTAssertEqual(store.refreshToken, "")
    XCTAssertEqual(store.currentUserID, "")
  }

  // MARK: - A refresh that fails

  /// Every way a refresh can fail without the server refusing the token.
  private static let temporaryFailures: [(name: String, reply: RefreshReply)] = [
    ("offline", .failure(URLError(.notConnectedToInternet))),
    ("timeout", .failure(URLError(.timedOut))),
    ("connection lost", .failure(URLError(.networkConnectionLost))),
    ("cancelled request", .failure(URLError(.cancelled))),
    ("cancelled task", .failure(CancellationError())),
    ("500 with a message", .status(500, #"{"error":"internal error"}"#)),
    ("503 without a body", .status(503, "")),
    ("429", .status(429, #"{"error":"slow down"}"#)),
    ("a login page instead of JSON", .status(200, "<html></html>"))
  ]

  private static let rejections: [(name: String, reply: RefreshReply)] = [
    ("401 with a message", .status(401, #"{"error":"invalid refresh token"}"#)),
    ("401 without a body", .status(401, "")),
    ("400 with a message", .status(400, #"{"error":"bad request"}"#)),
    ("400 without a body", .status(400, ""))
  ]

  func testExpiredToken_WhenRefreshFailsTemporarily_KeepsTheSession() async {
    for (name, reply) in Self.temporaryFailures {
      let scene = makeScene(reply: reply)

      await assertThrows(name) { _ = try await scene.manager.validAccessToken() }

      scene.assertSessionKept(name)
    }
  }

  func testForcedRefresh_WhenItFailsTemporarily_KeepsTheSession() async {
    for (name, reply) in Self.temporaryFailures {
      let scene = makeScene(reply: reply)

      await assertThrows(name) { _ = try await scene.manager.refreshAccessToken(rejected: scene.store.authToken) }

      scene.assertSessionKept(name)
    }
  }

  func testExpiredToken_WhenServerRejectsTheRefreshToken_ClearsTheSession() async {
    for (name, reply) in Self.rejections {
      let scene = makeScene(reply: reply)

      await assertThrows(name) { _ = try await scene.manager.validAccessToken() }

      scene.assertSessionCleared(name)
    }
  }

  func testForcedRefresh_WhenServerRejectsTheRefreshToken_ClearsTheSession() async {
    for (name, reply) in Self.rejections {
      let scene = makeScene(reply: reply)

      await assertThrows(name) { _ = try await scene.manager.refreshAccessToken(rejected: scene.store.authToken) }

      scene.assertSessionCleared(name)
    }
  }

  func testForcedRefresh_WithoutAUsableRefreshToken_ClearsTheSession() async {
    let scene = makeScene(reply: .failure(URLError(.notConnectedToInternet)))
    scene.store.refreshTokenExpiresAt = scene.now.addingTimeInterval(-5)

    await assertThrows("expired refresh token") { _ = try await scene.manager.refreshAccessToken(rejected: scene.store.authToken) }

    scene.assertSessionCleared("expired refresh token")
  }

  /// The error reaches the screen, so it must not say the session expired.
  func testExpiredToken_WhenOffline_ThrowsTheNetworkError() async {
    let scene = makeScene(reply: .failure(URLError(.notConnectedToInternet)))

    do {
      _ = try await scene.manager.validAccessToken()
      XCTFail("Expected the refresh to fail")
    } catch {
      XCTAssertEqual((error as? URLError)?.code, .notConnectedToInternet, "\(error)")
    }
  }

  func testLaunchOffline_WithAnExpiredToken_StaysSignedIn() async {
    let scene = makeScene(reply: .failure(URLError(.notConnectedToInternet)))

    let restored = await scene.manager.restoreSessionIfNeeded()

    XCTAssertTrue(restored)
    scene.assertSessionKept("launch offline")
  }

  func testLaunch_WhenServerRejectsTheRefreshToken_SignsOut() async {
    let scene = makeScene(reply: .status(401, #"{"error":"invalid refresh token"}"#))

    let restored = await scene.manager.restoreSessionIfNeeded()

    XCTAssertFalse(restored)
    scene.assertSessionCleared("launch, rejected")
  }

  func testLaunch_WithoutASession_IsSignedOut() async {
    let scene = makeScene(reply: .failure(URLError(.notConnectedToInternet)))
    await scene.store.clearSession()

    let restored = await scene.manager.restoreSessionIfNeeded()

    XCTAssertFalse(restored)
  }

  func testAfterAnOfflineFailure_TheNextCallRefreshes() async throws {
    let scene = makeScene(reply: .failure(URLError(.notConnectedToInternet)))
    await assertThrows("offline") { _ = try await scene.manager.validAccessToken() }

    let refreshed = AuthResponse(
      token: makeJWT(userID: UUID(), expiresAt: scene.now.addingTimeInterval(3600)),
      userId: UUID(),
      expiresIn: 3600,
      refreshToken: "refresh-456",
      refreshExpiresIn: 86_400,
      username: "valid_user",
      email: "user@example.com",
      dateOfBirth: Date(timeIntervalSince1970: 946684800)
    )
    scene.network.reply = .status(200, try XCTUnwrap(String(data: JSONEncoder().encode(refreshed), encoding: .utf8)))

    let token = try await scene.manager.validAccessToken()

    XCTAssertEqual(token, refreshed.token)
    XCTAssertEqual(scene.store.refreshToken, "refresh-456")
  }

  // MARK: - A session that changes while a refresh is in flight

  func testSignOutDuringARefresh_TheLateReplyDoesNotSignBackIn() async throws {
    let race = try RefreshRace(lateReply: .success)
    let refresh = await race.startRefresh()

    await race.manager.logout()
    race.network.release()
    let result = await refresh.result

    XCTAssertThrowsError(try result.get())
    XCTAssertEqual(race.store.authToken, "")
    XCTAssertEqual(race.store.refreshToken, "")
    XCTAssertEqual(race.store.currentUserID, "")
    XCTAssertNil(race.store.authTokenExpiresAt)
    XCTAssertEqual(race.signOuts.count, 1, "the sign-out itself")
  }

  func testAccountSwitchDuringARefresh_TheLateReplyIsDropped() async throws {
    let race = try RefreshRace(lateReply: .success)
    let refresh = await race.startRefresh()

    await race.switchAccount()
    race.network.release()
    let result = await refresh.result

    XCTAssertThrowsError(try result.get(), "the first account's request must not go on as the second")
    race.assertSecondAccountIsSignedIn()
  }

  func testAccountSwitchDuringARefresh_ALateRejectionDoesNotSignOutTheNewAccount() async throws {
    for code in [400, 401] {
      let race = try RefreshRace(lateReply: .rejected(code))
      let refresh = await race.startRefresh()

      await race.switchAccount()
      race.network.release()
      let result = await refresh.result

      XCTAssertThrowsError(try result.get(), "\(code)")
      race.assertSecondAccountIsSignedIn("\(code)")
    }
  }

  func testSignOutDuringARefresh_ALateRejectionDoesNotSignOutTwice() async throws {
    let race = try RefreshRace(lateReply: .rejected(401))
    let refresh = await race.startRefresh()

    await race.manager.logout()
    race.network.release()
    _ = await refresh.result

    XCTAssertEqual(race.signOuts.count, 1)
  }

  /// Calls share one refresh, but not across accounts.
  func testAccountSwitchDuringARefresh_TheNewAccountRefreshesOnItsOwn() async throws {
    let race = try RefreshRace(lateReply: .rejected(401))
    let refresh = await race.startRefresh()
    await race.switchAccount()

    let second = Task { try await race.manager.refreshAccessToken(rejected: race.store.authToken) }
    try await Task.sleep(for: .milliseconds(100))
    race.network.release()
    _ = await refresh.result
    let token = try await second.value

    XCTAssertEqual(token, RefreshRace.renewedSecondAccount.token)
    XCTAssertEqual(race.store.refreshToken, "refresh-b2")
    XCTAssertEqual(race.signOuts.count, 1, "the switch itself")
  }

  func testRefreshWithNoChangeMeanwhile_StoresTheReply() async throws {
    let race = try RefreshRace(lateReply: .success)
    let refresh = await race.startRefresh()

    race.network.release()
    let token = try await refresh.value

    XCTAssertEqual(token, RefreshRace.renewedFirstAccount.token)
    XCTAssertEqual(race.store.authToken, RefreshRace.renewedFirstAccount.token)
    XCTAssertEqual(race.store.refreshToken, "refresh-a2")
    XCTAssertEqual(race.signOuts.count, 0)
  }

  // MARK: - An old request and a new account

  private static let first = UUID()
  private static let second = UUID()

  private func account(_ userID: UUID, _ name: String, expiresIn: TimeInterval = 3600) -> AuthResponse {
    AuthResponse(
      token: makeJWT(userID: userID, expiresAt: Date().addingTimeInterval(expiresIn)),
      userId: userID,
      expiresIn: 3600,
      refreshToken: "refresh-\(name)",
      refreshExpiresIn: 86_400,
      username: name,
      email: "\(name)@example.com",
      dateOfBirth: Date(timeIntervalSince1970: 946_684_800)
    )
  }

  private enum Refused: Error { case unauthorized }

  /// The first account's request gets its 401 after the second signed in.
  func testARefusedRequestIsNotSentAgainAsTheNextAccount() async throws {
    let app = try LiveSession(account(Self.first, "first"))
    let next = account(Self.second, "second")
    var sentWith: [String] = []

    await assertThrows("retry") {
      try await app.manager.authorized(isRefused: { $0 is Refused }) { token in
        sentWith.append(token)
        if sentWith.count == 1 {
          app.store.store(authResponse: next)
          throw Refused.unauthorized
        }
      }
    }

    XCTAssertEqual(sentWith.count, 1, "only the first account's own try")
    XCTAssertTrue(app.network.refreshes.isEmpty, "\(app.network.refreshes)")
    XCTAssertEqual(app.store.authToken, next.token)
    XCTAssertEqual(app.store.refreshToken, "refresh-second")
    XCTAssertEqual(app.signOuts.count, 0)
  }

  func testARefusedRequestAfterSignOutChangesNothing() async throws {
    let app = try LiveSession(account(Self.first, "first"))
    let refused = app.store.authToken
    app.store.clearSession()

    do {
      _ = try await app.manager.refreshAccessToken(rejected: refused)
      XCTFail("Expected an error")
    } catch {
      XCTAssertEqual(error as? AuthSessionError, .notAuthenticated)
    }
    XCTAssertTrue(app.network.refreshes.isEmpty)
    XCTAssertEqual(app.signOuts.count, 0, "nobody was signed in")
  }

  /// A token whose user cannot be read is only trusted while it is the current one.
  func testAnUnreadableTokenIsOnlyRenewedWhileItIsCurrent() async throws {
    let app = try LiveSession(account(Self.second, "second"))

    await assertThrows("stale") { _ = try await app.manager.refreshAccessToken(rejected: "opaque") }
    XCTAssertTrue(app.network.refreshes.isEmpty)
    XCTAssertEqual(app.signOuts.count, 0)

    app.store.setAuthToken("opaque")
    app.network.reply = account(Self.second, "second-2")
    let token = try await app.manager.refreshAccessToken(rejected: "opaque")
    XCTAssertEqual(token, app.store.authToken)
    XCTAssertEqual(app.network.refreshes, ["refresh-second"])
  }

  /// The second refusal of an old request arrives in the next session.
  func testALateSecondRefusalDoesNotSignOutTheNextAccount() async throws {
    let app = try LiveSession(account(Self.first, "first"))
    app.network.reply = account(Self.first, "first-2", expiresIn: 7200)
    let next = account(Self.second, "second")
    var tries = 0

    await assertThrows("both tries") {
      try await app.manager.authorized(isRefused: { $0 is Refused }) { _ in
        tries += 1
        if tries == 2 { app.store.store(authResponse: next) }
        throw Refused.unauthorized
      }
    }

    XCTAssertEqual(tries, 2)
    XCTAssertEqual(app.store.authToken, next.token)
    XCTAssertEqual(app.signOuts.count, 0)
    XCTAssertEqual(app.warnings.count, 0, "it would unregister the new account's push token")
  }

  func testASecondRefusalSignsOut() async throws {
    let app = try LiveSession(account(Self.first, "first"))
    app.network.reply = account(Self.first, "first-2", expiresIn: 7200)

    await assertThrows("both tries") {
      try await app.manager.authorized(isRefused: { $0 is Refused }) { _ in throw Refused.unauthorized }
    }

    XCTAssertEqual(app.store.authToken, "")
    XCTAssertEqual(app.store.refreshToken, "")
    XCTAssertEqual(app.warnings.count, 1)
    XCTAssertEqual(app.signOuts.count, 1)
  }

  // MARK: - One refresh for everyone

  func testCallersOfOneSessionShareOneRefresh() async throws {
    let app = try LiveSession(account(Self.first, "first"))
    app.network.reply = account(Self.first, "first-2", expiresIn: 7200)
    let refused = app.store.authToken

    let callers = (0..<8).map { _ in Task { try await app.manager.refreshAccessToken(rejected: refused) } }
    var tokens: Set<String?> = []
    for caller in callers { tokens.insert(try await caller.value) }
    // Its 401 came in after the others had finished.
    tokens.insert(try await app.manager.refreshAccessToken(rejected: refused))

    XCTAssertEqual(app.network.refreshes, ["refresh-first"])
    XCTAssertEqual(tokens, [app.store.authToken])
  }

  // MARK: - Signing out takes a while

  /// The refresh replaces the refresh token that sign-out is waiting on.
  func testARefreshReplyDuringSignOutDoesNotKeepTheUserSignedIn() async throws {
    let app = try LiveSession(account(Self.first, "first"))
    let refused = app.store.authToken
    let renewed = account(Self.first, "first-2", expiresIn: 7200)
    app.network.duringLogout = {
      app.network.reply = renewed
      let token = try? await app.manager.refreshAccessToken(rejected: refused)
      XCTAssertEqual(token, renewed.token, "requests of the ending session still work")
    }

    await app.manager.logout()

    XCTAssertEqual(app.store.authToken, "")
    XCTAssertEqual(app.store.refreshToken, "")
    XCTAssertEqual(app.store.currentUserID, "")
    XCTAssertEqual(app.signOuts.count, 1)
    XCTAssertEqual(app.network.logouts, ["refresh-first", "refresh-first-2"], "neither token stays valid")
  }

  func testASlowSignOutDoesNotSignOutTheNextAccount() async throws {
    let app = try LiveSession(account(Self.first, "first"))
    let next = account(Self.second, "second")
    app.network.duringLogout = { app.store.store(authResponse: next) }

    await app.manager.logout()

    XCTAssertEqual(app.store.authToken, next.token)
    XCTAssertEqual(app.store.currentUserID, Self.second.uuidString)
    XCTAssertEqual(app.signOuts.count, 0)
    XCTAssertEqual(app.network.logouts, ["refresh-first"])
  }

  // MARK: - The security code ends with the session

  func testEveryEndOfASessionRemovesTheSecurityCode() async throws {
    let ends: [(name: String, end: @MainActor (LiveSession) async -> Void)] = [
      ("sign-out, deleted account", { app in await app.manager.logout() }),
      ("failed storage", { app in await app.manager.invalidateSession() }),
      ("a second refusal", { app in await app.manager.invalidateSession(rejected: app.store.authToken) }),
      ("refresh token refused", { app in
        app.network.refusesRefresh = true
        _ = try? await app.manager.refreshAccessToken(rejected: app.store.authToken)
      }),
      ("expired session", { app in
        app.store.setRefreshTokenExpiresAt(Date().addingTimeInterval(-5))
        _ = try? await app.manager.refreshAccessToken(rejected: app.store.authToken)
      })
    ]
    for (name, end) in ends {
      let app = try LiveSession(account(Self.first, "first"))
      try app.securityCode.setCode("123456")

      await end(app)

      XCTAssertEqual(app.store.authToken, "", name)
      XCTAssertEqual(app.signOuts.count, 1, name)
      XCTAssertFalse(app.securityCode.isEnabled, name)
    }
  }

  func testTheSecurityCodeSurvivesARefresh() async throws {
    let app = try LiveSession(account(Self.first, "first"))
    try app.securityCode.setCode("123456")
    app.network.reply = account(Self.first, "first-2", expiresIn: 7200)

    let token = try await app.manager.refreshAccessToken(rejected: app.store.authToken)

    XCTAssertEqual(token, app.network.reply?.token)
    XCTAssertEqual(app.store.refreshToken, "refresh-first-2")
    XCTAssertTrue(try app.securityCode.verifyCode("123456"))
  }

  func testTheSecurityCodeSurvivesARefreshThatFailsOffline() async throws {
    let app = try LiveSession(account(Self.first, "first"))
    try app.securityCode.setCode("123456")
    app.network.refreshFailure = URLError(.notConnectedToInternet)

    await assertThrows("offline") {
      _ = try await app.manager.refreshAccessToken(rejected: app.store.authToken)
    }

    XCTAssertEqual(app.network.refreshes, ["refresh-first"])
    XCTAssertEqual(app.store.refreshToken, "refresh-first")
    XCTAssertTrue(try app.securityCode.verifyCode("123456"))
  }

  func testACodeThatCannotBeRemovedStopsNeitherSignOutNorSignIn() async throws {
    let app = try LiveSession(account(Self.first, "first"), codeStore: UnremovableSecureStore())
    let storageFailures = SignOutCounter(.authSessionStorageFailure)
    try app.securityCode.setCode("123456")

    await app.manager.logout()

    XCTAssertEqual(app.store.authToken, "")
    XCTAssertEqual(app.store.currentUserID, "")
    XCTAssertEqual(app.signOuts.count, 1)

    let next = account(Self.second, "second")
    app.store.store(authResponse: next)

    XCTAssertEqual(app.store.authToken, next.token)
    XCTAssertEqual(app.store.currentUserID, Self.second.uuidString)
    XCTAssertTrue(app.securityCode.isEnabled, "the store refused both times")
    // A failure would be announced from a task of its own.
    try await Task.sleep(for: .milliseconds(50))
    XCTAssertEqual(storageFailures.count, 0)
  }

  /// The real store and auth client, on a network that notes what it is asked.
  @MainActor
  private final class LiveSession {
    let store: UserDefaultsAuthSessionStore
    let network = RecordingNetwork()
    let manager: AuthSessionManager
    let signOuts = SignOutCounter()
    let warnings = SignOutCounter(.authSessionWillInvalidate)
    let securityCode: SecurityCodeManager

    init(_ account: AuthResponse, codeStore: any SecureStringStoring = InMemorySecureStore()) throws {
      let suite = "AuthSessionManagerTests.live"
      let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
      defaults.removePersistentDomain(forName: suite)
      let code = SecurityCodeManager(store: codeStore)
      securityCode = code
      store = UserDefaultsAuthSessionStore(
        defaults: defaults, secureStore: InMemorySecureStore(), clearSecurityCode: { code.clearCode() }
      )
      store.store(authResponse: account)
      manager = AuthSessionManager(
        authService: AuthService(environmentManager: AppEnvironmentManager(), session: network),
        sessionStore: store
      )
    }
  }

  @MainActor
  private final class RecordingNetwork: HTTPClientSession {
    var reply: AuthResponse?
    var refreshFailure: Error?
    var refusesRefresh = false
    var duringLogout: () async -> Void = {}
    private(set) var refreshes: [String] = []
    private(set) var logouts: [String] = []

    @MainActor
    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
      let url = try XCTUnwrap(request.url)
      let token = try JSONDecoder().decode(AuthRefreshRequest.self, from: XCTUnwrap(request.httpBody)).refreshToken
      var body = Data()
      var status = 200
      if url.path.hasSuffix("/refresh") {
        refreshes.append(token)
        try await Task.sleep(for: .milliseconds(20))
        if let refreshFailure { throw refreshFailure }
        if refusesRefresh { status = 401 } else { body = try JSONEncoder().encode(XCTUnwrap(reply)) }
      } else {
        logouts.append(token)
        if logouts.count == 1 { await duringLogout() }
      }
      return (body, try XCTUnwrap(HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)))
    }
  }

  private enum LateReply {
    case success
    case rejected(Int)
  }

  /// The real session store, with the reply to the first account's refresh
  /// held back until `network.release()`.
  @MainActor
  private final class RefreshRace {
    static let secondAccount = response(token: "access-b", refreshToken: "refresh-b", username: "second")
    static let renewedFirstAccount = response(token: "access-a2", refreshToken: "refresh-a2", username: "first")
    static let renewedSecondAccount = response(token: "access-b2", refreshToken: "refresh-b2", username: "second")

    let store: UserDefaultsAuthSessionStore
    let network: HeldNetwork
    let manager: AuthSessionManager
    let signOuts = SignOutCounter()

    init(lateReply: LateReply) throws {
      let suite = "AuthSessionManagerTests.race"
      let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
      defaults.removePersistentDomain(forName: suite)
      store = UserDefaultsAuthSessionStore(defaults: defaults, secureStore: InMemorySecureStore())
      store.store(authResponse: Self.response(token: "access-a", refreshToken: "refresh-a", username: "first"))
      network = HeldNetwork(
        held: "refresh-a",
        replies: [
          "refresh-a": try {
            switch lateReply {
            case .success: (200, try JSONEncoder().encode(Self.renewedFirstAccount))
            case let .rejected(code): (code, Data(#"{"error":"invalid refresh token"}"#.utf8))
            }
          }(),
          "refresh-b": (200, try JSONEncoder().encode(Self.renewedSecondAccount))
        ]
      )
      manager = AuthSessionManager(
        authService: AuthService(environmentManager: AppEnvironmentManager(), session: network),
        sessionStore: store
      )
    }

    /// Returns once the refresh is waiting for its reply.
    func startRefresh() async -> Task<String?, Error> {
      let task = Task { try await manager.refreshAccessToken(rejected: store.authToken) }
      await network.waitUntilHeld()
      return task
    }

    func switchAccount() async {
      await manager.logout()
      store.store(authResponse: Self.secondAccount)
    }

    func assertSecondAccountIsSignedIn(_ message: String = "", line: UInt = #line) {
      XCTAssertEqual(store.authToken, "access-b", message, line: line)
      XCTAssertEqual(store.refreshToken, "refresh-b", message, line: line)
      XCTAssertEqual(store.currentUserID, Self.secondAccount.userId.uuidString, message, line: line)
      XCTAssertEqual(store.currentUsername, "second", message, line: line)
      XCTAssertEqual(signOuts.count, 1, "\(message) the switch itself", line: line)
    }

    private static func response(token: String, refreshToken: String, username: String) -> AuthResponse {
      AuthResponse(
        token: token,
        userId: UUID(),
        expiresIn: 3600,
        refreshToken: refreshToken,
        refreshExpiresIn: 86_400,
        username: username,
        email: "\(username)@example.com",
        dateOfBirth: Date(timeIntervalSince1970: 946_684_800)
      )
    }
  }

  @MainActor
  private final class HeldNetwork: HTTPClientSession {
    private let held: String
    private let replies: [String: (Int, Data)]
    private var reply: CheckedContinuation<Void, Never>?
    private var arrival: CheckedContinuation<Void, Never>?

    init(held: String, replies: [String: (Int, Data)]) {
      self.held = held
      self.replies = replies
    }

    func waitUntilHeld() async {
      guard reply == nil else { return }
      await withCheckedContinuation { arrival = $0 }
    }

    func release() {
      reply?.resume()
      reply = nil
    }

    @MainActor
    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
      let url = try XCTUnwrap(request.url)
      guard url.path.hasSuffix("/refresh") else {
        return (Data(), try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)))
      }
      let sent = try JSONDecoder().decode(AuthRefreshRequest.self, from: XCTUnwrap(request.httpBody)).refreshToken
      if sent == held {
        await withCheckedContinuation {
          reply = $0
          arrival?.resume()
          arrival = nil
        }
      }
      let (code, body) = try XCTUnwrap(replies[sent])
      return (body, try XCTUnwrap(HTTPURLResponse(url: url, statusCode: code, httpVersion: nil, headerFields: nil)))
    }
  }

  nonisolated private final class InMemorySecureStore: SecureStringStoring, @unchecked Sendable {
    private var values: [String: String] = [:]

    func string(for key: String) throws -> String? { values[key] }
    func setString(_ value: String, for key: String) throws { values[key] = value }
    func removeValue(for key: String) throws { values.removeValue(forKey: key) }
  }

  nonisolated private final class UnremovableSecureStore: SecureStringStoring, @unchecked Sendable {
    private var values: [String: String] = [:]

    func string(for key: String) throws -> String? { values[key] }
    func setString(_ value: String, for key: String) throws { values[key] = value }
    func removeValue(for _: String) throws { throw SecureStoreError.deleteFailed(errSecInteractionNotAllowed) }
  }

  private enum RefreshReply: Sendable {
    case status(Int, String)
    case failure(Error)
  }

  nonisolated private final class NetworkStub: HTTPClientSession, @unchecked Sendable {
    var reply: RefreshReply
    init(reply: RefreshReply) { self.reply = reply }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
      switch reply {
      case let .status(code, body):
        let url = try XCTUnwrap(request.url)
        let response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: code, httpVersion: nil, headerFields: nil))
        return (Data(body.utf8), response)
      case let .failure(error):
        throw error
      }
    }
  }

  /// Counts the notification that sends the app to the sign-in screen.
  private final class SignOutCounter: NSObject {
    private(set) var count = 0

    init(_ name: Notification.Name = .authSessionDidInvalidate) {
      super.init()
      NotificationCenter.default.addObserver(
        self,
        selector: #selector(signedOut),
        name: name,
        object: nil
      )
    }

    @objc private func signedOut() { count += 1 }
  }

  /// A signed-in user whose access token has expired, with the real auth
  /// client on a stubbed network.
  private struct Scene {
    let now: Date
    let store: SessionStoreMock
    let network: NetworkStub
    let manager: AuthSessionManager
    let signOuts: SignOutCounter

    @MainActor
    func assertSessionKept(_ name: String, line: UInt = #line) {
      XCTAssertFalse(store.authToken.isEmpty, "\(name): access token", line: line)
      XCTAssertEqual(store.refreshToken, "refresh-123", "\(name): refresh token", line: line)
      XCTAssertEqual(store.currentUserID, "user-123", "\(name): user", line: line)
      XCTAssertEqual(signOuts.count, 0, "\(name): sign-outs", line: line)
    }

    @MainActor
    func assertSessionCleared(_ name: String, line: UInt = #line) {
      XCTAssertEqual(store.authToken, "", "\(name): access token", line: line)
      XCTAssertEqual(store.refreshToken, "", "\(name): refresh token", line: line)
      XCTAssertEqual(signOuts.count, 1, "\(name): sign-outs", line: line)
    }
  }

  private func makeScene(reply: RefreshReply) -> Scene {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let store = SessionStoreMock()
    store.authToken = makeJWT(userID: UUID(), expiresAt: now.addingTimeInterval(-10))
    store.refreshToken = "refresh-123"
    store.refreshTokenExpiresAt = now.addingTimeInterval(7200)
    store.currentUserID = "user-123"
    let network = NetworkStub(reply: reply)
    return Scene(
      now: now,
      store: store,
      network: network,
      manager: AuthSessionManager(
        authService: AuthService(environmentManager: AppEnvironmentManager(), session: network),
        sessionStore: store,
        nowProvider: { now }
      ),
      signOuts: SignOutCounter()
    )
  }

  private func assertThrows(_ name: String, line: UInt = #line, _ body: () async throws -> Void) async {
    do {
      try await body()
      XCTFail("\(name): expected an error", line: line)
    } catch {}
  }

  private func makeJWT(userID: UUID, expiresAt: Date) -> String {
    let header = ["alg": "none", "typ": "JWT"]
    let payload: [String: Any] = [
      "userId": userID.uuidString,
      "exp": Int(expiresAt.timeIntervalSince1970)
    ]

    return [
      encodeSegment(header),
      encodeSegment(payload),
      "signature"
    ].joined(separator: ".")
  }

  private func encodeSegment(_ jsonObject: Any) -> String {
    let data = try! JSONSerialization.data(withJSONObject: jsonObject, options: [.sortedKeys])
    return data.base64EncodedString()
      .replacingOccurrences(of: "+", with: "-")
      .replacingOccurrences(of: "/", with: "_")
      .replacingOccurrences(of: "=", with: "")
  }
}

/// For the store stubs in this target. The app's own store does the check and
/// the write in one step.
extension AuthSessionStoring {
  func store(authResponse: AuthResponse, replacing refreshToken: String) async -> String? {
    guard await self.refreshToken == refreshToken else { return nil }
    await store(authResponse: authResponse)
    return await authToken
  }

  func clearSession(ifRefreshTokenIs refreshToken: String) async -> Bool {
    guard await self.refreshToken == refreshToken else { return false }
    await clearSession()
    return true
  }
}

extension AuthSessionStoring {
  func clearSession(ifAccessTokenIs accessToken: String) async -> Bool {
    guard await authToken == accessToken else { return false }
    await clearSession()
    return true
  }
}

/// For the session stubs in this target, which count one kind of sign-out.
extension AuthSessionManaging {
  func invalidateSession(rejected _: String) async {
    await invalidateSession()
  }
}
