import Foundation
import StockPlanShared
import XCTest

@testable import financeplan

@MainActor
final class BudgetPlannerViewModelTests: XCTestCase {
  // MARK: - Every expense counts

  /// The server sends the newest 50 when it is not asked for more, so an older
  /// month showed less spent, and more left, than there was.
  func testAnOlderMonthCountsAllOfItsExpenses() async throws {
    let mock = BudgetPlannerServiceMock()
    // 9 a day for 28 days of three months: 252 each, and no page ends with a day.
    mock.expensesResult = .success(
      (1...3).flatMap { month in (1...28).flatMap { day in (1...9).map { _ in makeExpense(month: month, day: day) } } })

    let viewModel = BudgetPlannerViewModel(monthlySnapshots: [], activities: [], expensesService: mock)
    await viewModel.load(force: true)

    XCTAssertEqual(viewModel.activities.count, 756)
    XCTAssertEqual(Set(viewModel.activities.map(\.id)).count, 756, "each expense counts once")
    viewModel.selectMonth(try XCTUnwrap(Calendar(identifier: .gregorian).date(from: DateComponents(year: 2026, month: 1, day: 1))))
    XCTAssertEqual(viewModel.selectedMonthStanding.spent, 252, accuracy: 0.001)
  }

  /// A day with more than one page, as after an import, ends the reading of
  /// that day, not of the days before it.
  func testADayLargerThanAPageDoesNotStopTheLoad() async {
    let mock = BudgetPlannerServiceMock()
    mock.expensesResult = .success(
      (1...250).map { _ in makeExpense(month: 3, day: 9) } + (1...5).map { makeExpense(month: 3, day: $0) })

    let viewModel = BudgetPlannerViewModel(monthlySnapshots: [], activities: [], expensesService: mock)
    await viewModel.load(force: true)

    XCTAssertEqual(viewModel.activities.count, 205)
    XCTAssertLessThan(mock.getExpensesCallCount, 5)
  }

  /// A server whose cursor is a place in the list can send all of such a day.
  func testADayOfManyPagesCountsInFullWhenTheServerCanSendIt() async {
    let mock = BudgetPlannerServiceMock()
    mock.cursorIsAPlace = true
    mock.expensesResult = .success(
      (1...650).map { _ in makeExpense(month: 3, day: 9) } + (1...5).map { makeExpense(month: 3, day: $0) })

    let viewModel = BudgetPlannerViewModel(monthlySnapshots: [], activities: [], expensesService: mock)
    await viewModel.load(force: true)

    XCTAssertEqual(viewModel.activities.count, 655)
    XCTAssertLessThan(mock.getExpensesCallCount, 12)
  }

  func testAShortListIsReadOnce() async {
    let mock = BudgetPlannerServiceMock()
    mock.expensesResult = .success((1...28).map { makeExpense(month: 2, day: $0) })

    let viewModel = BudgetPlannerViewModel(monthlySnapshots: [], activities: [], expensesService: mock)
    await viewModel.load(force: true)

    XCTAssertEqual(viewModel.activities.count, 28)
    XCTAssertEqual(mock.getExpensesCallCount, 1)
  }

  /// Opened in Lisbon and reloaded in Madrid, the 1st must not become the last
  /// day of the month before.
  func testATripToAnotherTimeZoneKeepsTheDays() async throws {
    let zone = NSTimeZone.default
    defer { NSTimeZone.default = zone }
    NSTimeZone.default = try XCTUnwrap(TimeZone(identifier: "Europe/Lisbon"))
    let january = try XCTUnwrap(
      Calendar(identifier: .gregorian).date(from: DateComponents(year: 2026, month: 1, day: 10)))
    let mock = BudgetPlannerServiceMock()
    mock.expensesResult = .success([makeExpense(month: 1, day: 1)])
    let viewModel = BudgetPlannerViewModel(monthlySnapshots: [], activities: [], expensesService: mock)
    NSTimeZone.default = try XCTUnwrap(TimeZone(identifier: "Europe/Madrid"))
    await viewModel.load(force: true)

    viewModel.selectMonth(january)
    XCTAssertEqual(viewModel.selectedMonthStanding.spent, 1, accuracy: 0.001)
  }

  private func makeExpense(month: Int, day: Int) -> ExpenseResponse {
    ExpenseResponse(
      id: UUID().uuidString, title: "Coffee", amount: 1, pillar: .fun,
      occurredOn: String(format: "2026-%02d-%02d", month, day))
  }

  private let calendar = Calendar(identifier: .gregorian)
  private let dayFormatter: DateFormatter = {
    let formatter = DateFormatter()
    formatter.dateFormat = "yyyy-MM-dd"
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = TimeZone.current
    return formatter
  }()

  func testSelectedMonthUsesSalaryAndPillarTargetsToComputeAvailability() async {
    await MainActor.run {
      let month = makeMonth(2026, 3)
      let snapshot = MonthlyBudgetSnapshot(
        monthStart: month,
        netSalary: 3000,
        targetShares: [
          .fundamentals: 0.5,
          .futureYou: 0.2,
          .fun: 0.3
        ],
        items: [
          BudgetPlanItem(title: "Rent", plannedAmount: 1100, pillar: .fundamentals),
          BudgetPlanItem(title: "ETF", plannedAmount: 400, pillar: .futureYou),
          BudgetPlanItem(title: "Dining", plannedAmount: 300, pillar: .fun)
        ]
      )

      let viewModel = BudgetPlannerViewModel(monthlySnapshots: [snapshot], activities: [])
      let summaries = Dictionary(uniqueKeysWithValues: viewModel.selectedMonthSummaries.map { ($0.pillar, $0) })
      guard
        let fundamentalsSummary = summaries[.fundamentals],
        let futureYouSummary = summaries[.futureYou],
        let funSummary = summaries[.fun]
      else {
        XCTFail("Expected all pillar summaries to exist.")
        return
      }

      XCTAssertEqual(viewModel.selectedMonthPlannedTotal, 1800, accuracy: 0.001)
      XCTAssertEqual(viewModel.selectedMonthAvailableAfterPillarPlan, 1200, accuracy: 0.001)
      XCTAssertEqual(fundamentalsSummary.targetAmount, 1500, accuracy: 0.001)
      XCTAssertEqual(futureYouSummary.availableToPlan, 200, accuracy: 0.001)
      XCTAssertEqual(funSummary.availableToPlan, 600, accuracy: 0.001)
    }
  }

  func testRecordExpenseUpdatesActualTotalsAndMoneyLeft() async {
    let mock = BudgetPlannerServiceMock()
    // Recording triggers load(force:), which refetches snapshots from the mock,
    // so the fixture month has to be the month the mock actually serves.
    let month = makeMonth(2026, 4)
    let occurredOn = makeDate(2026, 4, 2)
    let rent = BudgetPlanItem(id: UUID(), title: "Rent", plannedAmount: 1100, pillar: .fundamentals)
    let snapshot = MonthlyBudgetSnapshot(
      monthStart: month,
      netSalary: 3000,
      items: [rent]
    )
    mock.createExpenseResult = .success(
      ExpenseResponse(
        id: UUID().uuidString,
        title: "Rent",
        amount: 980,
        pillar: .fundamentals,
        occurredOn: formattedDayString(occurredOn),
        linkedPlanItemId: rent.id.uuidString,
        splitMode: .personal,
        userSharePercent: 100,
        createdAt: nil,
        updatedAt: nil
      )
    )
    mock.expensesResult = .success(
      [
        ExpenseResponse(
          id: UUID().uuidString,
          title: "Rent",
          amount: 980,
          pillar: .fundamentals,
          occurredOn: formattedDayString(occurredOn),
          linkedPlanItemId: rent.id.uuidString,
          splitMode: .personal,
          userSharePercent: 100,
          createdAt: nil,
          updatedAt: nil
        )
      ]
    )

    let viewModel = await MainActor.run {
      BudgetPlannerViewModel(monthlySnapshots: [snapshot], activities: [], expensesService: mock)
    }
    let didSave = await viewModel.recordExpenseAndWait(
      BudgetActivityDraft(
        title: "Rent",
        amount: 980,
        pillar: .fundamentals,
        occurredOn: occurredOn,
        linkedPlanItemID: rent.id
      )
    )

    await MainActor.run {
      XCTAssertTrue(didSave)
      let rows = BudgetPlanRow.rows(
        items: [rent], activities: viewModel.selectedMonthActivities, names: SpendingCategoryNames([]))
      XCTAssertEqual(rows.first { $0.itemID == rent.id }?.spent ?? 0, 980, accuracy: 0.001)
      XCTAssertEqual(viewModel.selectedMonthActualTotal, 980, accuracy: 0.001)
      XCTAssertEqual(viewModel.selectedMonthLeftAfterSpending, 2020, accuracy: 0.001)
    }
  }

  // MARK: - Editing an expense

  private static let expenseID = "0E0C6B1B-3C52-4E8C-A9A9-0B8F9C6F3D11"

  /// 100 USD at 0.92, imported from a spreadsheet and matched with a receipt.
  private func makeForeignExpense(
    amount: Double = 92, foreignAmount: Double? = 100, title: String = "Hotel", linkedPlanItemID: UUID? = nil
  ) -> ExpenseResponse {
    ExpenseResponse(
      id: Self.expenseID,
      title: title,
      amount: amount,
      pillar: .fun,
      occurredOn: "2026-04-02",
      linkedPlanItemId: linkedPlanItemID?.uuidString,
      categoryId: "category-travel",
      splitMode: .shared,
      userSharePercent: 60,
      foreignAmount: foreignAmount,
      foreignCurrency: foreignAmount == nil ? nil : "USD",
      exchangeRate: foreignAmount == nil ? nil : 0.92,
      notes: "Two nights",
      receiptMetadata: ExpenseReceiptMetadata(source: .qr, merchant: "Hotel", taxIdentifier: "500000001", vatTotal: 5.2)
    )
  }

  /// Opens the loaded expense the way the form does and saves it with `amount`.
  /// `typedNotes` replaces what the Notes field opened with.
  private func requestAfterEditing(
    _ expense: ExpenseResponse, title: String = "Hotel", amount: Double, typedNotes: String? = nil,
    planItems: [BudgetPlanItem] = []
  ) async throws -> ExpenseRequest {
    let mock = BudgetPlannerServiceMock()
    mock.expensesResult = .success([expense])
    mock.updateExpenseResult = .success(expense)
    let viewModel = BudgetPlannerViewModel(monthlySnapshots: [], activities: [], expensesService: mock)
    await viewModel.load(force: true)
    let activity = try XCTUnwrap(viewModel.activities.first)
    let saved = await viewModel.updateExpenseAndWait(
      expenseID: activity.id,
      BudgetActivityDraft(
        title: title,
        amount: amount,
        pillar: activity.pillar,
        occurredOn: activity.occurredOn,
        linkedPlanItemID: PlanLinkChoice(
          itemID: activity.linkedPlanItemID, date: activity.occurredOn, pillar: activity.pillar
        ).itemID(on: activity.occurredOn, pillar: activity.pillar, items: planItems),
        categoryId: RecordSpendSheet.initialCategoryID(editing: activity, prefill: nil),
        splitMode: activity.splitMode,
        userSharePercent: activity.userSharePercent,
        notes: RecordSpendSheet.draftNotes(
          typedNotes ?? RecordSpendSheet.initialNotes(editing: activity, prefill: nil), isEditing: true
        )
      )
    )
    XCTAssertTrue(saved, viewModel.errorMessage ?? "")
    XCTAssertEqual(mock.updateExpenseRequests.count, 1)
    return try XCTUnwrap(mock.updateExpenseRequests.first)
  }

  @MainActor
  func testRenamingAnExpenseKeepsTheFieldsTheFormDoesNotShow() async throws {
    let expense = makeForeignExpense()
    let request = try await requestAfterEditing(expense, title: "Hotel Lisboa", amount: 92)
    XCTAssertEqual(request.title, "Hotel Lisboa")
    XCTAssertEqual(request.amount, 92)
    XCTAssertEqual(request.categoryId, "category-travel")
    XCTAssertEqual(request.foreignAmount, 100)
    XCTAssertEqual(request.foreignCurrency, "USD")
    XCTAssertEqual(request.exchangeRate, 0.92)
    XCTAssertEqual(request.notes, "Two nights")
    XCTAssertEqual(request.receiptMetadata, expense.receiptMetadata)
    XCTAssertEqual(request.splitMode, .shared)
    XCTAssertEqual(request.userSharePercent, 60)
  }

  /// The amount is always the foreign amount times the rate.
  @MainActor
  func testEditingTheAmountOfAForeignExpenseMovesTheForeignAmountWithIt() async throws {
    let request = try await requestAfterEditing(makeForeignExpense(), amount: 46)
    XCTAssertEqual(request.amount, 46)
    XCTAssertEqual(try XCTUnwrap(request.foreignAmount), 50, accuracy: 0.000_001)
    XCTAssertEqual(request.foreignCurrency, "USD")
    XCTAssertEqual(request.exchangeRate, 0.92)
    XCTAssertEqual(request.notes, "Two nights")
  }

  @MainActor
  func testEditingAnExpenseInTheBudgetCurrencyAddsNoForeignAmount() async throws {
    let request = try await requestAfterEditing(makeForeignExpense(foreignAmount: nil), amount: 46)
    XCTAssertNil(request.foreignAmount)
    XCTAssertNil(request.foreignCurrency)
    XCTAssertNil(request.exchangeRate)
    XCTAssertEqual(request.categoryId, "category-travel")
  }

  @MainActor
  func testEditKeepsNotes() async throws {
    let activity = BudgetActivity(title: "Hotel", amount: 92, pillar: .fun, occurredOn: makeDate(2026, 4, 2), notes: "Two nights")
    XCTAssertEqual(RecordSpendSheet.initialNotes(editing: activity, prefill: nil), "Two nights")

    let request = try await requestAfterEditing(makeForeignExpense(), amount: 46)
    XCTAssertEqual(request.amount, 46)
    XCTAssertEqual(request.notes, "Two nights")
  }

  @MainActor
  func testClearingNotesSendsEmptyText() async throws {
    let request = try await requestAfterEditing(makeForeignExpense(), amount: 92, typedNotes: "")
    XCTAssertEqual(request.notes, "")
  }

  @MainActor
  func testRecordExpense_ForwardsNotes() async throws {
    let mock = BudgetPlannerServiceMock()
    mock.createExpenseResult = .success(makeForeignExpense())
    let viewModel = BudgetPlannerViewModel(monthlySnapshots: [], activities: [], expensesService: mock)
    let saved = await viewModel.recordExpenseAndWait(
      BudgetActivityDraft(
        title: "Hotel", amount: 92, pillar: .fun, occurredOn: makeDate(2026, 4, 2),
        notes: RecordSpendSheet.draftNotes("Two nights", isEditing: false)
      )
    )
    XCTAssertTrue(saved, viewModel.errorMessage ?? "")
    XCTAssertEqual(mock.createExpenseRequests.map(\.notes), ["Two nights"])
  }

  @MainActor
  func testANewExpenseWithoutNotesSendsNone() {
    XCTAssertNil(RecordSpendSheet.draftNotes("", isEditing: false))
    XCTAssertNil(RecordSpendSheet.draftNotes(" \n", isEditing: false))
  }

  /// Only creating moves the planner: the log edits any month, and free users
  /// cannot pick their way back.
  @MainActor
  func testEditingAnExpenseOfAnotherMonthKeepsTheSelectedMonth() async throws {
    let mock = BudgetPlannerServiceMock()
    mock.snapshotsResult = .success([
      makeSnapshotResponse("2026-04-01", id: "6CC8C5FE-39A5-4E53-94B4-4BE6A7A66A7D"),
      makeSnapshotResponse("2026-05-01", id: "7DD9D6EF-4AB6-4F64-A5C5-5CF7B8B77B8E")
    ])
    mock.expensesResult = .success([makeForeignExpense()])
    mock.updateExpenseResult = .success(makeForeignExpense())
    let viewModel = BudgetPlannerViewModel(monthlySnapshots: [], activities: [], expensesService: mock)
    await viewModel.load(force: true)
    viewModel.selectMonth(makeMonth(2026, 5))

    let activity = try XCTUnwrap(viewModel.activities.first)
    let saved = await viewModel.updateExpenseAndWait(
      expenseID: activity.id,
      BudgetActivityDraft(title: "Hotel", amount: 92, pillar: .fun, occurredOn: makeDate(2026, 4, 2))
    )

    XCTAssertTrue(saved, viewModel.errorMessage ?? "")
    XCTAssertEqual(viewModel.selectedMonthStart, makeMonth(2026, 5))
  }

  /// The server's own pillars and salary go back, not what the planner shows:
  /// it fills in standard pillars that the budget does not have.
  @MainActor
  func testChangingTheCurrencySendsTheBudgetBackUnchanged() async throws {
    let mock = BudgetPlannerServiceMock()
    mock.snapshotsResult = .success([makeSnapshot(currency: "USD")])
    mock.updateSnapshotResult = .success(makeSnapshot(currency: "EUR"))
    let viewModel = BudgetPlannerViewModel(monthlySnapshots: [], activities: [], expensesService: mock)
    await viewModel.load(force: true)
    XCTAssertEqual(viewModel.knownBudgetCurrency(on: makeDate(2026, 4, 20)), "USD")

    let currency = try await viewModel.changeBudgetCurrency(on: makeDate(2026, 4, 20), to: "EUR")

    XCTAssertEqual(currency, "EUR")
    XCTAssertEqual(mock.updateSnapshotRequests, [
      BudgetSnapshotRequest(monthStart: "2026-04-01", netSalary: 3100, targetShares: ["pets": 1], currencyCode: "EUR")
    ])
    XCTAssertEqual(viewModel.knownBudgetCurrency(on: makeDate(2026, 4, 1)), "EUR")
  }

  @MainActor
  func testAfterAFailedCurrencyChangeTheServerIsAskedAgain() async throws {
    let mock = BudgetPlannerServiceMock()
    mock.snapshotsResult = .success([makeSnapshot(currency: "USD")])
    let viewModel = BudgetPlannerViewModel(monthlySnapshots: [], activities: [], expensesService: mock)
    await viewModel.load(force: true)
    let day = makeDate(2026, 4, 20)
    let known = try await viewModel.lookUpBudgetCurrency(on: day, fresh: false)
    XCTAssertEqual(known, "USD")
    XCTAssertEqual(mock.getSnapshotsCallCount, 1, "The planner knew the currency")

    do {
      _ = try await viewModel.changeBudgetCurrency(on: day, to: "EUR")
      XCTFail("The change was reported as saved")
    } catch {}
    XCTAssertNil(viewModel.knownBudgetCurrency(on: day))

    // It had been saved: only the answer was lost.
    mock.snapshotsResult = .success([makeSnapshot(currency: "EUR")])
    let now = try await viewModel.lookUpBudgetCurrency(on: day, fresh: false)
    XCTAssertEqual(now, "EUR")
    XCTAssertEqual(viewModel.knownBudgetCurrency(on: day), "EUR")
    let changed = try await viewModel.changeBudgetCurrency(on: day, to: "EUR")
    XCTAssertEqual(changed, "EUR")
    XCTAssertEqual(mock.updateSnapshotRequests.count, 1)
  }

  /// The log lists every month, and each has a budget with its own currency.
  @MainActor
  func testAnExpenseIsInTheCurrencyOfItsOwnMonth() {
    let viewModel = BudgetPlannerViewModel(
      monthlySnapshots: [
        MonthlyBudgetSnapshot(monthStart: makeMonth(2026, 4), netSalary: 3000, items: [], currencyCode: "USD"),
        MonthlyBudgetSnapshot(monthStart: makeMonth(2026, 5), netSalary: 3000, items: [], currencyCode: "EUR")
      ],
      activities: []
    )
    viewModel.selectMonth(makeMonth(2026, 5))
    func currency(_ month: Int) -> String? {
      viewModel.currencyCode(for: BudgetActivity(
        title: "Lunch", amount: 12, pillar: .fun, occurredOn: makeDate(2026, month, 20)
      ))
    }
    XCTAssertEqual(currency(4), "USD")
    XCTAssertEqual(currency(5), "EUR")
  }

  /// Saving made the month's budget from the latest one, whichever is selected.
  @MainActor
  func testAnExpenseInAMonthWithoutABudgetIsInTheLatestBudgetsCurrency() {
    let viewModel = BudgetPlannerViewModel(
      monthlySnapshots: [
        MonthlyBudgetSnapshot(monthStart: makeMonth(2026, 4), netSalary: 3000, items: [], currencyCode: "USD"),
        MonthlyBudgetSnapshot(monthStart: makeMonth(2026, 5), netSalary: 3000, items: [], currencyCode: "EUR")
      ],
      activities: []
    )
    viewModel.selectMonth(makeMonth(2026, 4))
    // Typed in euros, and by chance the receipt's number of dollars.
    let receipt = ExpenseReceiptMetadata(source: .qr, currency: "USD", total: 12.3)
    for metadata in [nil, receipt] {
      XCTAssertEqual(viewModel.currencyCode(for: BudgetActivity(
        title: "Lunch", amount: 12.3, pillar: .fun, occurredOn: makeDate(2026, 3, 20), receiptMetadata: metadata
      )), "EUR")
    }
  }

  // MARK: - A receipt in a month without a budget

  @MainActor
  private func plannerWithoutAMarchBudget(_ mock: BudgetPlannerServiceMock) async -> BudgetPlannerViewModel {
    mock.snapshotsResult = .success([
      makeSnapshot(currency: "USD", month: "2026-05-01"), makeSnapshot(currency: "GBP")
    ])
    let viewModel = BudgetPlannerViewModel(monthlySnapshots: [], activities: [], expensesService: mock)
    await viewModel.load(force: true)
    mock.snapshotQueries = []
    return viewModel
  }

  @MainActor
  func testAMonthWithoutABudgetHasTheCurrencyOfTheLatest() async throws {
    let mock = BudgetPlannerServiceMock()
    let viewModel = await plannerWithoutAMarchBudget(mock)
    // Changed on the web since.
    mock.snapshotsResult = .success([
      makeSnapshot(currency: "EUR", month: "2026-05-01"), makeSnapshot(currency: "GBP")
    ])
    let march = makeDate(2026, 3, 20)
    let currency = try await viewModel.lookUpBudgetCurrency(on: march, fresh: false)
    XCTAssertEqual(currency, "EUR")
    XCTAssertEqual(mock.snapshotQueries, ["2026-3", "all"])
    XCTAssertNil(viewModel.knownBudgetCurrency(on: march))
    XCTAssertEqual(viewModel.knownBudgetCurrency(on: makeDate(2026, 5, 2)), "EUR")
    XCTAssertEqual(viewModel.knownBudgetCurrency(on: makeDate(2026, 4, 2)), "GBP")

    mock.allSnapshotsError = MockPlannerError.notConfigured
    do {
      _ = try await viewModel.lookUpBudgetCurrency(on: march, fresh: false)
      XCTFail("The failure counted as no budget")
    } catch {}

    mock.allSnapshotsError = nil
    mock.snapshotsResult = .success([])
    let none = try await viewModel.lookUpBudgetCurrency(on: march, fresh: false)
    XCTAssertNil(none)
  }

  @MainActor
  func testChangingTheCurrencyInAMonthWithoutABudgetChangesTheLatest() async throws {
    let mock = BudgetPlannerServiceMock()
    let viewModel = await plannerWithoutAMarchBudget(mock)
    let march = makeDate(2026, 3, 20)
    let may = makeDate(2026, 5, 2)

    // The answer is lost, so May's currency is not certain any more.
    do {
      _ = try await viewModel.changeBudgetCurrency(on: march, to: "EUR")
      XCTFail("The change was reported as saved")
    } catch {}
    XCTAssertNil(viewModel.knownBudgetCurrency(on: may))
    XCTAssertEqual(viewModel.knownBudgetCurrency(on: makeDate(2026, 4, 2)), "GBP")

    mock.updateSnapshotResult = .success(makeSnapshot(currency: "EUR", month: "2026-05-01"))
    let currency = try await viewModel.changeBudgetCurrency(on: march, to: "EUR")
    XCTAssertEqual(currency, "EUR")
    XCTAssertEqual(mock.updateSnapshotRequests.last, BudgetSnapshotRequest(
      monthStart: "2026-05-01", netSalary: 3100, targetShares: ["pets": 1], currencyCode: "EUR"
    ))
    XCTAssertEqual(viewModel.knownBudgetCurrency(on: may), "EUR")
    XCTAssertNil(viewModel.knownBudgetCurrency(on: march))
  }

  /// Only scans must not rely on it any more: the log has nothing better.
  @MainActor
  func testAfterAFailedCurrencyChangeTheLogKeepsTheLastKnownCurrency() async throws {
    let mock = BudgetPlannerServiceMock()
    let viewModel = await plannerWithoutAMarchBudget(mock)
    viewModel.selectMonth(makeMonth(2026, 4))
    do {
      _ = try await viewModel.changeBudgetCurrency(on: makeDate(2026, 3, 20), to: "EUR")
      XCTFail("The change was reported as saved")
    } catch {}
    let may = makeDate(2026, 5, 2)
    let lunch = BudgetActivity(title: "Lunch", amount: 12, pillar: .fun, occurredOn: may)
    XCTAssertEqual(viewModel.currencyCode(for: lunch), "USD")
    XCTAssertNil(viewModel.knownBudgetCurrency(on: may))
    // It had been saved. A reload settles it.
    mock.snapshotsResult = .success([makeSnapshot(currency: "EUR", month: "2026-05-01"), makeSnapshot(currency: "GBP")])
    await viewModel.load(force: true)
    XCTAssertEqual(viewModel.knownBudgetCurrency(on: may), "EUR")
    XCTAssertEqual(viewModel.currencyCode(for: lunch), "EUR")
  }

  // MARK: - Adjust monthly budget

  private static let aprilID = "6cc8c5fe-39a5-4e53-94b4-4be6a7202604"

  private func save(
    _ amount: Double = 2600, currency: String? = nil, month: Int = 4, in viewModel: BudgetPlannerViewModel
  ) async throws -> NetSalaryUpdate {
    let month = makeMonth(2026, month)
    let shown = try XCTUnwrap(viewModel.shownBudget(on: month))
    return try await viewModel.updateNetSalary(amount, currency: currency, on: month, replacing: shown)
  }

  /// April's budget, in USD and with a pillar of the user's own.
  private func plannerWithAprilInUSD(_ mock: BudgetPlannerServiceMock) async -> BudgetPlannerViewModel {
    mock.snapshotsResult = .success([makeSnapshot(currency: "USD")])
    let viewModel = BudgetPlannerViewModel(monthlySnapshots: [], activities: [], expensesService: mock)
    await viewModel.load(force: true)
    mock.snapshotQueries = []
    return viewModel
  }

  /// The shares are the server's own, as they are now, not what the planner shows.
  func testAChangedCurrencyIsSentWithTheSalaryAndTheFreshShares() async throws {
    let mock = BudgetPlannerServiceMock()
    let viewModel = await plannerWithAprilInUSD(mock)
    mock.snapshotsResult = .success([makeSnapshot(currency: "USD", shares: ["pets": 0.4, "fun": 0.6])])
    mock.updateSnapshotResult = .success(makeSnapshot(currency: "EUR", shares: ["pets": 0.4, "fun": 0.6]))

    let outcome = try await save(currency: "EUR", in: viewModel)

    XCTAssertEqual(outcome, .saved)
    XCTAssertEqual(mock.updateSnapshotRequests, [
      BudgetSnapshotRequest(
        monthStart: "2026-04-01", netSalary: 2600, targetShares: ["pets": 0.4, "fun": 0.6], currencyCode: "EUR"
      )
    ])
    XCTAssertEqual(mock.updatedSnapshotIDs.map { $0.lowercased() }, [Self.aprilID])
    XCTAssertEqual(mock.createBudgetSnapshotRequests, [])
    XCTAssertEqual(viewModel.knownBudgetCurrency(on: makeDate(2026, 4, 20)), "EUR")
    XCTAssertEqual(viewModel.budgetCurrencyCode, "EUR")
  }

  func testAnUnchangedCurrencyIsNotSent() async throws {
    let mock = BudgetPlannerServiceMock()
    let viewModel = await plannerWithAprilInUSD(mock)
    mock.updateSnapshotResult = .success(makeSnapshot(currency: "USD"))
    let outcome = try await save(in: viewModel)
    XCTAssertEqual(outcome, .saved)
    XCTAssertEqual(mock.updateSnapshotRequests, [
      BudgetSnapshotRequest(monthStart: "2026-04-01", netSalary: 2600, targetShares: ["pets": 1])
    ])
    XCTAssertEqual(mock.snapshotQueries.first, "2026-4", "The budget was not looked up first")
  }

  /// It starts from the latest budget, future ones included, as the server does.
  func testAMonthWithoutABudgetGetsOneInTheChosenCurrency() async throws {
    for choice in ["EUR", nil] {
      let mock = BudgetPlannerServiceMock()
      let viewModel = await plannerWithoutAMarchBudget(mock)
      let march = makeMonth(2026, 3)
      XCTAssertEqual(viewModel.shownBudget(on: march), ShownBudget(id: nil, currency: "USD", netSalary: 0))
      mock.createSnapshotResult = .success(makeSnapshot(currency: choice ?? "USD", month: "2026-03-01"))

      let outcome = try await save(currency: choice, month: 3, in: viewModel)

      XCTAssertEqual(outcome, .saved)
      XCTAssertEqual(mock.createBudgetSnapshotRequests, [
        BudgetSnapshotRequest(
          monthStart: "2026-03-01", netSalary: 2600, targetShares: ["pets": 1], currencyCode: choice ?? "USD"
        )
      ])
      XCTAssertEqual(mock.updateSnapshotRequests, [])
      XCTAssertEqual(viewModel.knownBudgetCurrency(on: march), choice ?? "USD")
      XCTAssertEqual(viewModel.knownBudgetCurrency(on: makeMonth(2026, 4)), "GBP")
    }
  }

  func testTheFirstBudgetStartsInUSD() async throws {
    let mock = BudgetPlannerServiceMock()
    mock.snapshotsResult = .success([])
    let viewModel = BudgetPlannerViewModel(monthlySnapshots: [], activities: [], expensesService: mock)
    await viewModel.load(force: true)
    XCTAssertEqual(viewModel.shownBudget(on: makeMonth(2026, 4)), ShownBudget(id: nil, currency: "USD", netSalary: 0))
    mock.createSnapshotResult = .success(makeSnapshot(currency: "EUR"))
    let outcome = try await save(currency: "EUR", in: viewModel)
    XCTAssertEqual(outcome, .saved)
    XCTAssertEqual(mock.createBudgetSnapshotRequests, [
      BudgetSnapshotRequest(
        monthStart: "2026-04-01", netSalary: 2600, targetShares: ["fundamentals": 0.5, "futureYou": 0.2, "fun": 0.3],
        currencyCode: "EUR"
      )
    ])
  }

  func testABudgetChangedElsewhereIsNotOverwritten() async throws {
    let april = ShownBudget(id: Self.aprilID, currency: "EUR", netSalary: 3100)
    let recreated = "7dd9d6ef-4ab6-4f64-a5c5-5cf7b8b77b8e"
    // Another currency, another salary, made again, deleted.
    let changes: [(snapshot: BudgetSnapshotResponse, now: ShownBudget)] = [
      (makeSnapshot(currency: "EUR"), april),
      (makeSnapshot(currency: "USD", salary: 3500), ShownBudget(id: Self.aprilID, currency: "USD", netSalary: 3500)),
      (makeSnapshotResponse("2026-04-01", id: recreated), ShownBudget(id: recreated, currency: "USD", netSalary: 3000)),
      (makeSnapshot(currency: "GBP", month: "2026-05-01"), ShownBudget(id: nil, currency: "GBP", netSalary: 0))
    ]
    for (snapshot, now) in changes {
      let mock = BudgetPlannerServiceMock()
      let viewModel = await plannerWithAprilInUSD(mock)
      mock.snapshotsResult = .success([snapshot])
      let outcome = try await save(currency: "EUR", in: viewModel)
      XCTAssertEqual(outcome, .changedElsewhere(now))
      XCTAssertEqual(mock.updateSnapshotRequests, [])
      XCTAssertEqual(mock.createBudgetSnapshotRequests, [])
    }
  }

  /// `POST` would replace it.
  func testABudgetMadeElsewhereMeanwhileIsNotOverwritten() async throws {
    let mock = BudgetPlannerServiceMock()
    let viewModel = await plannerWithoutAMarchBudget(mock)
    mock.snapshotsResult = .success([
      makeSnapshot(currency: "USD", month: "2026-05-01"), makeSnapshot(currency: "USD", month: "2026-03-01")
    ])
    let outcome = try await save(currency: "EUR", month: 3, in: viewModel)
    XCTAssertEqual(outcome, .changedElsewhere(
      ShownBudget(id: "6cc8c5fe-39a5-4e53-94b4-4be6a7202603", currency: "USD", netSalary: 3100)
    ))
    XCTAssertEqual(mock.createBudgetSnapshotRequests, [])
    XCTAssertEqual(mock.updateSnapshotRequests, [])
  }

  func testWithoutALookupNothingIsSaved() async throws {
    let mock = BudgetPlannerServiceMock()
    let viewModel = await plannerWithoutAMarchBudget(mock)
    // March has no budget, so the second request, for the latest, fails.
    mock.allSnapshotsError = MockPlannerError.notConfigured
    do {
      _ = try await save(currency: "EUR", month: 3, in: viewModel)
      XCTFail("Saved without a lookup")
    } catch { XCTAssertEqual(error as? NetSalaryUpdateError, .lookupFailed) }
    mock.snapshotsResult = .failure(MockPlannerError.notConfigured)
    do {
      _ = try await save(currency: "EUR", in: viewModel)
      XCTFail("Saved without a lookup")
    } catch { XCTAssertEqual(error as? NetSalaryUpdateError, .lookupFailed) }
    XCTAssertEqual(mock.createBudgetSnapshotRequests, [])
    XCTAssertEqual(mock.updateSnapshotRequests, [])
    XCTAssertEqual(viewModel.knownBudgetCurrency(on: makeMonth(2026, 4)), "GBP")
  }

  /// The change may have been stored all the same, so only a scan must not rely
  /// on the old currency.
  func testAfterAFailedSaveTheOldCurrencyStillShows() async throws {
    let mock = BudgetPlannerServiceMock()
    let viewModel = await plannerWithAprilInUSD(mock)
    let april = makeMonth(2026, 4)
    for currency in [nil, "EUR"] {
      do {
        _ = try await save(currency: currency, in: viewModel)
        XCTFail("The failure was reported as saved")
      } catch { XCTAssertEqual(error as? NetSalaryUpdateError, .notSaved) }
      XCTAssertEqual(viewModel.budgetCurrencyCode, "USD")
      XCTAssertEqual(viewModel.selectedMonthSnapshot?.netSalary, 3100)
      XCTAssertEqual(viewModel.knownBudgetCurrency(on: april), currency == nil ? "USD" : nil)
    }
    XCTAssertNil(viewModel.shownBudget(on: april), "The sheet shows a currency that may be wrong")

    let found = try await viewModel.lookUpShownBudget(on: april)
    XCTAssertEqual(found, ShownBudget(id: Self.aprilID, currency: "USD", netSalary: 3100))
    XCTAssertEqual(viewModel.shownBudget(on: april), found)
  }

  /// The sheet must not close as if it were.
  func testACurrencyTheServerDidNotStoreCountsAsNotSaved() async throws {
    let mock = BudgetPlannerServiceMock()
    let viewModel = await plannerWithAprilInUSD(mock)
    mock.updateSnapshotResult = .success(makeSnapshot(currency: "USD"))
    do {
      _ = try await save(currency: "EUR", in: viewModel)
      XCTFail("The change was reported as saved")
    } catch { XCTAssertEqual(error as? NetSalaryUpdateError, .notSaved) }
  }

  /// The planner follows at once, whatever becomes of the reload.
  func testASavedCurrencyIsKnownInAnUncertainMonthAndWithoutAReload() async throws {
    let mock = BudgetPlannerServiceMock()
    let viewModel = await plannerWithAprilInUSD(mock)
    let april = makeMonth(2026, 4)
    let shown = try XCTUnwrap(viewModel.shownBudget(on: april))
    do {
      _ = try await viewModel.changeBudgetCurrency(on: april, to: "EUR")
      XCTFail("The change was reported as saved")
    } catch {}
    XCTAssertNil(viewModel.knownBudgetCurrency(on: april))

    mock.updateSnapshotResult = .success(makeSnapshot(currency: "GBP"))
    mock.allSnapshotsError = MockPlannerError.notConfigured
    let didNotify = expectation(forNotification: .budgetPlannerDataDidChange, object: nil)
    let outcome = try await viewModel.updateNetSalary(2600, currency: "GBP", on: april, replacing: shown)
    XCTAssertEqual(outcome, .saved)
    XCTAssertEqual(viewModel.knownBudgetCurrency(on: april), "GBP")
    await fulfillment(of: [didNotify], timeout: 2)
  }

  /// No currency is offered before one is known.
  func testNoBudgetIsShownBeforeOneIsLoaded() async {
    let mock = BudgetPlannerServiceMock()
    mock.snapshotsResult = .failure(MockPlannerError.notConfigured)
    let viewModel = BudgetPlannerViewModel(monthlySnapshots: [], activities: [], expensesService: mock)
    let april = makeMonth(2026, 4)
    XCTAssertNil(viewModel.shownBudget(on: april))
    await viewModel.load(force: true)
    XCTAssertNil(viewModel.shownBudget(on: april))

    // Made on the device a moment ago, and not on the server yet.
    let planned = BudgetPlannerViewModel(
      monthlySnapshots: [MonthlyBudgetSnapshot(monthStart: april, netSalary: 3000, items: [])],
      activities: [], expensesService: mock
    )
    XCTAssertNil(planned.shownBudget(on: april))
  }

  func testTheMonthTheSheetShowedIsSavedAndNotTheSelectedOne() async throws {
    let mock = BudgetPlannerServiceMock()
    let viewModel = await plannerWithoutAMarchBudget(mock)
    let shown = try XCTUnwrap(viewModel.shownBudget(on: makeMonth(2026, 4)))
    viewModel.selectMonth(makeMonth(2026, 5))
    mock.updateSnapshotResult = .success(makeSnapshot(currency: "GBP"))
    _ = try await viewModel.updateNetSalary(2600, currency: nil, on: makeMonth(2026, 4), replacing: shown)
    XCTAssertEqual(mock.updateSnapshotRequests.map(\.monthStart), ["2026-04-01"])
  }

  func testOnlyOneSaveRunsAtATime() async throws {
    let mock = BudgetPlannerServiceMock()
    let viewModel = await plannerWithAprilInUSD(mock)
    mock.updateSnapshotResult = .success(makeSnapshot(currency: "EUR"))
    mock.getSnapshotsDelayNanos = 50_000_000
    let first = Task { try await self.save(currency: "EUR", in: viewModel) }
    while mock.snapshotQueries.isEmpty { await Task.yield() }
    do {
      _ = try await save(currency: "GBP", in: viewModel)
      XCTFail("Two saves at once")
    } catch { XCTAssertEqual(error as? NetSalaryUpdateError, .notSaved) }
    let outcome = try await first.value
    XCTAssertEqual(outcome, .saved)
    XCTAssertEqual(mock.updateSnapshotRequests.map(\.currencyCode), ["EUR"])
  }

  /// The sheet would show the old amount in the new currency, as the stored budget.
  func testALookUpTakesOverTheWholeBudget() async throws {
    let recreated = "7dd9d6ef-4ab6-4f64-a5c5-5cf7b8b77b8e"
    for id in [Self.aprilID, recreated] {
      let mock = BudgetPlannerServiceMock()
      let viewModel = await plannerWithAprilInUSD(mock)
      mock.snapshotsResult = .success([
        BudgetSnapshotResponse(id: id, monthStart: "2026-04-01", netSalary: 1800, targetShares: ["fun": 1], currencyCode: "EUR")
      ])
      let currency = try await viewModel.lookUpBudgetCurrency(on: makeDate(2026, 4, 20), fresh: true)
      XCTAssertEqual(currency, "EUR")
      XCTAssertEqual(viewModel.shownBudget(on: makeMonth(2026, 4)), ShownBudget(id: id, currency: "EUR", netSalary: 1800))
      XCTAssertEqual(viewModel.selectedMonthSnapshot?.targetShares[.fun], 1)
    }
  }

  /// A reload that read the budgets before a save brings the old ones. The one
  /// after it repairs that, unless it fails.
  func testAReloadFromBeforeASaveDoesNotBringTheOldBudgetBack() async throws {
    for followUpFails in [true, false] {
      let mock = BudgetPlannerServiceMock()
      let viewModel = await plannerWithAprilInUSD(mock)
      mock.updateSnapshotResult = .success(makeSnapshot(currency: "EUR", salary: 2600))
      let slow = await startSlowReload(viewModel, mock)
      let outcome = try await save(currency: "EUR", in: viewModel)
      XCTAssertEqual(outcome, .saved)
      if followUpFails { mock.allSnapshotsError = MockPlannerError.notConfigured }
      mock.isHoldingAllSnapshots = false
      await slow.value
      XCTAssertEqual(mock.snapshotQueries.filter { $0 == "all" }.count, 2, "It was not loaded again")
      XCTAssertEqual(
        viewModel.shownBudget(on: makeMonth(2026, 4)), ShownBudget(id: Self.aprilID, currency: "EUR", netSalary: 2600)
      )
    }
  }

  func testAReloadFromBeforeALostAnswerLeavesTheCurrencyUncertain() async throws {
    for isScan in [true, false] {
      let mock = BudgetPlannerServiceMock()
      let viewModel = await plannerWithAprilInUSD(mock)
      let slow = await startSlowReload(viewModel, mock)
      do {
        if isScan {
          _ = try await viewModel.changeBudgetCurrency(on: makeDate(2026, 4, 20), to: "EUR")
        } else {
          _ = try await save(currency: "EUR", in: viewModel)
        }
        XCTFail("The failure was reported as saved")
      } catch {}
      mock.allSnapshotsError = MockPlannerError.notConfigured
      mock.isHoldingAllSnapshots = false
      await slow.value
      XCTAssertNil(viewModel.knownBudgetCurrency(on: makeMonth(2026, 4)))
    }
  }

  private func startSlowReload(_ viewModel: BudgetPlannerViewModel, _ mock: BudgetPlannerServiceMock) async -> Task<Void, Never> {
    mock.isHoldingAllSnapshots = true
    let reload = Task { await viewModel.load(force: true) }
    while !mock.snapshotQueries.contains("all") { await Task.yield() }
    return reload
  }

  func testAfterALostAnswerThePlannerShowsWhatTheServerHas() async throws {
    let mock = BudgetPlannerServiceMock()
    let viewModel = await plannerWithAprilInUSD(mock)
    mock.updateSnapshotResult = .success(makeSnapshot(currency: "USD", salary: 3500))
    mock.losesUpdateAnswers = true
    do {
      _ = try await save(3500, in: viewModel)
      XCTFail("The lost answer was reported as saved")
    } catch { XCTAssertEqual(error as? NetSalaryUpdateError, .notSaved) }
    await waitUntil { viewModel.selectedMonthSnapshot?.netSalary == 3500 }
  }

  /// From the user's side: Save, an error, Save again, and the sheet closes.
  func testSavingAgainAfterALostAnswerWritesNothingTwice() async throws {
    let mock = BudgetPlannerServiceMock()
    let viewModel = await plannerWithAprilInUSD(mock)
    let editor = MonthlyBudgetEditor(month: makeMonth(2026, 4), store: viewModel, locale: Locale(identifier: "en_US"))
    editor.amountText = "3500"
    editor.currency = "EUR"
    mock.updateSnapshotResult = .success(makeSnapshot(currency: "EUR", salary: 3500))
    mock.losesUpdateAnswers = true
    await editor.save()
    await waitUntil { viewModel.selectedMonthSnapshot?.netSalary == 3500 }
    XCTAssertEqual(editor.problem, .notSaved, "The reload hid the error")
    await editor.save()
    XCTAssertTrue(editor.isSaved)
    XCTAssertEqual(mock.updateSnapshotRequests.count, 1)
  }

  private func waitUntil(_ isDone: () -> Bool, line: UInt = #line) async {
    for _ in 0..<100 where !isDone() { try? await Task.sleep(for: .milliseconds(10)) }
    XCTAssertTrue(isDone(), line: line)
  }

  /// Today is about this month, whichever one the planner shows.
  func testTheCurrentMonthsCurrencyIsNotTheSelectedMonths() async {
    let mock = BudgetPlannerServiceMock()
    mock.snapshotsResult = .success([makeSnapshot(currency: "EUR", month: "2026-03-01"), makeSnapshot(currency: "USD")])
    let april = makeDate(2026, 4, 20)
    let viewModel = BudgetPlannerViewModel(monthlySnapshots: [], activities: [], expensesService: mock, now: { april })
    XCTAssertNil(viewModel.currentMonthCurrencyCode)
    await viewModel.load(force: true)
    viewModel.selectMonth(makeMonth(2026, 3))
    XCTAssertEqual(viewModel.budgetCurrencyCode, "EUR")
    XCTAssertEqual(viewModel.currentMonthCurrencyCode, "USD")
  }

  // MARK: - Adjust pillar targets

  private static let targets: [BudgetPillar: Double] = [.fundamentals: 0.25, .futureYou: 0.25, .fun: 0.5]
  private static let sentTargets = ["fundamentals": 0.25, "futureYou": 0.25, "fun": 0.5]

  /// The planner shows 3100 USD, and the server has 1800 EUR.
  func testPillarTargetsGoWithTheSalaryTheServerHas() async throws {
    let mock = BudgetPlannerServiceMock()
    let viewModel = await plannerWithAprilInUSD(mock)
    mock.snapshotsResult = .success([makeSnapshot(currency: "EUR", salary: 1800)])
    mock.updateSnapshotResult = .success(makeSnapshot(currency: "EUR", salary: 1800, shares: Self.sentTargets))
    try await viewModel.updateTargetShares(Self.targets)
    XCTAssertEqual(viewModel.selectedMonthSnapshot?.targetShares[.fun], 0.5)
    XCTAssertEqual(mock.updateSnapshotRequests, [
      BudgetSnapshotRequest(monthStart: "2026-04-01", netSalary: 1800, targetShares: Self.sentTargets)
    ])
    XCTAssertEqual(viewModel.budgetCurrencyCode, "EUR")
  }

  /// The sheet stays open and says why.
  func testPillarTargetsThatWereNotSavedSayWhy() async throws {
    let mock = BudgetPlannerServiceMock()
    let viewModel = await plannerWithAprilInUSD(mock)
    do {
      try await viewModel.updateTargetShares(Self.targets)
      XCTFail("The failure was reported as saved")
    } catch { XCTAssertEqual(MonthlyBudgetEditor.Problem(error), .notSaved) }
    XCTAssertEqual(mock.updateSnapshotRequests.count, 1)

    mock.snapshotsResult = .failure(MockPlannerError.notConfigured)
    do {
      try await viewModel.updateTargetShares(Self.targets)
      XCTFail("Saved without a lookup")
    } catch { XCTAssertEqual(MonthlyBudgetEditor.Problem(error), .lookupFailed) }
    XCTAssertEqual(mock.updateSnapshotRequests.count, 1)
    XCTAssertEqual(mock.createBudgetSnapshotRequests, [])
  }

  func testPillarTargetsOfAMonthWithoutABudgetMakeOne() async throws {
    let mock = BudgetPlannerServiceMock()
    let viewModel = await plannerWithoutAMarchBudget(mock)
    viewModel.selectedMonthStart = makeMonth(2026, 3)
    mock.createSnapshotResult = .success(makeSnapshot(currency: "USD", month: "2026-03-01", shares: Self.sentTargets))
    try await viewModel.updateTargetShares(Self.targets)
    XCTAssertNotNil(viewModel.snapshot(for: makeMonth(2026, 3)))
    XCTAssertEqual(mock.createBudgetSnapshotRequests, [
      BudgetSnapshotRequest(monthStart: "2026-03-01", netSalary: 3100, targetShares: Self.sentTargets)
    ])
    XCTAssertEqual(mock.updateSnapshotRequests, [])
  }

  /// Each sends what it did not change as well, so one would undo the other.
  func testTheBudgetAndItsPillarTargetsAreNotSavedAtTheSameTime() async throws {
    for targetsFirst in [true, false] {
      let mock = BudgetPlannerServiceMock()
      let viewModel = await plannerWithAprilInUSD(mock)
      mock.updateSnapshotResult = .success(makeSnapshot(currency: "USD"))
      mock.isHoldingUpdates = true
      if targetsFirst {
        let first = Task { try await viewModel.updateTargetShares(Self.targets) }
        await waitUntil { mock.updateSnapshotRequests.count == 1 }
        do {
          _ = try await save(in: viewModel)
          XCTFail("Two saves at once")
        } catch { XCTAssertEqual(error as? NetSalaryUpdateError, .notSaved) }
        mock.isHoldingUpdates = false
        try await first.value
      } else {
        let first = Task { try await self.save(in: viewModel) }
        await waitUntil { mock.updateSnapshotRequests.count == 1 }
        do {
          try await viewModel.updateTargetShares(Self.targets)
          XCTFail("Two saves at once")
        } catch { XCTAssertEqual(error as? NetSalaryUpdateError, .notSaved) }
        mock.isHoldingUpdates = false
        let outcome = try await first.value
        XCTAssertEqual(outcome, .saved)
      }
      XCTAssertEqual(mock.updateSnapshotRequests.count, 1)
    }
  }

  // MARK: - A user who changes during a save

  private static let changesOfUser = [("user-1", "user-2"), ("user-1", ""), ("", "")]

  /// The signed-in user is `later` from the moment the budget is looked up.
  private func planner(
    _ mock: BudgetPlannerServiceMock, of user: String, then later: String
  ) async -> BudgetPlannerViewModel {
    mock.snapshotsResult = .success([makeSnapshot(currency: "USD")])
    mock.updateSnapshotResult = .success(makeSnapshot(currency: "USD"))
    mock.createSnapshotResult = .success(makeSnapshot(currency: "USD", month: "2026-03-01"))
    let viewModel = BudgetPlannerViewModel(
      monthlySnapshots: [], activities: [], expensesService: mock,
      signedInUserID: { mock.snapshotQueries.isEmpty ? user : later }
    )
    await viewModel.load(force: true)
    mock.snapshotQueries = []
    return viewModel
  }

  /// April has a budget, which a save changes. March has none, so a save makes one.
  func testASalaryIsNotSavedForAnotherUser() async throws {
    for (user, later) in Self.changesOfUser {
      for month in [4, 3] {
        let mock = BudgetPlannerServiceMock()
        let viewModel = await planner(mock, of: user, then: later)
        do {
          _ = try await save(currency: "EUR", month: month, in: viewModel)
          XCTFail("Saved in month \(month) for '\(user)', then '\(later)'")
        } catch { XCTAssertEqual(error as? NetSalaryUpdateError, .notSaved) }
        XCTAssertFalse(mock.snapshotQueries.isEmpty, "The budget was not looked up")
        XCTAssertEqual(mock.updateSnapshotRequests, [])
        XCTAssertEqual(mock.createBudgetSnapshotRequests, [])
      }
    }
  }

  func testPillarTargetsAreNotSavedForAnotherUser() async throws {
    for (user, later) in Self.changesOfUser {
      for month in [4, 3] {
        let mock = BudgetPlannerServiceMock()
        let viewModel = await planner(mock, of: user, then: later)
        viewModel.selectedMonthStart = makeMonth(2026, month)
        do {
          try await viewModel.updateTargetShares(Self.targets)
          XCTFail("Saved in month \(month) for '\(user)', then '\(later)'")
        } catch { XCTAssertEqual(error as? NetSalaryUpdateError, .notSaved) }
        XCTAssertFalse(mock.snapshotQueries.isEmpty, "The budget was not looked up")
        XCTAssertEqual(mock.updateSnapshotRequests, [])
        XCTAssertEqual(mock.createBudgetSnapshotRequests, [])
      }
    }
  }

  // MARK: - Link to plan

  /// Plan items belong to one month's budget.
  @MainActor
  func testMovingAnExpenseToAnotherMonthDropsItsPlanLink() {
    let rent = BudgetPlanItem(title: "Rent", plannedAmount: 900, pillar: .fundamentals)
    let nextRent = BudgetPlanItem(title: "Rent", plannedAmount: 900, pillar: .fundamentals)
    let day = makeDate(2026, 4, 20)
    XCTAssertNil(ExpensePlanLink.itemID(rent.id, movedFrom: day, to: makeDate(2026, 5, 2), items: [nextRent]))
    XCTAssertNil(ExpensePlanLink.itemID(rent.id, movedFrom: day, to: makeDate(2025, 4, 20), items: []))
    XCTAssertNil(ExpensePlanLink.itemID(nil, movedFrom: day, to: makeDate(2026, 5, 2), items: [nextRent]))
    // The list has it, so it can stay.
    XCTAssertEqual(ExpensePlanLink.itemID(rent.id, movedFrom: day, to: makeDate(2026, 5, 2), items: [nextRent, rent]), rent.id)
  }

  /// The form only lists the items of the pillar, so another link could not be seen.
  @MainActor
  func testChangingThePillarDropsThePlanLinkOfTheOldOne() {
    let rent = BudgetPlanItem(title: "Rent", plannedAmount: 900, pillar: .fundamentals)
    XCTAssertNil(ExpensePlanLink.itemID(rent.id, changedTo: .fun, items: [rent]))
    XCTAssertEqual(ExpensePlanLink.itemID(rent.id, changedTo: .fundamentals, items: [rent]), rent.id)
    XCTAssertNil(ExpensePlanLink.itemID(rent.id, changedTo: .fun, items: []))
  }

  /// A slip in the date picker must not lose the link.
  @MainActor
  func testMovingAnExpenseBackToItsMonthBringsItsPlanLinkBack() {
    let id = UUID()
    let link = PlanLinkChoice(itemID: id, date: makeDate(2026, 4, 20), pillar: .fundamentals)
    XCTAssertNil(link.itemID(on: makeDate(2026, 5, 2), pillar: .fundamentals, items: []))
    XCTAssertEqual(link.itemID(on: makeDate(2026, 4, 3), pillar: .fundamentals, items: []), id)
  }

  /// Nor one in the pillar picker, whichever of the two goes back first.
  @MainActor
  func testChangingThePillarBackBringsThePlanLinkBack() {
    let rent = BudgetPlanItem(title: "Rent", plannedAmount: 900, pillar: .fundamentals)
    let (april, may) = (makeDate(2026, 4, 20), makeDate(2026, 5, 2))
    let link = PlanLinkChoice(itemID: rent.id, date: april, pillar: .fundamentals)
    XCTAssertNil(link.itemID(on: april, pillar: .fun, items: [rent]))
    XCTAssertNil(link.itemID(on: may, pillar: .fun, items: []))
    XCTAssertNil(link.itemID(on: may, pillar: .fundamentals, items: []))
    XCTAssertEqual(link.itemID(on: april, pillar: .fundamentals, items: [rent]), rent.id)
  }

  /// Also when the plan is not loaded, or its item is in another pillar by now.
  @MainActor
  func testSavingAnExpenseWithoutChangesKeepsItsPlanLink() async throws {
    let rent = BudgetPlanItem(title: "Rent", plannedAmount: 900, pillar: .fundamentals)
    for items in [[], [rent]] {
      let request = try await requestAfterEditing(
        makeForeignExpense(linkedPlanItemID: rent.id), amount: 92, planItems: items
      )
      XCTAssertEqual(request.linkedPlanItemId, rent.id.uuidString)
    }
  }

  /// Also when the month's plan has not been loaded, so its list is empty.
  @MainActor
  func testAnExpenseKeepsItsPlanLinkWithinTheMonth() {
    let id = UUID()
    for day in [1, 20, 30] {
      XCTAssertEqual(
        ExpensePlanLink.itemID(id, movedFrom: makeDate(2026, 4, 20), to: makeDate(2026, 4, day), items: []), id
      )
    }
  }

  private func makeSnapshot(
    currency: String, month: String = "2026-04-01", salary: Double = 3100, shares: [String: Double] = ["pets": 1]
  ) -> BudgetSnapshotResponse {
    BudgetSnapshotResponse(
      id: "6CC8C5FE-39A5-4E53-94B4-4BE6A7\(month.prefix(7).replacing("-", with: ""))", monthStart: month, netSalary: salary,
      targetShares: shares, currencyCode: currency
    )
  }

  @MainActor
  func testAFailedDeleteRestoresTheExpenseAndSaysWhy() async throws {
    let mock = BudgetPlannerServiceMock()
    mock.expensesResult = .success([makeForeignExpense()])
    mock.deleteExpenseError = MockPlannerError.notConfigured
    let viewModel = BudgetPlannerViewModel(monthlySnapshots: [], activities: [], expensesService: mock)
    await viewModel.load(force: true)
    let activity = try XCTUnwrap(viewModel.activities.first)

    let deleted = await viewModel.removeExpense(activity.id)

    XCTAssertFalse(deleted)
    XCTAssertEqual(viewModel.activities, [activity])
    XCTAssertEqual(mock.getSnapshotsCallCount, 2, "The planner did not reload")
    let message = try XCTUnwrap(viewModel.errorMessage, "The reload cleared the message")
    XCTAssertTrue(message.contains("Not configured."), message)
  }

  /// Offline the reload fails too, so nothing but the rollback orders the list.
  @MainActor
  func testAFailedDeletePutsTheExpenseBackInItsPlace() async throws {
    let mock = BudgetPlannerServiceMock()
    mock.expensesResult = .success([
      ExpenseResponse(id: "11111111-1111-4111-8111-111111111111", title: "Lunch", amount: 6, pillar: .fun, occurredOn: "2026-04-02"),
      makeForeignExpense()
    ])
    let viewModel = BudgetPlannerViewModel(monthlySnapshots: [], activities: [], expensesService: mock)
    await viewModel.load(force: true)
    let titles = viewModel.activities.map(\.title)
    XCTAssertEqual(titles.count, 2)
    mock.deleteExpenseError = MockPlannerError.notConfigured
    mock.snapshotsResult = .failure(MockPlannerError.notConfigured)
    mock.expensesResult = .failure(MockPlannerError.notConfigured)

    let last = try XCTUnwrap(viewModel.activities.last)
    let deleted = await viewModel.removeExpense(last.id)

    XCTAssertFalse(deleted)
    XCTAssertEqual(viewModel.activities.map(\.title), titles)
  }

  /// Without the loaded expense there is nothing to keep, and the server would
  /// clear what the form does not show.
  @MainActor
  func testEditingAnExpenseThatIsNotLoadedSendsNothing() async {
    let mock = BudgetPlannerServiceMock()
    mock.updateExpenseResult = .success(makeForeignExpense())
    let viewModel = BudgetPlannerViewModel(monthlySnapshots: [], activities: [], expensesService: mock)
    let saved = await viewModel.updateExpenseAndWait(
      expenseID: UUID(),
      BudgetActivityDraft(title: "Hotel", amount: 92, pillar: .fun, occurredOn: makeDate(2026, 4, 2))
    )
    XCTAssertFalse(saved)
    XCTAssertTrue(mock.updateExpenseRequests.isEmpty)
    XCTAssertNotNil(viewModel.errorMessage)
  }

  func testCreateNextMonthPlanCopiesSalaryTargetsAndItems() async {
    await MainActor.run {
      let march = makeMonth(2026, 3)
      let snapshot = MonthlyBudgetSnapshot(
        monthStart: march,
        netSalary: 2700,
        targetShares: [
          .fundamentals: 0.45,
          .futureYou: 0.30,
          .fun: 0.25
        ],
        items: [
          BudgetPlanItem(title: "Rent", plannedAmount: 980, pillar: .fundamentals),
          BudgetPlanItem(title: "ETF", plannedAmount: 350, pillar: .futureYou)
        ]
      )

      let viewModel = BudgetPlannerViewModel(monthlySnapshots: [snapshot], activities: [])
      viewModel.createNextMonthPlan()

      XCTAssertEqual(viewModel.availableMonths.count, 2)
      guard let selectedSnapshot = viewModel.selectedMonthSnapshot else {
        XCTFail("Expected selected month snapshot.")
        return
      }
      XCTAssertEqual(selectedSnapshot.netSalary, 2700, accuracy: 0.001)
      XCTAssertEqual(selectedSnapshot.items.count, 2)
      guard let futureYouTarget = selectedSnapshot.targetShares[.futureYou] else {
        XCTFail("Expected Future You target share.")
        return
      }
      XCTAssertEqual(futureYouTarget, 0.30, accuracy: 0.001)
      XCTAssertEqual(
        viewModel.selectedMonthStart,
        calendar.date(byAdding: .month, value: 1, to: march)
      )
    }
  }

  func testSelectYearBuildsYearSummaryAndMovesSelectionToLatestMonthInYear() async {
    await MainActor.run {
      let december2025 = makeMonth(2025, 12)
      let january2026 = makeMonth(2026, 1)
      let march2026 = makeMonth(2026, 3)

      let snapshots = [
        MonthlyBudgetSnapshot(monthStart: december2025, netSalary: 2600, items: []),
        MonthlyBudgetSnapshot(monthStart: january2026, netSalary: 2700, items: []),
        MonthlyBudgetSnapshot(monthStart: march2026, netSalary: 2800, items: [])
      ]

      let activities = [
        BudgetActivity(title: "December spend", amount: 900, pillar: .fundamentals, occurredOn: makeDate(2025, 12, 5)),
        BudgetActivity(title: "January spend", amount: 1100, pillar: .fundamentals, occurredOn: makeDate(2026, 1, 5)),
        BudgetActivity(title: "March spend", amount: 1300, pillar: .fun, occurredOn: makeDate(2026, 3, 6))
      ]

      let viewModel = BudgetPlannerViewModel(monthlySnapshots: snapshots, activities: activities)

      viewModel.selectYear(2025)

      XCTAssertEqual(viewModel.selectedYear, 2025)
      XCTAssertEqual(viewModel.selectedMonthStart, december2025)
    }
  }

  func testMonthsWithExpensesAreAvailableEvenWithoutSnapshot() async {
    await MainActor.run {
      let april = makeMonth(2026, 4)
      let may = makeMonth(2026, 5)

      let snapshots = [
        MonthlyBudgetSnapshot(monthStart: april, netSalary: 3000, items: [])
      ]
      let activities = [
        BudgetActivity(
          title: "Rent",
          amount: 700,
          pillar: .fundamentals,
          occurredOn: makeDate(2026, 5, 8)
        )
      ]

      let viewModel = BudgetPlannerViewModel(monthlySnapshots: snapshots, activities: activities)

      XCTAssertEqual(viewModel.availableMonths.count, 2)
      XCTAssertEqual(viewModel.availableMonths.first, may)
      XCTAssertEqual(viewModel.selectedMonthStart, may)
      XCTAssertEqual(viewModel.selectedMonthActivities.count, 1)
      XCTAssertNil(viewModel.selectedMonthSnapshot)
      XCTAssertEqual(viewModel.selectedMonthActualTotal, 700, accuracy: 0.001)
    }
  }

  func testDeleteCurrentSnapshotDoesNotDeleteDifferentMonthByFallback() async {
    await MainActor.run {
      let april = makeMonth(2026, 4)
      let may = makeMonth(2026, 5)
      let snapshots = [
        MonthlyBudgetSnapshot(monthStart: april, netSalary: 3000, items: [])
      ]

      let viewModel = BudgetPlannerViewModel(monthlySnapshots: snapshots, activities: [])
      viewModel.selectMonth(may)
      viewModel.deleteCurrentSnapshot()

      XCTAssertEqual(viewModel.monthlySnapshots.count, 1)
      XCTAssertEqual(viewModel.monthlySnapshots.first?.monthStart, april)
      XCTAssertEqual(viewModel.errorMessage, "No monthly plan exists for the selected month.")
    }
  }

  func testRecordSharedExpenseCorrectlySplitsAmounts() async {
    let mock = BudgetPlannerServiceMock()
    // Same as above: the post-save reload serves the mock's month, not this one.
    let month = makeMonth(2026, 4)
    let occurredOn = makeDate(2026, 4, 1)
    let rent = BudgetPlanItem(
      id: UUID(), title: "Rent", plannedAmount: 1200,
      pillar: .fundamentals, splitMode: .shared, userSharePercent: 60
    )
    let snapshot = MonthlyBudgetSnapshot(
      monthStart: month, netSalary: 3000, items: [rent]
    )
    mock.createExpenseResult = .success(
      ExpenseResponse(
        id: UUID().uuidString,
        title: "Rent",
        amount: 1200,
        pillar: .fundamentals,
        occurredOn: formattedDayString(occurredOn),
        linkedPlanItemId: rent.id.uuidString,
        splitMode: .shared,
        userSharePercent: 60,
        createdAt: nil,
        updatedAt: nil
      )
    )
    mock.expensesResult = .success(
      [
        ExpenseResponse(
          id: UUID().uuidString,
          title: "Rent",
          amount: 1200,
          pillar: .fundamentals,
          occurredOn: formattedDayString(occurredOn),
          linkedPlanItemId: rent.id.uuidString,
          splitMode: .shared,
          userSharePercent: 60,
          createdAt: nil,
          updatedAt: nil
        )
      ]
    )

    let viewModel = await MainActor.run {
      BudgetPlannerViewModel(monthlySnapshots: [snapshot], activities: [], expensesService: mock)
    }
    let didSave = await viewModel.recordExpenseAndWait(
      BudgetActivityDraft(
        title: "Rent", amount: 1200, pillar: .fundamentals,
        occurredOn: occurredOn, linkedPlanItemID: rent.id,
        splitMode: .shared, userSharePercent: 60
      )
    )

    await MainActor.run {
      XCTAssertTrue(didSave)
      XCTAssertEqual(viewModel.selectedMonthActualTotal, 1200, accuracy: 0.001)
      XCTAssertEqual(viewModel.selectedMonthMyActualTotal, 720, accuracy: 0.001)
      XCTAssertEqual(viewModel.selectedMonthPartnerActualTotal, 480, accuracy: 0.001)
      XCTAssertEqual(viewModel.selectedMonthLeftAfterSpending, 2280, accuracy: 0.001)
    }
  }

  func testAddPlanItemWithSharedSplitReflectsInPillarSummary() async {
    await MainActor.run {
      let month = makeMonth(2026, 4)
      let mortgage = BudgetPlanItem(
        id: UUID(), title: "Mortgage", plannedAmount: 2000,
        pillar: .fundamentals, splitMode: .shared, userSharePercent: 50
      )
      let etf = BudgetPlanItem(
        id: UUID(), title: "ETF", plannedAmount: 500,
        pillar: .futureYou
      )
      let snapshot = MonthlyBudgetSnapshot(
        monthStart: month, netSalary: 5000,
        targetShares: [.fundamentals: 0.5, .futureYou: 0.2, .fun: 0.3],
        items: [mortgage, etf]
      )

      let viewModel = BudgetPlannerViewModel(monthlySnapshots: [snapshot], activities: [])
      let summaries = Dictionary(
        uniqueKeysWithValues: viewModel.selectedMonthSummaries.map { ($0.pillar, $0) }
      )

      // Fundamentals: target = 5000 * 0.5 = 2500, planned = 2000
      XCTAssertEqual(summaries[.fundamentals]?.targetAmount ?? 0, 2500, accuracy: 0.001)
      XCTAssertEqual(summaries[.fundamentals]?.plannedAmount ?? 0, 2000, accuracy: 0.001)
      XCTAssertEqual(summaries[.fundamentals]?.availableToPlan ?? 0, 500, accuracy: 0.001)

      // Total planned: 2500, my share: mortgage 1000 (50%) + etf 500 (100%) = 1500
      XCTAssertEqual(viewModel.selectedMonthPlannedTotal, 2500, accuracy: 0.001)
      XCTAssertEqual(viewModel.selectedMonthMyPlannedTotal, 1500, accuracy: 0.001)
      XCTAssertEqual(viewModel.selectedMonthPartnerPlannedTotal, 1000, accuracy: 0.001)  // mortgage 50%
      XCTAssertEqual(viewModel.selectedMonthAvailableAfterPillarPlan, 2500, accuracy: 0.001)
    }
  }

  func testMultipleExpensesAcrossPillarsAggregateCorrectly() async {
    await MainActor.run {
      let month = makeMonth(2026, 4)
      let snapshot = MonthlyBudgetSnapshot(
        monthStart: month, netSalary: 4000,
        targetShares: [.fundamentals: 0.5, .futureYou: 0.2, .fun: 0.3],
        items: [
          BudgetPlanItem(title: "Groceries", plannedAmount: 600, pillar: .fundamentals),
          BudgetPlanItem(title: "Savings", plannedAmount: 800, pillar: .futureYou),
          BudgetPlanItem(title: "Dining", plannedAmount: 400, pillar: .fun)
        ]
      )

      let activities = [
        BudgetActivity(title: "Groceries", amount: 550, pillar: .fundamentals, occurredOn: makeDate(2026, 4, 3)),
        BudgetActivity(title: "Uber Eats", amount: 35, pillar: .fun, occurredOn: makeDate(2026, 4, 5)),
        BudgetActivity(title: "Concert", amount: 120, pillar: .fun, occurredOn: makeDate(2026, 4, 8))
      ]

      let viewModel = BudgetPlannerViewModel(monthlySnapshots: [snapshot], activities: activities)
      let summaries = Dictionary(
        uniqueKeysWithValues: viewModel.selectedMonthSummaries.map { ($0.pillar, $0) }
      )

      XCTAssertEqual(viewModel.selectedMonthActualTotal, 705, accuracy: 0.001)
      XCTAssertEqual(viewModel.selectedMonthLeftAfterSpending, 3295, accuracy: 0.001)

      // Fundamentals: actual 550
      XCTAssertEqual(summaries[.fundamentals]?.actualAmount ?? 0, 550, accuracy: 0.001)
      // Fun: actual 35 + 120 = 155
      XCTAssertEqual(summaries[.fun]?.actualAmount ?? 0, 155, accuracy: 0.001)
      // Future You: actual 0
      XCTAssertEqual(summaries[.futureYou]?.actualAmount ?? 0, 0, accuracy: 0.001)
    }
  }

  func testSharedExpensesAndPlanItemsSplitMyPartnerTotalsCorrectly() async {
    await MainActor.run {
      let month = makeMonth(2026, 5)
      let snapshot = MonthlyBudgetSnapshot(
        monthStart: month, netSalary: 6000,
        items: [
          BudgetPlanItem(title: "Rent", plannedAmount: 1500, pillar: .fundamentals, splitMode: .shared, userSharePercent: 40),
          BudgetPlanItem(title: "Gym", plannedAmount: 50, pillar: .fun)
        ]
      )

      let activities = [
        BudgetActivity(title: "Rent", amount: 1500, pillar: .fundamentals, occurredOn: makeDate(2026, 5, 1), splitMode: .shared, userSharePercent: 40),
        BudgetActivity(title: "Gym", amount: 50, pillar: .fun, occurredOn: makeDate(2026, 5, 3))
      ]

      let viewModel = BudgetPlannerViewModel(monthlySnapshots: [snapshot], activities: activities)

      // Planned: Rent 1500 + Gym 50 = 1550
      XCTAssertEqual(viewModel.selectedMonthPlannedTotal, 1550, accuracy: 0.001)
      // My planned: Rent 600 (40%) + Gym 50 (100%) = 650
      XCTAssertEqual(viewModel.selectedMonthMyPlannedTotal, 650, accuracy: 0.001)
      // Partner planned: Rent 900 (60%) = 900
      XCTAssertEqual(viewModel.selectedMonthPartnerPlannedTotal, 900, accuracy: 0.001)

      // Actual: Rent 1500 + Gym 50 = 1550
      XCTAssertEqual(viewModel.selectedMonthActualTotal, 1550, accuracy: 0.001)
      // My actual: Rent 600 (40%) + Gym 50 (100%) = 650
      XCTAssertEqual(viewModel.selectedMonthMyActualTotal, 650, accuracy: 0.001)
      // Partner actual: Rent 900 (60%) = 900
      XCTAssertEqual(viewModel.selectedMonthPartnerActualTotal, 900, accuracy: 0.001)
    }
  }

  func testUpdateNetSalaryPropagatesToAvailableAfterPlanAndSpendImmediately() async throws {
    let mock = BudgetPlannerServiceMock()
    let month = makeMonth(2026, 4)
    let snapshotID = UUID()
    let snapshot = MonthlyBudgetSnapshot(
      id: snapshotID,
      monthStart: month,
      netSalary: 2000,
      targetShares: [.fundamentals: 0.5, .futureYou: 0.2, .fun: 0.3],
      items: [
        BudgetPlanItem(title: "Rent", plannedAmount: 700, pillar: .fundamentals)
      ],
      currencyCode: "USD"
    )
    let activities = [
      BudgetActivity(
        title: "Rent",
        amount: 650,
        pillar: .fundamentals,
        occurredOn: makeDate(2026, 4, 2)
      )
    ]
    // updateNetSalary reloads, which refetches plan items and expenses from the
    // service. The initializer-injected copies above do not survive that, so the
    // mock has to serve the same ones or the availability maths reads as if the
    // month were empty.
    mock.itemsResult = .success(
      [
        BudgetPlanItemResponse(
          id: "77777777-7777-4777-8777-777777777777",
          snapshotId: snapshotID.uuidString,
          title: "Rent",
          plannedAmount: 700,
          pillar: .fundamentals,
          categoryId: nil,
          splitMode: .personal,
          userSharePercent: 100,
          createdAt: nil,
          updatedAt: nil
        )
      ]
    )
    mock.expensesResult = .success(
      [
        ExpenseResponse(
          id: "88888888-8888-4888-8888-888888888888",
          title: "Rent",
          amount: 650,
          pillar: .fundamentals,
          occurredOn: formattedDayString(makeDate(2026, 4, 2)),
          linkedPlanItemId: nil,
          splitMode: .personal,
          userSharePercent: 100,
          createdAt: nil,
          updatedAt: nil
        )
      ]
    )
    mock.snapshotsResult = .success([
      BudgetSnapshotResponse(
        id: snapshotID.uuidString,
        monthStart: formattedDayString(month),
        netSalary: 2000,
        targetShares: [
          BudgetPillar.fundamentals.rawValue: 0.5,
          BudgetPillar.futureYou.rawValue: 0.2,
          BudgetPillar.fun.rawValue: 0.3
        ]
      )
    ])
    mock.updateSnapshotResult = .success(
      BudgetSnapshotResponse(
        id: snapshotID.uuidString,
        monthStart: formattedDayString(month),
        netSalary: 2600,
        targetShares: [
          BudgetPillar.fundamentals.rawValue: 0.5,
          BudgetPillar.futureYou.rawValue: 0.2,
          BudgetPillar.fun.rawValue: 0.3
        ],
        createdAt: nil,
        updatedAt: nil
      )
    )

    let viewModel = await MainActor.run {
      BudgetPlannerViewModel(monthlySnapshots: [snapshot], activities: activities, expensesService: mock)
    }

    let outcome = try await save(2600, in: viewModel)
    XCTAssertEqual(outcome, .saved)

    await MainActor.run {
      XCTAssertEqual(viewModel.selectedMonthSnapshot?.netSalary ?? -1, 2600, accuracy: 0.001)
      XCTAssertEqual(viewModel.selectedMonthAvailableAfterPillarPlan, 1900, accuracy: 0.001)
      XCTAssertEqual(viewModel.selectedMonthLeftAfterSpending, 1950, accuracy: 0.001)
    }
    XCTAssertEqual(mock.updateSnapshotRequests.count, 1)
    XCTAssertEqual(mock.updateSnapshotRequests.first?.monthStart, formattedDayString(month))
  }

  func testUpdateTargetSharesPropagatesToPillarTargetsImmediately() async throws {
    let mock = BudgetPlannerServiceMock()
    let month = makeMonth(2026, 4)
    let snapshotID = UUID()
    let snapshot = MonthlyBudgetSnapshot(
      id: snapshotID,
      monthStart: month,
      netSalary: 3000,
      targetShares: [.fundamentals: 0.5, .futureYou: 0.2, .fun: 0.3],
      items: []
    )
    mock.updateSnapshotResult = .success(
      BudgetSnapshotResponse(
        id: snapshotID.uuidString,
        monthStart: formattedDayString(month),
        netSalary: 3000,
        targetShares: [
          BudgetPillar.fundamentals.rawValue: 0.6,
          BudgetPillar.futureYou.rawValue: 0.25,
          BudgetPillar.fun.rawValue: 0.15
        ],
        createdAt: nil,
        updatedAt: nil
      )
    )

    let viewModel = await MainActor.run {
      BudgetPlannerViewModel(monthlySnapshots: [snapshot], activities: [], expensesService: mock)
    }

    try await viewModel.updateTargetShares([
      .fundamentals: 0.6,
      .futureYou: 0.25,
      .fun: 0.15
    ])

    await MainActor.run {
      let summaries = Dictionary(uniqueKeysWithValues: viewModel.selectedMonthSummaries.map { ($0.pillar, $0) })
      XCTAssertEqual(summaries[.fundamentals]?.targetAmount ?? -1, 1800, accuracy: 0.001)
      XCTAssertEqual(summaries[.futureYou]?.targetAmount ?? -1, 750, accuracy: 0.001)
      XCTAssertEqual(summaries[.fun]?.targetAmount ?? -1, 450, accuracy: 0.001)
    }
    XCTAssertEqual(mock.updateSnapshotRequests.count, 1)
    XCTAssertEqual(mock.updateSnapshotRequests.first?.monthStart, formattedDayString(month))
  }

  func testLoadShowsSuggestionsLoadingAndThenPopulatesSuggestion() async {
    let mock = BudgetPlannerServiceMock()
    mock.suggestionsDelayNanos = 150_000_000
    mock.suggestionsResult = .success(
      ReportSuggestionsResponse(
        generatedAt: "2026-04-08T10:00:00Z",
        suggestions: [
          ReportSuggestionResponse(
            id: "overspend-2026-04-01-12",
            title: "Spending exceeded plan",
            message: "You spent 12% above plan.",
            severity: .medium,
            category: .overspend,
            monthStart: "2026-04-01",
            recommendedSavings: 120,
            detailPayload: [:]
          )
        ]
      )
    )

    let viewModel = await MainActor.run {
      BudgetPlannerViewModel(monthlySnapshots: [], activities: [], expensesService: mock)
    }

    let loadingTask = Task { await viewModel.load(force: true) }
    try? await Task.sleep(nanoseconds: 30_000_000)

    await MainActor.run {
      XCTAssertTrue(viewModel.isSuggestionsLoading)
    }

    await loadingTask.value

    await MainActor.run {
      XCTAssertFalse(viewModel.isSuggestionsLoading)
      XCTAssertEqual(viewModel.topReportSuggestion?.id, "overspend-2026-04-01-12")
      XCTAssertFalse(viewModel.suggestionsUnavailable)
    }
  }

  func testLoadUsesUnavailableFallbackWhenSuggestionsFail() async {
    let mock = BudgetPlannerServiceMock()
    mock.suggestionsResult = .failure(MockPlannerError.notConfigured)

    let viewModel = await MainActor.run {
      BudgetPlannerViewModel(monthlySnapshots: [], activities: [], expensesService: mock)
    }

    await viewModel.load(force: true)

    await MainActor.run {
      XCTAssertTrue(viewModel.suggestionsUnavailable)
      XCTAssertNil(viewModel.topReportSuggestion)
    }
  }

  func testLoadMapsPlannerStateFromBackendOnlyResponses() async {
    let mock = BudgetPlannerServiceMock()
    mock.snapshotsResult = .success(
      [
        BudgetSnapshotResponse(
          id: "44444444-4444-4444-8444-444444444444",
          monthStart: "2026-04-01",
          netSalary: 4200,
          targetShares: [
            BudgetPillar.fundamentals.rawValue: 0.5,
            BudgetPillar.futureYou.rawValue: 0.3,
            BudgetPillar.fun.rawValue: 0.2
          ],
          createdAt: nil,
          updatedAt: nil
        )
      ]
    )
    mock.itemsResult = .success(
      [
        BudgetPlanItemResponse(
          id: "55555555-5555-4555-8555-555555555555",
          snapshotId: "44444444-4444-4444-8444-444444444444",
          title: "Rent",
          plannedAmount: 1500,
          pillar: .fundamentals,
          categoryId: "cat-rent",
          splitMode: .personal,
          userSharePercent: 100,
          createdAt: nil,
          updatedAt: nil
        )
      ]
    )
    mock.expensesResult = .success(
      [
        ExpenseResponse(
          id: "66666666-6666-4666-8666-666666666666",
          title: "Rent",
          amount: 1450,
          pillar: .fundamentals,
          occurredOn: "2026-04-03",
          linkedPlanItemId: "55555555-5555-4555-8555-555555555555",
          categoryId: "cat-rent",
          splitMode: .personal,
          userSharePercent: 100,
          createdAt: nil,
          updatedAt: nil
        )
      ]
    )
    mock.categoriesResult = .success(
      [
        ExpenseCategoryResponse(id: "cat-rent", name: "Housing", pillar: .fundamentals)
      ]
    )
    mock.recurringTemplatesResult = .success(
      [
        RecurringTemplateResponse(
          id: "tpl-1",
          title: "ETF",
          amount: 300,
          pillar: .futureYou
        )
      ]
    )

    let viewModel = await MainActor.run {
      BudgetPlannerViewModel(monthlySnapshots: [], activities: [], expensesService: mock)
    }

    await viewModel.load(force: true)

    await MainActor.run {
      XCTAssertEqual(viewModel.monthlySnapshots.count, 1)
      XCTAssertEqual(viewModel.monthlySnapshots.first?.items.count, 1)
      XCTAssertEqual(viewModel.monthlySnapshots.first?.items.first?.categoryName, "Housing")
      XCTAssertEqual(viewModel.activities.count, 1)
      XCTAssertEqual(viewModel.categories.map(\.name), ["Housing"])
      XCTAssertEqual(viewModel.recurringTemplates.map(\.title), ["ETF"])
    }
  }

  func testLoadWithEmptyBackendResponsesShowsNoPlannerFallbackData() async {
    let mock = BudgetPlannerServiceMock()
    mock.snapshotsResult = .success([])
    mock.itemsResult = .success([])
    mock.expensesResult = .success([])
    mock.monthlyReportsResult = .success([])
    mock.yearlyReportsResult = .success([])
    mock.categoriesResult = .success([])
    mock.recurringTemplatesResult = .success([])

    let viewModel = await MainActor.run {
      BudgetPlannerViewModel(monthlySnapshots: [], activities: [], expensesService: mock)
    }

    await viewModel.load(force: true)

    await MainActor.run {
      XCTAssertTrue(viewModel.monthlySnapshots.isEmpty)
      XCTAssertTrue(viewModel.activities.isEmpty)
      XCTAssertTrue(viewModel.selectedYearSummaries.isEmpty)
      XCTAssertTrue(viewModel.categories.isEmpty)
      XCTAssertTrue(viewModel.recurringTemplates.isEmpty)
      XCTAssertNil(viewModel.errorMessage)
    }
  }

  func testLoadSucceedsWhenRecurringTemplatesFail() async {
    let mock = BudgetPlannerServiceMock()
    mock.snapshotsResult = .success(
      [
        BudgetSnapshotResponse(
          id: "44444444-4444-4444-8444-444444444444",
          monthStart: "2026-04-01",
          netSalary: 4200,
          targetShares: [
            BudgetPillar.fundamentals.rawValue: 0.5,
            BudgetPillar.futureYou.rawValue: 0.3,
            BudgetPillar.fun.rawValue: 0.2
          ],
          createdAt: nil,
          updatedAt: nil
        )
      ]
    )
    mock.itemsResult = .success([])
    mock.expensesResult = .success([])
    mock.categoriesResult = .success([])
    mock.recurringTemplatesResult = .failure(MockPlannerError.notConfigured)

    let viewModel = await MainActor.run {
      BudgetPlannerViewModel(monthlySnapshots: [], activities: [], expensesService: mock)
    }

    await viewModel.load(force: true)

    await MainActor.run {
      XCTAssertEqual(viewModel.monthlySnapshots.count, 1)
      XCTAssertTrue(viewModel.recurringTemplates.isEmpty)
      XCTAssertNil(viewModel.errorMessage)
    }
  }

  func testLoadFailurePublishesPlannerErrorAndKeepsCollectionsEmpty() async {
    let mock = BudgetPlannerServiceMock()
    mock.snapshotsResult = .failure(MockPlannerError.notConfigured)

    let viewModel = await MainActor.run {
      BudgetPlannerViewModel(monthlySnapshots: [], activities: [], expensesService: mock)
    }

    await viewModel.load(force: true)

    await MainActor.run {
      XCTAssertEqual(viewModel.errorMessage, "Could not load planner data: Not configured.")
      XCTAssertTrue(viewModel.monthlySnapshots.isEmpty)
      XCTAssertTrue(viewModel.activities.isEmpty)
      XCTAssertTrue(viewModel.categories.isEmpty)
      XCTAssertTrue(viewModel.recurringTemplates.isEmpty)
    }
  }

  func testDismissSuggestionRemovesSuggestionAndCallsService() async {
    let mock = BudgetPlannerServiceMock()
    mock.suggestionsResult = .success(
      ReportSuggestionsResponse(
        generatedAt: "2026-04-08T10:00:00Z",
        suggestions: [
          ReportSuggestionResponse(
            id: "unplanned-2026-04-01-300",
            title: "High unplanned spend",
            message: "Unplanned spending is high.",
            severity: .high,
            category: .unplannedSpend,
            monthStart: "2026-04-01",
            recommendedSavings: 150,
            detailPayload: [:]
          )
        ]
      )
    )

    let viewModel = await MainActor.run {
      BudgetPlannerViewModel(monthlySnapshots: [], activities: [], expensesService: mock)
    }

    await viewModel.load(force: true)
    guard let suggestion = await MainActor.run(body: { viewModel.topReportSuggestion }) else {
      XCTFail("Expected suggestion")
      return
    }

    await MainActor.run {
      viewModel.dismissSuggestion(suggestion)
    }
    try? await Task.sleep(nanoseconds: 30_000_000)

    await MainActor.run {
      XCTAssertNil(viewModel.topReportSuggestion)
      XCTAssertEqual(mock.dismissedSuggestionIds, [suggestion.id])
    }
  }

  func testAddOrUpdatePlanItemCreatesSnapshotWhenMissingAndPersistsZeroAmount() async {
    let mock = BudgetPlannerServiceMock()
    let createdSnapshotID = "11111111-1111-1111-1111-111111111111"
    mock.createSnapshotResult = .success(
      BudgetSnapshotResponse(
        id: createdSnapshotID,
        monthStart: "2026-06-01",
        netSalary: 3200,
        targetShares: [
          BudgetPillar.fundamentals.rawValue: 0.5,
          BudgetPillar.futureYou.rawValue: 0.2,
          BudgetPillar.fun.rawValue: 0.3
        ]
      )
    )
    mock.createPlanItemResult = .success(
      BudgetPlanItemResponse(
        id: UUID().uuidString,
        snapshotId: createdSnapshotID,
        title: "Rent",
        plannedAmount: 0,
        pillar: .fundamentals,
        splitMode: .personal,
        userSharePercent: 100,
        createdAt: nil,
        updatedAt: nil
      )
    )

    let viewModel = await MainActor.run {
      BudgetPlannerViewModel(monthlySnapshots: [], activities: [], expensesService: mock)
    }

    await MainActor.run {
      viewModel.selectMonth(makeMonth(2026, 6))
      viewModel.addOrUpdatePlanItem(
        BudgetPlanItemDraft(
          title: "Rent",
          plannedAmount: 0,
          pillar: .fundamentals
        )
      )
    }

    for _ in 0..<60 where mock.createPlanItemRequests.isEmpty {
      try? await Task.sleep(nanoseconds: 20_000_000)
    }

    let expectedMonthStart = formattedDayString(makeMonth(2026, 6))
    XCTAssertEqual(mock.createBudgetSnapshotRequests.count, 1)
    XCTAssertEqual(mock.createBudgetSnapshotRequests.first?.monthStart, expectedMonthStart)
    XCTAssertEqual(mock.createPlanItemRequests.count, 1)
    XCTAssertEqual(mock.createPlanItemRequests.first?.snapshotId, createdSnapshotID)
    XCTAssertEqual(mock.createPlanItemRequests.first?.plannedAmount ?? -1, 0, accuracy: 0.001)
    XCTAssertEqual(mock.createPlanItemRequests.first?.title, "Rent")
  }

  // MARK: - Fields the edit form does not show

  private static let snapshotID = "11111111-1111-4111-8111-111111111111"
  private static let itemID = "22222222-2222-4222-8222-222222222222"

  /// A month with one item that uses every field the web app can set.
  private func makeLoadedPlanner(plannedAmount: Double = 416.625) async -> (BudgetPlannerViewModel, BudgetPlannerServiceMock) {
    let mock = BudgetPlannerServiceMock()
    mock.snapshotsResult = .success([
      BudgetSnapshotResponse(id: Self.snapshotID, monthStart: "2026-04-01", netSalary: 3333, targetShares: [:])
    ])
    mock.itemsResult = .success([
      BudgetPlanItemResponse(
        id: Self.itemID,
        snapshotId: Self.snapshotID,
        title: "ETF",
        plannedAmount: plannedAmount,
        pillar: .futureYou,
        categoryId: "cat-1",
        splitMode: .shared,
        userSharePercent: 60,
        targetType: .percentageIncome,
        incomePercentage: 12.5,
        thresholdOverride: 90,
        allocationKind: .investmentContribution,
        reallocationEligible: true,
        destinationFinancialGoalId: "goal-1",
        destinationPortfolioListId: "list-1"
      )
    ])
    let viewModel = BudgetPlannerViewModel(monthlySnapshots: [], activities: [], expensesService: mock)
    await viewModel.load(force: true)
    viewModel.selectMonth(makeMonth(2026, 4))
    return (viewModel, mock)
  }

  private func assertKeepsHiddenFields(_ request: BudgetPlanItemRequest, line: UInt = #line) {
    XCTAssertEqual(request.thresholdOverride, 90, line: line)
    XCTAssertEqual(request.allocationKind, .investmentContribution, line: line)
    XCTAssertTrue(request.reallocationEligible, line: line)
    XCTAssertEqual(request.destinationFinancialGoalId, "goal-1", line: line)
    XCTAssertEqual(request.destinationPortfolioListId, "list-1", line: line)
  }

  /// Renames the item and saves it, with the amount left as it is or typed.
  private func requestAfterEditing(stored: Double = 416.625, typed: Double? = nil) async throws -> BudgetPlanItemRequest {
    let (viewModel, mock) = await makeLoadedPlanner(plannedAmount: stored)
    let item = try XCTUnwrap(viewModel.selectedMonthSnapshot?.items.first)

    viewModel.addOrUpdatePlanItem(
      BudgetPlanItemDraft(
        itemID: item.id,
        title: "World ETF",
        plannedAmount: typed ?? item.plannedAmount,
        pillar: .fun,
        categoryId: nil,
        splitMode: .personal,
        userSharePercent: 100
      )
    )
    for _ in 0..<100 where mock.updatePlanItemRequests.isEmpty {
      try? await Task.sleep(for: .milliseconds(20))
    }
    return try XCTUnwrap(mock.updatePlanItemRequests.first)
  }

  func testEditingAPlanItemKeepsTheFieldsTheFormDoesNotShow() async throws {
    let request = try await requestAfterEditing()

    XCTAssertEqual(request.title, "World ETF")
    XCTAssertEqual(request.pillar, .fun)
    XCTAssertNil(request.categoryId, "cleared in the form")
    XCTAssertEqual(request.splitMode, .personal)
    XCTAssertEqual(request.userSharePercent, 100)
    XCTAssertEqual(request.plannedAmount, 416.625)
    XCTAssertEqual(request.targetType, .percentageIncome)
    XCTAssertEqual(request.incomePercentage, 12.5)
    assertKeepsHiddenFields(request)
  }

  /// The server ignores the amount of a percentage item and stores salary times
  /// percentage. After a reallocation or a salary change the stored amount is a
  /// different one, and a rename must not change it: 12.5% of 3333 is 416.625.
  func testRenamingAnItemWhoseAmountIsNotThePercentageKeepsTheAmount() async throws {
    for stored in [516.625, 416.61, 416.64] {
      let request = try await requestAfterEditing(stored: stored)
      XCTAssertEqual(request.plannedAmount, stored)
      XCTAssertEqual(request.targetType, .fixed, "\(stored)")
      XCTAssertNil(request.incomePercentage, "\(stored)")
      assertKeepsHiddenFields(request)
    }
    // Stored to the cent: still the percentage's amount.
    let rounded = try await requestAfterEditing(stored: 416.63)
    XCTAssertEqual(rounded.targetType, .percentageIncome)
    XCTAssertEqual(rounded.incomePercentage, 12.5)
  }

  /// A typed amount wins exactly, however close to the percentage's it is.
  func testEditingTheAmountOfAPercentageItemMakesItFixed() async throws {
    for typed in [450, 416.64, 416.63, 416.62, 0] {
      let request = try await requestAfterEditing(typed: typed)

      XCTAssertEqual(request.plannedAmount, typed)
      XCTAssertEqual(request.targetType, .fixed, "\(typed)")
      XCTAssertNil(request.incomePercentage, "\(typed)")
      assertKeepsHiddenFields(request)
    }
  }

  /// Typing exactly what the percentage gives needs no change of kind.
  func testTypingTheAmountOfThePercentageKeepsIt() async throws {
    let request = try await requestAfterEditing(stored: 516.625, typed: 416.625)
    XCTAssertEqual(request.targetType, .percentageIncome)
    XCTAssertEqual(request.incomePercentage, 12.5)
  }

  func testTheServersReplyIsShownAfterAnUpdate() async throws {
    let (viewModel, mock) = await makeLoadedPlanner()
    let item = try XCTUnwrap(viewModel.selectedMonthSnapshot?.items.first)
    mock.updatePlanItemResult = .success(
      BudgetPlanItemResponse(
        id: Self.itemID, snapshotId: Self.snapshotID, title: "World ETF (server)", plannedAmount: 480, pillar: .futureYou
      )
    )
    viewModel.addOrUpdatePlanItem(
      BudgetPlanItemDraft(itemID: item.id, title: "World ETF", plannedAmount: 450, pillar: .futureYou)
    )
    for _ in 0..<100 where viewModel.selectedMonthSnapshot?.items.first?.title != "World ETF (server)" {
      try? await Task.sleep(for: .milliseconds(20))
    }
    XCTAssertEqual(mock.updatePlanItemRequests.map(\.plannedAmount), [450])
    XCTAssertEqual(viewModel.selectedMonthSnapshot?.items.map(\.title), ["World ETF (server)"])
    XCTAssertEqual(viewModel.selectedMonthSnapshot?.items.map(\.plannedAmount), [480])
    XCTAssertNil(viewModel.errorMessage)
  }

  /// Filling in defaults for the fields the form does not show would clear them.
  func testEditingAnItemThatIsNotLoadedSendsNothing() async {
    let (viewModel, mock) = await makeLoadedPlanner()
    viewModel.addOrUpdatePlanItem(
      BudgetPlanItemDraft(itemID: UUID(), title: "World ETF", plannedAmount: 450, pillar: .fun)
    )
    for _ in 0..<15 where mock.updatePlanItemRequests.isEmpty {
      try? await Task.sleep(for: .milliseconds(20))
    }
    XCTAssertTrue(mock.updatePlanItemRequests.isEmpty)
    XCTAssertTrue(mock.createPlanItemRequests.isEmpty)
    XCTAssertNotNil(viewModel.errorMessage)
  }

  private func requestAfterCopying(stored: Double, nextSalary: Double) async throws -> BudgetPlanItemRequest {
    let (viewModel, mock) = await makeLoadedPlanner(plannedAmount: stored)
    mock.createSnapshotResult = .success(
      BudgetSnapshotResponse(
        id: "33333333-3333-4333-8333-333333333333",
        monthStart: "2026-05-01",
        netSalary: nextSalary,
        targetShares: [:]
      )
    )

    viewModel.createNextMonthPlan()
    for _ in 0..<100 where mock.createPlanItemRequests.isEmpty {
      try? await Task.sleep(for: .milliseconds(20))
    }
    return try XCTUnwrap(mock.createPlanItemRequests.first)
  }

  func testCopyingThePlanToNextMonthKeepsTheWholeItem() async throws {
    let request = try await requestAfterCopying(stored: 416.625, nextSalary: 3333)
    XCTAssertEqual(request.snapshotId, "33333333-3333-4333-8333-333333333333")
    XCTAssertEqual(request.title, "ETF")
    XCTAssertEqual(request.categoryId, "cat-1")
    XCTAssertEqual(request.plannedAmount, 416.625)
    XCTAssertEqual(request.targetType, .percentageIncome)
    XCTAssertEqual(request.incomePercentage, 12.5)
    assertKeepsHiddenFields(request)
  }

  /// The copy shows the same amounts, so the server must store them: neither a
  /// reallocated amount nor another salary may change one.
  func testCopyingThePlanToNextMonthKeepsAnAmountThatIsNotThePercentage() async throws {
    for (stored, nextSalary) in [(516.625, 3333.0), (416.625, 3200.0)] {
      let request = try await requestAfterCopying(stored: stored, nextSalary: nextSalary)
      XCTAssertEqual(request.plannedAmount, stored)
      XCTAssertEqual(request.targetType, .fixed, "\(stored) on \(nextSalary)")
      XCTAssertNil(request.incomePercentage, "\(stored) on \(nextSalary)")
      assertKeepsHiddenFields(request)
    }
  }

  func testRecordExpenseInAnotherMonthSwitchesSelectedMonth() async {
    let mock = BudgetPlannerServiceMock()
    mock.createExpenseResult = .success(
      ExpenseResponse(
        id: "11111111-1111-4111-8111-111111111111",
        title: "Coffee",
        amount: 6,
        pillar: .fun,
        occurredOn: "2026-05-12",
        linkedPlanItemId: nil,
        splitMode: .personal,
        userSharePercent: 100,
        createdAt: nil,
        updatedAt: nil
      )
    )
    mock.expensesResult = .success(
      [
        ExpenseResponse(
          id: "11111111-1111-4111-8111-111111111111",
          title: "Coffee",
          amount: 6,
          pillar: .fun,
          occurredOn: "2026-05-12",
          linkedPlanItemId: nil,
          splitMode: .personal,
          userSharePercent: 100,
          createdAt: nil,
          updatedAt: nil
        )
      ]
    )

    let april = makeMonth(2026, 4)
    let mayDate = makeDate(2026, 5, 12)
    let viewModel = await MainActor.run {
      BudgetPlannerViewModel(
        monthlySnapshots: [MonthlyBudgetSnapshot(monthStart: april, netSalary: 3000, items: [])],
        activities: [],
        expensesService: mock
      )
    }

    let didSave = await viewModel.recordExpenseAndWait(
      BudgetActivityDraft(
        title: "Coffee",
        amount: 6,
        pillar: .fun,
        occurredOn: mayDate
      )
    )

    await MainActor.run {
      XCTAssertTrue(didSave)
      XCTAssertEqual(viewModel.selectedMonthStart, makeMonth(2026, 5))
    }
    XCTAssertEqual(mock.createExpenseRequests.count, 1)
    XCTAssertEqual(mock.createExpenseRequests.first?.occurredOn, formattedDayString(mayDate))
    XCTAssertEqual(mock.createExpenseRequests.first?.title, "Coffee")
  }

  func testRecordExpenseInMonthWithoutSnapshotDoesNotCreateLocalSnapshotPlaceholder() async {
    let mock = BudgetPlannerServiceMock()
    mock.createExpenseResult = .success(
      ExpenseResponse(
        id: "22222222-2222-4222-8222-222222222222",
        title: "Food",
        amount: 50,
        pillar: .fun,
        occurredOn: "2026-05-08",
        linkedPlanItemId: nil,
        splitMode: .personal,
        userSharePercent: 100,
        createdAt: nil,
        updatedAt: nil
      )
    )
    mock.expensesResult = .success(
      [
        ExpenseResponse(
          id: "22222222-2222-4222-8222-222222222222",
          title: "Food",
          amount: 50,
          pillar: .fun,
          occurredOn: "2026-05-08",
          linkedPlanItemId: nil,
          splitMode: .personal,
          userSharePercent: 100,
          createdAt: nil,
          updatedAt: nil
        )
      ]
    )

    let april = makeMonth(2026, 4)
    let mayDate = makeDate(2026, 5, 8)
    let viewModel = await MainActor.run {
      BudgetPlannerViewModel(
        monthlySnapshots: [MonthlyBudgetSnapshot(monthStart: april, netSalary: 2050, items: [])],
        activities: [],
        expensesService: mock
      )
    }

    let didSave = await viewModel.recordExpenseAndWait(
      BudgetActivityDraft(
        title: "Food",
        amount: 50,
        pillar: .fun,
        occurredOn: mayDate
      )
    )

    await MainActor.run {
      XCTAssertTrue(didSave)
      XCTAssertEqual(viewModel.selectedMonthStart, makeMonth(2026, 5))
      XCTAssertNil(viewModel.selectedMonthSnapshot)
      XCTAssertEqual(viewModel.selectedMonthActualTotal, 50, accuracy: 0.001)
    }
  }

  func testLoadReturnsEmptySummariesWhenReportEndpointsReturnEmpty() async {
    let mock = BudgetPlannerServiceMock()
    mock.monthlyReportsResult = .success([])
    mock.yearlyReportsResult = .success([])
    mock.expensesResult = .success(
      [
        ExpenseResponse(
          id: "33333333-3333-4333-8333-333333333333",
          title: "Groceries",
          amount: 120,
          pillar: .fundamentals,
          occurredOn: "2026-04-08",
          linkedPlanItemId: nil,
          splitMode: .personal,
          userSharePercent: 100,
          createdAt: nil,
          updatedAt: nil
        )
      ]
    )

    let viewModel = await MainActor.run {
      BudgetPlannerViewModel(monthlySnapshots: [], activities: [], expensesService: mock)
    }

    await viewModel.load(force: true)

    await MainActor.run {
      XCTAssertTrue(viewModel.selectedYearSummaries.isEmpty)
      XCTAssertEqual(viewModel.selectedYearActualTotal, 0, accuracy: 0.001)
      XCTAssertEqual(viewModel.selectedMonthActualTotal, 120, accuracy: 0.001)
    }
  }

  func testForceLoadQueuesOneFollowUpReloadWhenCalledDuringLoad() async {
    let mock = BudgetPlannerServiceMock()
    mock.getSnapshotsDelayNanos = 150_000_000

    let viewModel = await MainActor.run {
      BudgetPlannerViewModel(monthlySnapshots: [], activities: [], expensesService: mock)
    }

    let firstLoadTask = Task {
      await viewModel.load(force: true)
    }
    try? await Task.sleep(nanoseconds: 30_000_000)

    await viewModel.load(force: true)
    await firstLoadTask.value

    XCTAssertEqual(mock.getSnapshotsCallCount, 2)
  }

  func testBeginPlannedItemDraftAddsPlaceholderAndCancelRemovesIt() async {
    let mock = BudgetPlannerServiceMock()
    mock.createSnapshotResult = .success(
      BudgetSnapshotResponse(
        id: "A1BF8A69-5CF6-49E4-B291-6E920B34E7DE",
        monthStart: "2026-06-01",
        netSalary: 3200,
        targetShares: [
          BudgetPillar.fundamentals.rawValue: 0.5,
          BudgetPillar.futureYou.rawValue: 0.2,
          BudgetPillar.fun.rawValue: 0.3
        ]
      )
    )

    let viewModel = await MainActor.run {
      BudgetPlannerViewModel(monthlySnapshots: [], activities: [], expensesService: mock)
    }

    await MainActor.run {
      viewModel.selectMonth(makeMonth(2026, 6))
    }
    let resolvedDraft = await viewModel.beginPlannedItemDraft(pillar: .fundamentals)

    await MainActor.run {
      guard let resolvedDraft else {
        XCTFail("Expected a draft")
        return
      }
      XCTAssertEqual(viewModel.items(for: .fundamentals).count, 1)
      XCTAssertEqual(viewModel.items(for: .fundamentals).first?.plannedAmount ?? -1, 0, accuracy: 0.001)
      viewModel.cancelPlanItemDraft(resolvedDraft)
      XCTAssertTrue(viewModel.items(for: .fundamentals).isEmpty)
    }
  }

  // MARK: - Month rollover

  private func makeSnapshotResponse(_ monthStart: String, id: String) -> BudgetSnapshotResponse {
    BudgetSnapshotResponse(
      id: id,
      monthStart: monthStart,
      netSalary: 3000,
      targetShares: [
        BudgetPillar.fundamentals.rawValue: 0.5,
        BudgetPillar.futureYou.rawValue: 0.2,
        BudgetPillar.fun.rawValue: 0.3
      ],
      createdAt: nil,
      updatedAt: nil
    )
  }

  private var julySnapshot: BudgetSnapshotResponse { makeSnapshotResponse("2026-07-01", id: "11111111-1111-4111-8111-111111111111") }
  private var augustSnapshot: BudgetSnapshotResponse { makeSnapshotResponse("2026-08-01", id: "22222222-2222-4222-8222-222222222222") }
  private var septemberSnapshot: BudgetSnapshotResponse { makeSnapshotResponse("2026-09-01", id: "33333333-3333-4333-8333-333333333333") }

  func testMonthChangeReloadsAndSelectsCurrentMonth() async {
    let mock = BudgetPlannerServiceMock()
    mock.snapshotsResult = .success([julySnapshot, augustSnapshot])
    let clock = MutableClock(makeDate(2026, 8, 31))
    let viewModel = await MainActor.run {
      BudgetPlannerViewModel(monthlySnapshots: [], activities: [], expensesService: mock, now: { clock.now })
    }

    await viewModel.load()
    await MainActor.run {
      XCTAssertEqual(viewModel.selectedMonthStart, makeMonth(2026, 8))
    }

    clock.now = makeDate(2026, 9, 1)
    mock.snapshotsResult = .success([julySnapshot, augustSnapshot, septemberSnapshot])

    await viewModel.refreshIfMonthChanged()

    await MainActor.run {
      XCTAssertEqual(viewModel.selectedMonthStart, makeMonth(2026, 9))
    }
    XCTAssertEqual(mock.getSnapshotsCallCount, 2)
    XCTAssertTrue(mock.createBudgetSnapshotRequests.isEmpty)
  }

  func testSameMonthForegroundDoesNotReloadOrMoveSelection() async {
    let mock = BudgetPlannerServiceMock()
    mock.snapshotsResult = .success([julySnapshot, augustSnapshot])
    let clock = MutableClock(makeDate(2026, 8, 20))
    let viewModel = await MainActor.run {
      BudgetPlannerViewModel(monthlySnapshots: [], activities: [], expensesService: mock, now: { clock.now })
    }

    await viewModel.load()
    await MainActor.run { viewModel.selectMonth(makeMonth(2026, 7)) }

    clock.now = makeDate(2026, 8, 21)
    await viewModel.refreshIfMonthChanged()

    await MainActor.run {
      XCTAssertEqual(viewModel.selectedMonthStart, makeMonth(2026, 7))
    }
    XCTAssertEqual(mock.getSnapshotsCallCount, 1)
  }

  /// "Set budget" in Reports asks for the report's month, also while Budget is
  /// loading for the first time.
  func testAMonthPickedDuringTheFirstLoadStays() async throws {
    let mock = BudgetPlannerServiceMock()
    mock.snapshotsResult = .success([julySnapshot, augustSnapshot])
    mock.getSnapshotsDelayNanos = 150_000_000
    let today = makeDate(2026, 8, 20)
    let july = makeMonth(2026, 7)
    let viewModel = await MainActor.run {
      BudgetPlannerViewModel(monthlySnapshots: [], activities: [], expensesService: mock, now: { today })
    }

    let firstLoad = Task { await viewModel.load() }
    for _ in 0..<100 where mock.getSnapshotsCallCount == 0 {
      try await Task.sleep(nanoseconds: 1_000_000)
    }
    await viewModel.load(force: true)
    await MainActor.run { viewModel.selectMonth(july) }
    await firstLoad.value

    XCTAssertEqual(mock.getSnapshotsCallCount, 2, "The first load was over too early to test anything")
    await MainActor.run {
      XCTAssertEqual(viewModel.selectedMonthStart, july)
    }
  }

  func testMonthChangedButServerLacksCurrentMonthKeepsNewestAndRetriesNextTime() async {
    let mock = BudgetPlannerServiceMock()
    mock.snapshotsResult = .success([julySnapshot, augustSnapshot])
    let clock = MutableClock(makeDate(2026, 8, 31))
    let viewModel = await MainActor.run {
      BudgetPlannerViewModel(monthlySnapshots: [], activities: [], expensesService: mock, now: { clock.now })
    }

    await viewModel.load()
    clock.now = makeDate(2026, 9, 1)

    await viewModel.refreshIfMonthChanged()
    await MainActor.run {
      XCTAssertEqual(viewModel.selectedMonthStart, makeMonth(2026, 8))
    }
    XCTAssertEqual(mock.getSnapshotsCallCount, 2)
    XCTAssertTrue(mock.createBudgetSnapshotRequests.isEmpty)

    // Current month still missing server-side: keep retrying on later foregrounds.
    await viewModel.refreshIfMonthChanged()
    XCTAssertEqual(mock.getSnapshotsCallCount, 3)
  }

  func testFirstLoadInNewMonthSelectsCurrentMonthOverStaleSelection() async {
    let mock = BudgetPlannerServiceMock()
    mock.snapshotsResult = .success([augustSnapshot, septemberSnapshot])
    let clock = MutableClock(makeDate(2026, 9, 1))
    let viewModel = await MainActor.run {
      BudgetPlannerViewModel(
        monthlySnapshots: [MonthlyBudgetSnapshot(monthStart: makeMonth(2026, 8), netSalary: 3000, items: [])],
        activities: [],
        expensesService: mock,
        now: { clock.now }
      )
    }
    await MainActor.run {
      XCTAssertEqual(viewModel.selectedMonthStart, makeMonth(2026, 8))
    }

    await viewModel.load()

    await MainActor.run {
      XCTAssertEqual(viewModel.selectedMonthStart, makeMonth(2026, 9))
    }
  }

  private func makeMonth(_ year: Int, _ month: Int) -> Date {
    calendar.date(from: DateComponents(year: year, month: month, day: 1)) ?? .now
  }

  private func makeDate(_ year: Int, _ month: Int, _ day: Int) -> Date {
    calendar.date(from: DateComponents(year: year, month: month, day: day)) ?? .now
  }

  private func formattedDayString(_ date: Date) -> String {
    dayFormatter.string(from: date)
  }
}

/// For the tests in this target: the same user stays signed in.
extension BudgetPlannerViewModel {
  convenience init(
    monthlySnapshots: [MonthlyBudgetSnapshot],
    activities: [BudgetActivity],
    expensesService: (any ExpensesServicing)? = nil,
    now: @escaping () -> Date = { Date() }
  ) {
    if let expensesService {
      self.init(
        monthlySnapshots: monthlySnapshots, activities: activities, expensesService: expensesService,
        signedInUserID: { "user-1" }, now: now
      )
    } else {
      self.init(
        monthlySnapshots: monthlySnapshots, activities: activities, signedInUserID: { "user-1" }, now: now
      )
    }
  }
}

private final class BudgetPlannerServiceMock: ExpensesServicing, @unchecked Sendable {
  var snapshotsResult: Result<[BudgetSnapshotResponse], Error> = .success(
    [
      BudgetSnapshotResponse(
        id: "6CC8C5FE-39A5-4E53-94B4-4BE6A7A66A7D",
        monthStart: "2026-04-01",
        netSalary: 3000,
        targetShares: [
          BudgetPillar.fundamentals.rawValue: 0.5,
          BudgetPillar.futureYou.rawValue: 0.2,
          BudgetPillar.fun.rawValue: 0.3
        ],
        createdAt: nil,
        updatedAt: nil
      )
    ]
  )
  var itemsResult: Result<[BudgetPlanItemResponse], Error> = .success([])
  var expensesResult: Result<[ExpenseResponse], Error> = .success([])
  var monthlyReportsResult: Result<[BudgetMonthSummaryResponse], Error> = .success(
    [
      BudgetMonthSummaryResponse(
        monthStart: "2026-04-01",
        planned: 1000,
        actual: 900,
        salary: 3000,
        pillarActuals: [:],
        pillarPlans: [:]
      )
    ]
  )
  var yearlyReportsResult: Result<[BudgetYearSummaryResponse], Error> = .success([])
  var createSnapshotResult: Result<BudgetSnapshotResponse, Error> = .failure(MockPlannerError.notConfigured)
  var updateSnapshotResult: Result<BudgetSnapshotResponse, Error> = .failure(MockPlannerError.notConfigured)
  var createPlanItemResult: Result<BudgetPlanItemResponse, Error> = .failure(MockPlannerError.notConfigured)
  var updatePlanItemResult: Result<BudgetPlanItemResponse, Error> = .failure(MockPlannerError.notConfigured)
  var createExpenseResult: Result<ExpenseResponse, Error> = .failure(MockPlannerError.notConfigured)
  var categoriesResult: Result<[ExpenseCategoryResponse], Error> = .success([])
  var recurringTemplatesResult: Result<[RecurringTemplateResponse], Error> = .success([])

  var suggestionsResult: Result<ReportSuggestionsResponse, Error> = .success(
    ReportSuggestionsResponse(generatedAt: "", suggestions: [])
  )
  var getSnapshotsDelayNanos: UInt64 = 0
  var suggestionsDelayNanos: UInt64 = 0
  var getSnapshotsCallCount = 0
  /// "2026-3", or "all".
  var snapshotQueries: [String] = []
  /// Fails the request for all budgets only.
  var allSnapshotsError: Error?
  /// The answer for all budgets is read, but only arrives once this is false.
  var isHoldingAllSnapshots = false
  /// Updates wait before they reach the server.
  var isHoldingUpdates = false
  /// Updates are stored, and then answered with an error.
  var losesUpdateAnswers = false
  var createBudgetSnapshotRequests: [BudgetSnapshotRequest] = []
  var updateSnapshotRequests: [BudgetSnapshotRequest] = []
  var updatedSnapshotIDs: [String] = []
  var createPlanItemRequests: [BudgetPlanItemRequest] = []
  var updatePlanItemRequests: [BudgetPlanItemRequest] = []
  var createExpenseRequests: [ExpenseRequest] = []
  var dismissedSuggestionIds: [String] = []

  func getHouseholdPartner() async throws -> HouseholdPartnerProfileResponse {
    HouseholdPartnerProfileResponse(displayName: "Partner")
  }

  func updateHouseholdPartner(payload _: HouseholdPartnerProfileRequest) async throws -> HouseholdPartnerProfileResponse {
    HouseholdPartnerProfileResponse(displayName: "Partner")
  }

  func getSnapshots(year: Int?, month: Int?) async throws -> [BudgetSnapshotResponse] {
    getSnapshotsCallCount += 1
    if let year, let month { snapshotQueries.append("\(year)-\(month)") } else {
      snapshotQueries.append("all")
      if let allSnapshotsError { throw allSnapshotsError }
    }
    // What the server had when it was asked, even when the answer takes its time.
    let answer = snapshotsResult
    if getSnapshotsDelayNanos > 0 {
      try? await Task.sleep(nanoseconds: getSnapshotsDelayNanos)
    }
    while month == nil, isHoldingAllSnapshots { await Task.yield() }
    return try answer.get()
  }

  func createBudgetSnapshot(request: BudgetSnapshotRequest) async throws -> BudgetSnapshotResponse {
    createBudgetSnapshotRequests.append(request)
    let created = try createSnapshotResult.get()
    if let snapshots = try? snapshotsResult.get() { snapshotsResult = .success(snapshots + [created]) }
    return created
  }

  func updateSnapshot(snapshotId: String, payload: BudgetSnapshotRequest) async throws -> BudgetSnapshotResponse {
    updateSnapshotRequests.append(payload)
    updatedSnapshotIDs.append(snapshotId)
    while isHoldingUpdates { await Task.yield() }
    let updated = try updateSnapshotResult.get()
    // A real backend returns the updated snapshot on the next list too. Without
    // this, the reload that follows every mutation served the stale
    // snapshotsResult and silently reverted the change under test.
    if var snapshots = try? snapshotsResult.get() {
      snapshots.removeAll { $0.monthStart == updated.monthStart }
      snapshots.append(updated)
      snapshotsResult = .success(snapshots)
    }
    if losesUpdateAnswers { throw URLError(.timedOut) }
    return updated
  }

  func deleteSnapshot(snapshotId _: String) async throws {}

  func getSnapshotItems(snapshotId _: String) async throws -> [BudgetPlanItemResponse] { [] }

  func getAllPlanItems() async throws -> [BudgetPlanItemResponse] {
    try itemsResult.get()
  }

  func createPlanItem(payload: BudgetPlanItemRequest) async throws -> BudgetPlanItemResponse {
    createPlanItemRequests.append(payload)
    return try createPlanItemResult.get()
  }

  func updatePlanItem(itemId _: String, payload: BudgetPlanItemRequest) async throws -> BudgetPlanItemResponse {
    updatePlanItemRequests.append(payload)
    let updated = try updatePlanItemResult.get()
    // As the server does: the next read returns what was stored.
    itemsResult = .success([updated])
    return updated
  }

  func deletePlanItem(itemId _: String) async throws {}

  private(set) var getExpensesCallCount = 0
  /// A newer server's cursor is the last expense, and its next page goes on
  /// right after it.
  var cursorIsAPlace = false

  /// Pages as the server does: newest first, 50 unless asked, never more than
  /// 200, and a cursor whose next page starts the day before, so that what is
  /// left of the last day is in neither page.
  func getExpenses(from: String?, to: String?, cursor: String? = nil, limit: Int? = nil) async throws -> (items: [ExpenseResponse], nextCursor: String?) {
    getExpensesCallCount += 1
    var found = try expensesResult.get()
      .filter { expense in
        (from.map { expense.occurredOn >= $0 } ?? true) && (to.map { expense.occurredOn <= $0 } ?? true)
      }
      .sorted { ($0.occurredOn, $0.id) > ($1.occurredOn, $1.id) }
    if let cursor {
      found = cursorIsAPlace
        ? Array(found.drop { $0.id != cursor }.dropFirst())
        : found.filter { $0.occurredOn < String(cursor.prefix(10)) }
    }
    let page = Array(found.prefix(max(1, min(limit ?? 50, 200))))
    let next = page.last.map { cursorIsAPlace ? $0.id : "\($0.occurredOn)T00:00:00.000Z" }
    return (page, found.count > page.count ? next : nil)
  }

  func createExpense(request: ExpenseRequest) async throws -> ExpenseResponse {
    createExpenseRequests.append(request)
    return try createExpenseResult.get()
  }

  private(set) var updateExpenseRequests: [ExpenseRequest] = []
  var updateExpenseResult: Result<ExpenseResponse, Error> = .failure(MockPlannerError.notConfigured)

  func updateExpense(expenseId _: String, payload: ExpenseRequest) async throws -> ExpenseResponse {
    updateExpenseRequests.append(payload)
    return try updateExpenseResult.get()
  }

  var deleteExpenseError: Error?

  func deleteExpense(expenseId _: String) async throws {
    if let deleteExpenseError { throw deleteExpenseError }
  }

  func getCategories() async throws -> [ExpenseCategoryResponse] {
    try categoriesResult.get()
  }

  func createCategory(payload _: ExpenseCategoryRequest) async throws -> ExpenseCategoryResponse {
    throw MockPlannerError.notConfigured
  }

  func deleteCategory(categoryId _: String) async throws {}

  func getRecurringTemplates() async throws -> [RecurringTemplateResponse] {
    try recurringTemplatesResult.get()
  }

  func createRecurringTemplate(payload _: RecurringTemplateRequest) async throws -> RecurringTemplateResponse {
    throw MockPlannerError.notConfigured
  }

  func updateRecurringTemplate(
    templateId _: String,
    payload _: RecurringTemplateRequest
  ) async throws -> RecurringTemplateResponse {
    throw MockPlannerError.notConfigured
  }

  func deleteRecurringTemplate(templateId _: String) async throws {}

  func getReportsOverview(from _: String?, to _: String?) async throws -> ReportsOverviewResponse {
    ReportsOverviewResponse(
      generatedAt: "",
      portfolioStatistics: ImportedStocksStatisticsDTO(
        totalPositions: 0,
        totalMarketValue: 0,
        totalCostBasis: 0,
        totalUnrealizedPnl: 0,
        totalRealizedPnl: 0,
        stockSummaries: [],
        stockAllocations: [],
        sectorAllocations: [],
        calendarPerformance: []
      ),
      monthlySummaries: [],
      yearlySummaries: [],
      latestMonthSummary: nil,
      latestPillarSummaries: [],
      cashFlow: []
    )
  }

  func getMonthlyExpenseReports(from _: String?, to _: String?) async throws -> [BudgetMonthSummaryResponse] {
    try monthlyReportsResult.get()
  }

  func getYearlyExpenseReports(from _: String?, to _: String?) async throws -> [BudgetYearSummaryResponse] {
    try yearlyReportsResult.get()
  }

  func getReportSuggestions(from _: String?, to _: String?) async throws -> ReportSuggestionsResponse {
    if suggestionsDelayNanos > 0 {
      try? await Task.sleep(nanoseconds: suggestionsDelayNanos)
    }
    return try suggestionsResult.get()
  }

  func dismissReportSuggestion(id: String) async throws {
    dismissedSuggestionIds.append(id)
  }
}

private enum MockPlannerError: LocalizedError {
  case notConfigured

  var errorDescription: String? { "Not configured." }
}

private final class MutableClock: @unchecked Sendable {
  var now: Date
  init(_ now: Date) { self.now = now }
}
