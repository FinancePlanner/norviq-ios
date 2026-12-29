import Observation

/// Holds a scan asked for from outside the app, by Siri or Shortcuts, until the
/// home screen can show the scanner.
@MainActor
@Observable
final class ScanLaunchCoordinator {
  nonisolated deinit {}

  /// What the home screen looks like when it asks.
  struct Screen {
    /// Nil while the session is being restored, which decides nothing yet.
    var isSignedIn: Bool?
    var isLocked: Bool
    /// By a sheet or card of the home screen's own.
    var isHomeCovered: Bool
    /// Any sheet, cover or alert in the app, whoever presented it.
    var isAnythingPresented: Bool
  }

  /// Older, and the camera would open long after the user asked for it.
  private static let maximumAge = Duration.seconds(5 * 60)

  /// For the views to follow: it also changes when a waiting request is repeated.
  private(set) var requestedAt: ContinuousClock.Instant?
  var isPending: Bool { requestedAt != nil }

  /// False while the home screen may still give way to onboarding: right after
  /// sign-in it is up before the app knows. Set by the root view.
  @ObservationIgnored var isHomeSettled = true
  @ObservationIgnored private var isScannerShown = false
  @ObservationIgnored private let now: () -> ContinuousClock.Instant

  init(now: @escaping () -> ContinuousClock.Instant = { .now }) {
    self.now = now
  }

  /// Does nothing while a scanner is on screen: the user has what they ask for.
  func request() {
    guard !isScannerShown else { return }
    requestedAt = now()
  }

  /// Said by the scanner itself, however it was opened. It answers a request
  /// that still waits.
  func setScannerShown(_ isShown: Bool) {
    isScannerShown = isShown
    if isShown { requestedAt = nil }
  }

  /// True once per request: the caller then shows the scanner. A locked or
  /// covered screen keeps the request for later, up to its maximum age.
  func consume(isSignedIn: Bool, isLocked: Bool, isCovered: Bool) -> Bool {
    if !isSignedIn { requestedAt = nil }
    dropIfTooOld()
    guard isPending, !isLocked, !isCovered else { return false }
    requestedAt = nil
    return true
  }

  private func dropIfTooOld() {
    guard let requestedAt, now() - requestedAt > Self.maximumAge else { return }
    self.requestedAt = nil
  }

  /// Opens the scanner once nothing is in the way. It keeps looking, because
  /// nothing tells the home screen that another screen's sheet has closed. It
  /// stops when the request is gone, or when the task is cancelled.
  func openWhenClear(
    checkEvery interval: Duration = .milliseconds(500), screen: () -> Screen, open: () -> Void
  ) async {
    while isPending, !Task.isCancelled {
      let screen = screen()
      dropIfTooOld()
      if isHomeSettled, let isSignedIn = screen.isSignedIn,
         consume(
           isSignedIn: isSignedIn,
           isLocked: screen.isLocked,
           isCovered: screen.isHomeCovered || screen.isAnythingPresented
         ) {
        open()
      } else {
        try? await Task.sleep(for: interval)
      }
    }
  }

  /// For the view that is there without a home screen. It drops the request, so
  /// that the next person who signs in is not sent to the camera.
  func dropIfSignedOut(_ isSignedIn: Bool?) {
    guard isSignedIn == false else { return }
    _ = consume(isSignedIn: false, isLocked: false, isCovered: false)
  }
}
