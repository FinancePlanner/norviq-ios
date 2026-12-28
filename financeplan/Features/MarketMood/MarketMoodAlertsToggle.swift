import Factory
import SwiftUI

/// Settings › Alerts row for the market mood push. Its parent loads the store,
/// because the row is absent until the server says alerts are on.
struct MarketMoodAlertsToggle: View {
  @InjectedObservable(\Container.marketMoodAlertsStore) private var store
  @AppStorage(AppLanguage.storageKey) private var appLanguageRawValue = AppLanguage.english.rawValue
  @State private var isOn = false

  var body: some View {
    if store.isAvailable {
      Toggle(isOn: $isOn) {
        Label("Market mood alerts", systemImage: "gauge.with.dots.needle.50percent")
      }
      .disabled(store.isLoading)
      .onChange(of: store.isEnabled, initial: true) { _, enabled in
        isOn = enabled
      }
      .onChange(of: isOn) { _, enabled in
        // Only the reader's own flips go to the server, not the sync above.
        guard enabled != store.isEnabled else { return }
        Task { await store.setEnabled(enabled, language: AppLanguage.from(appLanguageRawValue).rawValue) }
      }
      .accessibilityIdentifier("settings.marketMoodAlerts")

      if let error = store.errorMessage {
        Text(verbatim: error)
          .typography(.caption)
          .foregroundStyle(AppTheme.Colors.danger)
      }
    }
  }
}
