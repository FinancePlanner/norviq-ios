import Observation

/// Holds a scan asked for from outside the app, by Siri or Shortcuts, until the
/// home screen can show the scanner.
@MainActor
@Observable
final class ScanLaunchCoordinator {
  nonisolated deinit {}

  private(set) var isPending = false

  func request() {
    isPending = true
  }

  /// True once per request: the caller then shows the scanner. A locked or
  /// covered screen keeps the request for later. Signing out drops it, so the
  /// next person who signs in is not sent to the camera.
  func consume(isSignedIn: Bool, isLocked: Bool, isCovered: Bool) -> Bool {
    guard isSignedIn else {
      isPending = false
      return false
    }
    guard isPending, !isLocked, !isCovered else { return false }
    isPending = false
    return true
  }
}
