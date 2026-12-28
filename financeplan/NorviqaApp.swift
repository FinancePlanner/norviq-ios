import EntityStore
import Factory
import PostHog
import Sentry
import SwiftUI
import SwiftData
import TelemetryDeck

enum PostHogEnv: String {
  case projectToken = "PostHogProjectToken"
  case host = "PostHogHost"

  var value: String {
    Bundle.main.object(forInfoDictionaryKey: rawValue) as? String ?? ""
  }
}

@main
@MainActor
struct NorviqApp: App {
  @UIApplicationDelegateAdaptor(PushNotificationsAppDelegate.self) var pushNotificationsAppDelegate
  @InjectedObservable(\Container.appEnvironment) var environmentManager
  @State private var sessionManager = SessionManager()
  @Injected(\.analytics) private var analytics
  @AppStorage(AppAppearance.storageKey) private var appAppearanceRawValue = AppAppearance.system
    .rawValue
  @AppStorage(AppLanguage.storageKey) private var appLanguageRawValue = AppLanguage.english.rawValue

  private var appAppearance: AppAppearance {
    AppAppearance.from(appAppearanceRawValue)
  }

  private var appLanguage: AppLanguage {
    AppLanguage.from(appLanguageRawValue)
  }

  /// Analytics SDKs start after the first frame (see `startAnalyticsIfNeeded`).
  /// Sentry stays in `init` so crash reporting covers launch itself.
  private static var hasStartedAnalytics = false

  init() {
    #if DEBUG
    Self.applyUITestAppearanceOverride()
    #else
    UserDefaults.standard.removeLaunchArguments()
    #endif

    // Initialize Sentry (never during automated test runs — see SentryStartupPolicy)
    if !SentryStartupPolicy.isAutomatedTestRun(),
       let dsn = Bundle.main.object(forInfoDictionaryKey: "SENTRY_DSN") as? String, !dsn.isEmpty {
      #if DEBUG
      let defaultEnvironment = "development"
      #else
      let defaultEnvironment = "production"
      #endif
      let environment = Bundle.main.object(forInfoDictionaryKey: "SENTRY_ENVIRONMENT") as? String
        ?? defaultEnvironment
      SentrySDK.start { options in
        options.dsn = dsn
        options.environment = environment
        options.tracesSampleRate = 0.2
        options.enableAppHangTracking = true
        // No IP address or other default PII. Failed-request capture (5xx only by default)
        // records URL + query string, method, status, body *sizes* and headers with
        // Authorization/Cookie stripped — never request or response bodies — so it stays on.
        options.sendDefaultPii = false
        options.enableCaptureFailedRequests = true
        options.beforeSend = { event in
          event.tags?["platform"] = "cocoa"
          return event
        }
      }
    }

    AppLanguage.applyStoredLanguage()
  }

  /// TelemetryDeck and PostHog used to be set up synchronously in `init`,
  /// ahead of the first frame (audit I12). They now start from the root
  /// view's `.task`, once per process; the root view's identity can change
  /// (locale / environment switch), so the guard is a static flag rather
  /// than view state.
  private func startAnalyticsIfNeeded() {
    guard !Self.hasStartedAnalytics else { return }
    Self.hasStartedAnalytics = true

    TelemetryDeck.initialize(config: .init(appID: "C2B05381-D641-4BE4-B418-5AE02A8DB85F"))

    let token = PostHogEnv.projectToken.value
    let host = PostHogEnv.host.value
    if !token.isEmpty, !host.isEmpty {
      let config = PostHogConfig(projectToken: token, host: host)
      config.captureApplicationLifecycleEvents = true
      PostHogSDK.shared.setup(config)
    }

    analytics.track("App Launched")
  }

  var body: some Scene {
    WindowGroup {
      ContentView()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // One identity keyed on both values: two stacked .id() modifiers reset
        // the subtree twice (once per layer) when either input changes.
        .id(RootIdentity(locale: appLanguage.localeIdentifier, environment: environmentManager.current))
        .environment(sessionManager)
        .environment(\.locale, Locale(identifier: appLanguage.localeIdentifier))
        .preferredColorScheme(appAppearance.colorScheme)
        // Tint resolves from the environment rather than from the stored
        // setting, so it tracks the real scheme when appearance is .system and
        // updates when the device flips light/dark.
        .modifier(AppTintModifier())
        .onAppear {
          AppLanguage.applyStoredLanguage()
        }
        .task {
          startAnalyticsIfNeeded()
        }
        .onChange(of: appLanguageRawValue) { _, newValue in
          let language = AppLanguage.from(newValue)
          AppLanguage.applyBundleLanguage(language)
          // Brief and mood pushes are written in the app language; move them with it.
          // Here because the root view is rebuilt on a language change.
          Task {
            guard await !Container.shared.authSessionStore().authToken.isEmpty else { return }
            await Container.shared.marketBriefAlertsStore().languageChanged(to: language.rawValue)
            await Container.shared.marketMoodAlertsStore().languageChanged(to: language.rawValue)
          }
        }
    }
    .modelContainer(sharedModelContainer)
  }

  #if DEBUG
  private static func applyUITestAppearanceOverride() {
    guard let rawValue = ProcessInfo.processInfo.norviqArgumentValue(for: "-ui_test_app_appearance"),
          let appearance = AppAppearance(rawValue: rawValue) else {
      return
    }

    UserDefaults.standard.set(appearance.rawValue, forKey: AppAppearance.storageKey)
  }
  #endif
}

extension UserDefaults {
  /// Launch arguments override the stored settings of any build, so without
  /// this `-useFaceID NO` starts the app unlocked. Emptied, because
  /// `removeVolatileDomain` leaves this domain as it is.
  func removeLaunchArguments() {
    setVolatileDomain([:], forName: Self.argumentDomain)
  }
}

/// Identity of the root view: changing the locale or the API environment
/// rebuilds the whole tree once.
private struct RootIdentity: Hashable {
  let locale: String
  let environment: AppEnvironment
}

/// Applies the brand tint using the *resolved* colour scheme.
///
/// Reading `\.colorScheme` from the environment inside the window hierarchy is
/// what makes this correct: `preferredColorScheme` and the device setting both
/// land there, whereas the stored `AppAppearance` is nil for `.system`.
private struct AppTintModifier: ViewModifier {
  @Environment(\.colorScheme) private var scheme

  func body(content: Content) -> some View {
    content
      .tint(AppTheme.Colors.tint(for: scheme))
      // UIKit chrome is configured through an appearance proxy, so it has to be
      // re-applied whenever the resolved scheme changes. Driving it from the
      // environment (rather than from the stored setting) is what makes it
      // follow a live device light/dark flip while appearance is .system.
      .onChange(of: scheme, initial: true) { _, newScheme in
        VigilNavigationAppearance.apply(colorScheme: newScheme)
      }
  }
}

#if DEBUG
private extension ProcessInfo {
  func norviqArgumentValue(for name: String) -> String? {
    guard let index = arguments.firstIndex(of: name) else {
      return nil
    }

    let valueIndex = arguments.index(after: index)
    guard arguments.indices.contains(valueIndex) else {
      return nil
    }

    return arguments[valueIndex]
  }
}
#endif
