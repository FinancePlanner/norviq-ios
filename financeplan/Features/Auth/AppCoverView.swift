import Factory
import SwiftUI

/// What `AppCoverController` shows. It is the root of its own window, so
/// nothing reaches it from the app's environment.
struct AppCoverView: View {
  let cover: AppCoverController.Cover

  @AppStorage(AppLanguage.storageKey) private var appLanguageRawValue = AppLanguage.english.rawValue
  @Environment(\.colorScheme) private var colorScheme

  var body: some View {
    ZStack {
      // Opaque: balances must not be readable behind it.
      AppTheme.Colors.pageBackground(for: colorScheme).ignoresSafeArea()

      switch cover {
      case .lock:
        AppLockScreen()
      case .privacy:
        Image(systemName: "lock.shield.fill")
          .font(.largeTitle)
          .foregroundStyle(.secondary)
          .accessibilityHidden(true)
      }
    }
    .tint(AppTheme.Colors.tint(for: colorScheme))
    .environment(\.locale, Locale(identifier: AppLanguage.from(appLanguageRawValue).localeIdentifier))
    .dynamicTypeSize(...DynamicTypeSize.accessibility3)
  }
}

private struct AppLockScreen: View {
  @Injected(\.appLockManager) private var appLockManager
  @Injected(\.securityCodeManager) private var securityCodeManager
  @Injected(\.authSessionManager) private var authSessionManager
  @State private var isUnlocking = false
  @State private var securityCodeInput = ""
  @State private var securityCodeError: String?

  var body: some View {
    VStack(spacing: 16) {
      Image(systemName: "lock.shield.fill")
        .accessibilityHidden(true)
        .font(.largeTitle)
        .foregroundStyle(.primary)

      Text("Unlock to continue")
        .font(.headline)

      Button(action: unlock) {
        HStack(spacing: 8) {
          if isUnlocking {
            ProgressView()
          }
          Text("Unlock")
            .fontWeight(.semibold)
        }
        .frame(maxWidth: .infinity)
      }
      .buttonStyle(.borderedProminent)
      .disabled(isUnlocking)
      .accessibilityIdentifier("appLock.unlock")

      if securityCodeManager.isEnabled {
        VStack(alignment: .leading, spacing: 8) {
          SecureField("Security Code", text: $securityCodeInput)
            .keyboardType(.numberPad)
            .textContentType(.oneTimeCode)
            .multilineTextAlignment(.center)
            .font(.title3.monospacedDigit())
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .appCardSurface(cornerRadius: AppTheme.Radius.control)
            .onChange(of: securityCodeInput) { _, newValue in
              securityCodeInput = String(newValue.filter(\.isNumber).prefix(6))
            }

          if let securityCodeError {
            Text(securityCodeError)
              .typography(.caption)
              .foregroundStyle(AppTheme.Colors.danger)
          }

          Button("Unlock with Security Code", action: unlockWithSecurityCode)
            .buttonStyle(.bordered)
            .frame(maxWidth: .infinity)
            .disabled(securityCodeInput.count != 6)
        }
      }

      Button("Sign Out", role: .destructive) {
        Task { await authSessionManager.logout() }
      }
      .buttonStyle(.bordered)
      .frame(maxWidth: .infinity)
    }
    .padding(24)
    .frame(maxWidth: 320)
    .appCardSurface(cornerRadius: AppTheme.Radius.hero)
    .clipShape(.rect(cornerRadius: AppTheme.Radius.hero))
    .padding(.horizontal, 24)
  }

  private func unlock() {
    guard !isUnlocking else { return }
    isUnlocking = true
    Task {
      _ = await appLockManager.unlock()
      isUnlocking = false
    }
  }

  private func unlockWithSecurityCode() {
    do {
      if try securityCodeManager.verifyCode(securityCodeInput) {
        appLockManager.clear()
      } else {
        securityCodeError = "That security code is incorrect."
      }
    } catch {
      securityCodeError = (error as? LocalizedError)?.errorDescription ?? "Unable to verify Security Code."
    }
  }
}
