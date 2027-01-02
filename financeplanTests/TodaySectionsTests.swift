import Foundation
import StockPlanShared
import SwiftUI
import XCTest

@testable import financeplan

@MainActor
final class TodaySectionsTests: XCTestCase {
  private let locale = Locale(identifier: "en_US")

  private var appRoot: URL {
    URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .appendingPathComponent("financeplan")
  }

  private func source(_ path: String) throws -> String {
    try String(contentsOf: appRoot.appendingPathComponent(path), encoding: .utf8)
  }

  func testHeroOffersPortfolioRangesOnly() {
    XCTAssertEqual(TodayHeroSection.ranges, ChartRange.portfolio)
  }

  func testHeroHasNoSpendingToggle() throws {
    let src = try source("Features/Home/Today/TodayHeroSection.swift")
    XCTAssertFalse(src.contains("Spending"))
    // `RangePicker(` is the shared range control; a bare `Picker(` is a toggle.
    XCTAssertNil(src.range(of: #"(?<![A-Za-z])Picker\("#, options: .regularExpression))
  }

  func testHeroAccessibilitySummary() {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .gmt
    let now = calendar.date(from: DateComponents(year: 2026, month: 11, day: 20, hour: 12)) ?? Date()
    func day(_ offset: Int) -> String {
      let date = calendar.date(byAdding: .day, value: offset, to: now) ?? now
      let parts = calendar.dateComponents([.year, .month, .day], from: date)
      return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
    let points = [100.0, 105, 110].enumerated().map { PerformancePoint(date: day($0.offset - 2), value: $0.element) }
    let performance = PortfolioPerformanceResponse(baseCurrency: "USD", points: points)
    let hero = PortfolioHeroModel.forToday(
      performance: performance, range: .month, account: AccountCurrency(code: "EUR", mixed: false),
      subtotals: [:], now: now, locale: locale)
    XCTAssertEqual(
      hero.accessibilitySummary, "Portfolio up 10.0 percent over 1 month, from €100.00 to €110.00")
  }

  /// VoiceOver hears what the eye sees under the figure: the as-of line, and
  /// with no line the caption that says why (§ 5.6).
  func testHeroAccessibilityTextCarriesTheCaptions() {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .gmt
    let now = calendar.date(from: DateComponents(year: 2026, month: 11, day: 20, hour: 12)) ?? Date()
    func series(_ values: [Double], endingOffset: Int) -> PortfolioPerformanceResponse {
      let points = values.enumerated().map { index, value in
        let date = calendar.date(byAdding: .day, value: endingOffset - (values.count - 1 - index), to: now) ?? now
        return PerformancePoint(date: TodayLoader.dayString(date, calendar: calendar), value: value)
      }
      return PortfolioPerformanceResponse(baseCurrency: "USD", points: points)
    }
    let eur = AccountCurrency(code: "EUR", mixed: false)

    let fresh = PortfolioHeroModel.forToday(
      performance: series([100, 105, 110], endingOffset: 0), range: .month, account: eur, subtotals: [:], now: now,
      locale: locale)
    // The figure reads the change; the chart, its own element, reads the line.
    XCTAssertTrue(TodayHeroSection.accessibilityText(fresh).contains("+€10.00 (+10.0%) 1 month"))
    XCTAssertFalse(TodayHeroSection.accessibilityText(fresh).contains("Portfolio up"))
    XCTAssertEqual(fresh.accessibilitySummary, "Portfolio up 10.0 percent over 1 month, from €100.00 to €110.00")

    let stale = PortfolioHeroModel.forToday(
      performance: series([100, 105, 110], endingOffset: -6), range: .month, account: eur,
      subtotals: ["EUR": 1250], now: now, locale: locale)
    XCTAssertNotNil(stale.asOfText)
    XCTAssertTrue(TodayHeroSection.accessibilityText(stale).contains(stale.asOfText ?? "<no as-of>"))

    let empty = PortfolioHeroModel.forToday(
      performance: series([], endingOffset: 0), range: .month, account: eur, subtotals: [:], now: now,
      locale: locale)
    XCTAssertTrue(
      TodayHeroSection.accessibilityText(empty).contains(
        String(localized: "No history yet. Your first snapshot is taken tonight.")))

    let sparse = PortfolioHeroModel.forToday(
      performance: series([100, 102], endingOffset: 0), range: .month, account: eur, subtotals: [:], now: now,
      locale: locale)
    XCTAssertTrue(
      TodayHeroSection.accessibilityText(sparse).contains(String(localized: "Too little history for a trend yet.")))

    let mixed = PortfolioHeroModel.forToday(
      performance: nil, range: .month, account: AccountCurrency(code: nil, mixed: true),
      subtotals: ["EUR": 10, "USD": 20], now: now, locale: locale)
    XCTAssertTrue(
      TodayHeroSection.accessibilityText(mixed).contains(
        String(localized: "Not converted. A combined total needs exchange rates (coming).")))
  }

  /// One point sits in the middle; two spread across the width, higher value
  /// higher; equal values (no range) sit on the middle line.
  func testSparseDotPositions() {
    let size = CGSize(width: 200, height: 100)
    XCTAssertEqual(TodayHeroSection.dotPositions([5], in: size, inset: 10), [CGPoint(x: 100, y: 50)])
    XCTAssertEqual(
      TodayHeroSection.dotPositions([100, 110], in: size, inset: 10), [CGPoint(x: 10, y: 90), CGPoint(x: 190, y: 10)])
    XCTAssertEqual(
      TodayHeroSection.dotPositions([7, 7], in: size, inset: 10), [CGPoint(x: 10, y: 50), CGPoint(x: 190, y: 50)])
    XCTAssertEqual(TodayHeroSection.dotPositions([], in: size, inset: 10), [])
  }

  func testNoSummaryWithoutAChange() {
    let hero = PortfolioHeroModel.forToday(
      performance: nil, range: .month, account: AccountCurrency(code: "EUR", mixed: false),
      subtotals: [:], now: Date(), locale: locale)
    XCTAssertNil(hero.accessibilitySummary)
  }

  func testGreetingBands() {
    XCTAssertEqual(TodayGreeting.text(hour: 5), String(localized: "Good morning"))
    XCTAssertEqual(TodayGreeting.text(hour: 12), String(localized: "Good afternoon"))
    XCTAssertEqual(TodayGreeting.text(hour: 17), String(localized: "Good evening"))
    XCTAssertEqual(TodayGreeting.text(hour: 3), String(localized: "Good night"))
  }

  func testMixedHeroShowsSubtotalsAndCaptionWithoutChartOrDelta() throws {
    let hero = PortfolioHeroModel.forToday(
      performance: nil, range: .month, account: AccountCurrency(code: nil, mixed: true),
      subtotals: ["USD": 37630.22, "EUR": 61210.40], now: Date(), locale: locale)
    XCTAssertEqual(hero.subtotalTexts, ["€61,210.40", "$37,630.22"])
    XCTAssertEqual(hero.historyCaption, String(localized: "Not converted. A combined total needs exchange rates (coming)."))
    XCTAssertNil(hero.valueText)
    XCTAssertNil(hero.deltaText)
    XCTAssertTrue(hero.points.isEmpty)
    // The view branches that draw them: caption when there are no points, chart only with points.
    let src = try source("Features/Home/Today/TodayHeroSection.swift")
    XCTAssertTrue(src.contains("if model.points.isEmpty"))
    XCTAssertTrue(src.contains("model.historyCaption"))
    XCTAssertTrue(src.contains("model.subtotalTexts.joined(separator: \" + \")"))
  }

  func testHeroRendersUnpricedCaption() throws {
    let src = try source("Features/Home/Today/TodayHeroSection.swift")
    XCTAssertTrue(src.contains("model.unpricedCaption"))
  }

  // MARK: - Focus, This month

  func testFocusSectionHiddenWhenEmpty() {
    XCTAssertFalse(TodayFocusSection.isVisible(items: []))
  }

  func testFocusRowsHaveDismissAction() throws {
    let src = try source("Features/Home/Today/TodayFocusSection.swift")
    XCTAssertTrue(src.contains(".swipeActions"))
    XCTAssertTrue(src.contains("accessibilityAction(named:"))
    XCTAssertTrue(src.contains("Dismiss"))
  }

  func testThisMonthNoBudgetCopy() {
    let month = TodayState.ThisMonth(month: "2026-11", spending: nil, goals: nil)
    let title = TodayThisMonthSection.spendingTitle(month, locale: locale)
    XCTAssertEqual(title, "Set your November budget")
    XCTAssertFalse(title.contains("0% of"))
  }

  func testThisMonthSpendingText() {
    let spending = TodayThisMonthSpending(
      spent: 1587, planned: 2000, remaining: 413, daysLeft: 11, currency: "EUR")
    XCTAssertEqual(TodayThisMonthSection.spentOfText(spending, locale: locale), "€1,587.00 of €2,000.00")
    XCTAssertEqual(TodayThisMonthSection.leftText(spending, locale: locale), "€413.00 left")
    XCTAssertEqual(TodayThisMonthSection.paceText(spending, locale: locale), "11 days · €37.54/day")
  }

  /// As on Budget: the last day has no "per day".
  func testThisMonthLastDayHasNoPace() {
    let spending = TodayThisMonthSpending(
      spent: 1587, planned: 2000, remaining: 413, daysLeft: 1, currency: "EUR")
    XCTAssertEqual(TodayThisMonthSection.paceText(spending, locale: locale), "1 day")
  }

  func testThisMonthOverBudgetHasNoPace() {
    let spending = TodayThisMonthSpending(
      spent: 2100, planned: 2000, remaining: -100, daysLeft: 5, currency: "EUR")
    XCTAssertEqual(TodayThisMonthSection.leftText(spending, locale: locale), "€100.00 over")
    XCTAssertEqual(TodayThisMonthSection.paceText(spending, locale: locale), "5 days")
  }

  func testThisMonthMissingCurrencyPrintsDash() {
    let spending = TodayThisMonthSpending(
      spent: 10, planned: 20, remaining: 10, daysLeft: 1, currency: nil)
    XCTAssertEqual(
      TodayThisMonthSection.spentOfText(spending, locale: locale),
      "10.00\u{00A0}\u{2014} of 20.00\u{00A0}\u{2014}")
  }

  func testThisMonthGoalsText() {
    XCTAssertEqual(
      TodayThisMonthSection.goalsText(.init(active: 3, behind: 1), locale: locale), "3 active, 1 behind")
    XCTAssertEqual(TodayThisMonthSection.goalsText(nil, locale: locale), "No goals yet")
  }

  // MARK: - Recent activity feed

  func testLimitedFeedDropsSpendAndHealthExtras() {
    XCTAssertFalse(UnifiedActivityFeed.showsExtras(limit: 5))
    XCTAssertTrue(UnifiedActivityFeed.showsExtras(limit: nil))
  }

  func testFailedActivityLoadIsNotTheEmptyState() {
    typealias Feed = UnifiedActivityFeed
    XCTAssertEqual(Feed.rowsState(isLoading: false, hasActivities: false, errorMessage: "x"), .failed)
    XCTAssertEqual(Feed.rowsState(isLoading: false, hasActivities: false, errorMessage: nil), .empty)
    XCTAssertEqual(Feed.rowsState(isLoading: true, hasActivities: false, errorMessage: nil), .loading)
    XCTAssertEqual(Feed.rowsState(isLoading: false, hasActivities: true, errorMessage: "x"), .rows)
  }

  func testFeedRetryRerunsTheLoad() throws {
    let src = try source("Features/Home/UnifiedActivityFeed.swift")
    XCTAssertTrue(src.contains("ErrorRetryView"))
    XCTAssertTrue(src.contains("await viewModel.loadActivities()"))
  }
}

// MARK: - Assembly (Task 5)

@MainActor
final class TodayAssemblyTests: XCTestCase {
  private var appRoot: URL {
    URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .appendingPathComponent("financeplan")
  }

  private func source(_ path: String) throws -> String {
    try String(contentsOf: appRoot.appendingPathComponent(path), encoding: .utf8)
  }

  private func dashboard() throws -> String { try source("Features/Home/DashboardRoot.swift") }

  private static let sectionsInOrder = [
    "GuidedStartCard(",
    "TodayHeaderSection(",
    "TodayHeroSection(",
    "TodayFocusSection(",
    "TodayCadenceCard(",
    "MarketBriefCard(",
    "HubRowsCard(rows: TodayHubModel.rows",
    "TodayThisMonthSection(",
    "UnifiedActivityFeed(limit: 5"
  ]

  func testTodayRendersItsSectionsInOrder() throws {
    let src = try dashboard()
    var previous = src.startIndex
    for marker in Self.sectionsInOrder {
      let found = try XCTUnwrap(src.range(of: marker), "DashboardRoot lacks \(marker)")
      XCTAssertGreaterThan(found.lowerBound, previous, "\(marker) is out of order")
      previous = found.lowerBound
    }
  }

  func testTodayDropsTeasers() throws {
    let src = try dashboard()
    let gone = [
      "NewsTickerStrip(", "GamificationDashboardCard(", "WhyMovedCard(", "DcaCapacityCard(",
      "MacroTeaserCard(", "TaxForecasterTeaserCard(", "ToolsDashboardCard(", "GoalPlanningDashboardCard(",
      "TerminalDashboardCard(", "ChartBuilderDashboardCard(", "isGoalPlanningPresented",
      "\"More Insights\""
    ]
    for marker in gone {
      XCTAssertFalse(src.contains(marker), "DashboardRoot still has \(marker)")
    }
  }

  func testGoalStepGuidesToPlan() throws {
    XCTAssertEqual(AppTab(guided: .plan), .plan)
    XCTAssertEqual(AppTab(guided: .goalPlanning), .plan)
    XCTAssertEqual(AppTab.plan.guidedTab, .plan)
    XCTAssertEqual(GuidedStartStep.setGoal.tab, .plan)
    XCTAssertTrue(try source("Features/Home/PlanHubScreen.swift").contains(".guidedTarget(.goalCard, in: .plan)"))
    XCTAssertTrue(try source("Features/GoalPlanning/GoalPlanningScreen.swift").contains(".guidedTarget(.goalCreate, in: .plan)"))
    let src = try dashboard()
    XCTAssertFalse(src.contains("isGoalPlanningPresented"))
    XCTAssertFalse(src.contains("goalCardScrollID"))
    XCTAssertFalse(try source("Features/Home/Today/TodayThisMonthSection.swift").contains("guidedTarget"))
  }

  /// The hand-off: the hub row is the target at the root; once Goals is pushed
  /// the root stops publishing, so the first present target is `.goalCreate`.
  func testGoalAnchorIsPublishedOnlyAtTheHubRoot() {
    XCTAssertTrue(PlanHubScreen.publishesGoalAnchor(pathIsEmpty: true))
    XCTAssertFalse(PlanHubScreen.publishesGoalAnchor(pathIsEmpty: false))
    XCTAssertEqual(GuidedStartStep.setGoal.targets, [.goalCard, .goalCreate])
  }

  func testSearchReplacesContent() throws {
    let src = try dashboard()
    let condition = try XCTUnwrap(
      src.range(of: "if Self.isSearching(searchViewModel.query) {"), "search must branch on the query")
    let tail = condition.upperBound..<src.endIndex
    let card = try XCTUnwrap(src.range(of: "AssetSearchCard(", range: tail))
    let elseBranch = try XCTUnwrap(src.range(of: "} else {", range: card.upperBound..<src.endIndex))
    for marker in Self.sectionsInOrder {
      let found = try XCTUnwrap(src.range(of: marker), marker)
      XCTAssertGreaterThan(found.lowerBound, elseBranch.upperBound, "\(marker) must sit in the else branch")
    }
    XCTAssertTrue(DashboardRoot.isSearching("AAPL"))
    XCTAssertFalse(DashboardRoot.isSearching(" \n "))
  }

  func testXPHistoryReachableFromSettings() throws {
    XCTAssertTrue(try source("Features/UserProfile/UserProfileView.swift").contains("XPHistoryView"))
  }

  /// I4: a setting that controls nothing would mislead.
  func testNewsTickerSettingIsGone() throws {
    let src = try source("Features/UserProfile/UserProfileView.swift")
    XCTAssertFalse(src.contains("NewsTickerSettingsView"))
    XCTAssertFalse(src.contains("\"News ticker\""))
  }

  // MARK: Focus links

  func testFocusLinkTargets() {
    func target(_ request: NavigationRequest) -> NavigationTarget? {
      NavigationResolver.target(for: request, groupsEnabled: true, socialEnabled: true)
    }
    XCTAssertEqual(target(.goals), NavigationTarget(tab: .plan, path: [.goals]))
    XCTAssertEqual(
      target(.rebalancing(portfolioID: "P1")), NavigationTarget(tab: .wealth, path: [], segment: .portfolio))
    XCTAssertEqual(TodayLinks.link(for: item(.budget)), .navigate(.budget))
    XCTAssertEqual(TodayLinks.link(for: item(.goals)), .navigate(.goals))
    XCTAssertEqual(
      TodayLinks.link(for: item(.rebalance, FocusParams(alertId: "A1")), alertPortfolio: { _ in "P9" }),
      .navigate(.rebalancing(portfolioID: "P9")))
    // Earnings opens the calendar itself, not the Wealth root.
    XCTAssertEqual(TodayLinks.link(for: item(.earnings)), .earningsCalendar)
    // Setup starts the guided step instead of navigating.
    XCTAssertEqual(TodayLinks.link(for: item(.setup, FocusParams(step: "set_budget"))), .startGuided(.setBudget))
    XCTAssertNil(TodayLinks.link(for: item(.setup, FocusParams(step: "nope"))))
  }

  func testEarningsFocusItemPresentsTheCalendar() throws {
    let src = try dashboard()
    XCTAssertTrue(src.contains("case .earningsCalendar:"))
    XCTAssertTrue(src.contains("EarningsCalendarScreen()"))
  }

  /// The daily check-in left Today with the XP card; XP history carries it now.
  func testXPHistoryOffersTheDailyCheckIn() throws {
    let src = try source("Features/Gamification/XPHistoryView.swift")
    XCTAssertTrue(src.contains("store.checkIn()"))
    XCTAssertTrue(src.contains("store.hasCheckedInToday"))
    XCTAssertTrue(src.contains("\"Checked in today\""))
    XCTAssertTrue(src.contains("minHeight: 44"))
  }

  private func item(_ kind: FocusKind, _ params: FocusParams = FocusParams()) -> FocusItem {
    FocusItem(kind: kind, key: kind.rawValue, params: params)
  }

  /// Review I5: "See all" pushes the full feed (rows, recent spend, Financial
  /// Health) onto Today's stack, so nothing the old Today showed is out of reach.
  func testActivitySeeAllPushesTheFullFeed() throws {
    var path = NavigationPath()
    let binding = Binding(get: { path }, set: { path = $0 })
    DashboardRoot.seeAllActivity(path: binding)()
    var expected = NavigationPath()
    expected.append(TodayRoute.activity)
    XCTAssertEqual(path, expected)
    XCTAssertEqual(TodayRoute.allCases, [.activity])

    let src = try dashboard()
    XCTAssertTrue(src.contains("onSeeAll: Self.seeAllActivity(path: $path)"), "Today passes a See all action")
    XCTAssertFalse(src.contains("onSeeAll: nil"))
    XCTAssertTrue(src.contains(".navigationDestination(for: TodayRoute.self)"), "Today's stack can show it")
    let screen = try source("Features/Home/Today/TodayActivityScreen.swift")
    XCTAssertTrue(screen.contains("limit: nil"), "the full feed, not Today's five rows")
    XCTAssertTrue(screen.contains("financialHealth: health"))
    XCTAssertTrue(screen.contains("recentExpenses: budgetStore.recentExpenseActivities"))
    XCTAssertTrue(screen.contains("\"today.activity.all\""))
    XCTAssertTrue(UnifiedActivityFeed.showsExtras(limit: nil))
  }

  // MARK: Rulings carried from the web review

  /// (a) Only owned, actual, non-archived portfolios count: what the unscoped
  /// snapshot series covers. Ownership is ownerUserId, never currentUserRole.
  func testHypotheticalUSDPortfolioDoesNotMakeAnEURAccountMixed() {
    let me = "5F0C2A9E-0000-4000-8000-000000000001"
    let items = [
      portfolio("P1", "EUR", owner: me),
      portfolio("CLONE", "USD", owner: me, mode: .hypothetical),
      portfolio("SHARED", "USD", owner: "OTHER", role: .owner),
      portfolio("OLD", "USD", owner: me, archivedAt: "2026-05-01T00:00:00.000Z")
    ]
    let counted = TodayLoader.countedPortfolios(items, userID: me.lowercased())
    XCTAssertEqual(counted.map(\.id), ["P1"])
    XCTAssertEqual(AccountCurrency.from(counted.map(\.baseCurrency)), AccountCurrency(code: "EUR", mixed: false))
    XCTAssertTrue(TodayLoader.countedPortfolios(items, userID: "").isEmpty)
  }

  private func portfolio(
    _ id: String, _ currency: String, owner: String, mode: PortfolioMode = .actual,
    role: PortfolioRole = .owner, archivedAt: String? = nil
  ) -> Portfolio {
    Portfolio(
      id: id, ownerUserId: owner, name: id, purpose: .personal, ownership: .individual, mode: mode,
      baseCurrency: currency, isDefault: false, archivedAt: archivedAt, currentUserRole: role,
      capabilities: PortfolioCapabilities(
        canView: true, canEdit: true, canManageMembers: true, canManageConnections: true, canArchive: true,
        canDelete: true),
      createdAt: "2026-01-01T00:00:00.000Z")
  }

  /// (e) The body the Go backend sends for GET /v1/portfolios
  /// (portfoliomgmt.PortfolioPage: `{ "items": [...] }`, no nextCursor).
  func testPortfoliosListDecodesTheBackendBody() throws {
    let body = Data(
      """
      {"items":[{"id":"9B2E7C1A-1111-4222-8333-444455556666","ownerUserId":"5F0C2A9E-0000-4000-8000-000000000001",
      "name":"Main","purpose":"personal","ownership":"individual","mode":"actual","baseCurrency":"EUR",
      "isDefault":true,"currentUserRole":"owner","capabilities":{"canView":true,"canEdit":true,
      "canManageMembers":true,"canManageConnections":true,"canArchive":true,"canDelete":false},
      "createdAt":"2026-01-02T03:04:05.000Z"},
      {"id":"0A0A0A0A-1111-4222-8333-444455556666","ownerUserId":"5F0C2A9E-0000-4000-8000-000000000001",
      "name":"Clone","purpose":"retirement","ownership":"joint","mode":"hypothetical","baseCurrency":"USD",
      "isDefault":false,"sourcePortfolioId":"9B2E7C1A-1111-4222-8333-444455556666",
      "clonedAt":"2026-02-02T03:04:05.000Z","archivedAt":"2026-03-02T03:04:05.000Z","currentUserRole":"editor",
      "capabilities":{"canView":true,"canEdit":false,"canManageMembers":false,"canManageConnections":false,
      "canArchive":false,"canDelete":false},"createdAt":"2026-02-02T03:04:05.000Z",
      "updatedAt":"2026-02-03T03:04:05.000Z"}]}
      """.utf8)
    let _: PortfolioPageResponse.Type = ListPortfoliosEndpoint.Response.self
    let page = try JSONDecoder.stockPlanShared.decode(PortfolioPageResponse.self, from: body)
    XCTAssertEqual(page.items.map(\.baseCurrency), ["EUR", "USD"])
    XCTAssertEqual(page.items.map(\.mode), [.actual, .hypothetical])
    XCTAssertEqual(page.items[1].archivedAt, "2026-03-02T03:04:05.000Z")
  }

  /// (c) A failed fetch is an error with a retry, never the empty state.
  func testThisMonthFailuresAreNotEmptyStates() throws {
    var raw = TodayRaw()
    raw.budgetFailed = true
    raw.goals = nil
    let month = TodayState.make(
      raw, range: .oneMonth, today: Date(), calendar: .current, locale: Locale(identifier: "en_US")
    ).thisMonth
    XCTAssertTrue(month.spendingFailed)
    XCTAssertTrue(month.goalsFailed)

    raw.budgetFailed = false
    raw.goals = []
    let empty = TodayState.make(
      raw, range: .oneMonth, today: Date(), calendar: .current, locale: Locale(identifier: "en_US")
    ).thisMonth
    XCTAssertFalse(empty.spendingFailed)
    XCTAssertFalse(empty.goalsFailed)
    XCTAssertNil(empty.goals)

    let src = try source("Features/Home/Today/TodayThisMonthSection.swift")
    XCTAssertTrue(src.contains("month.spendingFailed"))
    XCTAssertTrue(src.contains("month.goalsFailed"))
    XCTAssertTrue(src.contains("onRetry"))
  }

  /// (d) An unread onboarding state means setup is unknown: no setup item, no card.
  func testUnknownGuidedProgressGivesNoSetupItem() {
    let state = OnboardingStateDTO(
      funnelStep: "done", funnelCompletedAt: Date(timeIntervalSince1970: 1_700_000_000),
      addHoldingCompleted: false, setBudgetCompleted: false, setGoalCompleted: false,
      guidedStartDismissedAt: Date(timeIntervalSince1970: 1_700_000_000))
    let unknown = GuidedStartCoordinator(
      client: FakeOnboardingClient(state), telemetry: GuidedStartTelemetry(analytics: RecordingAnalytics()),
      snapshot: { nil }, applySnapshot: { _ in })
    XCTAssertFalse(unknown.isProgressKnown)
    XCTAssertFalse(unknown.isCardVisible)
    XCTAssertNil(TodayLoader.setup(from: unknown))
    XCTAssertNil(TodayLoader.setup(from: nil))
    let input = FocusInput(budget: nil, goals: [], alerts: [], earnings: [], heldSymbols: [], setup: nil)
    XCTAssertTrue(TodayFocus.items(input, today: "2026-11-20", dismissed: []).isEmpty)

    let known = GuidedStartCoordinator(
      client: FakeOnboardingClient(state), telemetry: GuidedStartTelemetry(analytics: RecordingAnalytics()),
      snapshot: { state }, applySnapshot: { _ in })
    XCTAssertTrue(known.isProgressKnown)
    let setup = TodayLoader.setup(from: known)
    // No answers, so guidedStartOrder is absent and the order is the default one.
    XCTAssertEqual(
      setup, FocusInput.Setup(cardVisible: false, done: [], order: ["add_holding", "set_budget", "set_goal"]))
    let withSetup = FocusInput(budget: nil, goals: [], alerts: [], earnings: [], heldSymbols: [], setup: setup)
    XCTAssertEqual(TodayFocus.items(withSetup, today: "2026-11-20", dismissed: []).map(\.key), ["setup:add_holding"])
  }

  /// The setup item follows the coordinator live, not the snapshot the load took.
  func testFocusInputTakesTheLiveSetup() {
    let input = FocusInput(
      budget: nil, goals: [], alerts: [], earnings: [], heldSymbols: [],
      setup: .init(cardVisible: true, done: []))
    XCTAssertNil(input.replacingSetup(nil).setup)
    XCTAssertEqual(
      input.replacingSetup(.init(cardVisible: false, done: ["add_holding"])).setup,
      .init(cardVisible: false, done: ["add_holding"]))
  }
}
