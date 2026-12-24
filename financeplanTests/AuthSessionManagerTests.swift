import Foundation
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

      await assertThrows(name) { _ = try await scene.manager.refreshAccessToken() }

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

      await assertThrows(name) { _ = try await scene.manager.refreshAccessToken() }

      scene.assertSessionCleared(name)
    }
  }

  func testForcedRefresh_WithoutAUsableRefreshToken_ClearsTheSession() async {
    let scene = makeScene(reply: .failure(URLError(.notConnectedToInternet)))
    scene.store.refreshTokenExpiresAt = scene.now.addingTimeInterval(-5)

    await assertThrows("expired refresh token") { _ = try await scene.manager.refreshAccessToken() }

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

    override init() {
      super.init()
      NotificationCenter.default.addObserver(
        self,
        selector: #selector(signedOut),
        name: .authSessionDidInvalidate,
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
