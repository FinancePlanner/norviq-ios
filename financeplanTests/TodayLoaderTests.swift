import Foundation
import StockPlanShared
import XCTest

@testable import financeplan

/// Holds performance calls until a test releases them, so loads can be made
/// to overlap and finish in a chosen order. Calls from `gatedCalls` on pass.
@MainActor
private final class PerformanceGate {
  /// Wire ranges, in call order.
  private(set) var requested: [String] = []
  /// Calls with an index below this wait for `release`.
  var gatedCalls = 0
  private var held: [Int: CheckedContinuation<Void, Never>] = [:]
  private var released: Set<Int> = []
  private var heldCount = 0
  private var arrivalWaiters: [CheckedContinuation<Void, Never>] = []

  /// The performance closure's body: records the call, waits if gated, returns
  /// a series whose values tell the calls apart (call i ends on 1000·(i+1) + 10).
  func perform(_ range: String, endingOn day: (Int) -> String) async -> PortfolioPerformanceResponse {
    let index = requested.count
    requested.append(range)
    if index < gatedCalls, !released.contains(index) {
      await withCheckedContinuation { continuation in
        held[index] = continuation
        heldCount += 1
        let waiters = arrivalWaiters
        arrivalWaiters = []
        waiters.forEach { $0.resume() }
      }
    }
    let base = Double(1000 * (index + 1))
    let points = [base, base + 5, base + 10].enumerated().map { offset, value in
      PerformancePoint(date: day(offset - 2), value: value)
    }
    return PortfolioPerformanceResponse(baseCurrency: "USD", points: points, range: range)
  }

  /// Returns once `count` gated calls are waiting.
  func waitForHeld(_ count: Int) async {
    while heldCount < count {
      await withCheckedContinuation { arrivalWaiters.append($0) }
    }
  }

  func release(_ index: Int) {
    released.insert(index)
    held.removeValue(forKey: index)?.resume()
  }
}

@MainActor
final class TodayLoaderTests: XCTestCase {
  private var calendar: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC") ?? .gmt
    return calendar
  }

  /// 2026-11-20 12:00 UTC.
  private var today: Date {
    calendar.date(from: DateComponents(year: 2026, month: 11, day: 20, hour: 12)) ?? Date()
  }

  private func makeLoader(
    _ gate: PerformanceGate, budgets: [BudgetMonthSummaryResponse] = [], budgetStore: BudgetPlannerViewModel? = nil
  ) -> TodayLoader {
    let calendar = calendar
    let today = today
    let day: (Int) -> String = { offset in
      TodayLoader.dayString(calendar.date(byAdding: .day, value: offset, to: today) ?? today, calendar: calendar)
    }
    let portfolio = Portfolio(
      id: "P1", ownerUserId: "me", name: "Main", purpose: .personal, ownership: .individual, mode: .actual,
      baseCurrency: "EUR", isDefault: true, archivedAt: nil, currentUserRole: .owner,
      capabilities: PortfolioCapabilities(
        canView: true, canEdit: true, canManageMembers: true, canManageConnections: true, canArchive: true,
        canDelete: true),
      createdAt: "2026-01-01T00:00:00.000Z")
    let fetches = TodayLoader.Fetches(
      portfolios: { [portfolio] },
      currentUserID: { "me" },
      performance: { await gate.perform($0, endingOn: day) },
      summary: { _ in throw URLError(.badServerResponse) },
      budgetSummaries: { _, _ in budgets },
      goals: { [] },
      alerts: { [] },
      earnings: { _, _ in [] },
      heldSymbols: { [] })
    return TodayLoader(fetches: fetches, budgetStore: budgetStore, now: { today }, calendar: calendar)
  }

  /// The last value of the committed series: which performance call it came from.
  private func committedCall(_ loader: TodayLoader) -> Double? {
    loader.state?.hero.points.last?.value
  }

  func testOverlappingLoadsKeepTheNewest() async {
    let gate = PerformanceGate()
    gate.gatedCalls = 2
    let loader = makeLoader(gate)

    let older = Task { await loader.load() }
    await gate.waitForHeld(1)
    let newer = Task { await loader.load() }
    await gate.waitForHeld(2)

    gate.release(1)
    await newer.value
    XCTAssertEqual(committedCall(loader), 2010, "the newer load commits")
    XCTAssertFalse(loader.isLoading)

    gate.release(0)
    await older.value
    XCTAssertEqual(committedCall(loader), 2010, "the older load, finishing later, does not overwrite")
    XCTAssertFalse(loader.isLoading)
  }

  func testAnOlderLoadFinishingFirstLeavesTheNewerOneLoading() async {
    let gate = PerformanceGate()
    gate.gatedCalls = 2
    let loader = makeLoader(gate)

    let older = Task { await loader.load() }
    await gate.waitForHeld(1)
    let newer = Task { await loader.load() }
    await gate.waitForHeld(2)

    gate.release(0)
    await older.value
    XCTAssertTrue(loader.isLoading, "the newer load still runs")
    XCTAssertNil(loader.state, "a superseded load commits nothing")

    gate.release(1)
    await newer.value
    XCTAssertEqual(committedCall(loader), 2010)
    XCTAssertFalse(loader.isLoading)
  }

  /// Review I3, effect 2: two loads start on 1M, the picker moves to 3M while
  /// they run. The page must end on 3M, picker and chart alike.
  func testARangePickedDuringOverlappingLoadsSurvives() async {
    let gate = PerformanceGate()
    gate.gatedCalls = 2
    let loader = makeLoader(gate)

    let first = Task { await loader.load() }
    await gate.waitForHeld(1)
    let second = Task { await loader.load() }
    await gate.waitForHeld(2)

    loader.range = .threeMonths
    await loader.reloadHero()  // what the picker does; a load is running, so it waits for it

    gate.release(0)
    await first.value
    gate.release(1)
    await second.value

    XCTAssertEqual(loader.range, .threeMonths)
    XCTAssertEqual(loader.fetchedRange, .threeMonths, "picker and fetched range agree")
    XCTAssertEqual(gate.requested.last, "3M")
    XCTAssertEqual(committedCall(loader), 3010, "the chart is the 3M response")
    XCTAssertEqual(loader.state?.hero.basisText, String(localized: "3 months"))
    XCTAssertFalse(loader.isLoading)
  }

  func testACancelledLoadCommitsNothingAndDoesNotStrand() async {
    let gate = PerformanceGate()
    gate.gatedCalls = 1
    let loader = makeLoader(gate)

    let cancelled = Task { await loader.load() }
    await gate.waitForHeld(1)
    loader.range = .threeMonths
    cancelled.cancel()
    gate.release(0)
    await cancelled.value

    XCTAssertNil(loader.state, "a cancelled load commits nothing")
    XCTAssertFalse(loader.isLoading, "nor leaves the page loading")

    // The next load (Today's `.task` re-running) fetches the range the picker shows.
    await loader.load()
    XCTAssertNotNil(loader.state)
    XCTAssertEqual(loader.fetchedRange, .threeMonths)
    XCTAssertEqual(gate.requested.last, "3M")
    XCTAssertEqual(committedCall(loader), 2010)
  }

  func testHeroReloadAfterACancelledLoadRuns() async {
    let gate = PerformanceGate()
    let loader = makeLoader(gate)
    await loader.load()
    XCTAssertEqual(committedCall(loader), 1010)

    gate.gatedCalls = 2
    let cancelled = Task { await loader.load() }
    await gate.waitForHeld(1)
    cancelled.cancel()
    gate.release(1)
    await cancelled.value
    XCTAssertEqual(committedCall(loader), 1010, "the cancelled refresh leaves the last good state")
    XCTAssertFalse(loader.isLoading)

    loader.range = .oneWeek
    await loader.reloadHero()
    XCTAssertEqual(loader.fetchedRange, .oneWeek, "a range change is not blocked by a stuck load")
    XCTAssertEqual(committedCall(loader), 3010)
  }

  /// The planner shows October, in euros. Today is about November, in dollars.
  func testThisMonthIsInItsOwnBudgetsCurrency() async throws {
    let today = today
    let october = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 10, day: 1, hour: 12)))
    let november = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: 1, hour: 12)))
    let store = BudgetPlannerViewModel(
      monthlySnapshots: [
        MonthlyBudgetSnapshot(monthStart: october, netSalary: 1800, items: [], currencyCode: "EUR"),
        MonthlyBudgetSnapshot(monthStart: november, netSalary: 3000, items: [], currencyCode: "USD")
      ],
      activities: [], now: { today }
    )
    store.selectMonth(october)
    let loader = makeLoader(
      PerformanceGate(),
      budgets: [
        BudgetMonthSummaryResponse(
          monthStart: "2026-11-01", planned: 1000, actual: 900, salary: 3000, pillarActuals: [:], pillarPlans: [:])
      ],
      budgetStore: store)
    await loader.load()
    XCTAssertEqual(loader.state?.thisMonth.spending?.currency, "USD")
    loader.refreshContext()
    XCTAssertEqual(loader.state?.thisMonth.spending?.currency, "USD")
  }

  /// Review I1: Today counts as loaded only after an uncancelled load with a state.
  func testTodayIsLoadedOnlyAfterAnUncancelledLoadWithAState() {
    XCTAssertTrue(DashboardRoot.didLoad(cancelled: false, hasState: true))
    XCTAssertFalse(DashboardRoot.didLoad(cancelled: true, hasState: true))
    XCTAssertFalse(DashboardRoot.didLoad(cancelled: false, hasState: false))
    XCTAssertFalse(DashboardRoot.didLoad(cancelled: true, hasState: false))
  }
}
