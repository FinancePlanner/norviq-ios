import Foundation
import Observation
import OSLog
import StockPlanShared

/// The signed-in user's server-side onboarding row: funnel position for
/// ContentView, guided-start progress for Home. Contract:
/// Packages/StockPlanShared/docs/guided-start.md.
@Observable @MainActor
final class OnboardingStateStore {
  nonisolated deinit {}

  private(set) var state: OnboardingStateDTO?

  /// Goes up at every `reset`, so an answer to an earlier user's request can be
  /// told from one to this user's.
  @ObservationIgnored private(set) var resets = 0
  @ObservationIgnored private let client: any OnboardingClientProtocol
  @ObservationIgnored private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "financeplan", category: "OnboardingStateStore")

  init(client: any OnboardingClientProtocol) {
    self.client = client
  }

  /// Returns the fresh state, or nil when it could not be read. A failed read
  /// keeps whatever was already known. An answer that arrives after `reset` is
  /// dropped, and counts as not read.
  @discardableResult
  func refresh() async -> OnboardingStateDTO? {
    let started = resets
    do {
      let fresh = try await client.get()
      guard started == resets else { return nil }
      state = fresh
      return fresh
    } catch {
      logger.warning("onboarding refresh failed: \(error.localizedDescription, privacy: .public)")
      return nil
    }
  }

  func apply(_ state: OnboardingStateDTO) {
    self.state = state
  }

  func patch(_ request: OnboardingPatchRequest) async throws {
    let started = resets
    let updated = try await client.patch(request)
    guard started == resets else { return }
    state = updated
  }

  /// Best-effort, like the web: a failed write costs a resume, not the flow.
  func recordFunnelStep(_ step: OnboardingFunnelStep) async {
    try? await patch(OnboardingPatchRequest(funnelStep: step.rawValue))
  }

  func completeFunnel() async {
    try? await patch(OnboardingPatchRequest(funnelCompleted: true))
  }

  func reset() {
    resets += 1
    state = nil
  }
}
