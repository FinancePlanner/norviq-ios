import LocalAuthentication
import SwiftUI
import UIKit
import XCTest
@testable import financeplan

/// The lock and the privacy cover, in the test host's own scene.
@MainActor
final class AppCoverControllerTests: XCTestCase {
  @MainActor
  private final class App {
    var now = Date(timeIntervalSince1970: 1_800_000_000)
    var isLockEnabled = true
    let center = NotificationCenter()
    let scene: UIWindowScene
    let appWindow: UIWindow
    private(set) lazy var lock = AppLockManager(graceWindow: 30, nowProvider: { self.now })
    private(set) lazy var controller = AppCoverController(
      lock: lock, isLockEnabled: { self.isLockEnabled }, center: center
    )

    init() throws {
      scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
      appWindow = UIWindow(windowScene: scene)
      appWindow.rootViewController = UIViewController()
      appWindow.makeKeyAndVisible()
      controller.isSignedIn = true
      post(UIScene.didActivateNotification)
    }

    func post(_ name: Notification.Name) { center.post(name: name, object: scene) }

    func leave(for seconds: TimeInterval) {
      post(UIScene.willDeactivateNotification)
      post(UIScene.didEnterBackgroundNotification)
      now = now.addingTimeInterval(seconds)
      post(UIScene.willEnterForegroundNotification)
    }

    func close() {
      lock.clear()
      post(UIScene.didActivateNotification)
      appWindow.isHidden = true
      appWindow.windowScene = nil
    }
  }

  private func makeApp() throws -> App {
    let app = try App()
    addTeardownBlock { @MainActor in app.close() }
    return app
  }

  // MARK: - Privacy cover

  func testTheAppIsCoveredWheneverItIsNotActive() throws {
    let app = try makeApp()
    XCTAssertNil(app.controller.window)

    app.post(UIScene.willDeactivateNotification)

    let window = try XCTUnwrap(app.controller.window)
    XCTAssertEqual(app.controller.cover, .privacy)
    XCTAssertFalse(window.isHidden)
    XCTAssertGreaterThan(window.windowLevel, .alert)
    XCTAssertTrue(window.windowScene === app.scene)
    XCTAssertTrue(app.appWindow.isKeyWindow, "pulling down Control Center must not end typing")

    app.post(UIScene.didActivateNotification)
    XCTAssertNil(app.controller.window)
    XCTAssertTrue(window.isHidden)
    XCTAssertNil(window.windowScene)
  }

  func testNoPrivacyCoverWithTheSettingOffOrNobodySignedIn() throws {
    let app = try makeApp()
    app.isLockEnabled = false
    app.post(UIScene.willDeactivateNotification)
    XCTAssertNil(app.controller.window)

    app.isLockEnabled = true
    for signedIn in [false, nil] {
      app.controller.isSignedIn = signedIn
      app.post(UIScene.willDeactivateNotification)
      XCTAssertNil(app.controller.window)
    }
  }

  // MARK: - Lock

  func testTheLockIsUpBeforeTheAppIsActiveAgain() throws {
    let app = try makeApp()

    app.leave(for: 45)

    XCTAssertTrue(app.lock.isLocked)
    XCTAssertEqual(app.controller.cover, .lock)
    let window = try XCTUnwrap(app.controller.window)
    XCTAssertTrue(window.isKeyWindow, "the code field needs the keyboard")

    app.post(UIScene.didActivateNotification)
    XCTAssertEqual(app.controller.cover, .lock)
    XCTAssertTrue(app.controller.window === window, "one window, so nothing flashes in between")
  }

  func testAShortAbsenceEndsWithNothingOnTop() throws {
    let app = try makeApp()

    app.leave(for: 10)
    XCTAssertEqual(app.controller.cover, .privacy)
    app.post(UIScene.didActivateNotification)

    XCTAssertFalse(app.lock.isLocked)
    XCTAssertNil(app.controller.window)
  }

  /// What is under the lock stays, but cannot be typed into or read out.
  func testWhatIsUnderTheLockKeepsItsTextAndIsNotReadOut() throws {
    let app = try makeApp()
    let field = UITextField(frame: CGRect(x: 0, y: 0, width: 100, height: 40))
    app.appWindow.rootViewController?.view.addSubview(field)
    field.text = "12,5"
    XCTAssertTrue(field.becomeFirstResponder())

    app.leave(for: 45)
    app.post(UIScene.didActivateNotification)

    XCTAssertFalse(field.isFirstResponder)
    XCTAssertEqual(field.text, "12,5")
    XCTAssertTrue(app.appWindow.accessibilityElementsHidden)
    XCTAssertEqual(app.controller.window?.accessibilityViewIsModal, true)
  }

  func testUnlockingLeavesNothingBehind() throws {
    let app = try makeApp()
    app.leave(for: 45)
    app.post(UIScene.didActivateNotification)
    let window = try XCTUnwrap(app.controller.window)

    app.lock.clear()

    XCTAssertNil(app.controller.window)
    XCTAssertNil(app.controller.cover)
    // The host app shows its own cover in this scene if it was left signed in.
    XCTAssertTrue(window.isHidden)
    XCTAssertNil(window.windowScene)
    XCTAssertFalse(app.scene.windows.contains(window))
    XCTAssertTrue(app.appWindow.isKeyWindow)
    XCTAssertFalse(app.appWindow.accessibilityElementsHidden)
  }

  /// Face ID makes the scene inactive, and it unlocks before the scene is
  /// active again.
  func testUnlockingWhileThePromptClosesDoesNotLockAgain() throws {
    let app = try makeApp()
    app.leave(for: 45)
    app.post(UIScene.didActivateNotification)

    app.post(UIScene.willDeactivateNotification)
    XCTAssertEqual(app.controller.cover, .lock, "the prompt is up")
    app.lock.clear()
    XCTAssertEqual(app.controller.cover, .privacy)
    app.post(UIScene.didActivateNotification)

    XCTAssertNil(app.controller.window)
    XCTAssertFalse(app.lock.isLocked)
  }

  /// iOS can discard the scene of an app it keeps running, and the window that
  /// was in it with it. The app is locked in the scene it gets next, too.
  func testALockInADiscardedSceneMovesToTheNextOne() throws {
    let app = try makeApp()
    app.leave(for: 45)
    let old = try XCTUnwrap(app.controller.window)
    old.windowScene = nil

    app.post(UIScene.willEnterForegroundNotification)

    let new = try XCTUnwrap(app.controller.window)
    XCTAssertFalse(new === old)
    XCTAssertTrue(new.windowScene === app.scene)
    XCTAssertFalse(new.isHidden)
    XCTAssertTrue(new.isKeyWindow)
    XCTAssertEqual(app.controller.cover, .lock)
    XCTAssertTrue(app.appWindow.accessibilityElementsHidden)
    XCTAssertTrue(old.isHidden)
    XCTAssertNil(old.rootViewController)

    app.post(UIScene.didActivateNotification)
    XCTAssertTrue(app.controller.window === new)
    app.lock.clear()
    XCTAssertNil(app.controller.window)
    XCTAssertFalse(app.appWindow.accessibilityElementsHidden)
  }

  func testSigningOutRemovesTheLock() throws {
    let app = try makeApp()
    app.leave(for: 45)
    app.post(UIScene.didActivateNotification)

    app.lock.clear()
    app.controller.isSignedIn = false

    XCTAssertNil(app.controller.window)
    app.leave(for: 45)
    XCTAssertNil(app.controller.window)
  }

  func testALockAtLaunchIsCoveredAtOnce() throws {
    let app = try makeApp()
    app.controller.isSignedIn = nil

    app.lock.lockAtLaunch(hasRestoredSession: true, isEnabled: true)
    try XCTSkipUnless(app.lock.isLocked, "this simulator has no passcode")

    XCTAssertEqual(app.controller.cover, .lock)
  }

  /// A sheet asked for under the lock belongs to the app, not to the lock.
  func testTheCoverIsNotWhereOtherScreensArePresented() throws {
    let app = try makeApp()
    app.leave(for: 45)

    let host = try XCTUnwrap(AIConsentPresenter.hostWindow(in: [app.scene]))

    XCTAssertFalse(host is AppCoverWindow)
  }

  /// What keeps a scan asked for from Siri from opening over another screen.
  func testAPresentedScreenIsNoticedUntilItHasClosed() async throws {
    let app = try makeApp()
    let root = try XCTUnwrap(app.appWindow.rootViewController)
    XCTAssertFalse(AIConsentPresenter.isAnythingPresented)

    await withCheckedContinuation { done in
      root.present(UIViewController(), animated: false) { done.resume() }
    }
    XCTAssertTrue(AIConsentPresenter.isAnythingPresented)

    await withCheckedContinuation { done in
      root.dismiss(animated: false) { done.resume() }
    }
    XCTAssertFalse(AIConsentPresenter.isAnythingPresented)
  }
}
