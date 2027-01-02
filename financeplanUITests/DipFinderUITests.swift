import XCTest

/// The Dip Finder end to end against the test's own stub, on the `local`
/// environment. Only one stub can hold the port, so these tests run serially.
final class DipFinderUITests: XCTestCase {
  private var stubAPI: StubAPIServer?

  override func setUpWithError() throws {
    continueAfterFailure = false
  }

  override func tearDownWithError() throws {
    stubAPI?.stop()
    stubAPI = nil
  }

  // MARK: - Stub data (made up; no real holdings)

  private static func item(_ symbol: String, id: String, average: Double, high: Double) -> String {
    """
    {"symbol":"\(symbol)","stockId":"\(id)","name":"\(symbol) Inc","status":"ready","asOf":"2026-12-18",\
    "close":110,"currency":"USD","sessions":260,"trend":[120,118,121,110],"cadenceZone":"x2",\
    "distances":{"sma200":\(average),"sma100":\(average),"sma50":\(average),"sma10":\(average),\
    "high52w":\(high),"d1":0.01,"w1":0.01,"m1":0.01,"m3":0.01,"m6":0.01,"y1":0.01}}
    """
  }

  /// AMZN is the deepest below its average, NVDA the furthest below its high.
  private static let dips = Data(
    """
    {"asOf":"2026-12-18","items":[\(item("AMZN", id: "stock-amzn", average: -0.2, high: -0.21)),\
    \(item("NVDA", id: "stock-nvda", average: -0.05, high: -0.4))]}
    """.utf8
  )

  private static let amzn = Data(
    """
    {"id":"stock-amzn","symbol":"AMZN","shares":1,"buyPrice":100,"buyDate":"2026-01-02","notes":null,\
    "category":"stock","portfolioListId":null,"createdAt":"2026-01-02T00:00:00Z"}
    """.utf8
  )

  @MainActor
  private func launch(dips: Data?, cadence: Bool = true) throws -> XCUIApplication {
    var routes: [String: Data] = ["/v1/stocks/id/stock-amzn": Self.amzn]
    if let dips { routes["/v1/dips"] = dips }
    if cadence {
      routes["/v1/cadence/status"] = Data(#"{"enabled":true}"#.utf8)
      routes["/v1/cadence/zones"] = Data("[]".utf8)
    }
    let stub = try StubAPIServer(routes: routes)
    stubAPI = stub
    try stub.start()
    let app = XCUIApplication()
    app.launchAuthenticatedWithExpenses(userID: "dips-ui-test", billingTier: "free")
    app.dismissNotificationsPromptIfPresent(timeout: 25)
    return app
  }

  private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
    app.descendants(matching: .any)[id].firstMatch
  }

  @MainActor
  private func openFromCadence(_ app: XCUIApplication) {
    app.openWealthSegment("Cadence")
    let row = element(app, "cadence.dipFinder")
    XCTAssertTrue(row.waitForExistence(timeout: 10), "No Dip Finder row on Cadence")
    row.tap()
    XCTAssertTrue(element(app, "dips.screen").waitForExistence(timeout: 10), "The Dip Finder did not open")
  }

  // MARK: - Tests

  @MainActor
  func testAnotherComparisonSortsAgainAndARowOpensTheStock() throws {
    let app = try launch(dips: Self.dips)
    openFromCadence(app)

    let amzn = element(app, "dips.row.AMZN")
    let nvda = element(app, "dips.row.NVDA")
    XCTAssertTrue(amzn.waitForExistence(timeout: 10), "AMZN is not listed")
    XCTAssertTrue(amzn.label.contains("20.0% below"), "AMZN says: \(amzn.label)")
    XCTAssertLessThan(amzn.frame.minY, nvda.frame.minY, "The deepest fall is not first")

    element(app, "dips.reference").tap()
    let high = app.buttons["52-week high"].firstMatch
    XCTAssertTrue(high.waitForExistence(timeout: 5), "No 52-week high in the menu")
    XCTAssertTrue(app.staticTexts["Highest price"].exists, "The menu lost its groups")
    high.tap()
    let summary = element(app, "dips.summary")
    let changed = XCTNSPredicateExpectation(
      predicate: NSPredicate(format: "label == %@", "2 of 2 are below their 52-week high"), object: summary)
    XCTAssertEqual(XCTWaiter().wait(for: [changed], timeout: 5), .completed, "Summary says: \(summary.label)")
    XCTAssertLessThan(nvda.frame.minY, amzn.frame.minY, "The list was not sorted again")

    amzn.tap()
    XCTAssertTrue(element(app, "stockDetailsScreen").waitForExistence(timeout: 10), "The stock did not open")
  }

  @MainActor
  func testWithoutHoldingsItLeadsToThePortfolio() throws {
    let app = try launch(dips: Data(#"{"asOf":null,"items":[]}"#.utf8))
    openFromCadence(app)
    let link = element(app, "dips.openHoldings")
    XCTAssertTrue(link.waitForExistence(timeout: 10), "No link to the holdings")
    link.tap()
    XCTAssertTrue(app.wealthSegment("Portfolio").waitForExistence(timeout: 5))
    XCTAssertTrue(app.wealthSegment("Portfolio").isSelected, "Not on the Portfolio segment")
  }

  @MainActor
  func testWithCadenceOffThePortfolioMenuHasItAndAFailureOffersAnotherTry() throws {
    let app = try launch(dips: nil, cadence: false)
    app.tapTab(.wealth)
    // The bar is drawn again when the portfolio has loaded, and an open menu loses its tap.
    XCTAssertTrue(app.buttons["hub.row.crypto"].waitForExistence(timeout: 20), "The portfolio did not load")
    let menu = element(app, "wealth.moreMenu")
    XCTAssertTrue(menu.waitForExistence(timeout: 15), "No menu in Wealth")
    menu.tap()
    let entry = app.buttons["Dip Finder"].firstMatch
    XCTAssertTrue(entry.waitForExistence(timeout: 5), "No Dip Finder in the menu")
    entry.tap()
    XCTAssertTrue(element(app, "dips.retry").waitForExistence(timeout: 10), "No way to try again")
  }
}
