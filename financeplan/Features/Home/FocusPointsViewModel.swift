import Factory
import Foundation
import Observation
import OSLog
import StockPlanShared

private let focusPointsLogger = Logger(
  subsystem: Bundle.main.bundleIdentifier ?? "financeplan",
  category: "FocusPoints"
)

/// "Focus this week" on Today: the user's own short list, ticked off by hand.
@MainActor @Observable
final class FocusPointsViewModel {
  nonisolated deinit {}

  private(set) var points: [GoalResponse] = []
  var draftTitle = ""
  private(set) var isLoading = false
  private(set) var isSubmitting = false
  private(set) var hasLoaded = false
  /// The first load failed, so there is no list to show.
  private(set) var loadFailed = false
  private(set) var pendingStatusUpdates: Set<String> = []
  /// Why adding or ticking a point failed.
  private(set) var errorMessage: String?

  @ObservationIgnored private let service: any GoalsServicing
  @ObservationIgnored private let now: () -> Date

  init(service: any GoalsServicing = Container.shared.goalsService(), now: @escaping () -> Date = Date.init) {
    self.service = service
    self.now = now
  }

  /// Open points, newest first, then the ones finished in the last 7 days.
  var visiblePoints: [GoalResponse] {
    let weekAgo = now().addingTimeInterval(-7 * 24 * 60 * 60)
    let open = points
      .filter { $0.status == .pending }
      .sorted { Self.date($0.createdAt) > Self.date($1.createdAt) }
    let finished = points
      .filter { $0.status == .completed && Self.date($0.completedAt) >= weekAgo }
      .sorted { Self.date($0.completedAt) > Self.date($1.completedAt) }
    return open + finished
  }

  var canSubmit: Bool { !trimmedDraft.isEmpty && !isSubmitting }

  /// A point the app ticked off by itself is not the user's to change.
  func canToggle(_ point: GoalResponse) -> Bool {
    point.statusUpdatedBy != .system && !pendingStatusUpdates.contains(point.id)
  }

  func load() async {
    guard !isLoading else { return }
    isLoading = true
    defer { isLoading = false }
    do {
      points = try await service.getGoals()
      hasLoaded = true
      loadFailed = false
    } catch {
      focusPointsLogger.error("Focus points load failed: \(error.localizedDescription, privacy: .public)")
      // A list already on screen stays; leaving Today mid-load is not a failure.
      if !hasLoaded, !Task.isCancelled { loadFailed = true }
    }
  }

  func createFromDraft() async {
    guard canSubmit else { return }
    isSubmitting = true
    errorMessage = nil
    defer { isSubmitting = false }
    do {
      let created = try await service.createGoal(payload: GoalRequest(title: trimmedDraft))
      points.insert(created, at: 0)
      draftTitle = ""
    } catch {
      focusPointsLogger.error("Focus point create failed: \(error.localizedDescription, privacy: .public)")
      errorMessage = Self.saveFailed
    }
  }

  func toggleStatus(for point: GoalResponse) async {
    guard canToggle(point) else { return }
    pendingStatusUpdates.insert(point.id)
    errorMessage = nil
    defer { pendingStatusUpdates.remove(point.id) }
    let next: GoalStatus = point.status == .completed ? .pending : .completed
    do {
      let updated = try await service.updateGoalStatus(
        id: point.id,
        payload: GoalStatusUpdateRequest(status: next, source: .manual)
      )
      guard let index = points.firstIndex(where: { $0.id == point.id }) else { return }
      points[index] = updated
    } catch {
      focusPointsLogger.error("Focus point update failed: \(error.localizedDescription, privacy: .public)")
      errorMessage = Self.saveFailed
    }
  }

  private var trimmedDraft: String {
    draftTitle.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  private static var saveFailed: String {
    String(localized: "The focus point could not be saved. Try again.")
  }

  /// The API sends ISO 8601 with or without fractional seconds.
  private static func date(_ raw: String?) -> Date {
    guard let raw else { return .distantPast }
    if let date = try? Date(raw, strategy: .iso8601) { return date }
    return (try? Date(raw, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true))) ?? .distantPast
  }
}
