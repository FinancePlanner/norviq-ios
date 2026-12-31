import Foundation
import Security
import StockPlanShared
import XCTest
@testable import financeplan

@MainActor
final class AuthSessionStoreTests: XCTestCase {
  nonisolated private final class InMemorySecureStore: SecureStringStoring, @unchecked Sendable {
    private var values: [String: String] = [:]

    func string(for key: String) throws -> String? {
      values[key]
    }

    func setString(_ value: String, for key: String) throws {
      values[key] = value
    }

    func removeValue(for key: String) throws {
      values.removeValue(forKey: key)
    }
  }

  private final class BrokenSecureStore: SecureStringStoring {
    func string(for key: String) throws -> String? {
      throw SecureStoreError.readFailed(errSecAuthFailed)
    }

    func setString(_ value: String, for key: String) throws {
      throw SecureStoreError.writeFailed(errSecAuthFailed)
    }

    func removeValue(for key: String) throws {
      throw SecureStoreError.deleteFailed(errSecAuthFailed)
    }
  }

  @MainActor
  func testStoreAuthResponse_PrefersJWTExpirationWhenPresent() async throws {
    await Task.yield()
    let defaults = try XCTUnwrap(UserDefaults(suiteName: #function))
    defaults.removePersistentDomain(forName: #function)
    let secureStore = InMemorySecureStore()
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let userID = try XCTUnwrap(UUID(uuidString: "11111111-1111-1111-1111-111111111111"))
    let jwtExpiry = now.addingTimeInterval(600)
    let store = UserDefaultsAuthSessionStore(
      defaults: defaults,
      secureStore: secureStore,
      nowProvider: { now }
    )

    store.store(
      authResponse: AuthResponse(
        token: makeJWT(userID: userID, expiresAt: jwtExpiry),
        userId: userID,
        expiresIn: 3600,
        refreshToken: "refresh-123",
        refreshExpiresIn: 86_400,
        username: "valid_user",
        email: "user@example.com",
        dateOfBirth: Date(timeIntervalSince1970: 946684800)
      )
    )

    XCTAssertEqual(store.authTokenExpiresAt, jwtExpiry)
    XCTAssertEqual(store.refreshTokenExpiresAt, now.addingTimeInterval(86_400))
    XCTAssertEqual(store.currentUserID, userID.uuidString)
    XCTAssertEqual(store.authToken, makeJWT(userID: userID, expiresAt: jwtExpiry))
  }

  /// Async with no suspension point: this test mutates a named UserDefaults suite
  /// and aborts if an `await` is introduced, but a synchronous test in a
  /// @MainActor class aborts the whole process. The test-target .swiftformat
  /// keeps `async` from being stripped for want of an `await`.
  @MainActor
  func testStoreAuthResponse_WithOpaqueToken_FallsBackToExpiresIn() async throws {
    let defaults = try XCTUnwrap(UserDefaults(suiteName: #function))
    defaults.removePersistentDomain(forName: #function)
    let secureStore = InMemorySecureStore()
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let userID = try XCTUnwrap(UUID(uuidString: "11111111-1111-1111-1111-111111111111"))
    let store = UserDefaultsAuthSessionStore(
      defaults: defaults,
      secureStore: secureStore,
      nowProvider: { now }
    )

    store.store(
      authResponse: AuthResponse(
        token: "opaque-token",
        userId: userID,
        expiresIn: 3600,
        refreshToken: "refresh-123",
        refreshExpiresIn: 86_400,
        username: "valid_user",
        email: "user@example.com",
        dateOfBirth: Date(timeIntervalSince1970: 946684800)
      )
    )

    XCTAssertEqual(store.authTokenExpiresAt, now.addingTimeInterval(3600))
    XCTAssertEqual(store.refreshTokenExpiresAt, now.addingTimeInterval(86_400))
  }

  @MainActor
  func testStoreAuthResponse_WhenSecureStoreFails_DoesNotFallBackToUserDefaults() async throws {
    await Task.yield()
    let defaults = try XCTUnwrap(UserDefaults(suiteName: #function))
    defaults.removePersistentDomain(forName: #function)
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let userID = try XCTUnwrap(UUID(uuidString: "11111111-1111-1111-1111-111111111111"))
    let store = UserDefaultsAuthSessionStore(
      defaults: defaults,
      secureStore: BrokenSecureStore(),
      nowProvider: { now }
    )

    store.store(
      authResponse: AuthResponse(
        token: "opaque-token",
        userId: userID,
        expiresIn: 3600,
        refreshToken: "refresh-123",
        refreshExpiresIn: 86_400,
        username: "valid_user",
        email: "user@example.com",
        dateOfBirth: Date(timeIntervalSince1970: 946684800)
      )
    )

    XCTAssertEqual(store.authToken, "")
    XCTAssertEqual(store.refreshToken, "")
    XCTAssertNil(defaults.string(forKey: "auth_token"))
    XCTAssertNil(defaults.string(forKey: "refresh_token"))
    XCTAssertEqual(store.currentUserID, "")
  }

  @MainActor
  func testPendingSignupEmailIsNormalizedForOnboardingRouting() async throws {
    await Task.yield()
    let defaults = try XCTUnwrap(UserDefaults(suiteName: #function))
    defaults.removePersistentDomain(forName: #function)
    let store = UserDefaultsAuthSessionStore(
      defaults: defaults,
      secureStore: InMemorySecureStore()
    )

    store.markPendingOnboardingAfterSignup(email: " New.User@Example.COM ")

    XCTAssertTrue(store.hasPendingOnboardingAfterSignup(email: "new.user@example.com"))
    XCTAssertTrue(store.hasPendingOnboardingAfterSignup(email: " NEW.USER@example.com "))
    XCTAssertFalse(store.hasPendingOnboardingAfterSignup(email: "other@example.com"))
  }

  @MainActor
  func testCompletingOnboardingClearsRequiredOnboardingForUser() async throws {
    await Task.yield()
    let defaults = try XCTUnwrap(UserDefaults(suiteName: #function))
    defaults.removePersistentDomain(forName: #function)
    let store = UserDefaultsAuthSessionStore(
      defaults: defaults,
      secureStore: InMemorySecureStore()
    )

    store.markOnboardingQuestionnaireRequired(for: "user-1")

    XCTAssertTrue(store.requiresOnboardingQuestionnaire(for: "user-1"))

    store.markOnboardingQuestionnaireCompleted(for: "user-1")

    XCTAssertFalse(store.requiresOnboardingQuestionnaire(for: "user-1"))
    XCTAssertTrue(store.hasCompletedOnboardingQuestionnaire(for: "user-1"))
  }

  /// A phone can still have the code of an earlier session, also the same user's.
  @MainActor
  func testANewSessionStartsWithoutASecurityCode() async throws {
    await Task.yield()
    let defaults = try XCTUnwrap(UserDefaults(suiteName: #function))
    defaults.removePersistentDomain(forName: #function)
    let securityCode = SecurityCodeManager(store: InMemorySecureStore())
    let store = UserDefaultsAuthSessionStore(
      defaults: defaults,
      secureStore: InMemorySecureStore(),
      clearSecurityCode: { securityCode.clearCode() }
    )
    try securityCode.setCode("123456")

    store.store(authResponse: makeResponse(refreshToken: "refresh-1"))

    XCTAssertFalse(securityCode.isEnabled)
    XCTAssertEqual(store.refreshToken, "refresh-1")
  }

  @MainActor
  func testARefreshedSessionKeepsItsSecurityCode() async throws {
    await Task.yield()
    let defaults = try XCTUnwrap(UserDefaults(suiteName: #function))
    defaults.removePersistentDomain(forName: #function)
    let securityCode = SecurityCodeManager(store: InMemorySecureStore())
    let store = UserDefaultsAuthSessionStore(
      defaults: defaults,
      secureStore: InMemorySecureStore(),
      clearSecurityCode: { securityCode.clearCode() }
    )
    store.store(authResponse: makeResponse(refreshToken: "refresh-1"))
    try securityCode.setCode("123456")

    // As the app calls it. The stubs' versions of these two would win otherwise.
    let session: any AuthSessionStoring = store
    let renewed = await session.store(authResponse: makeResponse(refreshToken: "refresh-2"), replacing: "refresh-1")
    let late = await session.store(authResponse: makeResponse(refreshToken: "refresh-3"), replacing: "refresh-1")
    let endedAnOldOne = await session.clearSession(ifRefreshTokenIs: "refresh-1")

    XCTAssertEqual(renewed, "opaque-token")
    XCTAssertNil(late)
    XCTAssertFalse(endedAnOldOne)
    XCTAssertTrue(try securityCode.verifyCode("123456"))
    XCTAssertEqual(store.refreshToken, "refresh-2")

    let ended = await session.clearSession(ifRefreshTokenIs: "refresh-2")
    XCTAssertTrue(ended)
    XCTAssertFalse(securityCode.isEnabled)
  }

  private func makeResponse(refreshToken: String) -> AuthResponse {
    AuthResponse(
      token: "opaque-token",
      userId: UUID(),
      expiresIn: 3600,
      refreshToken: refreshToken,
      refreshExpiresIn: 86_400,
      username: "valid_user",
      email: "user@example.com",
      dateOfBirth: Date(timeIntervalSince1970: 946_684_800)
    )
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
