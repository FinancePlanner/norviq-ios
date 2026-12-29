import Foundation
import StockPlanShared
import XCTest

@testable import financeplan

/// What a scan writes into Quick Add and Record Spend, and which currency the
/// amount is in.
@MainActor
final class ReceiptFormFillTests: XCTestCase {
  nonisolated deinit {}

  private let english = Locale(identifier: "en_US")
  private let portuguese = Locale(identifier: "pt_PT")
  private let groceries = ExpenseCategoryResponse(id: "c1", name: "Snacks", pillar: .fun)
  private let past = ReceiptSuggestion(pillar: .fun, categoryId: "c1", categoryName: "Snacks", basis: "history")

  private func scan(
    merchant: String? = "Shop", total: Double? = 12.3, currency: String? = "EUR", date: String? = "2026-12-20",
    taxId: String? = nil, items: [ReceiptLineItem] = [], source: ReceiptSource = .ocr,
    suggestion: ReceiptSuggestion? = nil
  ) -> ReceiptScan {
    ReceiptScan(
      draft: ReceiptDraft(
        merchant: merchant, total: total, currency: currency, date: date, taxId: taxId, lineItems: items,
        confidence: 1, source: source
      ),
      suggestion: suggestion
    )
  }

  private func day(_ year: Int, _ month: Int, _ day: Int) throws -> Date {
    try XCTUnwrap(Calendar(identifier: .gregorian).date(from: DateComponents(year: year, month: month, day: day, hour: 12)))
  }

  private func fields(
    _ budget: any ReceiptBudgetProviding, title: String = "", amountText: String = "", notes: String = "",
    pillar: BudgetPillar = .fundamentals, categoryId: String? = nil
  ) throws -> ExpenseFormFields {
    ExpenseFormFields(
      title: title, amountText: amountText, occurredOn: try day(2026, 12, 28), notes: notes, pillar: pillar,
      categoryId: categoryId, budget: budget, locale: english
    )
  }

  private func fill(_ fields: ExpenseFormFields, _ scan: ReceiptScan, pillars: [BudgetPillar] = BudgetPillar.allCases) async {
    await fields.fill(from: scan, pillars: pillars, categories: [groceries])
  }

  // MARK: - Reading a receipt

  func testTotalRoundTrips() {
    for locale in [portuguese, english] {
      let fill = ReceiptFormFill(scan(total: 1234.5), budgetCurrency: "EUR", locale: locale)
      XCTAssertEqual(MoneyInputParser.parse(fill.amountText, locale: locale), 1234.5, "\(fill.amountText) in \(locale.identifier)")
    }
    // Record Spend filters its amount field. A text that this changed would count as typed.
    for total in [1234.5, 0.05, 12.345] {
      for locale in [portuguese, english] {
        let text = ReceiptFormFill(scan(total: total), budgetCurrency: "EUR", locale: locale).amountText
        XCTAssertEqual(MoneyInputParser.filtered(text, locale: locale), text, locale.identifier)
      }
    }
  }

  func testATotalThatIsNoSpendingFillsNothing() {
    for total in [nil, 0, -5] as [Double?] {
      XCTAssertEqual(ReceiptFormFill(scan(total: total), budgetCurrency: "EUR", locale: english).amountText, "")
    }
  }

  func testForeignReceipt() {
    func foreign(_ receipt: String?, _ budget: String?) -> String? {
      ReceiptFormFill(scan(currency: receipt), budgetCurrency: budget, locale: english).foreignCurrency
    }
    XCTAssertEqual(foreign("USD", "EUR"), "USD")
    XCTAssertEqual(foreign("usd ", "EUR"), "USD")
    XCTAssertNil(foreign("EUR", "eur"))
    XCTAssertNil(foreign(nil, "EUR"))
    XCTAssertNil(foreign("USD", nil))
  }

  func testNoMerchantUsesTaxID() {
    let named = ReceiptFormFill(scan(merchant: nil, taxId: "500000001"), budgetCurrency: "EUR", locale: english)
    XCTAssertEqual(named.title, "Receipt · 500000001")
    XCTAssertEqual(ReceiptFormFill(scan(merchant: " "), budgetCurrency: "EUR", locale: english).title, "Receipt")
  }

  func testSuggestionFills() async throws {
    let fill = ReceiptFormFill(scan(suggestion: past), budgetCurrency: "EUR", locale: english)
    XCTAssertEqual(fill.pillar, .fun)
    XCTAssertEqual(fill.categoryId, "c1")
    XCTAssertEqual(fill.categoryName, "Snacks")

    let plain = ReceiptFormFill(scan(), budgetCurrency: "EUR", locale: english)
    XCTAssertNil(plain.pillar)
    XCTAssertNil(plain.categoryId)
    let form = try fields(BudgetStub("EUR"), pillar: .futureYou)
    await self.fill(form, scan())
    XCTAssertEqual(form.pillar, .futureYou)
    XCTAssertNil(form.suggestionBasis)
  }

  func testItemsBecomeNotes() {
    let items = [
      ReceiptLineItem(description: "Milk", amount: 1.98, quantity: 2),
      ReceiptLineItem(description: "Bread", amount: 1.2)
    ]
    let scan = scan(items: items)
    XCTAssertEqual(ReceiptFormFill(scan, budgetCurrency: "EUR", locale: english).notes, "2 × Milk 1.98\nBread 1.20")
    XCTAssertEqual(ReceiptFormFill(scan, budgetCurrency: "EUR", locale: portuguese).notes, "2 × Milk 1,98\nBread 1,20")

    let others = self.scan(items: [
      ReceiptLineItem(description: " Bread ", amount: 1.2, quantity: 1),
      ReceiptLineItem(description: "Apples", amount: 0.7, quantity: 0.35),
      ReceiptLineItem(description: "TV", amount: 12_345.6)
    ])
    XCTAssertEqual(
      ReceiptFormFill(others, budgetCurrency: "EUR", locale: portuguese).notes,
      "Bread 1,20\n0,35 × Apples 0,70\nTV 12345,60"
    )
  }

  func testNoItemsNoNotes() {
    XCTAssertNil(ReceiptFormFill(scan(source: .qr), budgetCurrency: "EUR", locale: english).notes)
  }

  func testReceiptDateInSaoPaulo() throws {
    let zone = try XCTUnwrap(TimeZone(identifier: "America/Sao_Paulo"))
    let fill = ReceiptFormFill(scan(date: "2026-12-28"), budgetCurrency: "EUR", locale: english, timeZone: zone)
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = zone
    // Noon there: the day is then the same with any clock change.
    let parts = calendar.dateComponents([.year, .month, .day, .hour], from: fill.occurredOn)
    XCTAssertEqual(parts, DateComponents(year: 2026, month: 12, day: 28, hour: 12))
  }

  func testMissingDateIsToday() throws {
    let now = try day(2026, 12, 28)
    for date in [nil, "", "28/12/2026", "2026-02-30", "2026-12"] as [String?] {
      XCTAssertEqual(ReceiptFormFill(scan(date: date), budgetCurrency: "EUR", locale: english, now: now).occurredOn, now, date ?? "nil")
    }
  }

  func testMetadataKeepsTheReceipt() {
    let metadata = ReceiptFormFill(scan(taxId: "500000001", source: .qr), budgetCurrency: "EUR", locale: english).metadata
    XCTAssertEqual(metadata, ExpenseReceiptMetadata(
      source: .qr, merchant: "Shop", taxIdentifier: "500000001", issuedOn: "2026-12-20", currency: "EUR", total: 12.3
    ))
  }

  // MARK: - Filling a form

  func testTypedNotesAreKept() async throws {
    let form = try fields(BudgetStub("EUR"))
    let milk = scan(items: [ReceiptLineItem(description: "Milk", amount: 1.98)])
    await fill(form, milk)
    XCTAssertEqual(form.notes, "Milk 1.98")
    form.notes = "Lunch with the team"
    await fill(form, milk)
    XCTAssertEqual(form.notes, "Lunch with the team")
  }

  func testSecondScanKeepsTypedValues() async throws {
    let form = try fields(BudgetStub("EUR"))
    await fill(form, scan(suggestion: past))
    XCTAssertEqual([form.title, form.amountText], ["Shop", "12.3"])
    XCTAssertEqual(form.pillar, .fun)

    // Nothing was typed: all of it follows the second receipt.
    await fill(form, scan(merchant: nil, total: 7, date: "2026-12-21", taxId: "500000001"))
    XCTAssertEqual([form.title, form.amountText], ["Receipt · 500000001", "7"])
    XCTAssertEqual(form.pillar, .fundamentals)
    XCTAssertNil(form.categoryId)
    XCTAssertEqual(form.occurredOn, try day(2026, 12, 21))
    await fill(form, scan(total: nil))
    XCTAssertEqual(form.amountText, "")

    form.title = "Lunch"
    form.amountText = "9.5"
    form.occurredOn = try day(2026, 12, 24)
    form.pillar = .futureYou
    await fill(form, scan(total: 8, suggestion: past))
    XCTAssertEqual([form.title, form.amountText], ["Lunch", "9.5"])
    XCTAssertEqual(form.occurredOn, try day(2026, 12, 24))
    XCTAssertEqual(form.pillar, .futureYou)
    // It belongs to the pillar the user did not want.
    XCTAssertNil(form.categoryId)
    XCTAssertNil(form.suggestionBasis)
    XCTAssertEqual(form.receiptMetadata?.total, 8)
  }

  func testAmountTypedBeforeAScanIsKept() async throws {
    let form = try fields(BudgetStub("EUR"))
    form.amountText = "9.99"
    await fill(form, scan())
    XCTAssertEqual(form.savedAmount, .init(amount: 9.99))
  }

  func testAPrefilledFormIsReplacedAndRestored() async throws {
    // Record Spend opened from a recurring expense.
    let form = try fields(BudgetStub("EUR"), title: "Internet", amountText: "30", pillar: .fun, categoryId: "c1")
    await fill(form, scan(merchant: nil, total: 31.5))
    XCTAssertEqual([form.title, form.amountText, form.categoryId], ["Internet", "31.5", "c1"])
    await fill(form, scan(total: nil))
    XCTAssertEqual([form.title, form.amountText], ["Shop", "30"])
  }

  func testSuggestedCategorySurvivesFill() async throws {
    let form = try fields(BudgetStub("EUR"), pillar: .fundamentals)
    await fill(form, scan(suggestion: past))
    XCTAssertEqual(form.pillar, .fun)
    XCTAssertEqual(form.categoryId, "c1")
    XCTAssertEqual(form.categoryName, "Snacks")
    XCTAssertEqual(form.suggestionBasis, "history")

    // Only the user's own change clears it.
    form.pillar = .futureYou
    XCTAssertNil(form.categoryId)
    XCTAssertNil(form.categoryName)
    XCTAssertNil(form.suggestionBasis)
  }

  func testAChosenCategoryKeepsItsPillar() async throws {
    let form = try fields(BudgetStub("EUR"))
    form.categoryId = "rent"
    await fill(form, scan(suggestion: past))
    XCTAssertEqual(form.pillar, .fundamentals)
    XCTAssertEqual(form.categoryId, "rent")
  }

  func testOnlyPillarsAndCategoriesTheFormListsAreUsed() async throws {
    let pets = ReceiptSuggestion(pillar: "pets", categoryId: "c9", categoryName: "Food", basis: "history")
    let form = try fields(BudgetStub("EUR"))
    await fill(form, scan(suggestion: pets))
    XCTAssertEqual(form.pillar, .fundamentals)
    XCTAssertNil(form.categoryId)

    // The user's budget has the pillar, but the form has no such category.
    await fill(form, scan(suggestion: pets), pillars: BudgetPillar.allCases + ["pets"])
    XCTAssertEqual(form.pillar, "pets")
    XCTAssertNil(form.categoryId)

    // Quick Add has no category list: it shows the suggestion's own name.
    let quickAdd = try fields(BudgetStub("EUR"))
    await quickAdd.fill(from: scan(suggestion: past), pillars: BudgetPillar.allCases, categories: nil)
    XCTAssertEqual(quickAdd.categoryId, "c1")
    let unnamed = ReceiptSuggestion(pillar: .fun, categoryId: "c1", basis: "history")
    await quickAdd.fill(from: scan(suggestion: unnamed), pillars: BudgetPillar.allCases, categories: nil)
    XCTAssertEqual(quickAdd.pillar, .fun)
    XCTAssertNil(quickAdd.categoryId)
  }

  // MARK: - Currency

  func testAsksOnlyForUSDBudgets() {
    XCTAssertEqual(ReceiptCurrencyCheck.resolve(receipt: "EUR", budget: "EUR"), .same)
    XCTAssertEqual(ReceiptCurrencyCheck.resolve(receipt: " eur", budget: "EUR"), .same)
    XCTAssertEqual(ReceiptCurrencyCheck.resolve(receipt: nil, budget: "EUR"), .same)
    XCTAssertEqual(ReceiptCurrencyCheck.resolve(receipt: nil, budget: "USD"), .same)
    XCTAssertEqual(ReceiptCurrencyCheck.resolve(receipt: "EUR", budget: "USD"), .askBudgetCurrency("EUR"))
    XCTAssertEqual(ReceiptCurrencyCheck.resolve(receipt: "USD", budget: "EUR"), .foreign("USD"))
    XCTAssertEqual(ReceiptCurrencyCheck.resolve(receipt: "EUR", budget: "GBP"), .foreign("EUR"))
    XCTAssertEqual(ReceiptCurrencyCheck.resolve(receipt: "EUR", budget: nil), .noBudget("EUR"))
    // Not a code the budget could be changed to.
    XCTAssertEqual(ReceiptCurrencyCheck.resolve(receipt: "EURO", budget: "USD"), .foreign("EURO"))
  }

  func testAForeignReceiptNeedsARate() async throws {
    let form = try fields(BudgetStub("EUR"))
    await fill(form, scan(total: 10.01, currency: "USD"))
    XCTAssertEqual(form.amountState, .foreign("USD"))
    XCTAssertEqual(form.amountCurrency, "USD")
    XCTAssertNil(form.savedAmount)
    for rate in ["0", "-1", "x"] {
      form.exchangeRateText = rate
      XCTAssertNil(form.savedAmount, rate)
    }
    form.exchangeRateText = "0.915"
    XCTAssertEqual(form.savedAmount, .init(amount: 9.16, foreignAmount: 10.01, foreignCurrency: "USD", exchangeRate: 0.915))

    // Another dollar receipt keeps the rate; a pound one needs its own.
    await fill(form, scan(total: 20, currency: "USD"))
    XCTAssertEqual(form.savedAmount?.amount, 18.3)
    await fill(form, scan(total: 20, currency: "GBP"))
    XCTAssertNil(form.savedAmount)
    await fill(form, scan(total: 7))
    XCTAssertEqual(form.savedAmount, .init(amount: 7))
  }

  func testAReceiptWithoutABudgetFillsTheTotal() async throws {
    let form = try fields(BudgetStub(nil))
    await fill(form, scan())
    XCTAssertEqual(form.savedAmount, .init(amount: 12.3))
    XCTAssertEqual(form.currencyNote, .receipt("EUR"))
    XCTAssertNil(form.amountCurrency)
  }

  func testAFailedLookupLeavesTheAmountToTheUser() async throws {
    let budget = BudgetStub("EUR")
    budget.loadError = URLError(.notConnectedToInternet)
    let form = try fields(budget)
    await fill(form, scan(currency: "USD"))
    XCTAssertEqual(form.title, "Shop")
    XCTAssertEqual(form.amountText, "")
    XCTAssertEqual(form.currencyNote, .unchecked("USD"))
    XCTAssertNil(form.amountCurrency)
    XCTAssertNil(form.savedAmount)
    form.amountText = "11"
    XCTAssertEqual(form.savedAmount, .init(amount: 11))

    let unnamed = try fields(budget)
    await fill(unnamed, scan(currency: nil))
    XCTAssertEqual(unnamed.savedAmount, .init(amount: 12.3))
  }

  func testAnAmountTypedInTheBudgetCurrencyNeedsNoRate() async throws {
    let form = try fields(BudgetStub("EUR"))
    form.amountText = "9.99"
    await fill(form, scan(total: 11, currency: "USD"))
    XCTAssertEqual(form.savedAmount, .init(amount: 9.99))
    XCTAssertEqual(form.currencyNote, .enterAmount(receipt: "USD", budget: "EUR"))

    // The receipt's own total was typed: those are dollars.
    let copied = try fields(BudgetStub("EUR"))
    copied.amountText = "11.00"
    await fill(copied, scan(total: 11, currency: "USD"))
    XCTAssertEqual(copied.amountState, .foreign("USD"))
    XCTAssertEqual(copied.amountText, "11.00")
    XCTAssertNil(copied.savedAmount)
  }

  func testAForeignAmountCanBeEnteredInTheBudgetCurrency() async throws {
    let budget = BudgetStub("EUR")
    budget.snapshots["2026-11"] = BudgetStub.snapshot("2026-11", "EUR")
    let form = try fields(budget)
    await fill(form, scan(total: 10, currency: "USD"))
    form.exchangeRateText = "0.9"
    form.enterAmountInBudgetCurrency()
    XCTAssertEqual([form.amountText, form.exchangeRateText], ["", ""])
    XCTAssertEqual(form.amountState, .budget)
    XCTAssertEqual(form.amountCurrency, "EUR")
    XCTAssertEqual(form.currencyNote, .enterAmount(receipt: "USD", budget: "EUR"))
    XCTAssertNil(form.savedAmount)
    // Also when it happens to be the same number as on the receipt.
    form.amountText = "10"
    XCTAssertEqual(form.savedAmount, .init(amount: 10))
    form.occurredOn = try day(2026, 11, 30)
    await form.checkBudget()
    XCTAssertEqual(form.savedAmount, .init(amount: 10))

    // The next receipt starts over.
    form.amountText = ""
    await fill(form, scan(total: 7, currency: "USD"))
    XCTAssertEqual(form.amountState, .foreign("USD"))
    XCTAssertEqual(form.amountText, "7")
  }

  func testNoBudgetCurrencyIsNamedWhenItIsUnknown() async throws {
    let budget = BudgetStub("EUR")
    let form = try fields(budget)
    await fill(form, scan(total: 10, currency: "USD"))
    form.amountText = "12"
    budget.loadError = URLError(.timedOut)
    await fill(form, scan(total: 10, currency: "USD"))
    XCTAssertEqual(form.amountState, .foreign("USD"))
    XCTAssertNil(form.budgetCurrency)
    form.enterAmountInBudgetCurrency()
    XCTAssertEqual(form.currencyNote, .unchecked("USD"))
    XCTAssertNil(form.amountCurrency)
  }

  func testAForeignAmountTypedInTheFormStaysForeign() async throws {
    let form = try fields(BudgetStub("EUR"))
    await fill(form, scan(total: 10, currency: "USD"))
    form.amountText = "12"
    form.exchangeRateText = "0.5"
    // A receipt in euros must not turn 12 dollars into 12 euros.
    await fill(form, scan(merchant: "Bakery", total: 3))
    XCTAssertEqual(form.title, "Bakery")
    XCTAssertEqual(form.savedAmount, .init(amount: 6, foreignAmount: 12, foreignCurrency: "USD", exchangeRate: 0.5))
  }

  /// 12 dollars stay dollars in a month without a budget, and in one whose
  /// budget is in dollars.
  func testACorrectedForeignAmountStaysForeignWhenTheMonthMovesAwayAndBack() async throws {
    for other in [nil, "USD"] as [String?] {
      let budget = BudgetStub("EUR")
      if let other { budget.snapshots["2026-11"] = BudgetStub.snapshot("2026-11", other) }
      let form = try fields(budget)
      await fill(form, scan(total: 10, currency: "USD"))
      form.amountText = "12"
      form.occurredOn = try day(2026, 11, 30)
      await form.checkBudget()
      XCTAssertEqual(form.savedAmount, .init(amount: 12), other ?? "no budget")
      form.occurredOn = try day(2026, 12, 28)
      await form.checkBudget()
      XCTAssertEqual(form.amountState, .foreign("USD"), other ?? "no budget")
      XCTAssertNil(form.savedAmount, other ?? "no budget")
      form.exchangeRateText = "0.5"
      XCTAssertEqual(
        form.savedAmount, .init(amount: 6, foreignAmount: 12, foreignCurrency: "USD", exchangeRate: 0.5), other ?? "no budget"
      )
    }
  }

  func testAnAmountCorrectedInItsOwnCurrencyNeedsARateInAnotherMonth() async throws {
    // With a dollar budget, and without any budget: the receipt says what the amount is in.
    for own in ["USD", nil] as [String?] {
      let budget = BudgetStub(own)
      budget.snapshots["2026-11"] = BudgetStub.snapshot("2026-11", "EUR")
      let form = try fields(budget)
      await fill(form, scan(total: 10, currency: "USD"))
      form.amountText = "12"
      XCTAssertEqual(form.savedAmount, .init(amount: 12), own ?? "no budget")
      form.occurredOn = try day(2026, 11, 30)
      await form.checkBudget()
      XCTAssertEqual(form.amountState, .foreign("USD"), own ?? "no budget")
      XCTAssertEqual(form.amountText, "12", own ?? "no budget")
      XCTAssertNil(form.savedAmount, own ?? "no budget")
    }
  }

  func testACorrectedAmountStaysInItsCurrencyWhenTheOtherBudgetIsUnknown() async throws {
    let budget = BudgetStub("USD")
    let form = try fields(budget)
    await fill(form, scan(total: 10, currency: "USD"))
    form.amountText = "12"
    budget.loadError = URLError(.timedOut)
    form.occurredOn = try day(2026, 11, 30)
    await form.checkBudget()
    XCTAssertEqual(form.amountState, .foreign("USD"))
    XCTAssertNil(form.savedAmount)
  }

  /// "Enter the amount in EUR instead" makes the amount euros, not whatever the
  /// next month's budget is in.
  func testAnAmountEnteredInTheBudgetCurrencyKeepsThatCurrency() async throws {
    let budget = BudgetStub("EUR")
    budget.snapshots["2026-10"] = BudgetStub.snapshot("2026-10", "USD")
    budget.snapshots["2026-11"] = BudgetStub.snapshot("2026-11", "GBP")
    let form = try fields(budget)
    await fill(form, scan(total: 10, currency: "USD"))
    form.enterAmountInBudgetCurrency()
    form.amountText = "9"
    form.occurredOn = try day(2026, 11, 30)
    await form.checkBudget()
    XCTAssertEqual(form.amountState, .foreign("EUR"))
    XCTAssertNil(form.savedAmount)
    // The receipt is in dollars, so nothing asks whether this budget is in euros.
    form.occurredOn = try day(2026, 10, 30)
    await form.checkBudget()
    XCTAssertEqual(form.amountState, .foreign("EUR"))
    // Without a budget the note is still about the receipt.
    form.occurredOn = try day(2026, 9, 30)
    await form.checkBudget()
    XCTAssertEqual(form.currencyNote, .receipt("USD"))
    form.occurredOn = try day(2026, 12, 28)
    await form.checkBudget()
    XCTAssertEqual(form.savedAmount, .init(amount: 9))
    XCTAssertEqual(form.currencyNote, .enterAmount(receipt: "USD", budget: "EUR"))
  }

  func testAnAmountTypedWithoutAScanNeedsNoRate() async throws {
    let budget = BudgetStub("USD")
    budget.snapshots["2026-11"] = BudgetStub.snapshot("2026-11", "EUR")
    let form = try fields(budget)
    form.amountText = "12"
    form.occurredOn = try day(2026, 11, 30)
    await form.checkBudget()
    XCTAssertEqual(form.savedAmount, .init(amount: 12))
  }

  func testMovingToAnotherMonthChecksItsBudget() async throws {
    let budget = BudgetStub("EUR")
    budget.snapshots["2026-11"] = BudgetStub.snapshot("2026-11", "GBP")
    let form = try fields(budget)
    await fill(form, scan())
    XCTAssertEqual(form.savedAmount, .init(amount: 12.3))

    form.occurredOn = try day(2026, 12, 21)
    XCTAssertEqual(form.savedAmount, .init(amount: 12.3))
    form.occurredOn = try day(2026, 11, 30)
    // Until the other budget is known the amount may be in the wrong currency.
    XCTAssertNil(form.savedAmount)
    await form.checkBudget()
    XCTAssertEqual(form.amountState, .foreign("EUR"))
    XCTAssertEqual(form.amountCurrency, "EUR")
    XCTAssertEqual(form.budgetCurrency, "GBP")
  }

  func testTheReceiptsMonthDecidesTheBudget() async throws {
    let budget = BudgetStub("EUR")
    budget.snapshots["2026-11"] = BudgetStub.snapshot("2026-11", "GBP")
    let form = try fields(budget)
    await fill(form, scan(date: "2026-11-03"))
    XCTAssertEqual(form.amountState, .foreign("EUR"))
  }

  func testAnInterruptedMonthCheckIsMadeAgain() async throws {
    let budget = BudgetStub("EUR")
    budget.snapshots["2026-11"] = BudgetStub.snapshot("2026-11", "GBP")
    let form = try fields(budget)
    await fill(form, scan())
    form.occurredOn = try day(2026, 11, 30)
    budget.hold = true
    let first = Task { await form.checkBudget() }
    try await budget.waitForLookup()
    // The form made way for the camera.
    first.cancel()
    budget.hold = false
    budget.release()
    await first.value
    XCTAssertNil(form.savedAmount)
    await form.checkBudget()
    XCTAssertEqual(form.amountState, .foreign("EUR"))
  }

  /// The lookup is for the receipt's month until the user picks another day.
  func testPickingADayDuringTheLookupChecksThatDaysBudget() async throws {
    let budget = BudgetStub("EUR")
    budget.snapshots["2026-11"] = BudgetStub.snapshot("2026-11", "GBP")
    let form = try fields(budget)
    budget.hold = true
    let first = Task { await fill(form, scan(currency: "GBP", date: "2026-11-03")) }
    try await budget.waitForLookup()
    // The month the form already shows.
    form.occurredOn = try day(2026, 12, 21)
    budget.hold = false
    await form.checkBudget()
    budget.release()
    await first.value
    XCTAssertEqual(form.occurredOn, try day(2026, 12, 21))
    XCTAssertEqual(form.title, "Shop")
    XCTAssertEqual(form.amountState, .foreign("GBP"))
    XCTAssertEqual(form.budgetCurrency, "EUR")
    XCTAssertNil(form.savedAmount)
  }

  func testAReplacedScanIsDropped() async throws {
    let budget = BudgetStub("EUR")
    budget.snapshots["2026-11"] = BudgetStub.snapshot("2026-11", "GBP")
    let form = try fields(budget)
    budget.hold = true
    let first = Task { await fill(form, scan(merchant: "First", total: 1, date: "2026-11-03")) }
    try await budget.waitForLookup()
    XCTAssertNil(form.savedAmount)
    budget.hold = false
    await fill(form, scan(merchant: "Second", total: 2))
    budget.release()
    await first.value
    XCTAssertEqual(form.title, "Second")
    XCTAssertEqual(form.savedAmount, .init(amount: 2), "The first month's budget was used")
  }

  // MARK: - An amount from before the first scan

  func testAnAmountTypedBeforeAScanKeepsTheCurrencyOfItsMonth() async throws {
    let form = try fields(BudgetStub(december: "EUR", november: "GBP"))
    form.amountText = "9.99"
    await fill(form, scan(total: 11, currency: "GBP", date: "2026-11-03"))
    XCTAssertEqual(form.amountText, "9.99")
    XCTAssertEqual(form.amountState, .foreign("EUR"))
    XCTAssertEqual(form.budgetCurrency, "GBP")
    XCTAssertNil(form.savedAmount)
    form.exchangeRateText = "0.5"
    XCTAssertEqual(form.savedAmount, .init(amount: 5, foreignAmount: 9.99, foreignCurrency: "EUR", exchangeRate: 0.5))
    // The way out.
    form.enterAmountInBudgetCurrency()
    form.amountText = "8"
    XCTAssertEqual(form.savedAmount, .init(amount: 8))
  }

  func testAnAmountTypedBeforeAScanWithoutACurrencyKeepsItsOwn() async throws {
    let form = try fields(BudgetStub(december: "EUR", november: "GBP"))
    form.amountText = "9.99"
    await fill(form, scan(currency: nil, date: "2026-11-03"))
    XCTAssertEqual(form.amountState, .foreign("EUR"))
    XCTAssertNil(form.savedAmount)
  }

  /// The user moves the date first, and the scan does not move it back.
  func testTheMonthInWhichTheAmountWasTypedCounts() async throws {
    let moved = try fields(BudgetStub(december: "EUR", november: "GBP"))
    moved.amountText = "9.99"
    moved.occurredOn = try day(2026, 11, 30)
    XCTAssertEqual(moved.savedAmount, .init(amount: 9.99))
    await fill(moved, scan(currency: "GBP"))
    XCTAssertEqual(moved.amountState, .foreign("EUR"))
    XCTAssertNil(moved.savedAmount)

    let corrected = try fields(BudgetStub(december: "EUR", november: "GBP"))
    corrected.amountText = "9.99"
    corrected.occurredOn = try day(2026, 11, 30)
    corrected.amountText = "9"
    await fill(corrected, scan(currency: "GBP"))
    XCTAssertEqual(corrected.savedAmount, .init(amount: 9))
  }

  func testALaterDateAsksForTheRateOfAnAmountTypedBeforeTheScan() async throws {
    let form = try fields(BudgetStub(december: "EUR", november: "GBP"))
    form.amountText = "9.99"
    await fill(form, scan())
    XCTAssertEqual(form.savedAmount, .init(amount: 9.99))
    form.occurredOn = try day(2026, 11, 30)
    await form.checkBudget()
    XCTAssertEqual(form.amountState, .foreign("EUR"))
    XCTAssertNil(form.savedAmount)
    form.occurredOn = try day(2026, 12, 28)
    await form.checkBudget()
    XCTAssertEqual(form.savedAmount, .init(amount: 9.99))
  }

  func testAScanInTheSameMonthNeedsNoRateForATypedAmount() async throws {
    for receipt in ["EUR", "GBP", nil] as [String?] {
      let form = try fields(BudgetStub(december: "EUR", november: "GBP"))
      form.amountText = "9.99"
      await fill(form, scan(total: 11, currency: receipt, date: "2026-12-03"))
      XCTAssertEqual(form.savedAmount, .init(amount: 9.99), receipt ?? "no currency")
    }
    // "Yes" says that the budget was in euros all along, and so was the amount.
    let form = try fields(BudgetStub(december: "USD", november: nil))
    form.amountText = "5"
    await fill(form, scan())
    XCTAssertEqual(form.amountState, .question("EUR"))
    await form.confirmBudgetCurrency()
    XCTAssertEqual(form.savedAmount, .init(amount: 5))
  }

  /// Nobody knows what the amount was in: it counts as the new month's.
  func testAnAmountTypedInAMonthWithAnUnknownCurrencyNeedsNoRate() async throws {
    let noBudget = BudgetStub(december: nil, november: "GBP")
    let notLoaded = BudgetStub(december: "EUR", november: "GBP")
    notLoaded.isLoaded = false
    for (budget, name) in [(noBudget, "no budget"), (notLoaded, "not loaded")] {
      let same = try fields(budget)
      same.amountText = "9.99"
      await fill(same, scan(total: 11, currency: "GBP", date: "2026-11-03"))
      XCTAssertEqual(same.savedAmount, .init(amount: 9.99), name)
      XCTAssertNil(same.currencyNote, name)

      let foreign = try fields(budget)
      foreign.amountText = "9.99"
      await fill(foreign, scan(total: 11, currency: "USD", date: "2026-11-03"))
      XCTAssertEqual(foreign.savedAmount, .init(amount: 9.99), name)
      XCTAssertEqual(foreign.currencyNote, .enterAmount(receipt: "USD", budget: "GBP"), name)
    }
  }

  func testAFormWithoutAScanNeverAsksForARate() async throws {
    let form = try fields(BudgetStub(december: "EUR", november: "GBP"))
    form.amountText = "9.99"
    form.occurredOn = try day(2026, 11, 30)
    XCTAssertEqual(form.budgetCheckID, 0)
    await form.checkBudget()
    XCTAssertEqual(form.amountState, .budget)
    XCTAssertEqual(form.amountCurrency, "GBP")
    XCTAssertEqual(form.savedAmount, .init(amount: 9.99))

    let opened = try fields(BudgetStub(december: "EUR", november: "GBP"), amountText: "45")
    opened.occurredOn = try day(2026, 11, 30)
    await opened.checkBudget()
    XCTAssertEqual(opened.savedAmount, .init(amount: 45))
  }

  /// A saved or recurring expense opened in the form, then a scan.
  func testAnOpenedExpenseKeepsItsCurrencyAfterAScan() async throws {
    func opened() throws -> ExpenseFormFields {
      try fields(BudgetStub(december: "EUR", november: "GBP"), title: "Internet", amountText: "45")
    }
    // The receipt's total takes the place of the amount.
    let replaced = try opened()
    await fill(replaced, scan(total: 31.5, currency: "GBP", date: "2026-11-03"))
    XCTAssertEqual(replaced.savedAmount, .init(amount: 31.5))

    // A receipt without a total leaves it: those are euros.
    for receipt in ["GBP", nil] as [String?] {
      let kept = try opened()
      await fill(kept, scan(total: nil, currency: receipt, date: "2026-11-03"))
      XCTAssertEqual(kept.amountText, "45", receipt ?? "no currency")
      XCTAssertEqual(kept.amountState, .foreign("EUR"), receipt ?? "no currency")
      XCTAssertNil(kept.savedAmount, receipt ?? "no currency")
      kept.occurredOn = try day(2026, 12, 3)
      await kept.checkBudget()
      if receipt == nil { XCTAssertEqual(kept.savedAmount, .init(amount: 45)) }
    }

    let sameMonth = try opened()
    await fill(sameMonth, scan(total: nil))
    XCTAssertEqual(sameMonth.savedAmount, .init(amount: 45))

    let changed = try opened()
    changed.amountText = "50"
    await fill(changed, scan(currency: "GBP", date: "2026-11-03"))
    XCTAssertEqual(changed.amountState, .foreign("EUR"))
    XCTAssertNil(changed.savedAmount)
  }

  // MARK: - Is your budget in EUR?

  func testAnOpenQuestionBlocksSaving() async throws {
    let form = try fields(BudgetStub("USD"))
    form.amountText = "5"
    await fill(form, scan())
    XCTAssertEqual(form.amountState, .question("EUR"))
    XCTAssertNil(form.savedAmount)
  }

  func testConfirmingCurrencyKeepsTheBudget() async throws {
    let budget = BudgetStub("USD")
    let form = try fields(budget)
    await fill(form, scan())
    XCTAssertEqual(form.amountText, "")
    // Changed on the web since the question was asked.
    budget.snapshots["2026-12"] = BudgetStub.snapshot("2026-12", "USD", salary: 3200, shares: ["fun": 0.4, "pets": 0.6])
    await form.confirmBudgetCurrency()

    XCTAssertEqual(budget.patches, [BudgetSnapshotRequest(
      monthStart: "2026-12-01", netSalary: 3200, targetShares: ["fun": 0.4, "pets": 0.6], currencyCode: "EUR"
    )])
    XCTAssertEqual(form.savedAmount, .init(amount: 12.3))
    XCTAssertEqual(form.budgetCurrency, "EUR")

    for breakIt in [{ $0.loadError = URLError(.timedOut) }, { $0.patchError = URLError(.timedOut) }] as [(BudgetStub) -> Void] {
      let budget = BudgetStub("USD")
      let form = try fields(budget)
      form.title = "Lunch"
      await fill(form, scan())
      breakIt(budget)
      await form.confirmBudgetCurrency()
      XCTAssertTrue(form.didAnswerFail)
      XCTAssertEqual(form.amountState, .question("EUR"))
      XCTAssertNil(form.savedAmount)
      XCTAssertEqual(form.title, "Lunch")
    }
  }

  func testLostAnswerCountsAsYes() async throws {
    let budget = BudgetStub("USD")
    let form = try fields(budget)
    await fill(form, scan())
    budget.losesAnswer = true
    await form.confirmBudgetCurrency()
    XCTAssertTrue(form.didAnswerFail)

    budget.losesAnswer = false
    await form.confirmBudgetCurrency()
    XCTAssertEqual(budget.patches.count, 1)
    XCTAssertFalse(form.didAnswerFail)
    XCTAssertEqual(form.amountState, .budget)
    XCTAssertEqual(form.savedAmount, .init(amount: 12.3))
  }

  func testNoMeansTheReceiptIsForeign() async throws {
    let budget = BudgetStub("USD")
    let form = try fields(budget)
    await fill(form, scan())
    await form.declineBudgetCurrency()
    XCTAssertTrue(budget.patches.isEmpty)
    XCTAssertEqual(form.amountState, .foreign("EUR"))
    XCTAssertEqual(form.amountText, "12.3")
    XCTAssertNil(form.savedAmount)
    form.exchangeRateText = "1.1"
    XCTAssertEqual(form.savedAmount?.amount, 13.53)
  }

  func testNoAfterFailedYesNamesNoCurrency() async throws {
    // The change went through, so the reload finds the receipt's currency.
    let saved = BudgetStub("USD")
    saved.losesAnswer = true
    let first = try fields(saved)
    await fill(first, scan())
    await first.confirmBudgetCurrency()
    await first.declineBudgetCurrency()
    XCTAssertEqual(first.savedAmount, .init(amount: 12.3))
    XCTAssertEqual(first.budgetCurrency, "EUR")

    // It did not: the reload still finds dollars.
    let unsaved = BudgetStub("USD")
    unsaved.patchError = URLError(.timedOut)
    let second = try fields(unsaved)
    await fill(second, scan())
    await second.confirmBudgetCurrency()
    await second.declineBudgetCurrency()
    XCTAssertEqual(second.amountState, .foreign("EUR"))

    // Nobody knows.
    let third = try fields(unsaved)
    await fill(third, scan())
    unsaved.loadError = URLError(.timedOut)
    await third.confirmBudgetCurrency()
    await third.declineBudgetCurrency()
    XCTAssertEqual(third.currencyNote, .unchecked("EUR"))
    XCTAssertNil(third.budgetCurrency)
    XCTAssertNil(third.amountCurrency)
    XCTAssertEqual(third.amountText, "")
    XCTAssertNil(third.savedAmount)
  }
}

/// Budgets by month, behind the same load and change that the planner uses.
@MainActor
private final class BudgetStub: ReceiptBudgetProviding, BudgetSnapshotServicing {
  nonisolated deinit {}

  var snapshots: [String: BudgetSnapshotResponse] = [:]
  /// The planner has the budgets, and knows their currencies without asking.
  var isLoaded = false
  var loadError: (any Error)?
  var patchError: (any Error)?
  /// The change is stored, but the app never hears of it.
  var losesAnswer = false
  private(set) var patches: [BudgetSnapshotRequest] = []
  var hold = false
  private(set) var held: [CheckedContinuation<Void, Never>] = []

  /// December and November, both loaded.
  convenience init(december: String?, november: String?) {
    self.init(december)
    if let november { snapshots["2026-11"] = Self.snapshot("2026-11", november) }
    isLoaded = true
  }

  /// December's budget; none when `currency` is nil.
  init(_ currency: String?) {
    if let currency { snapshots["2026-12"] = Self.snapshot("2026-12", currency) }
  }

  static func snapshot(
    _ month: String, _ currency: String, salary: Double = 3000, shares: [String: Double] = ["fun": 1]
  ) -> BudgetSnapshotResponse {
    BudgetSnapshotResponse(
      id: "6CC8C5FE-39A5-4E53-94B4-4BE6A7A66A7D", monthStart: "\(month)-01", netSalary: salary, targetShares: shares,
      currencyCode: currency
    )
  }

  /// Until a lookup is held. Fails instead of waiting forever.
  func waitForLookup() async throws {
    for _ in 0 ..< 10_000 where held.isEmpty { await Task.yield() }
    _ = try XCTUnwrap(held.first, "No lookup was made")
  }

  func release() {
    held.forEach { $0.resume() }
    held = []
  }

  func getSnapshots(year _: Int?, month _: Int?) async throws -> [BudgetSnapshotResponse] {
    if hold { await withCheckedContinuation { held.append($0) } }
    if let loadError { throw loadError }
    return Array(snapshots.values)
  }

  func updateSnapshot(snapshotId _: String, payload: BudgetSnapshotRequest) async throws -> BudgetSnapshotResponse {
    patches.append(payload)
    if let patchError { throw patchError }
    let changed = Self.snapshot(
      String(payload.monthStart.prefix(7)), payload.currencyCode ?? "USD", salary: payload.netSalary, shares: payload.targetShares
    )
    snapshots[String(payload.monthStart.prefix(7))] = changed
    if losesAnswer { throw URLError(.networkConnectionLost) }
    return changed
  }

  func knownBudgetCurrency(on date: Date) -> String? {
    guard isLoaded else { return nil }
    let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month], from: date)
    return snapshots[String(format: "%04d-%02d", parts.year ?? 0, parts.month ?? 0)]?.currencyCode
  }

  func lookUpBudgetCurrency(on date: Date, fresh _: Bool) async throws -> String? {
    try await MonthBudget(service: self).snapshot(on: date)?.currencyCode
  }

  func changeBudgetCurrency(on date: Date, to currency: String) async throws -> String? {
    try await MonthBudget(service: self).changeCurrency(on: date, to: currency)?.currencyCode
  }
}
