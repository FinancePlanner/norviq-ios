import XCTest

/// Cadence end to end against the test's own stub (`StubAPIServer`) on the
/// `local` environment. With the status route stubbed, Tools lists Cadence and
/// the list opens a stock's tab; without it the server 404s and Cadence stays
/// hidden. Only one stub can hold the port, so these tests run serially.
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
  private func openTools(_ app: XCUIApplication) {
    let tools = element(app, "hub.row.tools")
    // A tab tap while the first screen is still loading can be lost: tap Plan
    // again if its Tools row never shows up.
    for _ in 0..<2 where !tools.exists {
      app.tapTab(.plan)
      var swipes = 0
      while !tools.waitForExistence(timeout: 2), swipes < 6 {
        app.swipeUp()
        swipes += 1
      }
    }
    XCTAssertTrue(tools.exists, "No Tools row in Plan")
    // A tap while the list is still settling from the swipe can be lost:
    // wait until the row is hittable, and tap once more if Tools didn't open.
    let opened = element(app, "tools.row.grow")
    for _ in 0..<2 where !opened.exists {
      _ = tools.waitForHittable(timeout: 5)
      tools.tap()
      _ = opened.waitForExistence(timeout: 8)
    }
    XCTAssertTrue(opened.exists, "Tools did not open")
  }

  // MARK: - Tests

  @MainActor
  func testCadenceListOpensStockTab() throws {
    let app = try launch(cadence: true)
    openTools(app)

    let cadence = element(app, "tools.row.cadence")
    XCTAssertTrue(cadence.waitForExistence(timeout: 10), "Tools does not list Cadence")
    cadence.tap()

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
    openTools(app)
    let cadence = element(app, "tools.row.cadence")
    XCTAssertTrue(cadence.waitForExistence(timeout: 10), "Tools does not list Cadence")
    cadence.tap()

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

  /// Wealth's Planning menu lists Cadence while it is on, and opens the list.
  @MainActor
  func testPlanningMenuOpensCadence() throws {
    let app = try launch(cadence: true)
    app.tapTab(.wealth)
    let planning = app.buttons["Open planning"].firstMatch
    XCTAssertTrue(planning.waitForExistence(timeout: 15), "No Planning menu on Wealth")
    _ = planning.waitForHittable(timeout: 5)
    planning.tap()
    let cadence = app.buttons["Cadence"].firstMatch
    XCTAssertTrue(cadence.waitForExistence(timeout: 5), "Planning menu does not list Cadence")
    cadence.tap()
    XCTAssertTrue(element(app, "cadence.zonesScreen").waitForExistence(timeout: 10), "Cadence list did not open")
    XCTAssertTrue(element(app, "cadence.row.AMZN").waitForExistence(timeout: 10), "No AMZN row")
  }

  /// The server answers 404 on every Cadence route: the feature is off for
  /// this account, so Tools must not list it.
  @MainActor
  func testCadenceHiddenWhenTheServerSaysOff() throws {
    let app = try launch(cadence: false)
    openTools(app)
    XCTAssertFalse(element(app, "tools.row.cadence").waitForExistence(timeout: 3), "Cadence listed while off")
  }
}

private extension XCUIElement {
  /// Waits until the element can take a tap (on screen and not covered).
  func waitForHittable(timeout: TimeInterval) -> Bool {
    let hittable = NSPredicate(format: "isHittable == true")
    let expectation = XCTNSPredicateExpectation(predicate: hittable, object: self)
    return XCTWaiter().wait(for: [expectation], timeout: timeout) == .completed
  }
}
