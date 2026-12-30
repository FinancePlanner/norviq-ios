import LocalAuthentication
import Security
import XCTest
@testable import financeplan

@MainActor
final class AppLockManagerTests: XCTestCase {
  nonisolated private final class SecureStoreStub: SecureStringStoring, @unchecked Sendable {
    var values: [String: String] = [:]
    var writeError: Error?
    var removeError: Error?

    func string(for key: String) throws -> String? {
      values[key]
    }

    func setString(_ value: String, for key: String) throws {
      if let writeError {
        throw writeError
      }
      values[key] = value
    }

    func removeValue(for key: String) throws {
      if let removeError {
        throw removeError
      }
      values.removeValue(forKey: key)
    }
  }

  private final class ContextStub: LAContext, @unchecked Sendable {
    var canEvaluate = true
    var evaluateResult = true
    var evaluateError: Error?
    var evaluations = 0
    var whileEvaluating: @MainActor () -> Void = {}

    override func canEvaluatePolicy(_ policy: LAPolicy, error: NSErrorPointer) -> Bool {
      if !canEvaluate {
        error?.pointee = LAError(.passcodeNotSet) as NSError
      }
      return canEvaluate
    }

    override func evaluatePolicy(
      _ policy: LAPolicy,
      localizedReason: String
    )
      async throws -> Bool
    {
      evaluations += 1
      await whileEvaluating()
      if let evaluateError {
        throw evaluateError
      }
      return evaluateResult
    }
  }

  func testEnforceIfNeeded_DoesNotLockWithinGraceWindow() async {
    var now = Date(timeIntervalSince1970: 1_800_000_000)
    let context = ContextStub()
    let manager = AppLockManager(
      graceWindow: 30,
      nowProvider: { now },
      contextFactory: { context }
    )

    manager.appDidEnterBackground()
    now = now.addingTimeInterval(10)

    let result = await manager.enforceIfNeeded(isAuthenticated: true, isEnabled: true)
    XCTAssertEqual(result, .notRequired)
    XCTAssertFalse(manager.isLocked)
  }

  func testEnforceIfNeeded_UnlocksWhenAuthenticationSucceeds() async {
    var now = Date(timeIntervalSince1970: 1_800_000_000)
    let context = ContextStub()
    context.canEvaluate = true
    context.evaluateResult = true

    let manager = AppLockManager(
      graceWindow: 30,
      nowProvider: { now },
      contextFactory: { context }
    )

    manager.appDidEnterBackground()
    now = now.addingTimeInterval(45)

    let result = await manager.enforceIfNeeded(isAuthenticated: true, isEnabled: true)
    XCTAssertEqual(result, .unlocked)
    XCTAssertFalse(manager.isLocked)
  }

  func testEnforceIfNeeded_RequiresReauthenticationWhenPolicyUnavailable() async {
    var now = Date(timeIntervalSince1970: 1_800_000_000)
    let context = ContextStub()
    context.canEvaluate = false

    let manager = AppLockManager(
      graceWindow: 30,
      nowProvider: { now },
      contextFactory: { context }
    )

    manager.appDidEnterBackground()
    now = now.addingTimeInterval(45)

    let result = await manager.enforceIfNeeded(isAuthenticated: true, isEnabled: true)
    XCTAssertEqual(result, .requiresReauthentication)
    XCTAssertTrue(manager.isLocked)
  }

  // MARK: - Once locked, stay locked

  /// Time, device and manager for an app that locked after 45 s away, with the
  /// prompt cancelled.
  @MainActor
  private final class LockedApp {
    var now = Date(timeIntervalSince1970: 1_800_000_000)
    let context = ContextStub()
    private(set) lazy var manager = AppLockManager(
      graceWindow: 30,
      nowProvider: { self.now },
      contextFactory: { self.context }
    )

    init() async {
      context.evaluateError = LAError(.userCancel)
      leave(for: 45)
      let result = await enforce()
      XCTAssertEqual(result, .locked)
      XCTAssertEqual(context.evaluations, 1)
    }

    func leave(for seconds: TimeInterval) {
      manager.appDidEnterBackground()
      now = now.addingTimeInterval(seconds)
    }

    func enforce(isAuthenticated: Bool = true, isEnabled: Bool = true) async -> AppLockEnforcementResult {
      await manager.enforceIfNeeded(isAuthenticated: isAuthenticated, isEnabled: isEnabled)
    }
  }

  func testLocked_LeavingAndReturningWithinTheGraceWindow_StaysLocked() async {
    let app = await LockedApp()

    for _ in 0..<3 {
      app.leave(for: 5)
      let result = await app.enforce()

      XCTAssertEqual(result, .locked)
      XCTAssertTrue(app.manager.isLocked)
    }
  }

  func testLocked_ReturningAfterTheGraceWindow_StaysLocked() async {
    let app = await LockedApp()

    app.leave(for: 300)
    let result = await app.enforce()

    XCTAssertEqual(result, .locked)
    XCTAssertTrue(app.manager.isLocked)
  }

  func testLocked_ReturningAsksAgainAndUnlocks() async {
    let app = await LockedApp()
    app.context.evaluateError = nil

    app.leave(for: 5)
    let result = await app.enforce()

    XCTAssertEqual(result, .unlocked)
    XCTAssertFalse(app.manager.isLocked)
    XCTAssertEqual(app.context.evaluations, 2)
  }

  func testLocked_TurningTheSettingOffUnlocks() async {
    let app = await LockedApp()

    let turnedOff = await app.enforce(isEnabled: false)
    let turnedOnAgain = await app.enforce()

    XCTAssertEqual(turnedOff, .notRequired)
    XCTAssertEqual(turnedOnAgain, .notRequired)
    XCTAssertFalse(app.manager.isLocked)
  }

  func testLocked_SigningOutUnlocks() async {
    let app = await LockedApp()

    let signedOut = await app.enforce(isAuthenticated: false)
    let signedInAgain = await app.enforce()

    XCTAssertEqual(signedOut, .notRequired)
    XCTAssertEqual(signedInAgain, .notRequired)
    XCTAssertFalse(app.manager.isLocked)
  }

  // MARK: - The prompt itself makes the app inactive, then active again

  func testCancelledPrompt_DoesNotAskAgainUntilTheAppIsLeft() async {
    let app = await LockedApp()

    // The prompt closing makes the scene active, which enforces again.
    for _ in 0..<3 {
      let result = await app.enforce()
      XCTAssertEqual(result, .locked)
    }

    XCTAssertEqual(app.context.evaluations, 1)
  }

  func testCancelledUnlockButton_DoesNotAskAgain() async {
    let app = await LockedApp()

    let unlocked = await app.manager.unlock()
    let result = await app.enforce()

    XCTAssertFalse(unlocked)
    XCTAssertTrue(app.manager.isLocked)
    XCTAssertEqual(result, .locked)
    XCTAssertEqual(app.context.evaluations, 2, "one automatic prompt and one from the button")
  }

  func testPromptThatReportsBackground_DoesNotAskAgain() async {
    let app = await LockedApp()
    app.context.whileEvaluating = { app.manager.appDidEnterBackground() }

    app.leave(for: 5)
    _ = await app.enforce()
    let result = await app.enforce()

    XCTAssertEqual(result, .locked)
    XCTAssertEqual(app.context.evaluations, 2, "one per return to the app")
  }

  func testUnlocking_DoesNotAskAgainWhenThePromptCloses() async {
    let app = await LockedApp()
    app.context.evaluateError = nil

    app.leave(for: 45)
    let unlocked = await app.enforce()
    let promptClosed = await app.enforce()

    XCTAssertEqual(unlocked, .unlocked)
    XCTAssertEqual(promptClosed, .notRequired)
    XCTAssertEqual(app.context.evaluations, 2)
  }

  func testUnlockButton_DoesNotAskAgainWhenThePromptCloses() async {
    let app = await LockedApp()
    app.context.evaluateError = nil

    let unlocked = await app.manager.unlock()
    let promptClosed = await app.enforce()

    XCTAssertTrue(unlocked)
    XCTAssertEqual(promptClosed, .notRequired)
    XCTAssertFalse(app.manager.isLocked)
    XCTAssertEqual(app.context.evaluations, 2)
  }

  /// A refused session can end it, and then the sign-in screen is showing.
  func testSessionEndingWhileThePromptIsUp_LeavesTheAppOpen() async {
    for error in [LAError(.userCancel), LAError(.invalidContext)] {
      let app = await LockedApp()
      app.context.evaluateError = error
      app.context.whileEvaluating = { app.manager.clear() }

      let unlocked = await app.manager.unlock()

      XCTAssertFalse(unlocked)
      XCTAssertFalse(app.manager.isLocked, "\(error.code)")
    }
  }

  /// The active event can arrive while the prompt is still up.
  func testEnforcingWhileThePromptIsUp_StaysLockedWithoutASecondPrompt() async {
    let app = await LockedApp()
    var second: Task<AppLockEnforcementResult, Never>?
    app.context.whileEvaluating = {
      second = second ?? Task { await app.enforce() }
    }

    app.leave(for: 5)
    _ = await app.enforce()
    let result = await second?.value

    XCTAssertEqual(result, .locked)
    XCTAssertEqual(app.context.evaluations, 2)
  }

  // MARK: - Covered before anything is awaited

  /// Locking is separate from asking, so the screen is covered while the
  /// prompt and the network calls behind it are still to come.
  func testLockIfNeeded_LocksWithoutAsking() async {
    var now = Date(timeIntervalSince1970: 1_800_000_000)
    let context = ContextStub()
    let manager = AppLockManager(graceWindow: 30, nowProvider: { now }, contextFactory: { context })
    manager.appDidEnterBackground()
    now = now.addingTimeInterval(45)

    manager.lockIfNeeded(isAuthenticated: true, isEnabled: true)

    XCTAssertTrue(manager.isLocked)
    XCTAssertEqual(context.evaluations, 0)

    let result = await manager.enforceIfNeeded(isAuthenticated: true, isEnabled: true)
    XCTAssertEqual(result, .unlocked)
    XCTAssertEqual(context.evaluations, 1)
  }

  func testLockIfNeeded_LeavesAShortAbsenceASignedOutAppAndTheSettingOffAlone() {
    for (away, isAuthenticated, isEnabled) in [(10.0, true, true), (45, false, true), (45, true, false)] {
      var now = Date(timeIntervalSince1970: 1_800_000_000)
      let manager = AppLockManager(graceWindow: 30, nowProvider: { now }, contextFactory: { ContextStub() })
      manager.appDidEnterBackground()
      now = now.addingTimeInterval(away)

      manager.lockIfNeeded(isAuthenticated: isAuthenticated, isEnabled: isEnabled)

      XCTAssertFalse(manager.isLocked, "\(away) s, authenticated \(isAuthenticated), enabled \(isEnabled)")
    }
  }

  // MARK: - While the session is being restored

  /// Changing the language puts up the splash and restores the session again.
  func testLeavingDuringTheSplash_KeepsTheLock() async {
    let app = await LockedApp()

    app.manager.lockIfNeeded(isAuthenticated: nil, isEnabled: true)

    XCTAssertTrue(app.manager.isLocked)
    let result = await app.manager.enforceIfNeeded(isAuthenticated: nil, isEnabled: true)
    XCTAssertEqual(result, .locked)
    XCTAssertEqual(app.context.evaluations, 1, "no prompt over the splash")
  }

  func testLeavingDuringTheSplash_StillCountsAsAnAbsence() {
    var now = Date(timeIntervalSince1970: 1_800_000_000)
    let manager = AppLockManager(graceWindow: 30, nowProvider: { now }, contextFactory: { ContextStub() })
    manager.appDidEnterBackground()
    now = now.addingTimeInterval(45)

    manager.appDidBecomeActive(isAuthenticated: nil, isEnabled: true)
    XCTAssertFalse(manager.isLocked)
    manager.appDidBecomeActive(isAuthenticated: true, isEnabled: true)

    XCTAssertTrue(manager.isLocked)
  }

  /// Control Center makes the app active again without it having been left.
  func testAShortAbsence_DoesNotCountLater() {
    var now = Date(timeIntervalSince1970: 1_800_000_000)
    let manager = AppLockManager(graceWindow: 30, nowProvider: { now }, contextFactory: { ContextStub() })
    manager.appDidEnterBackground()
    now = now.addingTimeInterval(10)
    manager.appDidBecomeActive(isAuthenticated: true, isEnabled: true)

    now = now.addingTimeInterval(60)
    manager.appDidBecomeActive(isAuthenticated: true, isEnabled: true)

    XCTAssertFalse(manager.isLocked)
  }

  // MARK: - Launch arguments

  /// `-useFaceID NO` reaches the settings of every build. Release drops them.
  func testLaunchArgumentsCannotTurnTheLockOff() {
    let defaults = UserDefaults.standard
    let arguments = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
    defer { defaults.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain) }
    defaults.setVolatileDomain(["app-lock-test": "NO"], forName: UserDefaults.argumentDomain)
    XCTAssertEqual(defaults.string(forKey: "app-lock-test"), "NO")

    defaults.removeLaunchArguments()

    XCTAssertNil(defaults.object(forKey: "app-lock-test"))
  }

  // MARK: - Cold launch

  private func launchedManager(
    canEvaluate: Bool = true, hasSecurityCode: Bool = false, context: ContextStub = ContextStub()
  ) -> AppLockManager {
    context.canEvaluate = canEvaluate
    return AppLockManager(contextFactory: { context }, hasSecurityCode: { hasSecurityCode })
  }

  func testColdLaunch_ARestoredSessionStartsLockedAndAsksOnce() async {
    let context = ContextStub()
    context.evaluateError = LAError(.userCancel)
    let manager = launchedManager(context: context)

    manager.lockAtLaunch(hasRestoredSession: true, isEnabled: true)
    XCTAssertTrue(manager.isLocked)
    XCTAssertEqual(context.evaluations, 0)

    let first = await manager.enforceIfNeeded(isAuthenticated: true, isEnabled: true)
    let promptClosed = await manager.enforceIfNeeded(isAuthenticated: true, isEnabled: true)

    XCTAssertEqual(first, .locked)
    XCTAssertEqual(promptClosed, .locked)
    XCTAssertTrue(manager.isLocked)
    XCTAssertEqual(context.evaluations, 1)
  }

  func testColdLaunch_WithTheSettingOffStartsUnlocked() {
    let manager = launchedManager()

    manager.lockAtLaunch(hasRestoredSession: true, isEnabled: false)

    XCTAssertFalse(manager.isLocked)
  }

  func testColdLaunch_AFreshSignInIsNotLocked() async {
    let context = ContextStub()
    let manager = launchedManager(context: context)

    manager.lockAtLaunch(hasRestoredSession: false, isEnabled: true)
    let result = await manager.enforceIfNeeded(isAuthenticated: true, isEnabled: true)

    XCTAssertEqual(result, .notRequired)
    XCTAssertFalse(manager.isLocked)
    XCTAssertEqual(context.evaluations, 0)
  }

  /// Changing the app's language rebuilds the root view, which restores the
  /// session again without a launch.
  func testColdLaunch_RestoringTheSessionAgainDoesNotLock() async {
    let restored = launchedManager()
    restored.lockAtLaunch(hasRestoredSession: true, isEnabled: true)
    _ = await restored.enforceIfNeeded(isAuthenticated: true, isEnabled: true)
    restored.lockAtLaunch(hasRestoredSession: true, isEnabled: true)
    XCTAssertFalse(restored.isLocked)

    let signedInLater = launchedManager()
    signedInLater.lockAtLaunch(hasRestoredSession: false, isEnabled: true)
    signedInLater.lockAtLaunch(hasRestoredSession: true, isEnabled: true)
    XCTAssertFalse(signedInLater.isLocked)
  }

  /// No passcode on the phone and no code in the app: nothing could unlock it,
  /// and the setting is on unless the user turned it off.
  func testColdLaunch_WithNoWayToUnlockStartsUnlocked() async {
    let manager = launchedManager(canEvaluate: false)

    manager.lockAtLaunch(hasRestoredSession: true, isEnabled: true)
    let result = await manager.enforceIfNeeded(isAuthenticated: true, isEnabled: true)

    XCTAssertFalse(manager.isLocked)
    XCTAssertEqual(result, .notRequired)
  }

  func testColdLaunch_WithOnlyASecurityCodeWaitsForIt() async {
    let context = ContextStub()
    let manager = launchedManager(canEvaluate: false, hasSecurityCode: true, context: context)

    manager.lockAtLaunch(hasRestoredSession: true, isEnabled: true)
    let result = await manager.enforceIfNeeded(isAuthenticated: true, isEnabled: true)

    XCTAssertEqual(result, .locked)
    XCTAssertTrue(manager.isLocked)
    XCTAssertEqual(context.evaluations, 0)
  }

  /// The app can be left while the prompt is on its way up.
  func testAPromptThatCannotBeShownKeepsTheSession() async {
    let context = ContextStub()
    context.evaluateError = LAError(.notInteractive)
    let manager = launchedManager(context: context)

    manager.lockAtLaunch(hasRestoredSession: true, isEnabled: true)
    let result = await manager.enforceIfNeeded(isAuthenticated: true, isEnabled: true)

    XCTAssertEqual(result, .locked)
    XCTAssertTrue(manager.isLocked)
  }

  func testAuthenticateDevice_ReturnsAuthenticatedWhenPolicySucceeds() async {
    let context = ContextStub()
    context.canEvaluate = true
    context.evaluateResult = true
    let manager = AppLockManager(contextFactory: { context })

    let result = await manager.authenticateDevice(localizedReason: "Enable Face ID")

    XCTAssertEqual(result, .authenticated)
  }

  func testSecurityCodeManager_SetsAndVerifiesCode() async throws {
    await Task.yield()
    let store = SecureStoreStub()
    let manager = SecurityCodeManager(store: store)

    try manager.setCode("123456")

    XCTAssertTrue(manager.isEnabled)
    XCTAssertTrue(try manager.verifyCode("123456"))
    XCTAssertFalse(try manager.verifyCode("654321"))
  }

  func testSecurityCodeManager_RejectsInvalidCode() async {
    await Task.yield()
    let store = SecureStoreStub()
    let manager = SecurityCodeManager(store: store)

    XCTAssertThrowsError(try manager.setCode("12345"))
    XCTAssertFalse(manager.isEnabled)
  }

  func testSecurityCodeManager_ChangesAndRemovesCode() async throws {
    await Task.yield()
    let store = SecureStoreStub()
    let manager = SecurityCodeManager(store: store)

    try manager.setCode("123456")
    try manager.changeCode(currentCode: "123456", newCode: "222222")

    XCTAssertFalse(try manager.verifyCode("123456"))
    XCTAssertTrue(try manager.verifyCode("222222"))

    try manager.removeCode(currentCode: "222222")
    XCTAssertFalse(manager.isEnabled)
  }

  func testSecurityCodeManager_ClearsTheCodeWithoutAskingForIt() async throws {
    await Task.yield()
    let store = SecureStoreStub()
    let manager = SecurityCodeManager(store: store)
    manager.clearCode()
    XCTAssertFalse(manager.isEnabled, "there was none")

    try manager.setCode("123456")
    store.removeError = SecureStoreError.deleteFailed(errSecInteractionNotAllowed)
    manager.clearCode()
    XCTAssertTrue(manager.isEnabled, "the store refused")

    store.removeError = nil
    manager.clearCode()
    XCTAssertFalse(manager.isEnabled)
    XCTAssertEqual(store.values, [:])
  }
}
