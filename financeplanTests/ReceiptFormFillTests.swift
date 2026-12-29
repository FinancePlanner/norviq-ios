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

  /// Saving in such a month makes its budget, in the currency of the latest one.
  func testAMonthWithoutABudgetCountsAsTheLatestBudgets() async throws {
    // December has none. The latest can be in a month still to come.
    for latest in ["2026-11", "2027-02"] {
      let budget = BudgetStub(december: nil, november: "EUR")
      if latest != "2026-11" {
        budget.snapshots["2026-11"] = BudgetStub.snapshot("2026-11", "GBP")
        budget.snapshots[latest] = BudgetStub.snapshot(latest, "EUR")
      }
      let foreign = try fields(budget)
      await fill(foreign, scan(currency: "USD"))
      XCTAssertEqual(foreign.amountState, .foreign("USD"), latest)
      XCTAssertNil(foreign.savedAmount, latest)
      foreign.exchangeRateText = "0.5"
      XCTAssertEqual(foreign.savedAmount?.amount, 6.15, latest)
      XCTAssertEqual(foreign.budgetCurrency, "EUR", latest)

      let same = try fields(budget)
      await fill(same, scan())
      XCTAssertEqual(same.savedAmount, .init(amount: 12.3), latest)
      XCTAssertNil(same.currencyNote, latest)
      XCTAssertEqual(same.amountCurrency, "EUR", latest)
    }
  }

  func testYesInAMonthWithoutABudgetChangesTheLatest() async throws {
    let budget = BudgetStub(december: nil, november: "GBP")
    budget.snapshots["2027-02"] = BudgetStub.snapshot("2027-02", "USD", salary: 3200, shares: ["pets": 1])
    let form = try fields(budget)
    await fill(form, scan())
    XCTAssertEqual(form.amountState, .question("EUR"))
    XCTAssertNil(form.savedAmount)
    await form.confirmBudgetCurrency()
    XCTAssertEqual(budget.patches, [
      BudgetSnapshotRequest(monthStart: "2027-02-01", netSalary: 3200, targetShares: ["pets": 1], currencyCode: "EUR")
    ])
    XCTAssertEqual(form.savedAmount, .init(amount: 12.3))
  }

  /// "Yes" changes October's budget. December's will be made from November's,
  /// which stays in dollars, and so do the amounts entered in December.
  func testYesInAnotherMonthKeepsWhatTheAmountIsIn() async throws {
    for (start, total) in [("", 11), ("45", nil)] as [(String, Double?)] {
      for fails in [false, true] {
        let budget = BudgetStub(december: nil, november: "USD")
        budget.snapshots["2026-10"] = BudgetStub.snapshot("2026-10", "USD")
        let form = try fields(budget, amountText: start)
        if start.isEmpty { form.amountText = "21" }
        await fill(form, scan(total: total, date: "2026-10-03"))
        XCTAssertEqual(form.amountState, .question("EUR"))
        if fails { budget.loadAllError = URLError(.timedOut) }
        await form.confirmBudgetCurrency()
        XCTAssertEqual(budget.patches.map(\.monthStart), ["2026-10-01"])
        XCTAssertFalse(form.isAnswering)
        if fails {
          XCTAssertEqual(form.currencyNote, .unchecked("EUR"), start)
          XCTAssertEqual(form.amountText, start.isEmpty ? "21" : "")
        } else {
          XCTAssertEqual(form.amountState, .foreign("USD"), start)
          XCTAssertEqual(form.amountText, start.isEmpty ? "21" : "45")
          XCTAssertNil(form.savedAmount, start)
        }
      }
    }
  }

  func testAFailedLookupOfTheLatestBudgetIsNoMissingBudget() async throws {
    let budget = BudgetStub(december: nil, november: "EUR")
    budget.loadAllError = URLError(.timedOut)
    let form = try fields(budget)
    await fill(form, scan())
    XCTAssertEqual(form.currencyNote, .unchecked("EUR"))
    XCTAssertEqual(form.amountText, "")
    XCTAssertNil(form.savedAmount)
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

  /// 12 dollars stay dollars without any budget, and in a month whose budget is
  /// in dollars.
  func testACorrectedForeignAmountStaysForeignWhenTheMonthMovesAwayAndBack() async throws {
    for other in [nil, "USD"] as [String?] {
      let budget = BudgetStub("EUR")
      if let other { budget.snapshots["2026-11"] = BudgetStub.snapshot("2026-11", other) }
      let form = try fields(budget)
      await fill(form, scan(total: 10, currency: "USD"))
      form.amountText = "12"
      budget.isEmpty = other == nil
      form.occurredOn = try day(2026, 11, 30)
      await form.checkBudget()
      XCTAssertEqual(form.savedAmount, .init(amount: 12), other ?? "no budget")
      budget.isEmpty = false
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
      budget.isEmpty = own == nil
      let form = try fields(budget)
      await fill(form, scan(total: 10, currency: "USD"))
      form.amountText = "12"
      XCTAssertEqual(form.savedAmount, .init(amount: 12), own ?? "no budget")
      budget.isEmpty = false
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
    // September has no budget, and will get December's currency.
    form.occurredOn = try day(2026, 9, 30)
    await form.checkBudget()
    XCTAssertEqual(form.savedAmount, .init(amount: 9))
    // Without any budget the note is still about the receipt.
    budget.isEmpty = true
    form.occurredOn = try day(2026, 8, 30)
    await form.checkBudget()
    XCTAssertEqual(form.currencyNote, .receipt("USD"))
    budget.isEmpty = false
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

  /// December's currency is not known to the planner: it has no budget, so the
  /// latest one counts, or it is not loaded.
  func testAnAmountTypedInAMonthWithAnUnknownCurrencyIsLookedUp() async throws {
    let noBudget = BudgetStub(december: nil, november: "GBP")
    noBudget.snapshots["2027-01"] = BudgetStub.snapshot("2027-01", "EUR")
    let notLoaded = BudgetStub(december: "EUR", november: "GBP")
    notLoaded.isLoaded = false
    for (budget, name) in [(noBudget, "no budget"), (notLoaded, "not loaded")] {
      for currency in ["GBP", nil] {
        let form = try fields(budget)
        form.amountText = "21"
        await fill(form, scan(total: 11, currency: currency, date: "2026-11-03"))
        XCTAssertEqual(form.amountState, .foreign("EUR"), name)
        XCTAssertEqual(form.amountText, "21", name)
        XCTAssertNil(form.savedAmount, name)
        form.exchangeRateText = "0.5"
        XCTAssertEqual(form.savedAmount?.amount, 10.5, name)
      }
    }
  }

  func testAnAmountTypedInTheLatestBudgetsCurrencyNeedsNoRate() async throws {
    let form = try fields(BudgetStub(december: nil, november: "GBP"))
    form.amountText = "9.99"
    await fill(form, scan(total: 11, currency: "USD", date: "2026-11-03"))
    XCTAssertEqual(form.savedAmount, .init(amount: 9.99))
    XCTAssertEqual(form.currencyNote, .enterAmount(receipt: "USD", budget: "GBP"))
  }

  /// It comes back when the receipt has no total.
  func testTheAmountOfAFormOpenedInAMonthWithoutABudgetIsLookedUp() async throws {
    let budget = BudgetStub(december: nil, november: "GBP")
    budget.snapshots["2027-01"] = BudgetStub.snapshot("2027-01", "EUR")
    let form = try fields(budget, amountText: "45")
    await fill(form, scan(total: nil, currency: "GBP", date: "2026-11-03"))
    XCTAssertEqual(form.amountText, "45")
    XCTAssertEqual(form.amountState, .foreign("EUR"))
    XCTAssertEqual(budget.queries, ["2026-12", "all", "2026-11"])

    let scanned = try fields(budget, amountText: "45")
    await fill(scanned, scan(total: 11, currency: "GBP", date: "2026-11-03"))
    XCTAssertEqual(scanned.savedAmount, .init(amount: 11))
    XCTAssertEqual(budget.queries.count, 4)
  }

  /// November's budget is known, but not what the 21 are in.
  func testAFailedLookupOfTheTypedAmountsMonthAsksForTheAmount() async throws {
    let budget = BudgetStub(december: nil, november: "GBP")
    budget.snapshots["2027-01"] = BudgetStub.snapshot("2027-01", "EUR")
    budget.loadAllError = URLError(.timedOut)
    let form = try fields(budget)
    form.amountText = "21"
    await fill(form, scan(total: 11, currency: "GBP", date: "2026-11-03"))
    XCTAssertEqual(form.currencyNote, .unchecked("GBP"))
    XCTAssertEqual(form.amountText, "21")
    XCTAssertNil(form.amountCurrency)
    // The next check tries again.
    budget.loadAllError = nil
    form.occurredOn = try day(2026, 9, 30)
    await form.checkBudget()
    XCTAssertEqual(form.savedAmount, .init(amount: 21))
    form.occurredOn = try day(2026, 11, 30)
    await form.checkBudget()
    XCTAssertEqual(form.amountState, .foreign("EUR"))
  }

  /// Nor does the receipt say anything, so January's euros could become pounds.
  func testAFailedLookupIsNotedForAReceiptWithoutACurrency() async throws {
    let budget = BudgetStub(december: nil, november: "GBP")
    budget.snapshots["2027-01"] = BudgetStub.snapshot("2027-01", "EUR")
    budget.loadAllError = URLError(.timedOut)
    let typed = try fields(budget)
    typed.amountText = "21"
    await fill(typed, scan(total: 11, currency: nil, date: "2026-11-03"))
    XCTAssertEqual(typed.currencyNote, .unchecked(nil))
    XCTAssertEqual(typed.amountText, "21")
    XCTAssertNil(typed.amountCurrency)

    let opened = try fields(budget, amountText: "45")
    await fill(opened, scan(total: nil, currency: nil, date: "2026-11-03"))
    XCTAssertEqual(opened.currencyNote, .unchecked(nil))
    XCTAssertEqual(opened.amountText, "")
    XCTAssertNil(opened.savedAmount)
  }

  /// The typed amount's currency is known, but the note is about the receipt.
  func testAFailedLookupNamesNoCurrencyForAReceiptWithoutOne() async throws {
    let budget = BudgetStub(december: "EUR", november: "GBP")
    let form = try fields(budget)
    form.amountText = "21"
    budget.loadError = URLError(.timedOut)
    await fill(form, scan(total: 11, currency: nil, date: "2026-11-03"))
    XCTAssertEqual(form.currencyNote, .unchecked(nil))
    XCTAssertEqual(form.amountState, .foreign("EUR"))
  }

  func testTheTypedAmountsMonthIsOnlyLookedUpWhenNeeded() async throws {
    func queries(typed: Bool, december: String? = nil, date: String) async throws -> [String] {
      let budget = BudgetStub(december: december, november: "GBP")
      let form = try fields(budget)
      if typed { form.amountText = "21" }
      await fill(form, scan(total: 11, currency: "GBP", date: date))
      return budget.queries
    }
    let needed = try await queries(typed: true, date: "2026-11-03")
    XCTAssertEqual(needed, ["2026-12", "all", "2026-11"])
    let notTyped = try await queries(typed: false, date: "2026-11-03")
    XCTAssertEqual(notTyped, ["2026-11"])
    let known = try await queries(typed: true, december: "EUR", date: "2026-11-03")
    XCTAssertEqual(known, ["2026-11"])
    let sameMonth = try await queries(typed: true, date: "2026-12-03")
    XCTAssertEqual(sameMonth, ["2026-12", "all"])
  }

  func testAnUnchangedNumberKeepsItsCurrencyWithoutAnyBudget() async throws {
    for text in ["21", "21.00"] {
      let budget = BudgetStub(december: "EUR", november: "GBP")
      let form = try fields(budget)
      form.amountText = "21"
      await fill(form, scan(total: 11, currency: "GBP"))
      budget.isEmpty = true
      form.occurredOn = try day(2026, 9, 30)
      await form.checkBudget()
      // Changed, and changed back.
      form.amountText = "22"
      form.amountText = text
      budget.isEmpty = false
      form.occurredOn = try day(2026, 11, 30)
      await form.checkBudget()
      XCTAssertEqual(form.amountState, .foreign("EUR"), text)
      form.occurredOn = try day(2026, 12, 28)
      await form.checkBudget()
      XCTAssertEqual(form.savedAmount, .init(amount: 21), text)
    }
  }

  /// The amount the form was opened with comes back, and "45.00" is no other number.
  func testAnOpenedAmountKeepsItsCurrencyWithoutAnyBudget() async throws {
    let budget = BudgetStub(december: "EUR", november: "USD")
    let form = try fields(budget, amountText: "45")
    await fill(form, scan(total: nil, currency: "USD"))
    budget.isEmpty = true
    form.occurredOn = try day(2026, 9, 30)
    await form.checkBudget()
    XCTAssertEqual(form.amountText, "45")
    form.amountText = "45.00"
    budget.isEmpty = false
    form.occurredOn = try day(2026, 11, 30)
    await form.checkBudget()
    XCTAssertEqual(form.amountState, .foreign("EUR"))
    XCTAssertNil(form.savedAmount)
  }

  func testANewNumberWithoutABudgetOrAReceiptCurrencyIsLeftAlone() async throws {
    // Without a scan nothing is asked.
    let unscanned = try fields(BudgetStub(december: "EUR", november: "GBP"))
    unscanned.amountText = "21"
    unscanned.occurredOn = try day(2026, 9, 30)
    unscanned.amountText = "22"
    unscanned.occurredOn = try day(2026, 11, 30)
    await unscanned.checkBudget()
    XCTAssertEqual(unscanned.savedAmount, .init(amount: 22))
    XCTAssertEqual(unscanned.budgetCheckID, 0)

    // The receipt says nothing, so the number is still a correction of the euros.
    let budget = BudgetStub(december: "EUR", november: "GBP")
    let form = try fields(budget)
    form.amountText = "21"
    await fill(form, scan(currency: nil))
    budget.isEmpty = true
    form.occurredOn = try day(2026, 9, 30)
    await form.checkBudget()
    XCTAssertNil(form.currencyNote)
    form.amountText = "22"
    budget.isEmpty = false
    form.occurredOn = try day(2026, 12, 28)
    await form.checkBudget()
    XCTAssertEqual(form.savedAmount, .init(amount: 22))
    form.occurredOn = try day(2026, 11, 30)
    await form.checkBudget()
    XCTAssertEqual(form.amountState, .foreign("EUR"))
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

  // MARK: - Every way through the form

  /// What a user can do in the form. The months are those of the `Budgets`.
  private enum Step: Equatable, CustomStringConvertible {
    case type, typeReceiptTotal, clear
    case month(String)
    /// `month` is the receipt's, or nil for the one on screen.
    case scan(String?, hasTotal: Bool = true, month: String? = nil)
    case instead, rate, yes, no, failedYes

    var description: String {
      switch self {
      case .type: "type"
      case .typeReceiptTotal: "type the receipt's total"
      case .clear: "clear"
      case let .month(month): "go to \(month)"
      case let .scan(currency, hasTotal, month):
        "scan \(currency ?? "no currency")\(hasTotal ? "" : " without total")\(month.map { " of \($0)" } ?? "")"
      case .instead: "enter the amount instead"
      case .rate: "enter a rate"
      case .yes: "Yes"
      case .no: "No"
      case .failedYes: "Yes, which fails"
      }
    }
  }

  /// The number the user put in the field, or opened the form with, and what it
  /// can be in. Nobody knows when `currencies` is empty.
  private struct EnteredNumber {
    let number: Double
    let month: String
    var currencies: Set<String>

    func canBe(in currency: String) -> Bool { currencies.isEmpty || currencies.contains(currency) }
  }

  /// The user's budgets, and the months to go to. One month never has one.
  private struct Budgets {
    let currencies: [String: String]
    let months: [String]

    static let latestInEUR = Budgets(
      currencies: ["2026-12": "EUR", "2026-11": "GBP", "2026-10": "USD", "2026-08": "EUR"],
      months: ["2026-12", "2026-11", "2026-10", "2026-09"]
    )
    static let latestInUSD = Budgets(
      currencies: ["2027-01": "USD", "2026-12": "EUR", "2026-11": "GBP"],
      months: ["2027-01", "2026-12", "2026-11", "2026-09"]
    )
    /// "Yes" changes one of them, and a new month is made from the other.
    static let twoInUSD = Budgets(
      currencies: ["2026-11": "USD", "2026-10": "USD"], months: ["2026-12", "2026-11", "2026-10"]
    )
    static let none = Budgets(currencies: [:], months: ["2026-12", "2026-09"])
  }

  /// The user's side of the form: which currency each number was typed or
  /// printed in. It knows nothing about how the form decides.
  @MainActor
  private struct Walk {
    static let totals = ["EUR": 11.0, "GBP": 12, "USD": 13]

    let budget: BudgetStub
    let form: ExpenseFormFields
    var month: String
    var typed: EnteredNumber?
    /// It can come back.
    var opened: EnteredNumber?
    var receipt: (number: Double?, currency: String?)?
    var count = 0

    /// What the expense is saved in. Nil without any budget.
    var budgetCurrency: String? { budget.budgetMonth(month).flatMap { budget.snapshots[$0]?.currencyCode } }

    /// What the number in the field is in: the month's budget or, without any
    /// budget, the receipt's currency.
    var shown: String? {
      if case let .foreign(code) = form.amountState { return code }
      return budgetCurrency ?? receipt?.currency
    }

    /// Why the form must not be saved like this. Nil when all is well.
    var fault: String? {
      // Without a scan the form has never asked for a rate.
      guard receipt != nil, let saved = form.savedAmount else { return nil }
      let number = saved.foreignAmount ?? saved.amount
      // Without a budget there is no currency it could wrongly be saved in.
      guard let currency = saved.foreignCurrency ?? budgetCurrency else { return nil }
      if let entered = [typed, opened].compactMap({ $0 }).first(where: { $0.number == number }) {
        return entered.canBe(in: currency) ? nil
          : "\(number) was entered in \(entered.currencies.sorted()) and is saved as \(currency)"
      }
      guard let receipt, receipt.number == number else { return "\(number) is saved, and nobody entered it" }
      return receipt.currency == nil || receipt.currency == currency ? nil
        : "\(number) \(receipt.currency ?? "") is saved as \(currency)"
    }
  }

  /// Nil when a step was not possible.
  private func walk(_ steps: [Step], _ budgets: Budgets, from month: String, openedWith start: Double?) async throws -> Walk? {
    let budget = BudgetStub(nil)
    budget.isLoaded = true
    for (month, currency) in budgets.currencies { budget.snapshots[month] = BudgetStub.snapshot(month, currency) }
    let form = ExpenseFormFields(
      amountText: start.map { MoneyInputParser.text(for: $0, locale: english) } ?? "", occurredOn: try firstDay(of: month),
      budget: budget, locale: english
    )
    var walk = Walk(budget: budget, form: form, month: month)
    walk.opened = start.map { .init(number: $0, month: month, currencies: Set([walk.shown].compactMap { $0 })) }
    for step in steps where try await !take(step, &walk) { return nil }
    return walk
  }

  private func firstDay(of month: String) throws -> Date {
    let parts = month.split(separator: "-").compactMap { Int($0) }
    return try day(parts[0], parts[1], 1)
  }

  private func take(_ step: Step, _ walk: inout Walk) async throws -> Bool {
    let form = walk.form
    var isQuestion: Bool { if case .question = form.amountState { true } else { false } }
    var isForeign: Bool { if case .foreign = form.amountState { true } else { false } }
    switch step {
    case .type, .typeReceiptTotal:
      guard !form.isAmountLocked else { return false }
      walk.count += 1
      let total = walk.receipt?.number
      guard step == .type || total != nil else { return false }
      let number = step == .type ? 20 + Double(walk.count) : total ?? 0
      let text = MoneyInputParser.text(for: number, locale: english)
      guard form.amountText != text else { return false }
      form.amountText = text
      // The total of a receipt without a currency is in whatever the budget is in.
      let isUnknown = step == .typeReceiptTotal && walk.receipt?.currency == nil
      walk.typed = .init(number: number, month: walk.month, currencies: isUnknown ? [] : Set([walk.shown].compactMap { $0 }))
    case .clear:
      guard !form.isAmountLocked, !form.amountText.isEmpty else { return false }
      form.amountText = ""
      walk.typed = nil
    case let .month(month):
      guard month != walk.month else { return false }
      form.occurredOn = try firstDay(of: month)
      await form.checkBudget()
      walk.month = month
    case let .scan(currency, hasTotal, month):
      let total = hasTotal ? currency.map { Walk.totals[$0] ?? 0 } ?? 14 : nil
      walk.receipt = (total, currency)
      await fill(form, scan(total: total, currency: currency, date: "\(month ?? walk.month)-01"))
      walk.month = BudgetStub.month(of: form.occurredOn)
    case .instead:
      guard isForeign else { return false }
      form.enterAmountInBudgetCurrency()
      walk.typed = nil
    case .rate:
      guard isForeign else { return false }
      form.exchangeRateText = "0.5"
    case .yes, .failedYes:
      guard isQuestion else { return false }
      if step == .failedYes { walk.budget.patchError = URLError(.timedOut) }
      await form.confirmBudgetCurrency()
      walk.budget.patchError = nil
      // The budget was in the receipt's currency all along, and so were its amounts.
      guard step == .yes, let now = walk.budgetCurrency else { break }
      let changed = walk.budget.budgetMonth(walk.month)
      for entered in [\Walk.typed, \Walk.opened] {
        guard let number = walk[keyPath: entered], !number.currencies.isEmpty,
              walk.budget.budgetMonth(number.month) == changed else { continue }
        walk[keyPath: entered]?.currencies.insert(now)
      }
    case .no:
      guard isQuestion else { return false }
      await form.declineBudgetCurrency()
    }
    return true
  }

  private func fault(
    after steps: [Step], _ budgets: Budgets, from month: String, openedWith start: Double?, isPossible: inout Bool
  ) async throws -> String? {
    guard let walk = try await walk(steps, budgets, from: month, openedWith: start) else {
      isPossible = false
      return nil
    }
    return walk.fault.map {
      "\(month), opened with \(start.map { "\($0)" } ?? "nothing"): \(steps.map(\.description).joined(separator: ", ")): \($0)"
    }
  }

  /// A number typed or scanned in one currency is never saved as another.
  func testNoWayThroughTheFormSavesAnotherCurrency() async throws {
    let steps: [Step] = [
      .type, .typeReceiptTotal, .clear, .instead, .rate, .yes, .no, .failedYes,
      .scan("EUR"), .scan("GBP"), .scan("USD"), .scan(nil), .scan("USD", hasTotal: false), .scan("GBP", month: "2026-11"),
      .scan("EUR", month: "2026-10")
    ]
    var faults: [String] = []

    func explore(_ path: [Step], _ budgets: Budgets, from month: String, openedWith start: Double?) async throws {
      var isPossible = true
      if let fault = try await fault(after: path, budgets, from: month, openedWith: start, isPossible: &isPossible) {
        faults.append(fault)
      } else if isPossible, path.count < 3 {
        for step in steps + budgets.months.map(Step.month) {
          try await explore(path + [step], budgets, from: month, openedWith: start)
        }
      }
    }
    for budgets in [Budgets.latestInEUR, .latestInUSD, .twoInUSD, .none] {
      for month in budgets.months {
        for start in [nil, 45] as [Double?] { try await explore([], budgets, from: month, openedWith: start) }
      }
    }
    XCTAssertTrue(faults.isEmpty, "\(faults.count) ways:\n" + faults.prefix(20).joined(separator: "\n"))
  }

  /// Longer ways that once did.
  func testKnownLongWaysThroughTheFormSaveNoOtherCurrency() async throws {
    let ways: [(from: (month: String, start: Double?), steps: [Step])] = [
      // The receipt's total came back after "Enter the amount in EUR instead".
      (("2026-12", nil), [.scan("USD"), .instead, .month("2026-09"), .month("2026-12")]),
      (("2026-12", nil), [.scan("USD"), .instead, .month("2026-10"), .month("2026-11")]),
      // So did the amount the form was opened with.
      (("2026-12", 45), [.scan("USD", hasTotal: false), .instead, .month("2026-09"), .month("2026-11")]),
      // A failed "Yes" made the planner forget what the amount was in.
      (("2026-10", nil), [.type, .scan("EUR"), .failedYes, .month("2026-11")]),
      (("2026-10", 45), [.scan("EUR", hasTotal: false), .failedYes, .month("2026-12")]),
      // The number typed in September was taken for the receipt's.
      (("2026-12", nil), [.type, .scan("GBP"), .month("2026-09"), .type, .month("2026-12")]),
      (("2026-12", nil), [.type, .scan("GBP"), .month("2026-09"), .typeReceiptTotal, .month("2026-12")]),
      (("2026-12", nil), [.type, .scan("GBP"), .month("2026-09"), .type, .scan("EUR", month: "2026-12"), .month("2026-12")]),
      (("2026-12", nil), [.type, .scan("GBP"), .month("2026-09"), .type, .month("2026-10"), .month("2026-12")]),
      // Euros that happen to be the receipt's number of dollars.
      (("2026-12", nil), [.type, .scan("USD"), .typeReceiptTotal, .month("2026-08"), .month("2026-10")])
    ]
    // A failed "Yes" in September is about January's budget, the latest.
    let waysToJanuary: [(from: (month: String, start: Double?), steps: [Step])] = [
      (("2027-01", nil), [.type, .month("2026-09"), .scan("EUR"), .failedYes, .month("2026-12")]),
      (("2027-01", nil), [.type, .scan("EUR", month: "2026-09"), .failedYes, .month("2026-12")]),
      (("2027-01", nil), [.type, .scan("EUR", month: "2026-09"), .failedYes, .scan("GBP", month: "2026-11")]),
      (("2027-01", nil), [.type, .scan("EUR", month: "2026-09"), .failedYes, .no, .month("2026-12")]),
      (("2027-01", 45), [.scan("EUR", hasTotal: false, month: "2026-09"), .failedYes, .month("2026-12")])
    ]
    for (budgets, ways) in [(Budgets.latestInEUR, ways), (.latestInUSD, waysToJanuary)] {
      for way in ways {
        var isPossible = true
        let fault = try await fault(
          after: way.steps, budgets, from: way.from.month, openedWith: way.from.start, isPossible: &isPossible
        )
        XCTAssertNil(fault)
        XCTAssertTrue(isPossible, "\(way.steps)")
      }
    }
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

  /// After a failed "Yes" and a failed reload nobody knows what the budget is in.
  func testAnUnknownBudgetAfterAFailedYesAsksForNoRate() async throws {
    let budget = BudgetStub(december: "USD", november: "GBP")
    let form = try fields(budget)
    form.amountText = "21"
    await fill(form, scan())
    budget.patchError = URLError(.timedOut)
    await form.confirmBudgetCurrency()
    budget.loadError = URLError(.timedOut)
    await form.declineBudgetCurrency()
    XCTAssertEqual(form.amountState, .budget)
    XCTAssertEqual(form.currencyNote, .unchecked("EUR"))
    XCTAssertEqual(form.savedAmount, .init(amount: 21))
    // In another month it is what it was typed in: dollars.
    budget.loadError = nil
    form.occurredOn = try day(2026, 11, 30)
    await form.checkBudget()
    XCTAssertEqual(form.amountState, .foreign("USD"))

    // Typed after the failure, when the budget was in euros already.
    let changed = BudgetStub(december: "USD", november: "EUR")
    let blank = try fields(changed)
    await fill(blank, scan())
    changed.losesAnswer = true
    await blank.confirmBudgetCurrency()
    changed.loadError = URLError(.timedOut)
    await blank.declineBudgetCurrency()
    blank.amountText = "21"
    changed.loadError = nil
    blank.occurredOn = try day(2026, 11, 30)
    await blank.checkBudget()
    XCTAssertEqual(blank.savedAmount, .init(amount: 21))
  }
}

/// Budgets by month, behind the same load and change that the planner uses.
@MainActor
private final class BudgetStub: ReceiptBudgetProviding, BudgetSnapshotServicing {
  nonisolated deinit {}

  var snapshots: [String: BudgetSnapshotResponse] = [:]
  /// The planner has the budgets, and knows their currencies without asking.
  var isLoaded = false
  /// The server has no budget at all. The planner still knows those it loaded.
  var isEmpty = false
  var loadError: (any Error)?
  /// Only the request for all budgets fails.
  var loadAllError: (any Error)?
  var patchError: (any Error)?
  /// The change is stored, but the app never hears of it.
  var losesAnswer = false
  /// After a failed change the planner does not trust what it knew.
  private var forgotten: Set<String> = []
  private(set) var patches: [BudgetSnapshotRequest] = []
  /// The months that were asked for, or "all".
  private(set) var queries: [String] = []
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

  func getSnapshots(year: Int?, month: Int?) async throws -> [BudgetSnapshotResponse] {
    if hold { await withCheckedContinuation { held.append($0) } }
    queries.append(year.flatMap { year in month.map { String(format: "%04d-%02d", year, $0) } } ?? "all")
    if let loadError { throw loadError }
    if isEmpty { return [] }
    guard let year, let month else {
      if let loadAllError { throw loadAllError }
      return Array(snapshots.values)
    }
    return snapshots[String(format: "%04d-%02d", year, month)].map { [$0] } ?? []
  }

  /// The month whose budget an expense is saved under: the server makes a missing
  /// one from the latest.
  func budgetMonth(_ month: String) -> String? {
    snapshots[month] == nil ? snapshots.keys.max() : month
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
    let month = Self.month(of: date)
    return isLoaded && !forgotten.contains(month) ? snapshots[month]?.currencyCode : nil
  }

  static func month(of date: Date) -> String {
    let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month], from: date)
    return String(format: "%04d-%02d", parts.year ?? 0, parts.month ?? 0)
  }

  func lookUpBudgetCurrency(on date: Date, fresh _: Bool) async throws -> String? {
    let currency = try await MonthBudget(service: self).snapshot(on: date)?.currencyCode
    budgetMonth(Self.month(of: date)).map { _ = forgotten.remove($0) }
    return currency
  }

  func changeBudgetCurrency(on date: Date, to currency: String) async throws -> String? {
    do {
      let now = try await MonthBudget(service: self).changeCurrency(on: date, to: currency)?.currencyCode
      budgetMonth(Self.month(of: date)).map { _ = forgotten.remove($0) }
      return now
    } catch {
      budgetMonth(Self.month(of: date)).map { _ = forgotten.insert($0) }
      throw error
    }
  }
}
