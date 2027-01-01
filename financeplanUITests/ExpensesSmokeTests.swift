import XCTest

@MainActor
final class ExpensesSmokeTests: XCTestCase {
  private var stubAPI: StubAPIServer?

  override func setUpWithError() throws {
    continueAfterFailure = false
  }

  override func tearDownWithError() throws {
    stubAPI?.stop()
    stubAPI = nil
  }

  // MARK: - Helpers

  private func launchApp(userID: String) -> XCUIApplication {
    let app = XCUIApplication()
    app.launchAuthenticatedWithExpenses(userID: userID)
    return app
  }

  private func ensureMonthlyBudgetSet(in app: XCUIApplication) {
    app.tapTab(.money)

    let editButton = app.buttons["expenses.editSalaryButton"]
    guard editButton.waitForExistence(timeout: 10) else {
      XCTFail("Budget does not offer to set a budget")
      return
    }
    editButton.tap()

    let amountField = app.textFields["expenses.salaryAmountField"]
    XCTAssertTrue(amountField.waitForExistence(timeout: 10), "Salary editor did not appear")
    amountField.tap()
    amountField.typeText("5000")

    let saveButton = app.buttons["expenses.salarySaveButton"]
    XCTAssertTrue(saveButton.waitForExistence(timeout: 5))
    saveButton.tap()

    // The button is only there while the month has no budget.
    XCTAssertTrue(editButton.waitForNonExistence(timeout: 10), "The budget was not set")
  }

  private func addPlannedItem(in app: XCUIApplication, title: String, amount: String) {
    let addButton = app.buttons["expenses.addPlanItemButton"]
    XCTAssertTrue(addButton.waitForExistence(timeout: 5), "No add plan item button found")
    addButton.tap()

    let titleField = app.textFields["expenses.planItemTitleField"]
    XCTAssertTrue(titleField.waitForExistence(timeout: 10), "Plan item editor did not appear")
    titleField.tap()
    titleField.typeText(title)

    let amountField = app.textFields["expenses.planItemAmountField"]
    amountField.tap()
    amountField.typeText(amount)

    app.dismissKeyboardIfPresent()

    let saveButton = app.buttons["expenses.planItemSaveButton"]
    XCTAssertTrue(saveButton.waitForExistence(timeout: 5))
    saveButton.tap()

    // Verify item appears
    let itemLabel = app.staticTexts[title]
    XCTAssertTrue(itemLabel.waitForExistence(timeout: 10), "Added plan item should appear")
  }

  private func recordExpense(in app: XCUIApplication, title: String, amount: String) {
    let recordButton = app.buttons["expenses.recordSpendButton"]
    XCTAssertTrue(recordButton.waitForExistence(timeout: 10), "Record spend button missing")
    recordButton.tap()

    let titleField = app.textFields["expenses.expenseTitleField"]
    XCTAssertTrue(titleField.waitForExistence(timeout: 10), "Record expense sheet did not appear")
    titleField.tap()
    titleField.typeText(title)

    let amountField = app.textFields["expenses.expenseAmountField"]
    amountField.tap()
    amountField.typeText(amount)

    app.dismissKeyboardIfPresent()

    let saveButton = app.buttons["expenses.expenseSaveButton"]
    XCTAssertTrue(saveButton.waitForExistence(timeout: 5))
    saveButton.tap()

    // Wait for sheet dismissal by checking button no longer exists or record button reappears
    XCTAssertTrue(recordButton.waitForExistence(timeout: 10), "Should return to expenses screen")
  }

  // MARK: - Spending log

  /// What the planner needs to load, with two expenses in this month's budget.
  private static var plannerRoutes: [String: Data] { plannerRoutes(budget: 3000) }

  private static func plannerRoutes(budget: Int, items: String = "[]") -> [String: Data] {
    let day = Date.now.formatted(.iso8601.year().month().day())
    let month = day.prefix(7) + "-01"
    return [
      "/v1/budget/snapshots": """
      [{"id":"6CC8C5FE-39A5-4E53-94B4-4BE6A7A66A7D","month_start":"\(month)","net_salary":\(budget),\
      "target_shares":{"fundamentals":0.5,"futureYou":0.2,"fun":0.3},"currency_code":"EUR"}]
      """,
      "/v1/budget/items": items,
      "/v1/expenses": """
      [{"id":"0E0C6B1B-3C52-4E8C-A9A9-0B8F9C6F3D11","title":"Lunch","amount":12.5,"pillar":"fun",\
      "occurred_on":"\(day)","split_mode":"personal","user_share_percent":100,"notes":"With the team"},\
      {"id":"1F1D7C2C-4D63-4F9D-BABA-1C90AD704E22","title":"Train ticket","amount":24.9,"pillar":"fundamentals",\
      "occurred_on":"\(day)","split_mode":"personal","user_share_percent":100}]
      """,
      "/v1/expenses/categories": "[]",
      "/v1/reports/expenses": "[]"
    ].mapValues { Data($0.utf8) }
  }

  private func openSpendingLog(in app: XCUIApplication) {
    app.tapTab(.money)
    let link = app.buttons["expenses.spendingLogLink"]
    // A loaded Mac can drop the tap on the tab, so it gets a second one.
    if !link.waitForExistence(timeout: 15) { app.tapTab(.money) }
    XCTAssertTrue(link.waitForExistence(timeout: 15), "No spending log link in the planner")
    var swipes = 0
    while !link.isHittable, swipes < 6 {
      app.swipeUp()
      swipes += 1
    }
    link.tap()
  }

  /// The log's row for `title`; the whole row is one element.
  private func logRow(_ title: String, in app: XCUIApplication) -> XCUIElement {
    app.buttons.matching(identifier: "spendingLog.row")
      .matching(NSPredicate(format: "label CONTAINS %@", title)).firstMatch
  }

  private func notesField(in app: XCUIApplication) -> XCUIElement {
    app.descendants(matching: .any)["expenses.expenseNotesField"].firstMatch
  }

  /// Replaces the text of a field that shows `old`.
  private func replaceText(_ old: String, with new: String, in field: XCUIElement) {
    field.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
    field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: old.count) + new)
    // On a loaded Mac the last keys arrive after `typeText` returns, and Save
    // would take what is there. An empty field reports its placeholder.
    let isReplaced = NSPredicate(format: "value == %@ OR (%@ == '' AND value == placeholderValue)", new, new)
    let result = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: isReplaced, object: field)], timeout: 20)
    XCTAssertEqual(result, .completed, "The field shows \(field.value ?? "nothing") instead of \"\(new)\"")
  }

  /// Swipes the row and confirms.
  private func deleteFromLog(_ row: XCUIElement, in app: XCUIApplication) {
    row.swipeLeft()
    let delete = app.buttons["spendingLog.delete"]
    XCTAssertTrue(delete.waitForExistence(timeout: 5), "Swiping a row does not offer Delete")
    delete.tap()
    XCTAssertTrue(app.staticTexts["Delete expense?"].waitForExistence(timeout: 5), "Delete did not ask first")
    XCTAssertTrue(row.exists, "The row left before the confirmation")
    app.buttons.matching(NSPredicate(format: "label == 'Delete' AND identifier != 'spendingLog.delete'")).firstMatch.tap()
  }

  // MARK: - Tests

  @MainActor
  func testSpendingLogEditsAndDeletesAnExpense() throws {
    let stub = try StubAPIServer(routes: Self.plannerRoutes)
    stubAPI = stub
    try stub.start()
    let app = XCUIApplication()
    app.launchAuthenticatedWithExpenses(userID: "ui-test-spending-log", billingTier: "pro")
    openSpendingLog(in: app)

    let lunch = logRow("Lunch", in: app)
    XCTAssertTrue(lunch.waitForExistence(timeout: 10), "The log does not list the expense")
    lunch.tap()

    let titleField = app.textFields["expenses.expenseTitleField"]
    XCTAssertTrue(titleField.waitForExistence(timeout: 10), "Tapping a row did not open the form")
    XCTAssertEqual(titleField.value as? String, "Lunch")
    XCTAssertTrue(app.staticTexts["€"].exists, "The amount does not show the budget's currency")
    replaceText("Lunch", with: "Team Dinner", in: titleField)
    app.buttons["expenses.expenseSaveButton"].tap()

    XCTAssertTrue(titleField.waitForNonExistence(timeout: 10), "The form did not close")
    let dinner = logRow("Team Dinner", in: app)
    XCTAssertTrue(dinner.waitForExistence(timeout: 10), "The new title is not in the list")
    XCTAssertFalse(lunch.exists, "The old title is still in the list")

    dinner.tap()
    let notes = notesField(in: app)
    XCTAssertTrue(notes.waitForExistence(timeout: 10), "The form has no Notes field")
    XCTAssertEqual(notes.value as? String, "With the team", "Editing the title lost the note")
    replaceText("With the team", with: "", in: notes)
    app.buttons["expenses.expenseSaveButton"].tap()
    XCTAssertTrue(notes.waitForNonExistence(timeout: 10), "The form did not close")

    dinner.tap()
    XCTAssertTrue(notes.waitForExistence(timeout: 10), "The form did not open again")
    // An empty field reports its placeholder.
    XCTAssertTrue(["", "Optional notes"].contains(notes.value as? String), "The cleared note came back")
    app.buttons["Dismiss"].tap()
    XCTAssertTrue(notes.waitForNonExistence(timeout: 10), "The form did not close")

    deleteFromLog(dinner, in: app)
    XCTAssertTrue(dinner.waitForNonExistence(timeout: 10), "The deleted expense is still in the list")
    let ticket = logRow("Train ticket", in: app)
    XCTAssertTrue(ticket.exists, "Another expense went with it")

    // With the server gone, the row comes back and the log says why.
    stub.stop()
    deleteFromLog(ticket, in: app)
    let alert = app.alerts["Something went wrong"]
    XCTAssertTrue(alert.waitForExistence(timeout: 15), "A failed delete said nothing")
    alert.buttons["OK"].tap()
    XCTAssertTrue(ticket.waitForExistence(timeout: 5), "A failed delete lost the expense")
  }

  /// Reading a receipt's QR code is free, so no paywall may stand in the way.
  /// The simulator has no camera: the scanner offers a photo and the form.
  @MainActor
  func testAFreeAccountCanOpenTheReceiptScanner() throws {
    let stub = try StubAPIServer(routes: Self.plannerRoutes)
    stubAPI = stub
    try stub.start()
    let app = XCUIApplication()
    app.launchAuthenticatedWithExpenses(userID: "ui-test-scan-receipt", billingTier: "free")
    app.tapTab(.money)
    let menu = app.buttons["expenses.moreMenu"]
    // A loaded Mac can drop the tap on the tab, so it gets a second one.
    if !menu.waitForExistence(timeout: 15) { app.tapTab(.money) }
    XCTAssertTrue(menu.waitForExistence(timeout: 15), "No menu in the planner")
    menu.tap()
    let scanButton = app.buttons["expenses.scanReceiptButton"]
    XCTAssertTrue(scanButton.waitForExistence(timeout: 10), "The menu does not offer to scan a receipt")
    scanButton.tap()

    XCTAssertTrue(app.buttons["receiptScanner.choosePhoto"].waitForExistence(timeout: 10), "The scanner did not open")
    XCTAssertFalse(app.descendants(matching: .any)["PaywallView"].firstMatch.exists, "A free account got the paywall")

    // Camera and form are one sheet.
    app.buttons["receiptScanner.enterManually"].tap()
    let titleField = app.textFields["expenses.expenseTitleField"]
    XCTAssertTrue(titleField.waitForExistence(timeout: 10), "Enter manually did not show the form")
    titleField.tap()
    titleField.typeText("Lunch")
    app.buttons["expenses.scanReceipt"].tap()
    XCTAssertTrue(app.buttons["receiptScanner.choosePhoto"].waitForExistence(timeout: 10), "The form has no scan button")
    app.buttons["Dismiss"].tap()
    XCTAssertTrue(titleField.waitForExistence(timeout: 10), "Cancelling the scan closed the form")
    XCTAssertEqual(titleField.value as? String, "Lunch", "Cancelling the scan lost what was typed")
  }

  /// Without a budget the screen asks for one, and an empty plan still has its
  /// button.
  @MainActor
  func testAMonthWithoutABudgetOffersToSetOne() throws {
    let stub = try StubAPIServer(routes: Self.plannerRoutes(budget: 0))
    stubAPI = stub
    try stub.start()
    let app = XCUIApplication()
    app.launchAuthenticatedWithExpenses(userID: "ui-test-no-budget", billingTier: "pro")
    app.tapTab(.money)
    let setButton = app.buttons["expenses.editSalaryButton"]
    // A loaded Mac can drop the tap on the tab, so it gets a second one.
    if !setButton.waitForExistence(timeout: 15) { app.tapTab(.money) }
    XCTAssertTrue(setButton.waitForExistence(timeout: 15), "Budget does not offer to set a budget")
    let expense = logRow("Lunch", in: app)
    XCTAssertTrue(expense.waitForExistence(timeout: 5), "Budget does not list the month's spending")
    XCTAssertGreaterThanOrEqual(expense.frame.height, 44, "An expense is too small to tap")
    setButton.tap()
    XCTAssertTrue(
      app.textFields["expenses.salaryAmountField"].waitForExistence(timeout: 10), "The budget form did not open")
    app.buttons["Cancel"].firstMatch.tap()

    // Budget has no swipe, so a long press is the way to delete an expense here.
    expense.press(forDuration: 1.2)
    let delete = app.buttons["Delete"].firstMatch
    XCTAssertTrue(delete.waitForExistence(timeout: 5), "A long press on an expense does not offer Delete")
    delete.tap()
    XCTAssertTrue(app.staticTexts["Delete expense?"].waitForExistence(timeout: 5), "Delete did not ask first")
    app.buttons["Delete"].firstMatch.tap()
    XCTAssertTrue(expense.waitForNonExistence(timeout: 10), "The deleted expense is still on Budget")

    let addButton = app.buttons["expenses.addPlanItemButton"]
    XCTAssertTrue(addButton.waitForExistence(timeout: 10), "An empty plan has no Add button")
    var swipes = 0
    while !addButton.isHittable, swipes < 6 {
      app.swipeUp()
      swipes += 1
    }
    addButton.tap()
    XCTAssertTrue(
      app.textFields["expenses.planItemAmountField"].waitForExistence(timeout: 10), "The plan item form did not open")
  }

  /// A tap on a planned item opens its form, which also deletes it.
  @MainActor
  func testAPlannedItemCanBeDeletedFromItsForm() throws {
    let item = """
      [{"id":"A1C8C5FE-39A5-4E53-94B4-4BE6A7A66A01","snapshot_id":"6CC8C5FE-39A5-4E53-94B4-4BE6A7A66A7D",\
      "title":"Groceries","planned_amount":320,"pillar":"fundamentals","split_mode":"personal","user_share_percent":100,\
      "target_type":"fixed","allocation_kind":"expense","reallocation_eligible":true}]
      """
    let stub = try StubAPIServer(routes: Self.plannerRoutes(budget: 3000, items: item))
    stubAPI = stub
    try stub.start()
    let app = XCUIApplication()
    app.launchAuthenticatedWithExpenses(userID: "ui-test-delete-plan-item", billingTier: "free")
    app.tapTab(.money)
    let row = app.buttons["expenses.planRow"]
    // A loaded Mac can drop the tap on the tab, so it gets a second one.
    if !row.waitForExistence(timeout: 15) { app.tapTab(.money) }
    XCTAssertTrue(row.waitForExistence(timeout: 15), "The plan does not list its item")
    var swipes = 0
    while !row.isHittable, swipes < 6 {
      app.swipeUp()
      swipes += 1
    }
    row.tap()

    let delete = app.buttons["expenses.planItemDeleteButton"]
    XCTAssertTrue(delete.waitForExistence(timeout: 10), "The form of a planned item does not offer to delete it")
    swipes = 0
    while !delete.isHittable, swipes < 6 {
      app.swipeUp()
      swipes += 1
    }
    delete.tap()
    XCTAssertTrue(app.staticTexts["Delete planned item?"].waitForExistence(timeout: 5), "Delete did not ask first")
    XCTAssertTrue(delete.exists, "The form closed before the confirmation")
    app.buttons.matching(NSPredicate(format: "label == 'Delete'")).firstMatch.tap()

    XCTAssertTrue(delete.waitForNonExistence(timeout: 10), "The form did not close")
    XCTAssertTrue(row.waitForNonExistence(timeout: 10), "The deleted item is still in the plan")
  }

  /// The number pad has no return key: with Save behind it, as on iOS 27, the
  /// only way out of the form was to close it.
  @MainActor
  func testSaveStaysAboveTheNumberPadInRecordSpend() throws {
    let stub = try StubAPIServer(routes: Self.plannerRoutes)
    stubAPI = stub
    try stub.start()
    let app = XCUIApplication()
    app.launchAuthenticatedWithExpenses(userID: "ui-test-save-above-keyboard", billingTier: "free")
    app.tapTab(.money)
    let recordButton = app.buttons["expenses.recordSpendButton"]
    // A loaded Mac can drop the tap on the tab, so it gets a second one.
    if !recordButton.waitForExistence(timeout: 15) { app.tapTab(.money) }
    XCTAssertTrue(recordButton.waitForExistence(timeout: 15), "No record button in the planner")
    recordButton.tap()

    let titleField = app.textFields["expenses.expenseTitleField"]
    XCTAssertTrue(titleField.waitForExistence(timeout: 10), "The form did not open")
    titleField.tap()
    titleField.typeText("Gym")
    let amountField = app.textFields["expenses.expenseAmountField"]
    amountField.tap()
    amountField.typeText("30")

    let keyboard = app.keyboards.firstMatch
    XCTAssertTrue(keyboard.waitForExistence(timeout: 5), "The simulator does not show the software keyboard")
    let saveButton = app.buttons["expenses.expenseSaveButton"]
    let isAbove = XCTNSPredicateExpectation(
      predicate: NSPredicate { _, _ in saveButton.frame.maxY <= keyboard.frame.minY }, object: nil)
    XCTAssertEqual(
      XCTWaiter.wait(for: [isAbove], timeout: 5), .completed,
      "The keyboard, from \(keyboard.frame.minY), covers Save, down to \(saveButton.frame.maxY)")

    app.dismissKeyboardIfPresent()
    XCTAssertEqual(amountField.value as? String, "30", "Hiding the keyboard lost the amount")
    XCTAssertTrue(saveButton.isHittable, "Save went away with the keyboard")
    XCTAssertFalse(app.buttons["form.hideKeyboardButton"].exists, "The button stays without a keyboard")
  }

  @MainActor
  func testPlanAPurchaseHasOneButtonThatHidesTheNumberPad() throws {
    let stub = try StubAPIServer(routes: Self.plannerRoutes)
    stubAPI = stub
    try stub.start()
    let app = XCUIApplication()
    app.launchAuthenticatedWithExpenses(userID: "ui-test-purchase-number-pad", billingTier: "pro")
    app.tapTab(.money)
    let menu = app.buttons["expenses.moreMenu"]
    // A loaded Mac can drop the tap on the tab, so it gets a second one.
    if !menu.waitForExistence(timeout: 15) { app.tapTab(.money) }
    XCTAssertTrue(menu.waitForExistence(timeout: 15), "No menu in the planner")
    menu.tap()
    let openButton = app.buttons["expenses.planFinancing"]
    XCTAssertTrue(openButton.waitForExistence(timeout: 10), "The menu does not offer to plan a purchase")
    openButton.tap()

    let price = app.textFields["Purchase price"]
    XCTAssertTrue(price.waitForExistence(timeout: 10), "Plan a purchase did not open")
    price.tap()
    price.typeText("30000")
    app.assertHideKeyboardButtonIsClear(of: price)
    let hideButtons = app.buttons.matching(identifier: "form.hideKeyboardButton")
    XCTAssertEqual(hideButtons.count, 1)

    // From one number field to the next, it is still one button.
    let deposit = app.textFields["Deposit"]
    deposit.tap()
    deposit.typeText("5000")
    app.assertHideKeyboardButtonIsClear(of: deposit)
    XCTAssertEqual(hideButtons.count, 1)

    app.dismissKeyboardIfPresent()
    XCTAssertEqual(deposit.value as? String, "5000", "Hiding the keyboard lost the amount")
    XCTAssertEqual(hideButtons.count, 0, "The button stays without a keyboard")
  }

  @MainActor
  func testCreateMonthlyPlan() throws {
    let app = launchApp(userID: "ui-test-expenses-plan-\(UUID().uuidString)")
    ensureMonthlyBudgetSet(in: app)

    // Verify we're on expenses screen with budget set
    XCTAssertTrue(app.buttons["expenses.recordSpendButton"].waitForExistence(timeout: 10))
  }

  @MainActor
  func testAddPlannedItem() throws {
    let app = launchApp(userID: "ui-test-expenses-item-\(UUID().uuidString)")
    ensureMonthlyBudgetSet(in: app)
    addPlannedItem(in: app, title: "Groceries", amount: "300")
  }

  @MainActor
  func testRecordExpense() throws {
    let app = launchApp(userID: "ui-test-expenses-record-\(UUID().uuidString)")
    ensureMonthlyBudgetSet(in: app)
    recordExpense(in: app, title: "Coffee", amount: "45.50")
  }

  @MainActor
  func testReportsTabShowsData() throws {
    let app = launchApp(userID: "ui-test-expenses-reports-\(UUID().uuidString)")
    ensureMonthlyBudgetSet(in: app)
    addPlannedItem(in: app, title: "Rent", amount: "1200")
    recordExpense(in: app, title: "Dinner", amount: "60")

    app.tapReportsTab()

    let scrollContent = app.otherElements["reports.scrollContent"]
    XCTAssertTrue(scrollContent.waitForExistence(timeout: 15), "Reports content should load")

    // Switch to Spending tab to verify chart
    let spendingSegment = app.segmentedControls.buttons["Spending"]
    if spendingSegment.waitForExistence(timeout: 5) {
      spendingSegment.tap()
    }

    let chart = app.otherElements["reports.spendingChart"]
    XCTAssertTrue(chart.waitForExistence(timeout: 10), "Spending chart should appear")
  }
}
