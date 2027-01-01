import XCTest

/// The five-tab shell and its hubs, in the real app with a fake session.
///
/// It runs against the `local` environment, localhost:8080, where a refused
/// connection or a 404 leaves the session alone. The hub rows these tests tap
/// are fixed, so no server is needed.
final class NavigationUITests: XCTestCase {
  override func setUpWithError() throws {
    continueAfterFailure = false
  }

  @MainActor
  private func launch(billingTier: String) -> XCUIApplication {
    let app = XCUIApplication()
    app.launchAuthenticatedWithExpenses(userID: "nav-ui-test", billingTier: billingTier)
    return app
  }

  /// A Pro row tapped by a free user presents the paywall over More. Nothing
  /// is pushed and the tab does not change, before or after the paywall closes.
  @MainActor
  func testFreeUserInsightsRowOpensPaywallWithoutLeavingMore() {
    let app = launch(billingTier: "free")
    app.openMoreRow("insights")

    let paywall = app.descendants(matching: .any)["PaywallView"].firstMatch
    XCTAssertTrue(paywall.waitForExistence(timeout: 5), "Paywall did not open")
    let insights = app.descendants(matching: .any)["insights.screen"].firstMatch
    XCTAssertFalse(insights.exists, "Insights opened under the paywall")
    XCTAssertTrue(app.tabButton(.more).isSelected, "Left More for the paywall")

    app.buttons["Close"].firstMatch.tap()
    XCTAssertTrue(paywall.waitForNonExistence(timeout: 5), "Paywall did not close")
    XCTAssertTrue(app.buttons["hub.row.insights"].waitForExistence(timeout: 5), "Not back on More's list")
    XCTAssertFalse(insights.exists, "Insights opened after the paywall closed")
    XCTAssertTrue(app.tabButton(.more).isSelected, "More is no longer the selected tab")
  }

  /// Markets is a segment of Wealth. Its two rows open and come back to it.
  @MainActor
  func testMarketsRowsOpenAndReturnToTheSegment() {
    let app = launch(billingTier: "free")
    app.openWealthSegment("Markets")
    for id in ["markets.retailSentimentLink", "markets.compareCompaniesLink"] {
      let row = app.buttons[id].firstMatch
      XCTAssertTrue(row.waitForExistence(timeout: 10), "No \(id)")
      row.tap()
      XCTAssertTrue(app.wealthSegment("Markets").waitForNonExistence(timeout: 5), "\(id) opened nothing")
      app.navigationBars.buttons.element(boundBy: 0).tap()
      XCTAssertTrue(app.wealthSegment("Markets").waitForExistence(timeout: 5), "Did not return from \(id)")
      XCTAssertTrue(app.wealthSegment("Markets").isSelected, "Left the Markets segment")
    }
  }

  /// Portfolio's + stays in the bar, not in iOS's own overflow menu.
  @MainActor
  func testPortfolioKeepsItsAddButton() {
    let app = launch(billingTier: "free")
    app.openWealthSegment("Portfolio")
    XCTAssertTrue(app.buttons["portfolio.actionsMenu"].waitForExistence(timeout: 10), "No + on Portfolio")
    XCTAssertTrue(app.buttons["wealth.moreMenu"].exists, "No menu on Portfolio")
    XCTAssertFalse(app.buttons["OverflowBarButtonItem"].exists, "The bar overflows")
  }

  /// The portfolio's tools are rows under the holdings, there without any
  /// holding too. A pushed one comes back to the segment.
  @MainActor
  func testPortfolioRowsOpenAndReturnToTheSegment() {
    let app = launch(billingTier: "pro")
    app.openWealthSegment("Portfolio")
    for id in ["rebalancingRules", "terminalSizing", "crypto"] {
      openRow(id, in: app)
      // Crypto has a Portfolio segment of its own, so Wealth's menu tells them apart.
      XCTAssertTrue(app.buttons["wealth.moreMenu"].waitForNonExistence(timeout: 5), "\(id) opened nothing")
      app.navigationBars.buttons.element(boundBy: 0).tap()
      XCTAssertTrue(app.buttons["wealth.moreMenu"].waitForExistence(timeout: 5), "Did not return from \(id)")
      XCTAssertTrue(app.wealthSegment("Portfolio").isSelected, "Left the Portfolio segment")
    }
  }

  /// The three rows that open a sheet, and the ⋯ menu's screens.
  @MainActor
  func testPortfolioSheetsAndMenuOpen() {
    let app = launch(billingTier: "pro")
    app.openWealthSegment("Portfolio")
    for id in ["earnings", "thesisWatch", "sectorGains"] {
      openRow(id, in: app)
      // Two of the three sheets have no button to close them, only the swipe.
      let covered = XCTNSPredicateExpectation(
        predicate: NSPredicate(format: "isHittable == false"), object: app.buttons["wealth.moreMenu"])
      XCTAssertEqual(XCTWaiter().wait(for: [covered], timeout: 5), .completed, "\(id) opened no sheet")
      // A page that replaces its loading view cancels a drag that has begun on it.
      sleep(2)
      let picture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
      picture.name = "sheet-\(id)"
      picture.lifetime = .keepAlways
      add(picture)
      let top = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1))
      top.press(forDuration: 0.1, thenDragTo: top.withOffset(CGVector(dx: 0, dy: 700)))
      let back = XCTNSPredicateExpectation(
        predicate: NSPredicate(format: "isHittable == true"), object: app.buttons["wealth.moreMenu"])
      XCTAssertEqual(XCTWaiter().wait(for: [back], timeout: 5), .completed, "\(id) did not close")
    }
    for name in ["One-page view", "Manage portfolios", "Smart screens"] {
      // Coming back reloads a portfolio that has not loaded. The bar is redrawn
      // when that ends, and an open menu loses the tap it is getting just then.
      XCTAssertTrue(app.buttons["hub.row.crypto"].waitForExistence(timeout: 15), "Portfolio is still loading")
      app.buttons["wealth.moreMenu"].tap()
      app.buttons[name].firstMatch.tap()
      XCTAssertTrue(app.wealthSegment("Portfolio").waitForNonExistence(timeout: 5), "\(name) opened nothing")
      // No server answers here, and this page says so in an alert, which would
      // take the tap meant for the back button.
      if name == "Manage portfolios" {
        let alert = app.alerts.firstMatch
        if alert.waitForExistence(timeout: 10) { alert.buttons.firstMatch.tap() }
        XCTAssertTrue(alert.waitForNonExistence(timeout: 5), "The alert stayed")
      }
      app.navigationBars.buttons.element(boundBy: 0).tap()
      XCTAssertTrue(app.wealthSegment("Portfolio").waitForExistence(timeout: 5), "Did not return from \(name)")
    }
  }

  /// The Pro rows keep their gate: a free user gets the paywall in place.
  @MainActor
  func testFreeUserRebalancingRowOpensThePaywall() {
    let app = launch(billingTier: "free")
    app.openWealthSegment("Portfolio")
    openRow("rebalancingRules", in: app)
    XCTAssertTrue(
      app.descendants(matching: .any)["PaywallView"].firstMatch.waitForExistence(timeout: 5), "Paywall did not open")
  }

  /// Economy opens from Today and comes back to it.
  @MainActor
  func testEconomyOpensFromToday() {
    let app = launch(billingTier: "free")
    app.tapTab(.today)
    openRow("economy", in: app)
    XCTAssertTrue(app.buttons["hub.row.economy"].waitForNonExistence(timeout: 5), "Economy did not open")
    app.navigationBars.buttons.element(boundBy: 0).tap()
    XCTAssertTrue(app.buttons["hub.row.economy"].waitForExistence(timeout: 5), "Did not return to Today")
    XCTAssertTrue(app.tabButton(.today).isSelected, "Left Today")
  }

  @MainActor
  private func openRow(_ id: String, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
    let row = app.buttons["hub.row.\(id)"]
    var swipes = 0
    while !(row.waitForExistence(timeout: 3) && row.isHittable), swipes < 6 {
      app.swipeUp()
      swipes += 1
    }
    XCTAssertTrue(row.isHittable, "No \(id) row", file: file, line: line)
    row.tap()
  }

  /// The old mood link still works: it lands on Wealth's Markets segment and
  /// closes what was open above it.
  @MainActor
  func testTheMoodLinkLandsOnWealthsMarkets() throws {
    let app = launch(billingTier: "free")
    app.openWealthSegment("Markets")
    app.buttons["markets.compareCompaniesLink"].firstMatch.tap()
    XCTAssertTrue(app.wealthSegment("Markets").waitForNonExistence(timeout: 5), "Compare did not open")
    app.tapTab(.plan)

    app.open(try XCTUnwrap(URL(string: "financeplan://market/mood")))

    XCTAssertTrue(app.buttons["markets.compareCompaniesLink"].waitForExistence(timeout: 15), "Markets did not open")
    XCTAssertTrue(app.tabButton(.wealth).isSelected, "Not on Wealth")
    XCTAssertTrue(app.wealthSegment("Markets").isSelected, "Not on Markets")
  }

  // MARK: - Number pad

  @MainActor
  func testGrowHasOneButtonThatHidesTheNumberPad() {
    let app = launch(billingTier: "pro")
    app.tapTab(.plan)
    let row = app.buttons["hub.row.grow"]
    var swipes = 0
    while !(row.waitForExistence(timeout: 2) && row.isHittable), swipes < 4 {
      app.swipeUp()
      swipes += 1
    }
    XCTAssertTrue(row.isHittable, "No Grow row in Plan")
    row.tap()

    let field = app.textFields["Monthly contribution"]
    XCTAssertTrue(field.waitForExistence(timeout: 10), "Grow did not open")
    // Three times: a keyboard toolbar kept clear of the field twice on iOS 27,
    // and covered it from the third time on.
    for _ in 1...3 {
      // Low on the page, so that the keyboard comes up over it and the page has
      // to move it: that is where the button could cover the number.
      app.swipeDown()
      app.scrollToJustAboveTheBars(field)
      let bottomBeforeTyping = field.frame.maxY
      field.tap()
      let keyboard = app.keyboards.firstMatch
      XCTAssertTrue(keyboard.waitForExistence(timeout: 5), "No software keyboard")
      app.assertHideKeyboardButtonIsClear(of: field)
      XCTAssertGreaterThan(bottomBeforeTyping, keyboard.frame.minY, "The field was too high for this test")
      XCTAssertEqual(app.buttons.matching(identifier: "form.hideKeyboardButton").count, 1)
      app.dismissKeyboardIfPresent()
    }

    // The Ask Q card lies over Grow. Its keyboard is not the page's.
    app.buttons["q.entry"].press(forDuration: 1)
    let question = app.descendants(matching: .any)["quickAssistant.composer"].firstMatch
    XCTAssertTrue(question.waitForExistence(timeout: 5), "Ask Q did not open")
    question.tap()
    XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "No keyboard in Ask Q")
    XCTAssertFalse(
      app.buttons["form.hideKeyboardButton"].waitForExistence(timeout: 2), "Grow shows its button behind Ask Q")
  }
}
