import AppIntents
import Factory

/// "Scan an expense" in Siri, Shortcuts and Spotlight. It only asks: the home
/// screen shows the scanner once it can.
nonisolated struct ScanExpenseIntent: AppIntent {
  static let title: LocalizedStringResource = "Scan an expense"
  static let openAppWhenRun = true

  @MainActor
  func perform() async throws -> some IntentResult {
    Container.shared.scanLaunchCoordinator().request()
    return .result()
  }
}

/// The app's only `AppShortcutsProvider`: a new shortcut goes in this list.
/// Its phrases are translated in `AppShortcuts.xcstrings`.
nonisolated struct NorviqShortcuts: AppShortcutsProvider {
  static var appShortcuts: [AppShortcut] {
    AppShortcut(
      intent: ScanExpenseIntent(),
      phrases: ["Scan an expense in \(.applicationName)"],
      shortTitle: "Scan an expense",
      systemImageName: "doc.viewfinder"
    )
  }
}
