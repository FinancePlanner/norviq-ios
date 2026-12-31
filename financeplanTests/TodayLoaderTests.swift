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

/// Answers every call from its own values, or fails the ones in `failing`.
@MainActor
private final class TodayStub {
  nonisolated deinit {}

  enum Call: CaseIterable { case portfolios, performance, summary, budget, goals }

  var now = Date()
  var failing: Set<Call> = []
  var portfolios: [Portfolio] = []
  var summaries: [String: PortfolioSummaryResponse] = [:]
  var points: [PerformancePoint] = []
  var budgets: [BudgetMonthSummaryResponse] = []
  var goals: [TodayRaw.Goal] = []
  /// Runs while a load is under way, when it asks for the portfolios.
  var duringLoad: () -> Void = {}
  /// Wire ranges asked for, failed ones too.
  private(set) var requestedRanges: [String] = []

  private func answer<Value>(_ call: Call, _ value: Value?) throws -> Value {
    guard !failing.contains(call), let value else { throw URLError(.notConnectedToInternet) }
    return value
  }

  var fetches: TodayLoader.Fetches {
    TodayLoader.Fetches(
      portfolios: {
        self.duringLoad()
        return try self.answer(.portfolios, self.portfolios)
      },
      currentUserID: { "me" },
      performance: { range in
        self.requestedRanges.append(range)
        return try self.answer(
          .performance, PortfolioPerformanceResponse(baseCurrency: "USD", points: self.points, range: range))
      },
      summary: { id in try self.answer(.summary, self.summaries[id]) },
      budgetSummaries: { _, _ in try self.answer(.budget, self.budgets) },
      goals: { try self.answer(.goals, self.goals) },
      alerts: { [] },
      earnings: { _, _ in [] },
      heldSymbols: { [] })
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

  private func portfolio(_ id: String) -> Portfolio {
    Portfolio(
      id: id, ownerUserId: "me", name: "Main", purpose: .personal, ownership: .individual, mode: .actual,
      baseCurrency: "EUR", isDefault: true, archivedAt: nil, currentUserRole: .owner,
      capabilities: PortfolioCapabilities(
        canView: true, canEdit: true, canManageMembers: true, canManageConnections: true, canArchive: true,
        canDelete: true),
      createdAt: "2026-01-01T00:00:00.000Z")
  }

  private func makeLoader(
    _ gate: PerformanceGate, budgets: [BudgetMonthSummaryResponse] = [], budgetStore: BudgetPlannerViewModel? = nil
  ) -> TodayLoader {
    let calendar = calendar
    let today = today
    let day: (Int) -> String = { offset in
      TodayLoader.dayString(calendar.date(byAdding: .day, value: offset, to: today) ?? today, calendar: calendar)
    }
    let portfolio = self.portfolio("P1")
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

  // MARK: - Live total and failed refreshes

  private func summary(_ total: Double, dayChange: Double?, unpriced: [String]? = nil) -> PortfolioSummaryResponse {
    PortfolioSummaryResponse(
      baseCurrency: "EUR", totalValue: total, totalCost: 0, unrealizedPnl: 0, realizedPnl: 0, allocation: [],
      dayChange: dayChange, unpriced: unpriced)
  }

  /// Two portfolios worth 18,153.92 together, 727.48 less than a fortnight ago.
  private func makeStub() -> TodayStub {
    let stub = TodayStub()
    stub.now = today
    stub.portfolios = [portfolio("P1"), portfolio("P2")]
    stub.summaries = ["P1": summary(10000, dayChange: -200), "P2": summary(8153.92, dayChange: -27.50)]
    stub.points = [
      PerformancePoint(date: "2026-11-06", value: 18881.40), PerformancePoint(date: "2026-11-13", value: 18500),
      PerformancePoint(date: "2026-11-19", value: 18247.37)
    ]
    stub.budgets = [
      BudgetMonthSummaryResponse(
        monthStart: "2026-11-01", planned: 1000, actual: 900, salary: 3000, pillarActuals: [:], pillarPlans: [:])
    ]
    stub.goals = [.init(id: "g1", title: "House", driftState: "behind")]
    return stub
  }

  private func makeLoader(_ stub: TodayStub) -> TodayLoader {
    TodayLoader(fetches: stub.fetches, now: { stub.now }, calendar: calendar)
  }

  func testUnpricedHoldingsOfAllPortfoliosAreCountedOnce() async {
    let stub = makeStub()
    stub.summaries = [
      "P1": summary(10000, dayChange: -200, unpriced: ["BND", "VWCE"]),
      "P2": summary(8153.92, dayChange: -27.50, unpriced: ["bnd"])
    ]
    let loader = makeLoader(stub)
    await loader.load()
    XCTAssertEqual(loader.state?.hero.unpricedCaption, "Excludes 2 unpriced holdings")
    XCTAssertEqual(loader.state?.hero.points.map(\.value), [18881.40, 18500, 18247.37])
    XCTAssertNil(loader.state?.hero.deltaText)
  }

  func testAFailedRefreshKeepsTheLastValues() async throws {
    let stub = makeStub()
    let loader = makeLoader(stub)
    await loader.load()
    let good = try XCTUnwrap(loader.state)
    let value = try XCTUnwrap(good.hero.valueText)
    let change = try XCTUnwrap(good.hero.deltaText)
    XCTAssertEqual(
      value, MoneyFormatter.string(18153.92, currencyCode: "EUR", locale: MoneyFormatter.defaultLocale))
    XCTAssertFalse(good.refreshFailed)

    stub.failing = Set(TodayStub.Call.allCases)
    await loader.load()
    XCTAssertEqual(loader.state?.refreshFailed, true)
    XCTAssertEqual(loader.state?.hero.loadFailed, false)
    XCTAssertEqual(loader.state?.hero.valueText, value)
    XCTAssertEqual(loader.state?.hero.deltaText, change)
    XCTAssertEqual(loader.state?.thisMonth, good.thisMonth)
    XCTAssertEqual(loader.state?.focusInput.goals, good.focusInput.goals)

    // What Today does after every load: the note must survive the rebuild.
    loader.refreshContext()
    XCTAssertEqual(loader.state?.refreshFailed, true)

    stub.failing = []
    stub.summaries["P1"] = summary(11000, dayChange: 0)
    await loader.load()
    XCTAssertEqual(loader.state?.refreshFailed, false)
    XCTAssertNotEqual(loader.state?.hero.valueText, value)
  }

  /// A range that cannot be fetched changes nothing: value, line and picker
  /// stay on the last good range, with the note.
  func testAFailedRangeChangeKeepsTheHero() async throws {
    let stub = makeStub()
    let loader = makeLoader(stub)
    await loader.load()
    let good = try XCTUnwrap(loader.state?.hero)

    stub.failing = [.performance]
    loader.range = .oneWeek
    await loader.reloadHero()
    XCTAssertEqual(loader.state?.hero.loadFailed, false)
    XCTAssertEqual(loader.state?.hero.valueText, good.valueText)
    XCTAssertEqual(loader.state?.hero.deltaText, good.deltaText)
    XCTAssertEqual(loader.state?.hero.basisText, good.basisText)
    XCTAssertEqual(loader.state?.hero.points.map(\.value), good.points.map(\.value))
    XCTAssertEqual(loader.state?.refreshFailed, true)
    XCTAssertEqual(loader.range, .oneMonth, "the picker shows the range of the line")
    XCTAssertEqual(loader.fetchedRange, .oneMonth)

    // The picker moving back is a range change too. It must not fetch again.
    XCTAssertEqual(stub.requestedRanges, ["1M", "1W"])
    await loader.reloadHero()
    XCTAssertEqual(stub.requestedRanges, ["1M", "1W"])
    XCTAssertEqual(loader.state?.refreshFailed, true)

    // The next failed refresh still has a hero to keep.
    stub.failing = Set(TodayStub.Call.allCases)
    await loader.load()
    XCTAssertEqual(loader.state?.hero.valueText, good.valueText)

    stub.failing = []
    await loader.load()
    XCTAssertEqual(loader.state?.refreshFailed, false)
  }

  func testAGoodRangeAfterAFailedOneClearsTheNote() async {
    let stub = makeStub()
    let loader = makeLoader(stub)
    await loader.load()
    stub.failing = [.performance]
    loader.range = .oneWeek
    await loader.reloadHero()
    XCTAssertEqual(loader.state?.refreshFailed, true)

    stub.failing = []
    loader.range = .threeMonths
    await loader.reloadHero()
    XCTAssertEqual(loader.state?.refreshFailed, false)
    XCTAssertEqual(loader.fetchedRange, .threeMonths)
    XCTAssertEqual(loader.state?.hero.basisText, String(localized: "3 months"))
  }

  /// A new line does not make a kept total new.
  func testAGoodRangeAfterAFailedLoadKeepsTheNote() async {
    let stub = makeStub()
    let loader = makeLoader(stub)
    await loader.load()
    stub.failing = Set(TodayStub.Call.allCases)
    await loader.load()

    stub.failing = []
    loader.range = .threeMonths
    await loader.reloadHero()
    XCTAssertEqual(loader.fetchedRange, .threeMonths)
    XCTAssertEqual(loader.state?.refreshFailed, true)
  }

  func testARangePickedDuringAFailingLoadKeepsTheHero() async throws {
    let stub = makeStub()
    let loader = makeLoader(stub)
    await loader.load()
    let value = try XCTUnwrap(loader.state?.hero.valueText)

    stub.failing = Set(TodayStub.Call.allCases)
    stub.duringLoad = { loader.range = .oneWeek }
    await loader.load()
    XCTAssertEqual(loader.state?.hero.loadFailed, false)
    XCTAssertEqual(loader.state?.hero.valueText, value)
    XCTAssertEqual(loader.state?.refreshFailed, true)
    XCTAssertEqual(loader.range, .oneMonth)
    XCTAssertEqual(loader.fetchedRange, .oneMonth)
    XCTAssertEqual(stub.requestedRanges, ["1M", "1M", "1W"], "the picked range is asked for once")
  }

  /// One lost summary must not swap the live total for the last recorded day.
  func testARefreshThatLosesOneSummaryKeepsTheLiveTotal() async throws {
    let stub = makeStub()
    let loader = makeLoader(stub)
    await loader.load()
    let value = try XCTUnwrap(loader.state?.hero.valueText)

    stub.summaries["P2"] = nil
    stub.goals = []
    await loader.load()
    XCTAssertEqual(loader.state?.hero.valueText, value)
    XCTAssertEqual(loader.state?.refreshFailed, true)
    XCTAssertNil(loader.state?.thisMonth.goals, "what did arrive is shown")
    XCTAssertEqual(loader.state?.thisMonth.goalsFailed, false)
  }

  func testAFirstLoadThatFailsShowsTheRetry() async {
    let stub = makeStub()
    stub.failing = Set(TodayStub.Call.allCases)
    let loader = makeLoader(stub)
    await loader.load()
    XCTAssertEqual(loader.state?.hero.loadFailed, true)
    XCTAssertEqual(loader.state?.thisMonth.spendingFailed, true)
    XCTAssertEqual(loader.state?.thisMonth.goalsFailed, true)
    XCTAssertEqual(loader.state?.refreshFailed, false)

    // Still nothing good to keep.
    await loader.load()
    XCTAssertEqual(loader.state?.hero.loadFailed, true)
    XCTAssertEqual(loader.state?.refreshFailed, false)
  }

  /// November's budget is not December's: over the month's end there is nothing to keep.
  func testAFailedRefreshInANewMonthDoesNotKeepLastMonthsBudget() async throws {
    let stub = makeStub()
    let loader = makeLoader(stub)
    await loader.load()
    XCTAssertNotNil(loader.state?.thisMonth.spending)

    stub.now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 12)))
    stub.failing = [.budget]
    await loader.load()
    XCTAssertNil(loader.state?.thisMonth.spending)
    XCTAssertEqual(loader.state?.thisMonth.spendingFailed, true)
    XCTAssertEqual(loader.state?.refreshFailed, false)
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
