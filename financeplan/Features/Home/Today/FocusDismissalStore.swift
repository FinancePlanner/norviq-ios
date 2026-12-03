import Foundation

/// Per-device memory of which Today focus items the user dismissed. A key
/// embeds the data it was raised for (`budget:2026-11:near`), so a dismissal
/// ends by itself when the data changes.
@MainActor final class FocusDismissalStore {
  private static let storageKey = "norviq.focus.dismissed"
  private static let limit = 50

  private let defaults: UserDefaults

  init(defaults: UserDefaults = .standard) {
    self.defaults = defaults
  }

  // Without this, releasing a MainActor class hops to the main executor through the
  // iOS 18.0 back-deployed isolated-deinit path, which aborts (malloc: pointer being
  // freed was not allocated) on the iOS 26 simulator.
  nonisolated deinit {}

  func dismissed() -> Set<String> {
    Set(storedKeys())
  }

  /// Keeps the newest 50 keys; older ones fall off.
  func dismiss(_ key: String) {
    var keys = storedKeys().filter { $0 != key }
    keys.append(key)
    defaults.set(Array(keys.suffix(Self.limit)), forKey: Self.storageKey)
  }

  /// Oldest first. Anything that is not an array of strings reads as empty.
  private func storedKeys() -> [String] {
    defaults.array(forKey: Self.storageKey) as? [String] ?? []
  }
}
