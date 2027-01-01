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
}
