import XCTest

/// Cadence end to end against the test's own stub (`StubAPIServer`) on the
/// `local` environment. With the status route stubbed, Wealth has a Cadence
/// segment and its list opens a stock's tab; without it the server 404s and
/// the segment stays hidden. Only one stub can hold the port, so these tests run serially.
final class CadenceUITests: XCTestCase {
  private static let userID = "cadence-ui-test"
  private var stubAPI: StubAPIServer?

  override func setUpWithError() throws {
    continueAfterFailure = false
  }

  override func tearDownWithError() throws {
    stubAPI?.stop()
    stubAPI = nil
  }

  // MARK: - Stub data (made up; no real holdings)

  private static func reading(_ zone: String, close: Double) -> String {
    """
    {"zone":"\(zone)","cappedZone":"\(zone)","multiplier":2,"guardReason":null,"guardChecked":true,\
    "periodEnd":"2026-12-31","asOf":"2026-12-18","close":\(close),"trend":null,"distance":null,\
    "percentile":0.18,"sampleCount":120,"touchZone":null,"ruleVersion":2,"basis":"valuation",\
    "trendZone":"steady","trendPercentile":0.55,"valuationZone":"\(zone)","valuationPercentile":0.18}
    """
  }

  private static let rules = """
    {"version":2,"x4":0.03,"x3":0.1,"x2":0.25,"extended":0.9,"veryExtended":0.97,"lens":"valuation"}
    """

  private static let zones = Data(
    """
    [{"symbol":"AMZN","status":"ready","confirmed":\(reading("x2", close: 182.4)),"forming":\(reading("x2", close: 182.4))},\
    {"symbol":"NVDA","status":"ready","confirmed":\(reading("x4", close: 96.5)),"forming":\(reading("x4", close: 96.5))}]
    """.utf8
  )

  private static let amznDetail = Data(
    """
    {"symbol":"AMZN","status":"ready","timeframes":{"M":{"locked":false,\
    "confirmed":\(reading("x2", close: 182.4)),"forming":\(reading("x2", close: 182.4)),\
    "history":[{"periodEnd":"2026-10-31","close":190,"trend":null,"zone":"steady","touchZone":null,"basis":"valuation"},\
    {"periodEnd":"2026-11-30","close":182.4,"trend":null,"zone":"x2","touchZone":null,"basis":"valuation"}],\
    "valuation":{"asOf":"2026-12-01","disagree":false,"multiples":[{"metric":"pe","status":"valid","value":31.2,\
    "median":58.4,"percentile":0.14,"quarterEnd":"2026-09-30"}],"priceLevels":{"x4":141.2,"x3":158.9,"x2":186.3,\
    "extended":251.7,"veryExtended":279.4}}},"W":{"locked":true},"Q":{"locked":true},"Y":{"locked":true}},\
    "rules":\(rules)}
    """.utf8
  )

  private static func post(_ symbol: String, zone: String) -> String {
    """
    {"symbol":"\(symbol)","name":null,"zone":"\(zone)","asOf":"2026-12-18","lines":[\
    {"kind":"title","text":"$\(symbol)","private":false},\
    {"kind":"amount","text":"Amount invested: $500.00","private":true},\
    {"kind":"footer","text":"Not financial advice. norviq.org","private":false}]}
    """
  }

  private static let shareSet = Data(
    #"{"items":[\#(post("NVDA", zone: "x4")),\#(post("AMZN", zone: "x2"))],"skipped":[]}"#.utf8
  )

  @MainActor
  private func launch(cadence: Bool) throws -> XCUIApplication {
    let routes: [String: Data] = cadence
      ? [
        "/v1/cadence/status": Data(#"{"enabled":true}"#.utf8),
        "/v1/cadence/zones": Self.zones,
        "/v1/cadence/zones/AMZN": Self.amznDetail,
        "/v1/cadence/share": Self.shareSet
      ]
      : [:]
    let stub = try StubAPIServer(routes: routes)
    stubAPI = stub
    try stub.start()
    let app = XCUIApplication()
    app.launchAuthenticatedWithExpenses(userID: Self.userID, billingTier: "free")
    app.dismissNotificationsPromptIfPresent(timeout: 25)
    return app
  }

  private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
    app.descendants(matching: .any)[id].firstMatch
  }

  @MainActor
  private func openCadence(_ app: XCUIApplication) {
    app.openWealthSegment("Cadence")
    XCTAssertTrue(element(app, "cadence.zonesScreen").waitForExistence(timeout: 10), "Cadence did not open")
  }

  /// Cadence's Holdings or Watchlist, a menu behind the list's heading.
  @MainActor
  private func pickScope(_ name: String, in app: XCUIApplication) {
    let menu = element(app, "cadence.scope")
    XCTAssertTrue(menu.waitForExistence(timeout: 5), "No Holdings or Watchlist menu")
    menu.tap()
    let option = app.buttons[name].firstMatch
    XCTAssertTrue(option.waitForExistence(timeout: 5), "No \(name) in the menu")
    option.tap()
  }

  @MainActor
  private func showsScope(_ name: String, in app: XCUIApplication) -> Bool {
    let shown = XCTNSPredicateExpectation(
      predicate: NSPredicate(format: "value == %@", name), object: element(app, "cadence.scope"))
    return XCTWaiter().wait(for: [shown], timeout: 5) == .completed
  }

  // MARK: - Tests

  /// Today names the deepest zone among the holdings and opens the list it
  /// comes from, on the holdings even when the list was left on Watchlist.
  @MainActor
  func testTodayCardOpensTheHoldingsList() throws {
    let app = try launch(cadence: true)
    openCadence(app)
    pickScope("Watchlist", in: app)
    XCTAssertTrue(showsScope("Watchlist", in: app), "Watchlist was not picked")

    app.tapTab(.today)
    let card = app.buttons["today.cadence"].firstMatch
    XCTAssertTrue(card.waitForExistence(timeout: 15), "No Cadence card on Today")
    XCTAssertTrue(card.label.contains("1 holding in the 4x zone: NVDA"), "Card says: \(card.label)")
    XCTAssertTrue(card.label.contains("Very low against its own past valuation"), "Card says: \(card.label)")
    XCTAssertTrue(card.label.contains("Also 1 in 2x"), "Card says: \(card.label)")
    var swipes = 0
    while !card.isHittable, swipes < 6 {
      app.swipeUp()
      swipes += 1
    }
    card.tap()

    XCTAssertTrue(element(app, "cadence.zonesScreen").waitForExistence(timeout: 10), "The card did not open Cadence")
    XCTAssertTrue(app.wealthSegment("Cadence").isSelected, "Not on the Cadence segment")
    XCTAssertTrue(showsScope("Holdings", in: app), "The list is not on Holdings")
    XCTAssertTrue(element(app, "cadence.row.NVDA").waitForExistence(timeout: 10), "NVDA is not on the list")

    app.tapTab(.today)
    XCTAssertTrue(card.waitForExistence(timeout: 5), "Today lost its card")
  }

  @MainActor
  func testCadenceListOpensStockTab() throws {
    let app = try launch(cadence: true)
    openCadence(app)

    // 4x first: the golden section sits above 2x.
    XCTAssertTrue(element(app, "cadence.section.x4").waitForExistence(timeout: 10), "No 4x section")
    XCTAssertTrue(element(app, "cadence.section.x2").exists, "No 2x section")
    XCTAssertLessThan(
      element(app, "cadence.section.x4").frame.minY, element(app, "cadence.section.x2").frame.minY,
      "4x should come before 2x"
    )

    let amzn = element(app, "cadence.row.AMZN")
    XCTAssertTrue(amzn.waitForExistence(timeout: 5), "No AMZN row")
    amzn.tap()

    let headline = element(app, "cadence.headline")
    XCTAssertTrue(headline.waitForExistence(timeout: 10), "AMZN's Cadence tab did not open")
    XCTAssertTrue(headline.label.contains("2x"), "Headline should say 2x: \(headline.label)")

    // VoiceOver: a locked timeframe says so, and the chart reads one summary.
    let week = element(app, "cadence.timeframe.W")
    XCTAssertEqual(week.value as? String, "Part of Pro", "Locked Week must be spoken as Pro")
    let chart = element(app, "cadence.chart")
    XCTAssertTrue(chart.label.hasPrefix("Price history since"), "Chart summary missing: \(chart.label)")
    XCTAssertTrue(
      headline.label.contains("Lower than 82% of the last 10 years on valuation"),
      "Headline comparison missing: \(headline.label)"
    )
    XCTAssertTrue(
      headline.label.contains("A little low against its own past valuation"),
      "Zone explanation missing: \(headline.label)"
    )

    // The share button is its own control beside the timeframes.
    let share = app.buttons["cadence.share"].firstMatch
    XCTAssertTrue(share.isHittable, "No share button on the Cadence tab")
    XCTAssertEqual(share.label, "Share Cadence card")
    share.tap()
    XCTAssertTrue(element(app, "cadence.shareScreen").waitForExistence(timeout: 10), "Share did not open its screen")
  }

  /// Picks two stocks, and gets a numbered text for each with the private
  /// figure only once it is switched on. The stub has no images, so each one
  /// says so and offers another try.
  @MainActor
  func testSharesSeveralStocks() throws {
    let app = try launch(cadence: true)
    openCadence(app)

    let start = element(app, "cadence.pick.start")
    XCTAssertTrue(start.waitForExistence(timeout: 10), "No way to share several stocks")
    start.tap()
    let next = element(app, "cadence.pick.next")
    XCTAssertTrue(next.waitForExistence(timeout: 5), "Picking did not start")
    XCTAssertFalse(next.isEnabled, "Next without a stock")
    element(app, "cadence.pick.NVDA").tap()
    element(app, "cadence.pick.AMZN").tap()
    XCTAssertTrue(element(app, "cadence.pick.NVDA").isSelected, "A picked stock must be spoken as selected")
    XCTAssertEqual(element(app, "cadence.pick.count").label, "2 of 10 picked")
    next.tap()

    let amount = app.switches["cadence.share.amount"].firstMatch
    XCTAssertTrue(amount.waitForExistence(timeout: 10), "The share screen did not open")
    let text = element(app, "cadence.share.text.NVDA")
    for _ in 0..<6 where !text.isHittable { app.swipeUp() }
    XCTAssertTrue((text.value as? String)?.hasPrefix("1. $NVDA") ?? false, "Text: \(text.value ?? "none")")
    XCTAssertFalse((text.value as? String)?.contains("invested") ?? true, "A private figure without asking")
    XCTAssertFalse(element(app, "cadence.share.image.NVDA").isEnabled, "Share without an image")

    element(app, "cadence.share.done").tap()
    XCTAssertTrue(element(app, "cadence.pick.count").waitForExistence(timeout: 5), "The picks were lost")
  }

  /// Back from a stock returns to the Cadence segment, and the segment
  /// changes both ways.
  @MainActor
  func testBackFromAStockReturnsToTheCadenceSegment() throws {
    let app = try launch(cadence: true)
    openCadence(app)
    let amzn = element(app, "cadence.row.AMZN")
    XCTAssertTrue(amzn.waitForExistence(timeout: 10), "No AMZN row")
    amzn.tap()
    XCTAssertTrue(element(app, "cadence.headline").waitForExistence(timeout: 10), "AMZN did not open")

    app.navigationBars.buttons.element(boundBy: 0).tap()
    XCTAssertTrue(amzn.waitForExistence(timeout: 5), "Back did not return to Cadence")
    XCTAssertTrue(app.wealthSegment("Cadence").isSelected, "Another segment is selected")

    app.wealthSegment("Portfolio").tap()
    XCTAssertTrue(app.buttons["portfolio.actionsMenu"].waitForExistence(timeout: 10), "Portfolio did not open")
    XCTAssertFalse(element(app, "cadence.zonesScreen").exists, "Cadence is still on screen")
  }

  /// The server answers 404 on every Cadence route: the feature is off for
  /// this account, so Wealth has two segments.
  @MainActor
  func testCadenceHiddenWhenTheServerSaysOff() throws {
    let app = try launch(cadence: false)
    app.openWealthSegment("Markets")
    XCTAssertTrue(app.wealthSegment("Portfolio").exists)
    XCTAssertTrue(app.wealthSegment("Cadence").waitForNonExistence(timeout: 5), "Cadence shown while off")
    app.tapTab(.today)
    XCTAssertTrue(element(app, "today.focusWeek").waitForExistence(timeout: 10), "Today did not load")
    XCTAssertFalse(app.buttons["today.cadence"].exists, "A Cadence card while Cadence is off")
  }
}
