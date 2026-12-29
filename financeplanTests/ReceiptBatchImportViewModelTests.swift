import Foundation
import StockPlanShared
import UIKit
import XCTest

@testable import financeplan

/// Several receipts at once: what each expense is saved with, and in which
/// currency. Amounts on screen stay in the receipt's currency, and are
/// converted once, when they are sent.
@MainActor
final class ReceiptBatchImportViewModelTests: XCTestCase {
  nonisolated deinit {}

  private let english = Locale(identifier: "en_US")
  private let portuguese = Locale(identifier: "pt_PT")
  private let snacks = ExpenseCategoryResponse(id: "c1", name: "Snacks", pillar: .fun)
  private let other = ExpenseCategoryResponse(id: "c2", name: "Other")
  private let past = ReceiptSuggestion(pillar: .fun, categoryId: "c1", categoryName: "Snacks", basis: "history")

  private func draft(
    _ merchant: String? = "Shop", total: Double? = 12.5, currency: String? = "EUR", date: String? = "2026-12-01",
    taxId: String? = nil, items: [ReceiptLineItem] = []
  ) -> ReceiptDraft {
    ReceiptDraft(
      merchant: merchant, total: total, currency: currency, date: date, taxId: taxId, lineItems: items,
      confidence: 1, source: .ocr, rawPayload: "B:999999990"
    )
  }

  /// A model that has read these receipts and checked their budgets.
  private func model(
    _ drafts: [ReceiptDraft], budget: BudgetStub, server: ServerStub = ServerStub(), suggestion: ReceiptSuggestion? = nil,
    pillars: [BudgetPillar] = BudgetPillar.allCases, locale: Locale? = nil, timeZone: TimeZone = .current, now: Date = .now
  ) async -> ReceiptBatchImportViewModel {
    server.results = drafts.map { ReceiptDraftResponse(recognized: true, draft: $0, suggestion: suggestion) }
    let model = ReceiptBatchImportViewModel(
      client: server, budget: budget, pillars: pillars, categories: [snacks, other], locale: locale ?? english,
      timeZone: timeZone, now: { now }
    )
    await model.scan([ScreenshotUploadImage(data: Data("photo".utf8))])
    await model.checkBudgets()
    XCTAssertEqual(model.entries.count, drafts.count)
    return model
  }

  private func day(_ year: Int, _ month: Int, _ day: Int, hour: Int = 12, in zone: TimeZone = .current) throws -> Date {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = zone
    return try XCTUnwrap(calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour)))
  }

  // MARK: - Identity

  func testIdentity() {
    XCTAssertEqual(ReceiptBatchImportViewModel.identity(for: draft(taxId: "500000001")), "500000001|2026-12-01|12.5")
    XCTAssertEqual(ReceiptBatchImportViewModel.identity(for: draft(" Corner SHOP ")), "corner shop|2026-12-01|12.5")
    XCTAssertEqual(ReceiptBatchImportViewModel.identity(for: draft(taxId: " ")), "shop|2026-12-01|12.5")
    XCTAssertNil(ReceiptBatchImportViewModel.identity(for: draft(nil)))
    XCTAssertNil(ReceiptBatchImportViewModel.identity(for: draft("  ", taxId: "")))
    // A name alone does not tell two receipts of one shop apart. A tax ID keeps
    // the identity that imported receipts have.
    XCTAssertNil(ReceiptBatchImportViewModel.identity(for: draft(date: nil)))
    XCTAssertNil(ReceiptBatchImportViewModel.identity(for: draft(date: " ")))
    XCTAssertNil(ReceiptBatchImportViewModel.identity(for: draft(total: nil)))
    XCTAssertEqual(ReceiptBatchImportViewModel.identity(for: draft(total: nil, date: nil, taxId: "500000001")), "500000001||")
  }

  func testTwoReceiptsOfOneShopWithoutDateAndTotalAreBothSaved() async {
    let server = ServerStub()
    let model = await model(
      [draft(total: nil, date: nil), draft(total: nil, date: nil)], budget: BudgetStub(["2026-12": "EUR"]), server: server
    )
    for index in 0 ... 1 { model.entries[index].lines[0].amount = "3" }
    await model.commit()
    XCTAssertEqual(server.saved.count, 2)
  }

  // MARK: - Repeats

  /// Without an identity the server compares date, amount and title, also within
  /// one batch.
  func testARepeatedLineWithoutIdentityIsNotLost() async {
    let beer = ReceiptLineItem(description: "Beer", amount: 2)
    let server = ServerStub()
    let model = await model(
      [draft(nil, total: 6, items: [beer, ReceiptLineItem(description: "BEER ", amount: 2), beer]), draft(nil), draft(nil)],
      budget: BudgetStub(["2026-12": "EUR"]), server: server
    )
    await model.commit()
    XCTAssertEqual(server.saved.count, 5)
    let ids = server.sent.map(\.externalId)
    XCTAssertEqual(ids.map { $0 == nil }, [true, false, false, true, false], "Only the repeats have one")
    XCTAssertEqual(ids[2], "\(model.entries[0].id.uuidString)#2")
    XCTAssertTrue(ids.compactMap(\.self).allSatisfy { $0.count <= 255 })

    // Sent again after a lost answer: the same expenses.
    await model.commit()
    XCTAssertEqual(server.sent.map(\.externalId), ids)
    XCTAssertEqual(server.saved.count, 5)
  }

  func testOnlySelectedLinesThatTheServerTakesForTheSameAreRepeats() async throws {
    let server = ServerStub()
    let model = await model(
      [draft(nil), draft(nil), draft(nil), draft(nil)], budget: BudgetStub(["2026-12": "EUR"]), server: server
    )
    model.entries[0].lines[0].isIncluded = false
    model.entries[2].occurredOn = try day(2026, 12, 2)
    model.entries[3].lines[0].amount = "12.51"
    await model.commit()
    XCTAssertEqual(server.sent.map(\.externalId), [nil, nil, nil])
    XCTAssertEqual(server.saved.count, 3)
  }

  func testAReceiptPhotographedTwiceIsSkippedAndTheUserIsTold() async {
    let server = ServerStub()
    let model = await model([draft(), draft(), draft("Other")], budget: BudgetStub(["2026-12": "EUR"]), server: server)
    XCTAssertEqual(model.entries.map(model.isRepeated), [false, true, false])
    server.answer = ReceiptImportCommitResponse(imported: 2, skipped: 1, failed: 0)
    await model.commit()
    XCTAssertEqual(server.saved.count, 2)
    XCTAssertEqual(model.commitSummary, "Added 2 expenses. 1 was skipped, because its receipt was scanned twice.")

    // With the first one deselected, the second is saved.
    model.entries[0].lines[0].isIncluded = false
    XCTAssertEqual(model.entries.map(model.isRepeated), [false, false, false])
  }

  func testTwoReceiptsWithoutTaxIDBothCommit() async {
    let server = ServerStub()
    let model = await model([draft("Bakery"), draft("Butcher")], budget: BudgetStub(["2026-12": "EUR"]), server: server)
    await model.commit()
    let ids = server.sent.compactMap(\.externalId)
    XCTAssertEqual(ids, ["bakery|2026-12-01|12.5", "butcher|2026-12-01|12.5"])
    XCTAssertTrue(model.didCommit)
  }

  /// The identity is the receipt's, whatever the user changes before adding it.
  func testAnEditedReceiptKeepsItsIdentity() async throws {
    let server = ServerStub()
    let model = await model([draft(taxId: "500000001")], budget: BudgetStub(["2026-12": "EUR"]), server: server)
    model.entries[0].occurredOn = try day(2026, 12, 3)
    model.entries[0].lines[0].title = "Lunch"
    model.entries[0].lines[0].amount = "11"
    await model.commit()
    XCTAssertEqual(server.sent.map(\.externalId), ["500000001|2026-12-01|12.5"])
    XCTAssertEqual(server.sent.map(\.expense.amount), [11])
  }

  // MARK: - Pillar and category

  private let items = [ReceiptLineItem(description: "Milk", amount: 2.5), ReceiptLineItem(description: "TV", amount: 10)]

  func testSuggestionAppliesToEveryLine() async {
    let server = ServerStub()
    let model = await model(
      [draft(items: items)], budget: BudgetStub(["2026-12": "EUR"]), server: server, suggestion: past
    )
    XCTAssertEqual(model.entries[0].lines.map(\.pillar), [.fun, .fun])
    XCTAssertEqual(model.entries[0].lines.map(\.categoryId), ["c1", "c1"])

    model.entries[0].lines[1].setPillar(.futureYou, categories: model.categories)
    model.entries[0].lines[1].categoryId = "c2"
    await model.commit()
    XCTAssertEqual(server.sent.map(\.expense.pillar), [.fun, .futureYou])
    XCTAssertEqual(server.sent.map(\.expense.categoryId), ["c1", "c2"])
    XCTAssertEqual(server.sent.map(\.expense.title), ["Milk", "TV"])
  }

  func testASuggestionThatCannotBeShownIsIgnored() async {
    let budget = BudgetStub(["2026-12": "EUR"])
    let pets = await model(
      [draft()], budget: budget, suggestion: ReceiptSuggestion(pillar: "petCare", categoryId: "c2", basis: "history")
    )
    XCTAssertEqual(pets.entries[0].lines[0].pillar, .fundamentals)
    XCTAssertNil(pets.entries[0].lines[0].categoryId)

    // The category is of another pillar, or was deleted.
    for id in ["c1", "gone"] {
      let model = await model(
        [draft()], budget: budget, suggestion: ReceiptSuggestion(pillar: .futureYou, categoryId: id, basis: "model")
      )
      XCTAssertEqual(model.entries[0].lines[0].pillar, .futureYou)
      XCTAssertNil(model.entries[0].lines[0].categoryId, id)
    }
  }

  func testChangingThePillarClearsACategoryThatNoLongerFits() {
    var line = ReceiptExpenseLine(title: "Milk", amount: "2", pillar: .fun, categoryId: "c1", externalId: nil)
    XCTAssertEqual([snacks, other].fitting(.fun).map(\.id), ["c1", "c2"])
    XCTAssertEqual([snacks, other].fitting(.fundamentals).map(\.id), ["c2"])
    line.setPillar(.fundamentals, categories: [snacks, other])
    XCTAssertNil(line.categoryId)
    line.categoryId = "c2"
    line.setPillar(.futureYou, categories: [snacks, other])
    XCTAssertEqual(line.categoryId, "c2")
  }

  // MARK: - Date

  func testEditedDateIsCommitted() async throws {
    let server = ServerStub()
    let model = await model([draft()], budget: BudgetStub(["2026-12": "EUR"]), server: server)
    XCTAssertEqual(model.entries[0].occurredOn, try day(2026, 12, 1))
    model.entries[0].occurredOn = try day(2026, 12, 9)
    await model.commit()
    XCTAssertEqual(server.sent.map(\.expense.occurredOn), ["2026-12-09"])
    XCTAssertEqual(server.sent.first?.expense.receiptMetadata?.issuedOn, "2026-12-01")
  }

  func testAReceiptWithoutADateIsToday() async throws {
    let server = ServerStub()
    let now = try day(2026, 12, 29)
    let model = await model(
      [draft(date: nil), draft("B", date: "01/12/26")], budget: BudgetStub(["2026-12": "EUR"]), server: server, now: now
    )
    XCTAssertEqual(model.entries.map(\.occurredOn), [now, now])
    await model.commit()
    XCTAssertEqual(server.sent.map(\.expense.occurredOn), ["2026-12-29", "2026-12-29"])
  }

  func testDatesInSaoPaulo() async throws {
    let zone = try XCTUnwrap(TimeZone(identifier: "America/Sao_Paulo"))
    let server = ServerStub()
    // 23:00 on the 31st there is the 1st of January in UTC.
    let now = try day(2026, 12, 31, hour: 23, in: zone)
    let model = await model(
      [draft(date: "2026-12-28"), draft("B", date: nil)], budget: BudgetStub(["2026-12": "EUR"], timeZone: zone),
      server: server, timeZone: zone, now: now
    )
    XCTAssertEqual(model.entries[0].occurredOn, try day(2026, 12, 28, in: zone))
    await model.commit()
    XCTAssertEqual(server.sent.map(\.expense.occurredOn), ["2026-12-28", "2026-12-31"])
  }

  // MARK: - "Is your budget in EUR?"

  func testUSDBudgetIsAskedOnce() async {
    let budget = BudgetStub(["2026-11": "USD", "2026-12": "USD"])
    let server = ServerStub()
    let model = await model(
      [draft("A"), draft("B"), draft("C", date: "2026-11-20"), draft("D", currency: "USD")], budget: budget, server: server
    )
    XCTAssertEqual(model.question, "EUR")
    await model.commit()
    XCTAssertNotNil(model.errorMessage)
    XCTAssertEqual(server.commits, 0)

    await model.confirmBudgetCurrency()
    XCTAssertNil(model.question)
    XCTAssertEqual(budget.changes, ["2026-12 EUR", "2026-11 EUR"])
    // The dollars are foreign now.
    XCTAssertEqual(model.entries.map(\.foreignCurrency), [nil, nil, nil, "USD"])
    model.entries[3].exchangeRateText = "0.9"
    await model.commit()
    XCTAssertEqual(server.sent.map(\.expense.amount), [12.5, 12.5, 12.5, 11.25])
    XCTAssertEqual(server.sent.map(\.expense.foreignCurrency), [nil, nil, nil, "USD"])
  }

  /// Not before all months are known, or it would come back for the last one.
  func testTheQuestionWaitsForEveryMonth() async throws {
    let budget = BudgetStub(["2026-11": "USD", "2026-12": "USD"])
    let model = await model([draft("A"), draft("B")], budget: budget)
    model.entries[1].occurredOn = try day(2026, 11, 5)
    XCTAssertNil(model.question)
    await model.checkBudgets()
    XCTAssertEqual(model.question, "EUR")
    XCTAssertEqual(model.questionMonths.count, 2)
  }

  /// October has no budget: the server makes it in the currency of the latest one,
  /// so a Yes changes that.
  func testAYesForAMonthWithoutABudgetChangesTheLatestOne() async {
    let budget = BudgetStub(["2026-12": "USD"])
    let server = ServerStub()
    let model = await model(
      [draft("A", total: 10, date: "2026-10-02"), draft("B", total: 20, currency: "USD")], budget: budget, server: server
    )
    XCTAssertEqual(model.question, "EUR")
    await model.confirmBudgetCurrency()
    XCTAssertNil(model.question)
    XCTAssertEqual(budget.lookups.last, "2026-12 fresh")
    XCTAssertEqual(model.entries.map(\.foreignCurrency), [nil, "USD"])
    await model.commit()
    XCTAssertEqual(server.commits, 0, "20 dollars were saved as 20 euros")
    model.entries[1].exchangeRateText = "0.9"
    await model.commit()
    XCTAssertEqual(server.sent.map(\.expense.amount), [10, 18])
  }

  func testMonthsThatShareABudgetAreChangedOnce() async {
    let budget = BudgetStub(["2026-12": "USD"])
    let model = await model([draft("A", date: "2026-10-02"), draft("B", date: "2026-11-02"), draft("C")], budget: budget)
    await model.confirmBudgetCurrency()
    XCTAssertNil(model.question)
    XCTAssertEqual(budget.changes, ["2026-10 EUR"])
  }

  /// Also when the other budgets cannot be looked up after the change.
  func testCommitLooksUpWhatAYesMayHaveChanged() async {
    let budget = BudgetStub(["2026-12": "USD"])
    let server = ServerStub()
    let model = await model(
      [draft("A", total: 10, date: "2026-10-02"), draft("B", total: 20, currency: "USD")], budget: budget, server: server
    )
    budget.failsFreshLookup = true
    await model.confirmBudgetCurrency()
    await model.commit()
    XCTAssertEqual(server.commits, 0)
    XCTAssertEqual(model.currencyState(of: model.entries[1]), .unchecked)
    budget.failsFreshLookup = false
    await model.commit()
    XCTAssertEqual(server.commits, 0)
    XCTAssertEqual(model.entries[1].foreignCurrency, "USD")
  }

  func testAFailedYesMakesTheOtherMonthsUncertain() async {
    let budget = BudgetStub(["2026-12": "USD"])
    let server = ServerStub()
    let model = await model(
      [draft("A", total: 10, date: "2026-10-02"), draft("B", total: 20, currency: "USD")], budget: budget, server: server
    )
    budget.failingMonth = "2026-10"
    await model.confirmBudgetCurrency()
    XCTAssertEqual(model.question, "EUR")
    // The change is stored late, after the lookups that followed it.
    budget.currencies["2026-12"] = "EUR"
    model.entries[0].lines[0].isIncluded = false
    await model.commit()
    XCTAssertEqual(server.commits, 0, "20 dollars were saved as 20 euros")
    XCTAssertEqual(model.entries[1].foreignCurrency, "USD")
  }

  /// Also a month that was looked up after the failure: the change can be stored
  /// later still.
  func testCommitLooksUpAMonthSeenAfterAFailedYes() async {
    let budget = BudgetStub(["2026-09": "USD"])
    let server = ServerStub()
    let model = await model([draft("A", total: 10, currency: "GBP")], budget: budget, server: server)
    budget.failingMonth = "2026-12"
    await model.confirmBudgetCurrency()
    XCTAssertTrue(model.didAnswerFail)
    let receipt = draft("B", total: 10, currency: "USD", date: "2026-09-10")
    server.results = [ReceiptDraftResponse(recognized: true, draft: receipt)]
    await asInTheSheet(model) { await model.scan([ScreenshotUploadImage(data: Data("photo".utf8))]) }
    XCTAssertEqual(model.currencyState(of: model.entries[1]), .asIs)
    budget.currencies["2026-09"] = "GBP"
    await model.commit()
    XCTAssertEqual(server.commits, 0, "10 dollars were saved as 10 pounds")
    XCTAssertEqual(model.entries[1].foreignCurrency, "USD")

    // Every time, and each month once.
    model.entries[1].exchangeRateText = "0.8"
    let lookups = budget.lookups.count
    await model.commit()
    XCTAssertEqual(budget.lookups.dropFirst(lookups).sorted(), ["2026-09 fresh", "2026-12 fresh"])
    XCTAssertEqual(server.sent.map(\.expense.amount), [10, 8])
  }

  /// The date moves while a Yes is being saved, and the answer about the new
  /// month is from before it.
  func testALookupFromBeforeAYesIsDropped() async throws {
    let budget = BudgetStub(["2026-12": "USD"])
    let model = await model([draft("A", date: "2026-10-02"), draft("B", currency: "USD")], budget: budget)
    let november = try day(2026, 11, 5)
    var check: Task<Void, Never>?
    budget.heldMonth = "2026-11"
    budget.failsFreshLookup = true
    budget.duringChange = {
      model.entries[1].occurredOn = november
      check = Task { await model.checkBudgets() }
      for _ in 0 ..< 10_000 where budget.held == nil { await Task.yield() }
    }
    await model.confirmBudgetCurrency()
    XCTAssertNotNil(budget.held)
    budget.held?.resume()
    await check?.value
    XCTAssertEqual(model.currencyState(of: model.entries[1]), .unchecked)
    budget.failsFreshLookup = false
    await model.commit()
    XCTAssertEqual(model.entries[1].foreignCurrency, "USD")
  }

  /// Not on the screen during the Yes, so it is looked up when it comes back.
  func testAReceiptSelectedAgainAfterAYesIsLookedUpAgain() async {
    let budget = BudgetStub(["2026-12": "USD"])
    let model = await model([draft("A", date: "2026-10-02"), draft("B", currency: "USD")], budget: budget)
    model.entries[1].lines[0].isIncluded = false
    await model.confirmBudgetCurrency()
    await asInTheSheet(model) { model.entries[1].lines[0].isIncluded = true }
    XCTAssertEqual(model.currencyState(of: model.entries[1]), .foreign("USD"))
  }

  func testNoMakesTheReceiptsForeign() async throws {
    let budget = BudgetStub(["2026-11": "USD", "2026-12": "USD"])
    let server = ServerStub()
    let model = await model([draft("A", total: 10), draft("B", total: 20)], budget: budget, server: server)
    await model.declineBudgetCurrency()
    XCTAssertNil(model.question)
    XCTAssertEqual(budget.changes, [])
    XCTAssertEqual(model.entries.map(\.foreignCurrency), ["EUR", "EUR"])

    // The answer holds for another month of the batch.
    model.entries[1].occurredOn = try day(2026, 11, 5)
    await model.checkBudgets()
    XCTAssertNil(model.question)

    model.entries[0].exchangeRateText = "1.1"
    await model.commit()
    XCTAssertEqual(server.commits, 0)
    model.entries[1].exchangeRateText = "1.2"
    await model.commit()
    XCTAssertEqual(server.sent.map(\.expense.amount), [11, 24])
    XCTAssertEqual(server.sent.map(\.expense.foreignAmount), [10, 20])
  }

  /// A Yes changes the months it was asked about. Another one is asked about first.
  func testAYesIsNotForMonthsThatCameLater() async throws {
    let budget = BudgetStub(["2026-11": "USD", "2026-12": "USD"])
    let model = await model([draft()], budget: budget)
    await model.confirmBudgetCurrency()
    model.entries[0].occurredOn = try day(2026, 11, 5)
    await model.checkBudgets()
    XCTAssertEqual(model.question, "EUR")
    XCTAssertEqual(budget.changes, ["2026-12 EUR"])
  }

  func testAFailedYesKeepsTheQuestionOpen() async {
    let budget = BudgetStub(["2026-11": "USD", "2026-12": "USD"])
    let server = ServerStub()
    let model = await model([draft("A"), draft("B", date: "2026-11-20")], budget: budget, server: server)
    budget.failingMonth = "2026-11"
    await model.confirmBudgetCurrency()
    XCTAssertEqual(model.question, "EUR")
    XCTAssertTrue(model.didAnswerFail)
    // December was changed, and the sheet says so.
    XCTAssertEqual(model.changedMonths.count, 1)
    XCTAssertEqual(budget.currencies["2026-12"], "EUR")
    await model.commit()
    XCTAssertEqual(server.commits, 0)

    budget.failingMonth = nil
    await model.confirmBudgetCurrency()
    XCTAssertNil(model.question)
    XCTAssertFalse(model.didAnswerFail)
    XCTAssertEqual(model.changedMonths, [])
    XCTAssertEqual(budget.changes, ["2026-12 EUR", "2026-11 EUR", "2026-11 EUR"])
    await model.commit()
    XCTAssertEqual(server.sent.map(\.expense.amount), [12.5, 12.5])
    XCTAssertEqual(server.sent.map(\.expense.foreignCurrency), [nil, nil])
  }

  /// The change can have been saved although its answer never came.
  func testNoAfterAFailedYesLooksAgain() async {
    let budget = BudgetStub(["2026-12": "USD"])
    let model = await model([draft()], budget: budget)
    budget.failingMonth = "2026-12"
    budget.savesFailedChange = true
    await model.confirmBudgetCurrency()
    XCTAssertEqual(model.question, "EUR")
    await model.declineBudgetCurrency()
    XCTAssertEqual(budget.lookups.last, "2026-12 fresh")
    XCTAssertNil(model.question)
    XCTAssertNil(model.entries[0].foreignCurrency)
  }

  /// Also for a receipt the question was not about.
  func testCommitLooksAgainAfterAFailedYes() async {
    let budget = BudgetStub(["2026-12": "USD"])
    let server = ServerStub()
    let model = await model([draft("A"), draft("B", currency: "USD")], budget: budget, server: server)
    budget.failingMonth = "2026-12"
    budget.savesFailedChange = true
    await model.confirmBudgetCurrency()
    model.entries[0].lines[0].isIncluded = false
    await model.commit()
    XCTAssertEqual(server.commits, 0, "Dollars were sent to a budget in euros")
    XCTAssertEqual(model.entries[1].foreignCurrency, "USD")
  }

  func testADeselectedReceiptAsksNothing() async {
    let budget = BudgetStub(["2026-11": "USD", "2026-12": "EUR"])
    let server = ServerStub()
    let model = await model([draft("A", date: "2026-11-20"), draft("B")], budget: budget, server: server)
    XCTAssertEqual(model.question, "EUR")
    model.entries[0].lines[0].isIncluded = false
    XCTAssertNil(model.question)
    await model.commit()
    XCTAssertEqual(server.sent.map(\.expense.title), ["B"])
    XCTAssertEqual(budget.changes, [])
  }

  // MARK: - Receipts in another currency

  func testForeignReceiptNeedsRate() async {
    let server = ServerStub()
    let model = await model([draft(total: 10, currency: "USD")], budget: BudgetStub(["2026-12": "EUR"]), server: server)
    XCTAssertEqual(model.entries[0].foreignCurrency, "USD")
    for text in ["", "0", "-1", "abc"] {
      model.entries[0].exchangeRateText = text
      await model.commit()
      XCTAssertNotNil(model.errorMessage, text)
      XCTAssertEqual(server.commits, 0, text)
    }
    model.entries[0].exchangeRateText = "0.9"
    XCTAssertEqual(model.convertedTotal(of: model.entries[0]), 9)
    await model.commit()
    let expense = server.sent.first?.expense
    XCTAssertEqual(expense?.amount, 9)
    XCTAssertEqual(expense?.foreignAmount, 10)
    XCTAssertEqual(expense?.foreignCurrency, "USD")
    XCTAssertEqual(expense?.exchangeRate, 0.9)
    XCTAssertEqual(expense?.receiptMetadata?.total, 10)
  }

  /// It would cover the amount that is saved.
  func testAnErrorGoesAwayWhenTheUserActsOnIt() async {
    let model = await model([draft(currency: "USD")], budget: BudgetStub(["2026-12": "EUR"]))
    await model.commit()
    XCTAssertNotNil(model.errorMessage)
    model.entries[0].exchangeRateText = "0.9"
    XCTAssertNil(model.errorMessage)

    let asked = await self.model([draft()], budget: BudgetStub(["2026-12": "USD"]))
    await asked.commit()
    XCTAssertNotNil(asked.errorMessage)
    await asked.confirmBudgetCurrency()
    XCTAssertNil(asked.errorMessage)
    let declined = await self.model([draft()], budget: BudgetStub(["2026-12": "USD"]))
    await declined.commit()
    await declined.declineBudgetCurrency()
    XCTAssertNil(declined.errorMessage)
  }

  /// A budget that was looked up says nothing about the camera.
  func testALookupLeavesAnErrorThatIsStillTrue() async throws {
    let model = await model(
      [draft(currency: "USD")], budget: BudgetStub(["2026-11": "GBP", "2026-12": "EUR"])
    )
    model.entries[0].occurredOn = try day(2026, 11, 5)
    model.cameraFailed()
    let message = try XCTUnwrap(model.errorMessage)
    await model.checkBudgets()
    XCTAssertEqual(model.entries[0].budgetCurrency, "GBP")
    XCTAssertEqual(model.errorMessage, message)
  }

  /// The sheet's own lookup can be answered after the one that stopped the commit.
  func testALateLookupTakesBackTheErrorOfAFailedOne() async throws {
    for isAnotherMonthUnknown in [false, true] {
      let budget = BudgetStub(["2026-12": "EUR"])
      let model = await model([draft("A"), draft("B")], budget: budget)
      model.entries[0].occurredOn = try day(2026, 11, 5)
      if isAnotherMonthUnknown { model.entries[1].occurredOn = try day(2026, 10, 5) }
      budget.heldMonth = "2026-11"
      let check = Task { await model.checkBudgets() }
      for _ in 0 ..< 10_000 where budget.held == nil { await Task.yield() }
      let held = try XCTUnwrap(budget.held)

      budget.failsLookup = true
      await model.commit()
      let message = try XCTUnwrap(model.errorMessage)
      held.resume()
      await check.value
      XCTAssertEqual(model.errorMessage, isAnotherMonthUnknown ? message : nil)
    }
  }

  func testEveryLineOfAForeignReceiptIsConverted() async {
    let server = ServerStub()
    let model = await model(
      [draft(currency: "USD", items: items)], budget: BudgetStub(["2026-12": "EUR"]), server: server
    )
    // Edited: still in the receipt's dollars.
    model.entries[0].lines[0].amount = "1.35"
    model.entries[0].exchangeRateText = "0.9"
    XCTAssertEqual(model.convertedTotal(of: model.entries[0]), 10.22)
    await model.commit()
    XCTAssertEqual(server.sent.map(\.expense.foreignAmount), [1.35, 10])
    XCTAssertEqual(server.sent.map(\.expense.amount), [1.22, 9], "1.215 is rounded up")
    XCTAssertEqual(server.sent.map(\.externalId), ["shop|2026-12-01|12.5#0", "shop|2026-12-01|12.5#1"])
  }

  func testConversionIsRoundedInDecimal() {
    XCTAssertEqual(ReceiptCurrencyCheck.converted(1.005, at: 1), 1.01)
    XCTAssertEqual(ReceiptCurrencyCheck.converted(15.03, at: 0.9), 13.53)
    XCTAssertNil(ReceiptCurrencyCheck.converted(.infinity, at: 1))
  }

  /// One cent of a currency can be nothing in another.
  func testAnAmountThatConvertsToNothingIsNotSent() async {
    let server = ServerStub()
    let model = await model([draft(total: 1, currency: "JPY")], budget: BudgetStub(["2026-12": "EUR"]), server: server)
    model.entries[0].exchangeRateText = "0.001"
    await model.commit()
    XCTAssertNotNil(model.errorMessage)
    XCTAssertEqual(server.commits, 0)
  }

  func testTwoMonthsWithBudgetsInDifferentCurrencies() async {
    let server = ServerStub()
    let model = await model(
      [draft("A", total: 10), draft("B", total: 10, date: "2026-11-20")],
      budget: BudgetStub(["2026-11": "GBP", "2026-12": "EUR"]), server: server
    )
    XCTAssertNil(model.question)
    XCTAssertEqual(model.entries.map(\.foreignCurrency), [nil, "EUR"])
    XCTAssertEqual(model.entries.map(\.budgetCurrency), ["EUR", "GBP"])
    model.entries[1].exchangeRateText = "0.8"
    await model.commit()
    XCTAssertEqual(server.sent.map(\.expense.amount), [10, 8])
    XCTAssertEqual(server.sent.map(\.expense.foreignCurrency), [nil, "EUR"])
    XCTAssertEqual(server.sent.map(\.expense.exchangeRate), [nil, 0.8])
  }

  func testADateEditedIntoAMonthInAnotherCurrency() async throws {
    let server = ServerStub()
    let model = await model(
      [draft("A", total: 10), draft("B", total: 10, currency: "USD")],
      budget: BudgetStub(["2026-11": "GBP", "2026-12": "EUR"]), server: server
    )
    model.entries[1].exchangeRateText = "0.9"
    for index in 0 ... 1 { model.entries[index].occurredOn = try day(2026, 11, 5) }

    // Without waiting for the check. A rate to euros is not one to pounds.
    await model.commit()
    XCTAssertEqual(server.commits, 0)
    XCTAssertEqual(model.entries.map(\.foreignCurrency), ["EUR", "USD"])
    XCTAssertEqual(model.entries.map(\.budgetCurrency), ["GBP", "GBP"])
    XCTAssertEqual(model.entries.map(\.exchangeRateText), ["", ""])
    XCTAssertEqual(model.entries.map(\.lines[0].amount), ["10", "10"])

    model.entries[0].exchangeRateText = "0.8"
    model.entries[1].exchangeRateText = "0.7"
    // Another day of the same month changes nothing.
    model.entries[0].occurredOn = try day(2026, 11, 6)
    await model.commit()
    XCTAssertEqual(server.sent.map(\.expense.amount), [8, 7])
    XCTAssertEqual(server.sent.map(\.expense.occurredOn), ["2026-11-06", "2026-11-05"])
  }

  /// The sheet checks the budgets when `budgetMonths` changes, and only then.
  private func asInTheSheet(_ model: ReceiptBatchImportViewModel, _ change: () async -> Void) async {
    let months = model.budgetMonths
    await change()
    if model.budgetMonths != months { await model.checkBudgets() }
  }

  func testAnotherReceiptInACheckedMonth() async {
    let server = ServerStub()
    let model = await model([draft("A", total: 10, currency: "USD")], budget: BudgetStub(["2026-12": "EUR"]), server: server)
    model.entries[0].exchangeRateText = "0.9"
    server.results = [ReceiptDraftResponse(recognized: true, draft: draft("B", total: 20, currency: "USD"))]
    await model.scan([ScreenshotUploadImage(data: Data("photo".utf8))])
    // At once: nothing has to run before the row is right.
    XCTAssertEqual(model.entries[1].foreignCurrency, "USD")
    XCTAssertEqual(model.entries[1].budgetCurrency, "EUR")
    XCTAssertNil(model.convertedTotal(of: model.entries[1]))
    model.entries[1].exchangeRateText = "0.8"
    XCTAssertEqual(model.convertedTotal(of: model.entries[1]), 16)
    await model.commit()
    XCTAssertEqual(server.sent.map(\.expense.amount), [9, 16])
  }

  func testAReceiptMovedIntoACheckedMonth() async throws {
    let server = ServerStub()
    let model = await model(
      [draft("A", total: 10, currency: "USD", date: "2026-11-20"), draft("B", date: "2026-11-21"), draft("C")],
      budget: BudgetStub(["2026-11": "GBP", "2026-12": "EUR"]), server: server
    )
    model.entries[0].exchangeRateText = "0.8"
    XCTAssertEqual(model.convertedTotal(of: model.entries[0]), 8)
    let december = try day(2026, 12, 5)
    await asInTheSheet(model) {
      model.entries[0].occurredOn = december
      XCTAssertNil(model.convertedTotal(of: model.entries[0]), "8 pounds are shown as euros")
    }
    XCTAssertEqual(model.entries[0].budgetCurrency, "EUR")
    XCTAssertEqual(model.entries[0].exchangeRateText, "")
    model.entries[0].exchangeRateText = "0.9"
    XCTAssertEqual(model.convertedTotal(of: model.entries[0]), 9)
  }

  func testNothingToCompareIsSavedAsItIs() async {
    let budget = BudgetStub(["2026-12": "USD"])
    let server = ServerStub()
    let model = await model(
      [draft("No currency", currency: nil, date: "2026-09-02"), draft("Same", currency: "usd ")], budget: budget, server: server
    )
    XCTAssertNil(model.question)
    XCTAssertEqual(budget.lookups, ["2026-12"])
    await model.commit()

    let noBudgets = ServerStub()
    let first = await self.model([draft("First ever")], budget: BudgetStub([:]), server: noBudgets)
    XCTAssertNil(first.question)
    await first.commit()

    XCTAssertEqual((server.sent + noBudgets.sent).map(\.expense.amount), [12.5, 12.5, 12.5])
    for item in server.sent + noBudgets.sent {
      XCTAssertNil(item.expense.foreignAmount)
      XCTAssertNil(item.expense.foreignCurrency)
      XCTAssertNil(item.expense.exchangeRate)
    }
  }

  func testAFailedLookupStopsTheCommit() async {
    let budget = BudgetStub(["2026-12": "EUR"])
    budget.failsLookup = true
    let server = ServerStub()
    let model = await model([draft(total: 10, currency: "USD")], budget: budget, server: server)
    XCTAssertEqual(model.currencyState(of: model.entries[0]), .unchecked)
    await model.commit()
    XCTAssertNotNil(model.errorMessage)
    XCTAssertEqual(server.commits, 0)
    XCTAssertEqual(budget.lookups.count, 2)

    budget.failsLookup = false
    await model.commit()
    XCTAssertEqual(model.entries[0].foreignCurrency, "USD")
    XCTAssertEqual(server.commits, 0, "It has no rate yet")
    model.entries[0].exchangeRateText = "0.9"
    await model.commit()
    XCTAssertEqual(server.sent.map(\.expense.amount), [9])
    XCTAssertEqual(budget.lookups.count, 3)
  }

  func testPortugueseNumbers() async {
    let server = ServerStub()
    let model = await model(
      [draft(total: 1234.5, currency: "USD")], budget: BudgetStub(["2026-12": "EUR"]), server: server, locale: portuguese
    )
    XCTAssertEqual(model.entries[0].lines[0].amount, "1234,5")
    model.entries[0].lines[0].amount = "1.250,50"
    model.entries[0].exchangeRateText = "0,915"
    await model.commit()
    XCTAssertEqual(server.sent.map(\.expense.foreignAmount), [1250.5])
    XCTAssertEqual(server.sent.map(\.expense.exchangeRate), [0.915])
    XCTAssertEqual(server.sent.map(\.expense.amount), [1144.21])
  }

  // MARK: - Reading

  func testOnlyAReceiptReadAsOneExpenseHasItsItemsAsNotes() async {
    let server = ServerStub()
    let model = await model(
      [draft("Split", items: items), draft("Whole", total: 99, items: items)],
      budget: BudgetStub(["2026-12": "EUR"]), server: server
    )
    XCTAssertNil(model.entries[0].reconciliationWarning)
    XCTAssertEqual(
      model.entries[1].reconciliationWarning,
      "The items add up to €12.50, but the receipt says €99.00, so they were not split. Check the total."
    )
    await model.commit()
    XCTAssertEqual(server.sent.map(\.expense.notes), [nil, nil, "Milk 2.50\nTV 10.00"])
    XCTAssertEqual(server.sent.compactMap(\.expense.receiptMetadata?.merchant), ["Split", "Split", "Whole"])
  }

  func testPagesThatDoNotFitAreLeftOut() async {
    let server = ServerStub()
    let budget = BudgetStub(["2026-12": "EUR"])
    let model = await model([draft("A"), draft("B"), draft("C")], budget: budget, server: server)
    server.results = [ReceiptDraftResponse(recognized: true, draft: draft("D"))]
    let page = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).jpegData(withCompressionQuality: 1) { context in
      context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
    }
    await model.scanCaptured([Data("bad".utf8), page, page])
    XCTAssertEqual(server.scannedImages.last, 1)
    XCTAssertEqual(model.entries.map(\.merchant), ["A", "B", "C", "D"])
    XCTAssertEqual(model.warnings, [
      "1 page was left out. Scan it after you add these receipts.",
      "1 photo could not be read and was skipped."
    ])
    XCTAssertFalse(model.isScanning)
  }

  func testReceiptsAreUnsavedFromTheScanUntilTheyAreAdded() async {
    let server = ServerStub()
    let model = ReceiptBatchImportViewModel(client: server, budget: BudgetStub(["2026-12": "EUR"]), locale: english)
    XCTAssertFalse(model.hasUnsavedReceipts)

    var duringScan: Bool?
    server.onScan = { duringScan = model.hasUnsavedReceipts }
    await model.scan([ScreenshotUploadImage(data: Data("photo".utf8))])
    XCTAssertEqual(duringScan, true)
    XCTAssertFalse(model.hasUnsavedReceipts, "Nothing was read")

    server.results = [ReceiptDraftResponse(recognized: true, draft: draft())]
    await model.scan([ScreenshotUploadImage(data: Data("photo".utf8))])
    await model.checkBudgets()
    XCTAssertTrue(model.hasUnsavedReceipts)

    await model.commit()
    XCTAssertTrue(model.didCommit)
    XCTAssertFalse(model.hasUnsavedReceipts)
  }

  func testCountsAreInTheRightNumber() async {
    let server = ServerStub()
    let model = await model([draft()], budget: BudgetStub(["2026-12": "EUR"]), server: server)
    server.answer = ReceiptImportCommitResponse(imported: 1, skipped: 0, failed: 0)
    await model.commit()
    XCTAssertEqual(model.commitSummary, "Added 1 expense.")

    let several = await self.model([draft()], budget: BudgetStub(["2026-12": "EUR"]), server: server)
    server.answer = ReceiptImportCommitResponse(imported: 2, skipped: 3, failed: 0)
    await several.commit()
    XCTAssertEqual(several.commitSummary, "Added 2 expenses. 3 were already recorded and skipped.")
  }
}

/// The budgets by month, as "2026-12". As on the server, a month without one
/// shares the latest.
@MainActor
private final class BudgetStub: ReceiptBudgetProviding {
  nonisolated deinit {}

  var currencies: [String: String]
  var failsLookup = false
  var failsFreshLookup = false
  /// The first answer about this month is held until `held` is resumed.
  var heldMonth: String?
  private(set) var held: CheckedContinuation<Void, Never>?
  var duringChange: (() async -> Void)?
  /// A change of this month's budget fails.
  var failingMonth: String?
  /// It is stored all the same.
  var savesFailedChange = false
  private(set) var lookups: [String] = []
  private(set) var changes: [String] = []
  private let timeZone: TimeZone

  init(_ currencies: [String: String], timeZone: TimeZone = .current) {
    self.currencies = currencies
    self.timeZone = timeZone
  }

  private func month(_ date: Date) -> String {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = timeZone
    let parts = calendar.dateComponents([.year, .month], from: date)
    return String(format: "%04d-%02d", parts.year ?? 0, parts.month ?? 0)
  }

  private func budgetMonth(_ date: Date) -> String? {
    currencies[month(date)] == nil ? currencies.keys.max() : month(date)
  }

  func knownBudgetCurrency(on date: Date) -> String? { currencies[month(date)] }

  func lookUpBudgetCurrency(on date: Date, fresh: Bool) async throws -> String? {
    lookups.append(month(date) + (fresh ? " fresh" : ""))
    if failsLookup || (fresh && failsFreshLookup) { throw URLError(.timedOut) }
    let answer = budgetMonth(date).flatMap { currencies[$0] }
    if month(date) == heldMonth {
      heldMonth = nil
      await withCheckedContinuation { held = $0 }
    }
    return answer
  }

  func changeBudgetCurrency(on date: Date, to currency: String) async throws -> String? {
    changes.append("\(month(date)) \(currency)")
    await duringChange?()
    guard let budget = budgetMonth(date) else { return nil }
    let fails = month(date) == failingMonth
    if !fails || savesFailedChange, currencies[budget] == "USD" { currencies[budget] = currency }
    if fails { throw URLError(.timedOut) }
    return currencies[budget]
  }
}

@MainActor
private final class ServerStub: ReceiptBatchServicing {
  nonisolated deinit {}

  var results: [ReceiptDraftResponse] = []
  var answer = ReceiptImportCommitResponse(imported: 1, skipped: 0, failed: 0)
  var onScan: () -> Void = {}
  private(set) var scannedImages: [Int] = []
  private(set) var commits = 0
  private(set) var sent: [ReceiptImportItem] = []
  /// What the server has stored: as `commit` in the backend's receipts handler,
  /// with `expenses.DedupKey`.
  private(set) var saved: [ReceiptImportItem] = []

  func scanBatch(_ images: [ScreenshotUploadImage]) async throws -> ReceiptBatchScanResponse {
    scannedImages.append(images.count)
    onScan()
    return ReceiptBatchScanResponse(results: results)
  }

  func commitReceipts(_ payload: ReceiptImportCommitRequest) async throws -> ReceiptImportCommitResponse {
    commits += 1
    sent = payload.items
    func content(_ item: ReceiptImportItem) -> String {
      "\(item.expense.occurredOn)|\(item.expense.amount)|\(item.expense.title.lowercased())"
    }
    func key(_ item: ReceiptImportItem) -> String { item.externalId.map { "ext:\($0)" } ?? content(item) }
    var keys = Set(saved.map(content) + saved.map(key))
    for item in payload.items where keys.insert(key(item)).inserted { saved.append(item) }
    return answer
  }
}
