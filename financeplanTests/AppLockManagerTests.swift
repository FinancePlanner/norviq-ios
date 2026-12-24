import LocalAuthentication
import XCTest
@testable import financeplan

@MainActor
final class AppLockManagerTests: XCTestCase {
  nonisolated private final class SecureStoreStub: SecureStringStoring, @unchecked Sendable {
    var values: [String: String] = [:]
    var writeError: Error?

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
}
