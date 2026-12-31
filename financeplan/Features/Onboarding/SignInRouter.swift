import PostHog
import StockPlanShared

/// Tells one sign-in from the next, for work that can outlive it. Not by user
/// id: the same user can sign out and in again.
///
/// Shared, because a change of language rebuilds the root view while a task of
/// the old one still runs.
@MainActor
final class SignInCounter {
  nonisolated deinit {}

  static let shared = SignInCounter()

  private(set) var current = 0

  /// At every sign-in and every sign-out.
  @discardableResult
  func advance() -> Int {
    current += 1
    return current
  }

  func isCurrent(_ signIn: Int) -> Bool {
    signIn == current
  }
}

/// Finds out where a signed-in user lands, and brings the device and the server
/// in line with each other about the funnel.
@MainActor
struct SignInRouter {
  nonisolated struct Route: Equatable {
    let userID: String
    let requiresQuestionnaire: Bool
    let requiresImport: Bool
  }

  let sessionStore: any AuthSessionStoring
  let onboarding: OnboardingStateStore
  /// Whether the sign-in this is for still lasts.
  let isCurrent: @MainActor () -> Bool

  /// Nil once the sign-in is over. Nothing is stored or sent from then on.
  /// `onDeviceAnswer` gets whether Home is certain before the server answers.
  func route(onDeviceAnswer: @MainActor (_ isHomeCertain: Bool) -> Void) async -> Route? {
    let userID = await sessionStore.currentUserID
    let requiresQuestionnaire = await sessionStore.requiresOnboardingQuestionnaire(for: userID)
    let hasImported = await sessionStore.hasCompletedInitialStockImport(for: userID)
    guard isCurrent() else { return nil }
    onDeviceAnswer(OnboardingFunnelRouting.isHomeCertain(
      localRequiresQuestionnaire: requiresQuestionnaire, localHasImported: hasImported, hasUserID: !userID.isEmpty
    ))

    let server = await onboarding.refresh()
    guard isCurrent() else { return nil }
    let route = OnboardingFunnelRouting.route(
      server: server,
      localRequiresQuestionnaire: requiresQuestionnaire,
      localHasImported: hasImported,
      hasUserID: !userID.isEmpty
    )
    if server?.funnelCompletedAt != nil {
      await sessionStore.markOnboardingQuestionnaireCompleted(for: userID)
      guard isCurrent() else { return nil }
      await sessionStore.markInitialStockImportCompleted(for: userID)
    } else if route.repairCompletion {
      // Finished on this device before the server tracked the funnel.
      await onboarding.completeFunnel()
    } else if let step = server?.funnelStep, FunnelResumedOnce.shared.take() {
      PostHogSDK.shared.capture("onboarding_funnel_resumed", properties: ["step": step])
    }
    guard isCurrent() else { return nil }
    return Route(userID: userID, requiresQuestionnaire: route.requiresQuestionnaire, requiresImport: route.requiresImport)
  }

  /// Stores that the user is done with the questionnaire and its paywall. False
  /// once the sign-in is over, like `finishImport`: then nothing may follow.
  func finishQuestionnaire() async -> Bool {
    let userID = await sessionStore.currentUserID
    guard isCurrent() else { return false }
    await sessionStore.markOnboardingQuestionnaireCompleted(for: userID)
    guard isCurrent() else { return false }
    await onboarding.recordFunnelStep(.import)
    return isCurrent()
  }

  /// Stores that the user is done with the import, the last step.
  func finishImport() async -> Bool {
    let userID = await sessionStore.currentUserID
    guard isCurrent() else { return false }
    await sessionStore.markInitialStockImportCompleted(for: userID)
    guard isCurrent() else { return false }
    await onboarding.completeFunnel()
    return isCurrent()
  }
}
