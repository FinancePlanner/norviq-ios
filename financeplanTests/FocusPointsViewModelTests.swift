import Foundation
import StockPlanShared
import XCTest
@testable import financeplan

@MainActor
final class FocusPointsViewModelTests: XCTestCase {
  private final class ServiceStub: GoalsServicing, @unchecked Sendable {
    var points: [GoalResponse] = []
    var failure: Error?
    var created: [String] = []
    var statuses: [GoalStatus] = []

    func getGoals() async throws -> [GoalResponse] {
      if let failure { throw failure }
      return points
    }

    func createGoal(payload: GoalRequest) async throws -> GoalResponse {
      if let failure { throw failure }
      created.append(payload.title)
      return GoalResponse(id: "new", title: payload.title, createdAt: "2026-12-13T10:00:00Z")
    }

    func updateGoal(id _: String, payload _: GoalRequest) async throws -> GoalResponse {
      throw URLError(.unsupportedURL)
    }

    func updateGoalStatus(id: String, payload: GoalStatusUpdateRequest) async throws -> GoalResponse {
      if let failure { throw failure }
      statuses.append(payload.status)
      return GoalResponse(id: id, title: "Point", status: payload.status, completedAt: "2026-12-13T10:00:00Z")
    }

    func deleteGoal(id _: String) async throws {}
  }

  private let now = Date(timeIntervalSince1970: 1_797_163_200) // 2026-12-13 12:00 UTC

  private func makeModel(_ service: ServiceStub) -> FocusPointsViewModel {
    let now = now
    return FocusPointsViewModel(service: service, now: { now })
  }

  func testShowsOpenPointsFirstThenThisWeeksFinishedOnes() async {
    let service = ServiceStub()
    service.points = [
      GoalResponse(id: "done-old", title: "Old", status: .completed, completedAt: "2026-12-06T11:59:00Z"),
      GoalResponse(id: "done", title: "Done", status: .completed, completedAt: "2026-12-07T09:00:00.123Z"),
      GoalResponse(id: "a", title: "A", createdAt: "2026-11-01T09:00:00Z"),
      GoalResponse(id: "b", title: "B", createdAt: "2026-12-12T09:00:00Z")
    ]
    let model = makeModel(service)
    await model.load()
    XCTAssertEqual(model.visiblePoints.map(\.id), ["b", "a", "done"])
  }

  func testFailedLoadIsNotAnEmptyList() async {
    let service = ServiceStub()
    service.failure = URLError(.notConnectedToInternet)
    let model = makeModel(service)
    await model.load()
    XCTAssertTrue(model.loadFailed)

    service.failure = nil
    await model.load()
    XCTAssertFalse(model.loadFailed)
    XCTAssertTrue(model.hasLoaded)
  }

  /// A refresh that fails keeps the list already on screen.
  func testFailedRefreshKeepsThePoints() async {
    let service = ServiceStub()
    service.points = [GoalResponse(id: "a", title: "A")]
    let model = makeModel(service)
    await model.load()
    service.failure = URLError(.timedOut)
    await model.load()
    XCTAssertEqual(model.visiblePoints.map(\.id), ["a"])
    XCTAssertFalse(model.loadFailed)
  }

  func testCreateTrimsTheDraftAndClearsIt() async {
    let service = ServiceStub()
    let model = makeModel(service)
    model.draftTitle = "  Review NVDA  "
    await model.createFromDraft()
    XCTAssertEqual(service.created, ["Review NVDA"])
    XCTAssertEqual(model.visiblePoints.map(\.title), ["Review NVDA"])
    XCTAssertEqual(model.draftTitle, "")

    model.draftTitle = "   "
    await model.createFromDraft()
    XCTAssertEqual(service.created.count, 1)
  }

  func testFailedCreateKeepsTheDraft() async {
    let service = ServiceStub()
    service.failure = URLError(.timedOut)
    let model = makeModel(service)
    model.draftTitle = "Review NVDA"
    await model.createFromDraft()
    XCTAssertEqual(model.draftTitle, "Review NVDA")
    XCTAssertNotNil(model.errorMessage)
  }

  func testToggleCompletesAndReopens() async {
    let service = ServiceStub()
    service.points = [GoalResponse(id: "a", title: "A")]
    let model = makeModel(service)
    await model.load()
    await model.toggleStatus(for: model.visiblePoints[0])
    await model.toggleStatus(for: model.visiblePoints[0])
    XCTAssertEqual(service.statuses, [.completed, .pending])
  }

  /// A point the app ticked off by itself cannot be changed by hand.
  func testSystemPointsCannotBeToggled() async {
    let service = ServiceStub()
    service.points = [
      GoalResponse(id: "a", title: "A", status: .completed, statusUpdatedBy: .system, completedAt: "2026-12-12T09:00:00Z")
    ]
    let model = makeModel(service)
    await model.load()
    await model.toggleStatus(for: model.visiblePoints[0])
    XCTAssertEqual(service.statuses, [])
  }

  func testTodayShowsTheSectionAfterYourFocusToday() throws {
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    let src = try String(contentsOf: root.appendingPathComponent("financeplan/Features/Home/DashboardRoot.swift"), encoding: .utf8)
    let focus = try XCTUnwrap(src.range(of: "TodayFocusSection("))
    let week = try XCTUnwrap(src.range(of: "FocusWeekSection("))
    let brief = try XCTUnwrap(src.range(of: "MarketBriefCard(viewModel:"))
    XCTAssertTrue(focus.lowerBound < week.lowerBound && week.lowerBound < brief.lowerBound)
  }
}
