import Factory
import Foundation
import Observation
import StockPlanShared

/// The "Market mood alerts" switch: a push when the market settles into fear or
/// greed, written in the app's language. Off by default on the server.
///
/// Shared, like `MarketBriefAlertsStore`, so Settings and the language watcher
/// agree on what the server holds.
@MainActor
@Observable
final class MarketMoodAlertsStore {
  nonisolated deinit {}

  /// False until the server answers: it says 404 while alerts are off, and
  /// then there is no switch to show.
  private(set) var isAvailable = false
  private(set) var isEnabled = false
  private(set) var isLoading = false
  private(set) var errorMessage: String?
  private(set) var serverLanguage: String?
  /// Moves on at sign-out: an answer from before it belongs to another account.
  private var epoch = 0

  private let service: any MarketMoodServicing
  private let ensurePushOptIn: @MainActor () async -> Bool

  init(
    service: any MarketMoodServicing = Container.shared.marketMoodService(),
    ensurePushOptIn: @escaping @MainActor () async -> Bool = MarketBriefAlertsStore.ensurePushOptInWithCoordinator
  ) {
    self.service = service
    self.ensurePushOptIn = ensurePushOptIn
  }

  /// Reads the server's switch. When it is on in another language, it is rewritten.
  func load(language: String) async {
    let started = epoch
    isLoading = true
    defer { if started == epoch { isLoading = false } }
    do {
      let preferences = try await service.notificationPreferences()
      guard started == epoch else { return }
      apply(preferences)
      errorMessage = nil
    } catch {
      guard started == epoch else { return }
      if (error as? any HTTPClientError)?.statusCode == 404 { isAvailable = false }
      return
    }
    if isEnabled, serverLanguage != language {
      await write(enabled: true, language: language, rollingBackTo: true)
    }
  }

  /// Turning the switch on also turns push notifications on, asking for
  /// permission when needed.
  func setEnabled(_ enabled: Bool, language: String) async {
    let started = epoch
    let previous = isEnabled
    isEnabled = enabled
    let allowed = enabled ? await ensurePushOptIn() : true
    guard started == epoch else { return }
    guard allowed else {
      isEnabled = previous
      return
    }
    isLoading = true
    defer { if started == epoch { isLoading = false } }
    await write(enabled: enabled, language: language, rollingBackTo: previous)
  }

  /// The app language changed: pushes follow it while the switch is on.
  func languageChanged(to language: String) async {
    if serverLanguage == nil {
      await load(language: language)
    } else if isEnabled, serverLanguage != language {
      await write(enabled: true, language: language, rollingBackTo: true)
    }
  }

  /// Sign-out: the next account starts from the server's value.
  func reset() {
    epoch += 1
    isAvailable = false
    isEnabled = false
    isLoading = false
    errorMessage = nil
    serverLanguage = nil
  }

  private func write(enabled: Bool, language: String, rollingBackTo previous: Bool) async {
    let started = epoch
    do {
      let preferences = try await service.updateNotificationPreferences(enabled: enabled, language: language)
      guard started == epoch else { return }
      apply(preferences)
      errorMessage = nil
    } catch {
      guard started == epoch else { return }
      isEnabled = previous
      errorMessage = String(localized: "Couldn't update market mood alerts.")
    }
  }

  private func apply(_ preferences: MarketMoodNotificationPreferences) {
    isAvailable = true
    isEnabled = preferences.enabled
    serverLanguage = preferences.language
  }
}
