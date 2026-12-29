import Factory
import SwiftUI

/// Opens the scanner on the home screen when Siri or Shortcuts asked for it.
///
/// It asks when the home screen appears, when the app comes to the front and
/// when a request arrives, and then again while the app is locked or covered.
struct ScanLaunchPresentation: ViewModifier {
  /// Closures, so that a wait in progress sees the home screen as it is now.
  let isHomeCovered: () -> Bool
  let open: () -> Void

  @Environment(\.scenePhase) private var scenePhase

  func body(content: Content) -> some View {
    let coordinator = Container.shared.scanLaunchCoordinator()
    content
      .task(id: scenePhase == .active ? coordinator.requestedAt : nil) {
        guard scenePhase == .active else { return }
        await coordinator.openWhenClear(
          screen: {
            ScanLaunchCoordinator.Screen(
              isSignedIn: Container.shared.appCover().isSignedIn,
              isLocked: Container.shared.appLockManager().isLocked,
              isHomeCovered: isHomeCovered(),
              isAnythingPresented: AIConsentPresenter.isAnythingPresented
            )
          },
          open: open
        )
      }
  }
}
