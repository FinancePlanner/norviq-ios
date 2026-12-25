import SwiftUI
import UIKit

/// Not a place to present anything from: see `AIConsentPresenter`.
final class AppCoverWindow: UIWindow {
  nonisolated deinit {}
}

/// Covers the whole app in a window of its own, above every sheet and alert:
/// with the lock while the app is locked, and with a blank page while it is
/// not active, so that the app switcher shows no balances. What is underneath
/// stays as it was, unsaved text included.
///
/// It follows the scene itself rather than SwiftUI's `scenePhase`, which
/// changes with the next view update and could show a frame of the app first.
@MainActor
final class AppCoverController: NSObject {
  nonisolated deinit {}

  enum Cover: Equatable { case lock, privacy }

  /// Nil while the session is being restored.
  var isSignedIn: Bool? {
    didSet {
      if isSceneActive {
        lock.appDidBecomeActive(isAuthenticated: isSignedIn, isEnabled: isLockEnabled())
      }
      refresh()
    }
  }

  private(set) var window: AppCoverWindow?
  private(set) var cover: Cover?
  private let lock: AppLockManaging
  private let isLockEnabled: () -> Bool
  private var isSceneActive: Bool
  private weak var scene: UIWindowScene?
  /// The windows under the lock, to give back their focus and their elements.
  private var coveredWindows: [UIWindow] = []
  private weak var previousKeyWindow: UIWindow?

  init(lock: AppLockManaging, isLockEnabled: @escaping () -> Bool, center: NotificationCenter = .default) {
    self.lock = lock
    self.isLockEnabled = isLockEnabled
    isSceneActive = UIApplication.shared.connectedScenes.contains { $0.activationState == .foregroundActive }
    super.init()
    lock.onLockChange = { [weak self] in self?.refresh() }
    for (name, action) in [
      (UIScene.willDeactivateNotification, #selector(sceneWillDeactivate)),
      (UIScene.didEnterBackgroundNotification, #selector(sceneDidEnterBackground)),
      (UIScene.willEnterForegroundNotification, #selector(sceneWillEnterForeground)),
      (UIScene.didActivateNotification, #selector(sceneDidActivate))
    ] {
      center.addObserver(self, selector: action, name: name, object: nil)
    }
  }

  // MARK: - The scene

  @objc private func sceneWillDeactivate(_ notification: Notification) {
    follow(notification)
    isSceneActive = false
    refresh()
  }

  @objc private func sceneDidEnterBackground(_ notification: Notification) {
    follow(notification)
    isSceneActive = false
    lock.appDidEnterBackground()
    refresh()
  }

  /// Decides the lock while the privacy cover is still up.
  @objc private func sceneWillEnterForeground(_ notification: Notification) {
    follow(notification)
    lock.lockIfNeeded(isAuthenticated: isSignedIn, isEnabled: isLockEnabled())
    refresh()
  }

  @objc private func sceneDidActivate(_ notification: Notification) {
    follow(notification)
    isSceneActive = true
    lock.appDidBecomeActive(isAuthenticated: isSignedIn, isEnabled: isLockEnabled())
    refresh()
  }

  private func follow(_ notification: Notification) {
    guard let current = notification.object as? UIWindowScene else { return }
    scene = current
    // iOS can discard a scene while the app lives on. A cover left in the old
    // one would hide nothing, so `refresh` makes another.
    if let window, window.windowScene !== current {
      cover = nil
      uncover()
    }
  }

  // MARK: - The window

  private func refresh() {
    let new: Cover? = if lock.isLocked {
      .lock
    } else if !isSceneActive, isSignedIn == true, isLockEnabled() {
      .privacy
    } else {
      nil
    }
    guard new != cover else { return }
    guard let new else {
      cover = nil
      uncover()
      return
    }
    guard let window = window ?? makeWindow() else { return }
    let old = cover
    cover = new
    window.rootViewController = UIHostingController(rootView: AppCoverView(cover: new))
    window.isHidden = false
    if new == .lock {
      takeOver(from: window)
    } else if old == .lock {
      giveBack()
    }
  }

  private func makeWindow() -> AppCoverWindow? {
    let scene = scene ?? UIApplication.shared.connectedScenes.lazy.compactMap { $0 as? UIWindowScene }.first
    guard let scene else { return nil }
    let window = AppCoverWindow(windowScene: scene)
    window.windowLevel = .alert + 1
    let appearance = AppAppearance.from(UserDefaults.standard.string(forKey: AppAppearance.storageKey) ?? "")
    window.overrideUserInterfaceStyle = switch appearance.colorScheme {
    case .light: .light
    case .dark: .dark
    default: .unspecified
    }
    window.accessibilityViewIsModal = true
    self.window = window
    return window
  }

  /// Only the lock takes the keyboard. Under the privacy cover the user may
  /// just be looking at Control Center in the middle of a sentence.
  private func takeOver(from window: AppCoverWindow) {
    coveredWindows = window.windowScene?.windows.filter { $0 !== window && $0.windowLevel <= .alert } ?? []
    previousKeyWindow = coveredWindows.first(where: \.isKeyWindow)
    for covered in coveredWindows {
      covered.endEditing(true)
      covered.accessibilityElementsHidden = true
    }
    window.makeKey()
    UIAccessibility.post(notification: .screenChanged, argument: window)
  }

  private func giveBack() {
    for covered in coveredWindows {
      covered.accessibilityElementsHidden = false
    }
    coveredWindows = []
    previousKeyWindow?.makeKey()
    previousKeyWindow = nil
  }

  private func uncover() {
    window?.isHidden = true
    giveBack()
    window?.rootViewController = nil
    window?.windowScene = nil
    window = nil
    UIAccessibility.post(notification: .screenChanged, argument: nil)
  }
}
