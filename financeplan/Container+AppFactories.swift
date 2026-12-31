import Combine
import Factory
import SwiftUI

final class WindowSize: ObservableObject {
  nonisolated deinit {}

  @Published var size: CGSize = .zero
  @Published var horizontalSizeClass: UserInterfaceSizeClass?

  var effectiveFormMaxWidth: CGFloat {
    if horizontalSizeClass == .regular {
      return 520
    }
    let fallbackWidth: CGFloat = 380
    let currentWidth = size.width > 0 ? size.width : fallbackWidth
    return min(max(currentWidth - 24, 280), 460)
  }

  func updateSizeClass(_ sizeClass: UserInterfaceSizeClass?) {
    horizontalSizeClass = sizeClass
  }
}

extension Container {
  var appEnvironment: Factory<AppEnvironmentManager> {
    self { @MainActor in AppEnvironmentManager() }.singleton
  }

  var windowSize: Factory<WindowSize> {
    self { @MainActor in WindowSize() }.singleton
  }

  var authService: Factory<AuthServicing> {
    self { @MainActor in AuthService(environmentManager: self.appEnvironment()) }.singleton
  }

  var authSessionStore: Factory<AuthSessionStoring> {
    self { @MainActor in
      UserDefaultsAuthSessionStore(clearSecurityCode: { self.securityCodeManager().clearCode() })
    }.singleton
  }

  var appLockManager: Factory<AppLockManaging> {
    self { @MainActor in
      AppLockManager(hasSecurityCode: { self.securityCodeManager().isEnabled })
    }.singleton
  }

  var appCover: Factory<AppCoverController> {
    self { @MainActor in
      AppCoverController(
        lock: self.appLockManager(),
        // On unless the user turned it off, like the setting's own switch.
        isLockEnabled: {
          UserDefaults.standard.object(forKey: "useFaceID") == nil || UserDefaults.standard.bool(forKey: "useFaceID")
        }
      )
    }.singleton
  }

  var earningsAudioPlayer: Factory<EarningsAudioPlayer> {
    self { @MainActor in EarningsAudioPlayer() }.singleton
  }

  var scanLaunchCoordinator: Factory<ScanLaunchCoordinator> {
    self { @MainActor in ScanLaunchCoordinator() }.singleton
  }

  var securityCodeManager: Factory<SecurityCodeManaging> {
    self { @MainActor in
      SecurityCodeManager(
        store: KeychainStringStore(service: "\(Bundle.main.bundleIdentifier ?? "financeplan").security-code")
      )
    }.singleton
  }

  var authSessionManager: Factory<AuthSessionManaging> {
    self { @MainActor in
      AuthSessionManager(
        authService: self.authService(),
        sessionStore: self.authSessionStore()
      )
    }.singleton
  }

  var stockService: Factory<StockService> {
    self { @MainActor in
      StockService(
        environmentManager: self.appEnvironment(),
        authSessionManager: self.authSessionManager()
      )
    }.singleton
  }

  var wealthAutomationService: Factory<WealthAutomationServicing> {
    self { @MainActor in
      WealthAutomationService(
        environmentManager: self.appEnvironment(),
        authSessionManager: self.authSessionManager()
      )
    }.singleton
  }

  var feedbackService: Factory<FeedbackService> {
    self { @MainActor in
      FeedbackService(
        environmentManager: self.appEnvironment(),
        authSessionManager: self.authSessionManager()
      )
    }.singleton
  }

  var reviewPromptCoordinator: Factory<ReviewPromptCoordinator> {
    self { @MainActor in
      ReviewPromptCoordinator(analytics: self.analytics())
    }.singleton
  }

  func reloadEnvironmentConfiguration(for _: AppEnvironment, onUpdate: @escaping () -> Void) {
    manager.reset(scope: .singleton)
    onUpdate()
  }
}
