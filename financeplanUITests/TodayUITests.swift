import XCTest

/// Today, in the real app with a fake session, in both appearances.
///
/// It runs against the `local` environment, localhost:8080, where the test's own
/// stub (`StubAPIServer`) answers the three calls the hero and the guided card
/// need. Without them the hero is a retry view with no range picker, so the
/// stub is what makes the picker's presence a real assertion. Every other route
/// 404s, which leaves the session alone and leaves the other sections in their
/// empty or retry states: the test only asserts that they are on the page.
///
/// Only one stub can hold the port, so these tests run serially.
final class TodayUITests: XCTestCase {
    private static let userID = "today-ui-test"
    private var stubAPI: StubAPIServer?

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    override func tearDownWithError() throws {
        stubAPI?.stop()
        stubAPI = nil
    }

    // MARK: - Stub data

    private static let portfolio = Data(
        """
        {"items":[{"id":"today-ui-portfolio","owner_user_id":"\(userID)","name":"Today Test Portfolio",\
        "purpose":"personal","ownership":"individual","mode":"actual","base_currency":"EUR","is_default":true,\
        "current_user_role":"owner","capabilities":{"can_view":true,"can_edit":true,"can_manage_members":false,\
        "can_manage_connections":false,"can_archive":false,"can_delete":false},"created_at":"2026-01-01T00:00:00Z"}],\
        "next_cursor":null}
        """.utf8
    )

    /// "yyyy-MM-dd" in UTC, `offset` days from now: the hero judges freshness in UTC.
    private static func utcDay(_ offset: Int) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        let date = calendar.date(byAdding: .day, value: offset, to: Date()) ?? Date()
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// Three points ending today, so the hero is fresh and draws a line with a
    /// change. Fixed dates would turn stale (no line, no change) four days later.
    private static var performance: Data {
        Data(
            """
            {"baseCurrency":"EUR","range":"1M","points":[\
            {"date":"\(utcDay(-30))","value":10000,"costBasis":9000,"source":"live"},\
            {"date":"\(utcDay(-15))","value":10400,"costBasis":9000,"source":"live"},\
            {"date":"\(utcDay(0))","value":10900,"costBasis":9000,"source":"live"}]}
            """.utf8
        )
    }

    /// The start of the chart's VoiceOver summary for the stub's series
    /// (10,000 to 10,900) over `basis`; the amounts after it follow the locale.
    private static func changeSummary(over basis: String) -> String {
        "Portfolio up 9.0 percent over \(basis), from"
    }

    /// Onboarding finished, with the goal step the only one left open.
    private static let onboardingGoalOpen = Data(
        """
        {"funnelStep":"done","funnelCompletedAt":"2026-01-01T00:00:00Z","addHoldingCompleted":true,\
        "firstHoldingAt":"2026-01-02T00:00:00Z","setBudgetCompleted":true,"firstBudgetAt":"2026-01-03T00:00:00Z",\
        "setGoalCompleted":false,"firstGoalAt":null,"guidedStartDismissedAt":null}
        """.utf8
    )

    @MainActor
    private func startStub(_ extra: [String: Data] = [:]) throws {
        var routes = [
            "/v1/portfolios": Self.portfolio,
            "/v1/portfolio/performance": Self.performance
        ]
        routes.merge(extra) { _, new in new }
        let stub = try StubAPIServer(routes: routes)
        stubAPI = stub
        try stub.start()
    }

    @MainActor
    private func launch(appearance: String? = nil) -> XCUIApplication {
        let app = XCUIApplication()
        if let appearance {
            app.launchArguments += ["-ui_test_app_appearance", appearance]
        }
        app.launchAuthenticatedWithExpenses(userID: Self.userID, billingTier: "pro")
        return app
    }

    private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any)[id].firstMatch
    }

    private func waitForLabel(_ element: XCUIElement, containing text: String, timeout: TimeInterval = 10) -> Bool {
        let predicate = NSPredicate(format: "label CONTAINS %@", text)
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: element)
        return XCTWaiter.wait(for: [expectation], timeout: timeout) == .completed
    }

    /// The page is a lazy list: a section below the fold does not exist until scrolled to.
    @MainActor
    private func scrollTo(_ id: String, in app: XCUIApplication) -> Bool {
        let target = element(app, id)
        var swipes = 0
        while !target.waitForExistence(timeout: 2), swipes < 8 {
            app.swipeUp()
            swipes += 1
        }
        return target.exists
    }

    // MARK: - Sections

    @MainActor
    func testTodaySectionsInBothAppearances() throws {
        try startStub()

        for appearance in ["light", "dark"] {
            let app = launch(appearance: appearance)
            app.dismissNotificationsPromptIfPresent(timeout: 25)

            let hero = element(app, "today.hero")
            XCTAssertTrue(hero.waitForExistence(timeout: 25), "No hero (\(appearance))")
            let range = element(app, "today.hero.range")
            XCTAssertTrue(range.waitForExistence(timeout: 15), "No range picker (\(appearance))")
            let buttons = range.buttons
            for title in ["1W", "1M", "3M", "1Y", "ALL"] {
                XCTAssertTrue(buttons[title].exists, "No \(title) button (\(appearance))")
            }
            XCTAssertEqual(buttons.count, 5, "Range picker should have 5 buttons (\(appearance))")

            // The chart and its change are drawn: the summary only exists for a fresh line.
            XCTAssertTrue(element(app, "today.hero.figure").waitForExistence(timeout: 5), "No hero figure (\(appearance))")
            let chart = element(app, "today.hero.chart")
            XCTAssertTrue(chart.waitForExistence(timeout: 5), "No chart (\(appearance))")
            XCTAssertTrue(
                waitForLabel(chart, containing: Self.changeSummary(over: "1 month")),
                "No 1-month change summary (\(appearance)): \(chart.label)")

            buttons["3M"].tap()
            XCTAssertTrue(hero.waitForExistence(timeout: 5), "Hero gone after 3M (\(appearance))")
            XCTAssertFalse(app.alerts.firstMatch.waitForExistence(timeout: 2), "An alert appeared after 3M (\(appearance))")
            XCTAssertTrue(
                waitForLabel(chart, containing: Self.changeSummary(over: "3 months")),
                "The change did not follow 3M (\(appearance)): \(chart.label)")

            XCTAssertTrue(scrollTo("today.thisMonth", in: app), "No This month section (\(appearance))")
            XCTAssertTrue(scrollTo("today.activity", in: app), "No Activity section (\(appearance))")

            // "See all" pushes the full feed; back returns to Today.
            let seeAll = element(app, "today.activity.seeAll")
            XCTAssertTrue(seeAll.waitForExistence(timeout: 5), "No See all (\(appearance))")
            seeAll.tap()
            XCTAssertTrue(element(app, "today.activity.all").waitForExistence(timeout: 5), "See all did not open (\(appearance))")
            app.navigationBars.buttons.element(boundBy: 0).tap()
            XCTAssertTrue(seeAll.waitForExistence(timeout: 5), "Back did not return to Today (\(appearance))")

            // Scroll back: the search field is the list's first row.
            let search = app.searchFields.firstMatch
            var swipes = 0
            while !search.isHittable, swipes < 10 {
                app.swipeDown()
                swipes += 1
            }
            XCTAssertTrue(search.waitForExistence(timeout: 5), "No search field (\(appearance))")
            search.tap()
            search.typeText("AAPL")
            XCTAssertTrue(hero.waitForNonExistence(timeout: 5), "Hero stayed during a search (\(appearance))")

            let clear = search.buttons["Clear text"]
            if clear.waitForExistence(timeout: 2) {
                clear.tap()
            } else {
                search.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 4))
            }
            XCTAssertTrue(hero.waitForExistence(timeout: 5), "Hero did not come back after clearing (\(appearance))")

            app.terminate()
        }
    }

    // MARK: - The chart

    /// Today with its chart and the section below both on the page.
    @MainActor
    private func launchToChart() throws -> (chart: XCUIElement, below: XCUIElement) {
        try startStub()
        let app = launch()
        app.dismissNotificationsPromptIfPresent(timeout: 25)
        let chart = element(app, "today.hero.chart")
        XCTAssertTrue(chart.waitForExistence(timeout: 25), "No chart")
        let below = element(app, "today.focusWeek")
        XCTAssertTrue(below.waitForExistence(timeout: 10), "No section below the chart")
        return (chart, below)
    }

    @MainActor
    private func dragUp(from chart: XCUIElement, after press: TimeInterval) {
        let start = chart.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: press, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -250)))
    }

    /// The chart takes a sideways drag to pick a day, so a swipe up that starts
    /// on it must still scroll the page.
    @MainActor
    func testSwipeStartingOnTheChartScrollsThePage() throws {
        let (chart, below) = try launchToChart()
        let before = below.frame.minY

        dragUp(from: chart, after: 0.05)

        XCTAssertTrue(below.exists, "The section below is gone")
        XCTAssertLessThan(below.frame.minY, before - 40, "A swipe that started on the chart did not scroll the page")
    }

    /// A finger that rests on the chart is picking a day: moving it afterwards
    /// must not take the page with it.
    @MainActor
    func testHoldingTheChartKeepsThePageStill() throws {
        let (chart, below) = try launchToChart()
        let before = below.frame.minY

        dragUp(from: chart, after: 0.8)

        XCTAssertTrue(below.exists, "The section below is gone")
        XCTAssertEqual(below.frame.minY, before, accuracy: 2, "The page scrolled under a held finger")
    }

    // MARK: - Search

    /// A vertical scroll view is as wide as its content, and so is the page's
    /// background: a card that shrinks to its text leaves a strip on black.
    @MainActor
    func testSearchFillsTheWidthWithoutResults() throws {
        try startStub(["/v1/assets/search": Data("[]".utf8)])
        let app = launch()
        app.dismissNotificationsPromptIfPresent(timeout: 25)

        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 25), "No search field")
        search.tap()
        search.typeText("Caden")
        XCTAssertTrue(
            app.staticTexts["No assets found for this query."].waitForExistence(timeout: 10),
            "The search did not come back empty")

        let card = element(app, "today.search")
        XCTAssertTrue(card.exists, "No search card")
        // 16 pt of page margin on each side.
        XCTAssertEqual(
            card.frame.width, app.windows.firstMatch.frame.width - 32, accuracy: 2,
            "The search card does not fill the page: \(card.frame)")
    }

    // MARK: - Focus this week

    private static func goal(_ status: String) -> String {
        """
        {"id":"focus-1","title":"Review the NVDA position","status":"\(status)","createdAt":"2026-01-02T09:00:00Z"}
        """
    }

    /// The user's own list, under "Your focus today": it loads, and a tap ticks a point off.
    @MainActor
    func testFocusThisWeekTicksAPoint() throws {
        try startStub([
            "/v1/goals": Data("[\(Self.goal("pending"))]".utf8),
            "/v1/goals/focus-1/status": Data(Self.goal("completed").replacingOccurrences(
                of: "}", with: ",\"completedAt\":\"\(Self.utcDay(0))T00:00:00Z\"}").utf8)
        ])
        let app = launch()
        app.dismissNotificationsPromptIfPresent(timeout: 25)

        XCTAssertTrue(scrollTo("today.focusWeek", in: app), "No Focus this week section")
        let point = app.buttons["Review the NVDA position"].firstMatch
        XCTAssertTrue(point.waitForExistence(timeout: 10), "The point did not load")
        var swipes = 0
        while !point.isHittable, swipes < 3 {
            app.swipeUp()
            swipes += 1
        }
        XCTAssertFalse(point.isSelected, "The point should start open")
        point.tap()
        let ticked = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isSelected == true"), object: point)
        XCTAssertEqual(XCTWaiter.wait(for: [ticked], timeout: 10), .completed, "The point was not ticked off")
    }

    // MARK: - Guided goal step

    /// The only end-to-end check of the goal step's hand-off: the hub row is
    /// framed first, then, once Goals is pushed, the toolbar button. The stub
    /// serves the onboarding state with the goal step open and answers a PATCH
    /// with the same body, so the card stays up; a poll never sees the step done.
    @MainActor
    func testGoalStepSpotlightsPlan() throws {
        try startStub(["/v1/onboarding": Self.onboardingGoalOpen])
        let app = launch()
        app.dismissNotificationsPromptIfPresent(timeout: 25)

        let step = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Set a goal'")).firstMatch
        XCTAssertTrue(step.waitForExistence(timeout: 25), "No goal step on the guided card")
        step.tap()

        XCTAssertTrue(app.tabButton(.plan).waitForExistence(timeout: 5))
        let selected = NSPredicate(format: "isSelected == true")
        XCTAssertEqual(
            XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: selected, object: app.tabButton(.plan))], timeout: 10),
            .completed, "Plan tab not selected")
        XCTAssertTrue(
            element(app, "guided.spotlight.goal-card").waitForExistence(timeout: 10),
            "The spotlight is not on the Goals row")
        XCTAssertTrue(app.staticTexts["Pick one thing you're saving for."].exists, "No spotlight bubble text")

        let goalsRow = app.buttons["hub.row.goals"]
        XCTAssertTrue(goalsRow.waitForExistence(timeout: 5), "No Goals row on Plan")
        goalsRow.tap()

        // The hub's own "New goal" button (plan.newGoal) is gone once Goals is on top.
        XCTAssertTrue(element(app, "plan.newGoal").waitForNonExistence(timeout: 10), "Goals did not open")
        XCTAssertTrue(
            element(app, "guided.spotlight.goal-create").waitForExistence(timeout: 10),
            "The spotlight did not move to Goals' New goal button")
        XCTAssertFalse(element(app, "guided.spotlight.goal-card").exists, "The spotlight stayed on the hidden row")
    }
}
