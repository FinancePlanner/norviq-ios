import Combine
import Foundation
import StockPlanShared
import XCTest
@testable import financeplan

@MainActor
final class PushNotificationsCoordinatorTests: XCTestCase {
  private final class PushNotificationsServiceMock: PushNotificationsServicing, @unchecked Sendable {
    var registerCalls = 0
    var deactivateCalls = 0
    var lastRegisterDeviceToken: String?
    var lastRegisterEnvironment: PushAPNSEnvironment?
    var lastRegisterAuthorizationStatus: PushAuthorizationStatus?
    var earningsPreferences = financeplan.EarningsNotificationPreferencesResponse(enabled: true)

    func registerDevice(
      deviceToken: String,
      apnsEnvironment: PushAPNSEnvironment,
      authorizationStatus: PushAuthorizationStatus
    )
      async throws -> PushDeviceRegistrationResponse
    {
      registerCalls += 1
      lastRegisterDeviceToken = deviceToken
      lastRegisterEnvironment = apnsEnvironment
      lastRegisterAuthorizationStatus = authorizationStatus
      return PushDeviceRegistrationResponse(
        id: "device-1",
        deviceToken: deviceToken,
        platform: .ios,
        apnsEnvironment: apnsEnvironment,
        authorizationStatus: authorizationStatus,
        isActive: true,
        lastSeenAt: "2026-04-10T10:30:00Z"
      )
    }

    func deactivateDevice(deviceToken _: String) async throws {
      deactivateCalls += 1
    }

    func fetchEarningsPreferences() async throws -> financeplan.EarningsNotificationPreferencesResponse {
      earningsPreferences
    }

    func updateEarningsPreferences(enabled: Bool) async throws -> financeplan.EarningsNotificationPreferencesResponse {
      earningsPreferences = financeplan.EarningsNotificationPreferencesResponse(enabled: enabled)
      return earningsPreferences
    }
  }

  private final class PushPermissionProviderMock: PushPermissionProviding, @unchecked Sendable {
    var status: PushAuthorizationStatus
    var requestAuthorizationCalls = 0
    /// The status after iOS has asked; nil keeps it as it is.
    var answer: PushAuthorizationStatus?

    init(status: PushAuthorizationStatus) {
      self.status = status
    }

    func requestAuthorization() async throws -> Bool {
      requestAuthorizationCalls += 1
      if let answer { status = answer }
      return true
    }

    func currentAuthorizationStatus() async -> PushAuthorizationStatus {
      status
    }
  }

  private final class PushRemoteRegistrarMock: PushRemoteNotificationsRegistering, @unchecked Sendable {
    var registerCalls = 0
    var openSettingsCalls = 0

    func registerForRemoteNotifications() {
      registerCalls += 1
    }

    func openSystemSettings() {
      openSettingsCalls += 1
    }
  }

  private final class SessionStoreMock: AuthSessionStoring, @unchecked Sendable {
    var authToken: String = ""
    func setAuthToken(_ value: String) async {
      authToken = value
    }

    var refreshToken: String = ""
    func setRefreshToken(_ value: String) async {
      refreshToken = value
    }

    var authTokenExpiresAt: Date?
    func setAuthTokenExpiresAt(_ value: Date?) async {
      authTokenExpiresAt = value
    }

    var refreshTokenExpiresAt: Date?
    func setRefreshTokenExpiresAt(_ value: Date?) async {
      refreshTokenExpiresAt = value
    }

    var loginIsSignup: Bool = true
    func setLoginIsSignup(_ value: Bool) async {
      loginIsSignup = value
    }

    var currentUserID: String = ""
    func setCurrentUserID(_ value: String) async {
      currentUserID = value
    }

    var currentUsername: String = ""
    func setCurrentUsername(_ value: String) async {
      currentUsername = value
    }

    func store(authResponse _: AuthResponse) async {}
    func clearSession() async {}
    func hasCompletedInitialStockImport(for _: String) async -> Bool {
      false
    }

    func markInitialStockImportCompleted(for _: String) async {}
    func hasCompletedOnboardingQuestionnaire(for _: String) async -> Bool {
      false
    }

    func markOnboardingQuestionnaireCompleted(for _: String) async {}
    func requiresOnboardingQuestionnaire(for _: String) async -> Bool {
      false
    }

    func markOnboardingQuestionnaireRequired(for _: String) async {}
    func markPendingOnboardingAfterSignup(email _: String) async {}
    func hasPendingOnboardingAfterSignup(email _: String) async -> Bool {
      false
    }

    func clearPendingOnboardingAfterSignup(email _: String) async {}
  }

  private func makeDefaults() -> UserDefaults {
    let suiteName = "PushNotificationsCoordinatorTests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName) ?? .standard
    defaults.removePersistentDomain(forName: suiteName)
    return defaults
  }

  private func waitForCoordinatorTasks() async {
    await Task.yield()
    await Task.yield()
    await Task.yield()
  }

  // MARK: - Routes and the lock

  private func makeCoordinator() -> PushNotificationsCoordinator {
    PushNotificationsCoordinator(
      service: PushNotificationsServiceMock(),
      permissionProvider: PushPermissionProviderMock(status: .authorized),
      remoteRegistrar: PushRemoteRegistrarMock(),
      sessionStore: SessionStoreMock(),
      userDefaults: makeDefaults(),
      environmentResolver: { .development }
    )
  }

  private let push = PushNotificationRoute(kind: .targetHit, symbol: "AAPL")
  private let invites = [
    PushNotificationRoute(kind: .socialInvite, symbol: nil, inviteCode: "abc"),
    PushNotificationRoute(kind: .groupInvite, symbol: nil, groupLink: .invite(code: "abc"))
  ]

  /// A tapped push arrives before the scene is active, when nothing has
  /// decided yet whether the app has to be locked.
  func testARouteThatArrivesFirstWaitsForTheLock() {
    var now = Date(timeIntervalSince1970: 1_800_000_000)
    let lock = AppLockManager(graceWindow: 30, nowProvider: { now })
    let coordinator = makeCoordinator()
    lock.appDidEnterBackground()
    now = now.addingTimeInterval(45)
    coordinator.handleIncomingRoute(push)

    XCTAssertNil(coordinator.nextRoute(lock: lock, isAuthenticated: true, isLockEnabled: true))
    XCTAssertTrue(lock.isLocked)

    lock.clear()
    XCTAssertEqual(coordinator.nextRoute(lock: lock, isAuthenticated: true, isLockEnabled: true), push)
    XCTAssertNil(coordinator.nextRoute(lock: lock, isAuthenticated: true, isLockEnabled: true))
  }

  /// A push can arrive with the app in the background, which is not a return.
  func testARouteDoesNotEndAnAbsence() {
    var now = Date(timeIntervalSince1970: 1_800_000_000)
    let lock = AppLockManager(graceWindow: 30, nowProvider: { now })
    let coordinator = makeCoordinator()
    lock.appDidEnterBackground()
    now = now.addingTimeInterval(10)
    coordinator.handleIncomingRoute(push)
    XCTAssertEqual(coordinator.nextRoute(lock: lock, isAuthenticated: true, isLockEnabled: true), push)

    now = now.addingTimeInterval(35)
    lock.lockIfNeeded(isAuthenticated: true, isEnabled: true)

    XCTAssertTrue(lock.isLocked)
  }

  /// Each arrival finds its own route, not the one before it.
  func testARouteCanBeConsumedWhenItsArrivalIsAnnounced() async {
    let coordinator = makeCoordinator()
    var consumed: [PushNotificationRoute?] = []
    var arrival: XCTestExpectation?
    let subscription = coordinator.routeArrivals.sink { _ in
      consumed.append(coordinator.consumePendingNotificationRoute())
      arrival?.fulfill()
    }
    for route in [push] + invites {
      let announced = expectation(description: "\(route.kind)")
      arrival = announced
      coordinator.handleIncomingRoute(route)
      await fulfillment(of: [announced], timeout: 2)
    }
    subscription.cancel()
    XCTAssertEqual(consumed, [push] + invites)
  }

  func testSigningOutDropsTheWaitingRoute() {
    for route in [push] + invites {
      let coordinator = makeCoordinator()
      coordinator.handleIncomingRoute(route)
      coordinator.sessionDidEnd(whileSignedIn: true)
      XCTAssertNil(coordinator.pendingNotificationRoute, "\(route.kind)")
    }
  }

  /// The saved session was refused at launch: a push was for that account, an
  /// invite link is for whoever signs in.
  func testARefusedSessionAtLaunchKeepsOnlyInvites() {
    let coordinator = makeCoordinator()
    for route in [push, PushNotificationRoute(kind: .groupInvite, symbol: nil, groupLink: .invitations)] {
      coordinator.handleIncomingRoute(route)
      coordinator.sessionDidEnd(whileSignedIn: false)
      XCTAssertNil(coordinator.pendingNotificationRoute, "\(route.kind)")
    }
    for route in invites {
      coordinator.handleIncomingRoute(route)
      coordinator.sessionDidEnd(whileSignedIn: false)
      XCTAssertEqual(coordinator.pendingNotificationRoute, route)
    }
  }

  func testHandleAuthenticatedSession_ShowsExplainerForFirstTimeUndeterminedStatus() async {
    let service = PushNotificationsServiceMock()
    let permission = PushPermissionProviderMock(status: .notDetermined)
    let registrar = PushRemoteRegistrarMock()
    let sessionStore = SessionStoreMock()
    await sessionStore.setCurrentUserID("user-1")

    let coordinator = PushNotificationsCoordinator(
      service: service,
      permissionProvider: permission,
      remoteRegistrar: registrar,
      sessionStore: sessionStore,
      userDefaults: makeDefaults(),
      environmentResolver: { .development }
    )

    coordinator.handleAuthenticatedSessionBecameActive()
    await waitForCoordinatorTasks()

    XCTAssertTrue(coordinator.showPostLoginExplainer)
    XCTAssertFalse(coordinator.isOptedIn)
    XCTAssertEqual(coordinator.authorizationStatus, .notDetermined)
  }

  func testEnableFromExplainer_TransitionsToRegisteredStateWhenPermissionGranted() async {
    let service = PushNotificationsServiceMock()
    let permission = PushPermissionProviderMock(status: .notDetermined)
    let registrar = PushRemoteRegistrarMock()
    let sessionStore = SessionStoreMock()
    await sessionStore.setCurrentUserID("user-1")

    let coordinator = PushNotificationsCoordinator(
      service: service,
      permissionProvider: permission,
      remoteRegistrar: registrar,
      sessionStore: sessionStore,
      userDefaults: makeDefaults(),
      environmentResolver: { .development }
    )

    coordinator.didRegisterForRemoteNotifications(deviceTokenData: Data([0xAA, 0xBB, 0xCC]))
    permission.status = .authorized

    await coordinator.enableFromExplainer()
    await waitForCoordinatorTasks()

    XCTAssertFalse(coordinator.showPostLoginExplainer)
    XCTAssertTrue(coordinator.isOptedIn)
    XCTAssertEqual(permission.requestAuthorizationCalls, 1)
    XCTAssertGreaterThanOrEqual(registrar.registerCalls, 1)
    XCTAssertGreaterThanOrEqual(service.registerCalls, 1)
    XCTAssertEqual(service.lastRegisterDeviceToken, "aabbcc")
    XCTAssertEqual(service.lastRegisterEnvironment, .development)
    XCTAssertEqual(service.lastRegisterAuthorizationStatus, .authorized)
  }

  func testSetNotificationsEnabledFalse_DeactivatesToken() async {
    let service = PushNotificationsServiceMock()
    let permission = PushPermissionProviderMock(status: .authorized)
    let registrar = PushRemoteRegistrarMock()
    let sessionStore = SessionStoreMock()
    await sessionStore.setCurrentUserID("user-1")

    let coordinator = PushNotificationsCoordinator(
      service: service,
      permissionProvider: permission,
      remoteRegistrar: registrar,
      sessionStore: sessionStore,
      userDefaults: makeDefaults(),
      environmentResolver: { .development }
    )

    coordinator.didRegisterForRemoteNotifications(deviceTokenData: Data([0xAA, 0xBB]))
    await coordinator.setNotificationsEnabled(false)

    XCTAssertFalse(coordinator.isOptedIn)
    XCTAssertEqual(service.deactivateCalls, 1)
  }

  // MARK: - Alert switches

  private func makeAlertCoordinator(
    _ permission: PushPermissionProviderMock,
    registrar: PushRemoteRegistrarMock
  ) async -> PushNotificationsCoordinator {
    let sessionStore = SessionStoreMock()
    await sessionStore.setCurrentUserID("user-1")
    return PushNotificationsCoordinator(
      service: PushNotificationsServiceMock(),
      permissionProvider: permission,
      remoteRegistrar: registrar,
      sessionStore: sessionStore,
      userDefaults: makeDefaults(),
      environmentResolver: { .development }
    )
  }

  /// The opt-in stays after a refusal, so the second try must not pass on it.
  func testAnAlertSwitchStaysOffWhenTheUserRefusesNotifications() async {
    let permission = PushPermissionProviderMock(status: .notDetermined)
    permission.answer = .denied
    let registrar = PushRemoteRegistrarMock()
    let coordinator = await makeAlertCoordinator(permission, registrar: registrar)

    let first = await coordinator.ensureNotificationsAllowed()
    XCTAssertFalse(first)
    XCTAssertEqual(permission.requestAuthorizationCalls, 1)
    XCTAssertEqual(registrar.openSettingsCalls, 0)

    // iOS asks only once: from now on the way there is the Settings app.
    let second = await coordinator.ensureNotificationsAllowed()
    XCTAssertFalse(second)
    XCTAssertEqual(permission.requestAuthorizationCalls, 1)
    XCTAssertEqual(registrar.openSettingsCalls, 1)
  }

  func testAnAlertSwitchTurnsOnWhenTheUserAllowsNotifications() async {
    let permission = PushPermissionProviderMock(status: .notDetermined)
    permission.answer = .authorized
    let coordinator = await makeAlertCoordinator(permission, registrar: PushRemoteRegistrarMock())

    let allowed = await coordinator.ensureNotificationsAllowed()
    XCTAssertTrue(allowed)
    XCTAssertTrue(coordinator.isOptedIn)

    // Already allowed: nothing to ask.
    let again = await coordinator.ensureNotificationsAllowed()
    XCTAssertTrue(again)
    XCTAssertEqual(permission.requestAuthorizationCalls, 1)
  }

  /// Turned off in the Settings app after the app had read the permission.
  func testAnAlertSwitchReadsThePermissionAgain() async {
    let permission = PushPermissionProviderMock(status: .authorized)
    let registrar = PushRemoteRegistrarMock()
    let coordinator = await makeAlertCoordinator(permission, registrar: registrar)
    await coordinator.setNotificationsEnabled(true)
    permission.status = .denied

    let allowed = await coordinator.ensureNotificationsAllowed()
    XCTAssertFalse(allowed)
    XCTAssertEqual(registrar.openSettingsCalls, 1)
  }

  func testHandleIncomingRemoteNotification_OpenPortfolioAction_QueuesPortfolioRoute() async {
    let service = PushNotificationsServiceMock()
    let permission = PushPermissionProviderMock(status: .authorized)
    let registrar = PushRemoteRegistrarMock()
    let sessionStore = SessionStoreMock()
    await sessionStore.setCurrentUserID("user-1")

    let coordinator = PushNotificationsCoordinator(
      service: service,
      permissionProvider: permission,
      remoteRegistrar: registrar,
      sessionStore: sessionStore,
      userDefaults: makeDefaults(),
      environmentResolver: { .development }
    )

    coordinator.handleIncomingRemoteNotification(
      userInfo: [
        "type": "target_hit",
        "symbol": "AAPL",
        "scenario": "bull"
      ],
      userAction: .openPortfolio
    )

    let route = coordinator.consumePendingNotificationRoute()
    XCTAssertEqual(route?.kind, .openPortfolio)
    XCTAssertEqual(route?.symbol, "AAPL")
    XCTAssertEqual(route?.scenario, "bull")
  }

  func testPayloadParser_ParsesTargetHitPayload() async {
    await Task.yield()
    let route = PushNotificationPayloadParser.parse(
      userInfo: [
        "type": "target_hit",
        "symbol": "MSFT",
        "scenario": "base",
        "targetId": "target-1",
        "deepLink": "financeplan://stocks/MSFT"
      ]
    )

    XCTAssertEqual(route?.kind, .targetHit)
    XCTAssertEqual(route?.symbol, "MSFT")
    XCTAssertEqual(route?.scenario, "base")
    XCTAssertEqual(route?.targetID, "target-1")
    XCTAssertEqual(route?.deepLink, "financeplan://stocks/MSFT")
  }

  func testPayloadParser_ParsesEarningsReminderPayload() async {
    await Task.yield()
    let route = PushNotificationPayloadParser.parse(
      userInfo: [
        "type": "earnings_reminder",
        "symbol": "AAPL",
        "earningsDate": "2026-05-12",
        "leadDays": 7,
        "deepLink": "financeplan://stocks/AAPL"
      ]
    )

    XCTAssertEqual(route?.kind, .earningsReminder)
    XCTAssertEqual(route?.symbol, "AAPL")
    XCTAssertEqual(route?.earningsDate, "2026-05-12")
    XCTAssertEqual(route?.leadDays, 7)
    XCTAssertEqual(route?.deepLink, "financeplan://stocks/AAPL")
  }

  func testPayloadParser_ParsesBudgetDriftPayload() async {
    await Task.yield()
    let route = PushNotificationPayloadParser.parse(
      userInfo: [
        "type": "budget",
        "snapshot_id": "snapshot-1",
        "scope": "dining-out",
        "deepLink": "norviq://expenses?month=2026-07-01"
      ]
    )

    XCTAssertEqual(route?.kind, .budget)
    XCTAssertEqual(route?.snapshotID, "snapshot-1")
    XCTAssertEqual(route?.budgetScope, "dining-out")
  }

  /// The payload `internal/platform/push/messages.go` sends.
  func testPayloadParser_ParsesServerBudgetAlert() async {
    await Task.yield()
    let route = PushNotificationPayloadParser.parse(
      userInfo: [
        "type": "budget_alert",
        "threshold": 80,
        "snapshotId": "snapshot-1",
        "deepLink": "financeplan://budget"
      ]
    )

    XCTAssertEqual(route?.kind, .budget)
    XCTAssertEqual(route?.snapshotID, "snapshot-1")
  }

  /// The payload `internal/platform/push/messages.go` sends.
  func testPayloadParser_ParsesServerRebalanceDrift() async {
    await Task.yield()
    let route = PushNotificationPayloadParser.parse(
      userInfo: [
        "type": "rebalance_drift",
        "alertId": "alert-1",
        "portfolioId": "portfolio-1",
        "deepLink": "financeplan://portfolios/portfolio-1/rebalancing"
      ]
    )

    XCTAssertEqual(route?.kind, .rebalanceDrift)
    XCTAssertEqual(route?.portfolioListID, "portfolio-1")
  }
}
