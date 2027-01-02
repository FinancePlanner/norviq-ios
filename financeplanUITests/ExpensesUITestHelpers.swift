import XCTest

/// The five tabs, by the labels the app shows in English and pt-PT.
enum UITestTab {
  case today
  case money
  case wealth
  case plan
  case more

  var labels: [String] {
    switch self {
    case .today: ["Today", "Hoje"]
    case .money: ["Money", "Dinheiro"]
    case .wealth: ["Wealth", "Património"]
    case .plan: ["Plan", "Plano"]
    case .more: ["More", "Mais"]
    }
  }
}

extension XCUIApplication {
  /// Names the server instead of leaving it to the app, which picks the same one
  /// for any launch with a `-ui_test_*` argument. Production answers the fake token
  /// with a 401 that signs the app out. The `local` environment, localhost:8080,
  /// refuses or 404s instead and the session stays.
  func useLocalAPI() {
    launchEnvironment["NORVIQ_ENVIRONMENT"] = "local"
  }

  func launchAuthenticatedWithExpenses(userID: String, resetSession: Bool = true, billingTier: String? = nil) {
    useLocalAPI()
    var args = [
      "-ui_test_skip_splash",
      // A simulator says it has a passcode, so a restored session starts locked.
      "-useFaceID", "NO",
      "-ui_test_auth_token", "ui-test-token",
      "-ui_test_user_id", userID,
      "-ui_test_imported_user_id", userID
    ]
    if resetSession {
      args.append("-ui_test_reset_session")
    }
    if let billingTier {
      args += ["-ui_test_billing_tier", billingTier]
    }
    launchArguments += args
    launch()
  }

  /// The tab's button, in either language. There is no fallback by index: a
  /// missing tab fails here rather than tapping its neighbour.
  func tabButton(_ tab: UITestTab) -> XCUIElement {
    tabBars.buttons.matching(NSPredicate(format: "label IN %@", tab.labels)).firstMatch
  }

  /// Taps the tab once the shell is up, after closing the notifications
  /// prompt a new user gets over it.
  func tapTab(_ tab: UITestTab, timeout: TimeInterval = 25, file: StaticString = #filePath, line: UInt = #line) {
    let button = tabButton(tab)
    XCTAssertTrue(
      button.waitForExistence(timeout: timeout), "No \(tab.labels.joined(separator: "/")) tab", file: file, line: line)
    dismissNotificationsPromptIfPresent()
    button.tap()
  }

  /// One of Wealth's segments, by the name it shows.
  func wealthSegment(_ name: String) -> XCUIElement {
    segmentedControls.buttons[name].firstMatch
  }

  func openWealthSegment(_ name: String, file: StaticString = #filePath, line: UInt = #line) {
    tapTab(.wealth, file: file, line: line)
    let segment = wealthSegment(name)
    XCTAssertTrue(segment.waitForExistence(timeout: 15), "No \(name) segment in Wealth", file: file, line: line)
    segment.tap()
  }

  /// Reports is a row in More's Intelligence section.
  func tapReportsTab() {
    openMoreRow("reports")
  }

  /// More › Settings. The Today avatar opens it too; this is the hub's way.
  func openSettings() {
    openMoreRow("settings")
  }

  /// Opens a More row by its id (`hub.row.<id>`), scrolling the hub to it.
  func openMoreRow(_ id: String, file: StaticString = #filePath, line: UInt = #line) {
    tapTab(.more, file: file, line: line)
    XCTAssertTrue(buttons["hub.account"].waitForExistence(timeout: 10), "More did not open", file: file, line: line)
    // The list is lazy: a row below the fold does not exist until scrolled to.
    let row = buttons["hub.row.\(id)"]
    var swipes = 0
    while !(row.waitForExistence(timeout: 2) && row.isHittable), swipes < 4 {
      swipeUp()
      swipes += 1
    }
    XCTAssertTrue(row.isHittable, "No \(id) row in More", file: file, line: line)
    row.tap()
  }

  /// A new user is asked about notifications over the dashboard. Both
  /// buttons close it; "Not now" leaves the system prompt alone.
  func dismissNotificationsPromptIfPresent(timeout: TimeInterval = 5) {
    let notNow = buttons["Not now"]
    guard notNow.waitForExistence(timeout: timeout) else { return }
    notNow.tap()
    _ = notNow.waitForNonExistence(timeout: 3)
  }

  /// Scrolls until the element stands just above Ask Q and the tab bar. Behind
  /// them it counts as hittable, and the tap goes to a tab.
  func scrollToJustAboveTheBars(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
    let bars = buttons["q.entry"]
    XCTAssertTrue(bars.waitForExistence(timeout: 5), "No Ask Q above the tab bar", file: file, line: line)
    var drags = 0
    while element.frame.maxY > bars.frame.minY, drags < 8 {
      // No flick at the end, so the page stops where the finger does.
      let distance = min(max(element.frame.maxY - bars.frame.minY + 20, 40), 300)
      let start = coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.7))
      start.press(
        forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -distance)),
        withVelocity: .slow, thenHoldForDuration: 0.3)
      drags += 1
    }
    XCTAssertLessThanOrEqual(element.frame.maxY, bars.frame.minY, "Still behind the bars", file: file, line: line)
  }

  /// The button sits just above the keys, where it could cover the number being
  /// typed.
  func assertHideKeyboardButtonIsClear(of field: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
    let button = buttons["form.hideKeyboardButton"].firstMatch
    XCTAssertTrue(button.waitForExistence(timeout: 5), "No button to hide the keyboard", file: file, line: line)
    let isClear = XCTNSPredicateExpectation(
      predicate: NSPredicate { _, _ in field.frame.maxY <= button.frame.minY }, object: nil)
    XCTAssertEqual(
      XCTWaiter.wait(for: [isClear], timeout: 5), .completed,
      "The button, from \(button.frame.minY), covers the field, down to \(field.frame.maxY)", file: file, line: line)
  }

  /// Hides the keyboard with the button in the form's action bar.
  func dismissKeyboardIfPresent(file: StaticString = #filePath, line: UInt = #line) {
    let keyboard = keyboards.firstMatch
    guard keyboard.exists else { return }
    let hideButton = buttons["form.hideKeyboardButton"]
    XCTAssertTrue(hideButton.waitForExistence(timeout: 5), "No button to hide the keyboard", file: file, line: line)
    hideButton.tap()
    XCTAssertTrue(keyboard.waitForNonExistence(timeout: 5), "The keyboard stayed", file: file, line: line)
  }
}
