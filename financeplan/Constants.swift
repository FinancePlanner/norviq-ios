import Factory
import SwiftUI
@preconcurrency import SwiftyCrop

// swiftlint:disable force_unwrapping
enum Constants {
  enum Norviq {
    static let shareBaseUrl = URL(string: "https://share.norviqa.io")!

    /// Norviq on the App Store. The numeric id is the source of truth — the slug in the
    /// path is cosmetic and Apple ignores it.
    static let appStoreID = "6765849578"

    static let appStoreUrl = URL(string: "https://apps.apple.com/app/id\(appStoreID)")!

    /// Deep link that opens the App Store listing with the write-a-review sheet already
    /// presented. Use this for any deliberate "rate us" affordance: unlike
    /// `requestReview()` it always works and never consumes the system's yearly prompt
    /// allowance.
    static let writeReviewUrl = URL(
      string: "https://apps.apple.com/app/id\(appStoreID)?action=write-review"
    )!

    /// Public privacy policy (same document as Settings → About on web).
    static let privacyPolicyUrl = URL(string: "https://www.norviq.org/privacy")!

    /// Section of the privacy policy that covers the third-party AI providers.
    static let aiPrivacyUrl = URL(string: "https://www.norviq.org/privacy#ai")!

    /// Norviq Terms of Use. Also the Terms of Use (EULA) link for auto-renewable
    /// subscriptions — Apple accepts a custom terms URL in place of its standard EULA.
    static let termsOfUseUrl = URL(string: "https://www.norviq.org/terms")!

    /// Invite to Norviq's channel on the community Discord server.
    static let discordURL = URL(string: "https://discord.gg/UmFCd87x8")!

    /// Single public contact address for support, privacy and legal requests.
    static let supportEmail = "fernando@facorreia.com"

    static let swiftyCropConfiguration = SwiftyCropConfiguration(
      maxMagnificationScale: 4.0,
      maskRadius: 1_000,
      cropImageCircular: false,
      zoomSensitivity: 5.0
    )
  }
}

@Observable
final class AppEnvironmentManager: @unchecked Sendable {
  nonisolated deinit {}

  private(set) var current: AppEnvironment
  private let defaults: UserDefaults

  #if DEBUG
    private static let defaultIsDebugBuild = true
  #else
    private static let defaultIsDebugBuild = false
  #endif

  private static var defaultIsTestFlight: Bool {
    let receiptURL = Bundle.main.bundleURL.appendingPathComponent("StoreKit/sandboxReceipt")
    return FileManager.default.fileExists(atPath: receiptURL.path)
  }

  let isDebugBuild: Bool
  let isTestFlight: Bool

  /// Environment forced by scheme (via env var or build-time pre-action)
  let schemeEnvironment: AppEnvironment?

  init(
    environmentVariables: [String: String] = ProcessInfo.processInfo.environment,
    arguments: [String] = ProcessInfo.processInfo.arguments,
    infoDictionary: [String: Any]? = Bundle.main.infoDictionary,
    defaults: UserDefaults = .standard,
    schemeEnvironmentValue: String? = SchemeEnvironment.value,
    isDebugBuild: Bool = AppEnvironmentManager.defaultIsDebugBuild,
    isTestFlight: Bool = AppEnvironmentManager.defaultIsTestFlight
  ) {
    self.defaults = defaults
    self.isDebugBuild = isDebugBuild
    self.isTestFlight = isTestFlight
    let resolvedEnvironment: AppEnvironment
    let forcedEnvironment: AppEnvironment?

    // 0. Unit tests never reach production. This comes before the env var: the test action
    // inherits the scheme's launch settings, and those say `production`.
    if
      isDebugBuild,
      SentryStartupPolicy.isAutomatedTestRun(arguments: [], environment: environmentVariables) {
      forcedEnvironment = AppEnvironments.local
      resolvedEnvironment = AppEnvironments.local
    // 1. Check runtime env var (set by Xcode LaunchAction)
    } else if let runtimeEnvironment = Self.environment(from: environmentVariables["NORVIQ_ENVIRONMENT"]) {
      forcedEnvironment = runtimeEnvironment
      resolvedEnvironment = runtimeEnvironment
    // A UI test that names no server gets the local one; its fake token means nothing to production.
    } else if
      isDebugBuild,
      SentryStartupPolicy.isAutomatedTestRun(arguments: arguments, environment: [:]) {
      forcedEnvironment = AppEnvironments.local
      resolvedEnvironment = AppEnvironments.local
    // 2. Check build-time Info.plist value (set by build configuration for archives/TestFlight)
    } else if let bundleEnvironment = Self.environment(
      from: infoDictionary?["NorviqAPIEnvironment"] as? String
    ) {
      forcedEnvironment = bundleEnvironment
      resolvedEnvironment = bundleEnvironment
    // 3. Check legacy generated value (kept for existing local scheme workflows)
    } else if let buildEnvironment = Self.environment(from: schemeEnvironmentValue) {
      forcedEnvironment = buildEnvironment
      resolvedEnvironment = buildEnvironment
    // 4. Check persisted user preference in debug builds only
    } else if
      isDebugBuild,
      let persistedEnvironment = defaults.string(forKey: "environment"),
      let environment = AppEnvironments.from(key: persistedEnvironment) {
      forcedEnvironment = nil
      resolvedEnvironment = environment
    // 5. Default based on build type
    } else if isDebugBuild {
      forcedEnvironment = nil
      resolvedEnvironment = AppEnvironments.local
    } else {
      forcedEnvironment = nil
      resolvedEnvironment = AppEnvironments.production
    }

    schemeEnvironment = forcedEnvironment
    self.current = resolvedEnvironment
  }

  func change(to newEnv: AppEnvironment) {
    guard newEnv != current else {
      return
    }
    current = newEnv
    Container.shared.reloadEnvironmentConfiguration(for: newEnv, onUpdate: {
      self.current = newEnv
      self.defaults.set(newEnv.title, forKey: "environment")
    })
  }

  @MainActor
  func allowedEnvironmentsWhen(isLoggedIn: Bool) -> [AppEnvironment] {
    if current == AppEnvironments.production {
      return []
    }
    return AppEnvironments.allCases
  }

  private static func environment(from value: String?) -> AppEnvironment? {
    guard let value else { return nil }
    let normalized = value.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !normalized.isEmpty else { return nil }
    return AppEnvironments.from(key: normalized)
  }
}

// swiftlint:enable force_unwrapping
