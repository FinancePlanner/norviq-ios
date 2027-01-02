import Foundation
import StockPlanShared
import XCTest

@testable import financeplan

@MainActor
final class ReportsViewModelTests: XCTestCase {
  func testLoadWithoutForceUsesCachedResultAfterInitialSuccess() async {
    let service = MockExpensesService()
    service.partnerResult = .success(HouseholdPartnerProfileResponse(displayName: "Ana"))
    service.reportsOverviewResult = .success(makeReportsOverview())

    let viewModel = ReportsViewModel(expensesService: service)
    await viewModel.load()
    await viewModel.load()

    XCTAssertEqual(service.getHouseholdPartnerCalls, 1)
    XCTAssertEqual(service.getReportsOverviewCalls, 1)
    XCTAssertEqual(viewModel.partnerDisplayName, "Ana")
  }

  func testLoadWithForceRefetchesAfterInitialSuccess() async {
    let service = MockExpensesService()
    service.partnerResult = .success(HouseholdPartnerProfileResponse(displayName: "Ana"))
    service.reportsOverviewResult = .success(makeReportsOverview())

    let viewModel = ReportsViewModel(expensesService: service)
    await viewModel.load()
    await viewModel.load(force: true)

    XCTAssertEqual(service.getHouseholdPartnerCalls, 2)
    XCTAssertEqual(service.getReportsOverviewCalls, 2)
  }

  func testLoadMapsAndSortsMonthSummariesNewestFirst() async {
    let service = MockExpensesService()
    service.partnerResult = .success(HouseholdPartnerProfileResponse(displayName: "Partner X"))
    service.reportsOverviewResult = .success(
      makeReportsOverview(
        monthly: [
          makeMonthSummary(monthStart: "2026-01-01", planned: 1000, actual: 950),
          makeMonthSummary(monthStart: "2026-03-01", planned: 1100, actual: 1050)
        ],
        latest: makeMonthSummary(monthStart: "2026-03-01", planned: 1100, actual: 1050)
      )
    )

    let viewModel = ReportsViewModel(expensesService: service)
    await viewModel.load()

    XCTAssertEqual(viewModel.monthlySummaries.count, 2)
    XCTAssertEqual(viewModel.monthlySummaries.first?.monthStart, makeDate(2026, 3, 1))
    XCTAssertEqual(viewModel.monthlySummaries.last?.monthStart, makeDate(2026, 1, 1))
    XCTAssertEqual(viewModel.latestMonthSummary?.monthStart, makeDate(2026, 3, 1))
    XCTAssertEqual(viewModel.partnerDisplayName, "Partner X")
  }

  /// As on Budget and Today: 60% of 1,050 and of 1,100 is yours.
  func testAMonthsStandingCountsYourShare() async {
    let service = MockExpensesService()
    service.partnerResult = .success(HouseholdPartnerProfileResponse(displayName: "Ana"))
    let march = makeMonthSummary(monthStart: "2026-03-01", planned: 1100, actual: 1050)
    service.reportsOverviewResult = .success(makeReportsOverview(monthly: [march], latest: march))

    let viewModel = ReportsViewModel(expensesService: service)
    await viewModel.load()

    XCTAssertEqual(viewModel.latestMonthSummary?.standing, BudgetStanding(budget: 3000, planned: 660, spent: 630))
  }

  // MARK: - Budget currency

  func testEachMonthIsInItsOwnBudgetsCurrency() async {
    let service = MockExpensesService()
    service.snapshotsResult = .success([makeBudget("2026-11-01", "EUR"), makeBudget("2026-12-01", "USD")])
    let december = makeMonthSummary(monthStart: "2026-12-01", planned: 0, actual: 706)
    service.reportsOverviewResult = .success(
      makeReportsOverview(monthly: [makeMonthSummary(monthStart: "2026-11-01", planned: 0, actual: 1), december], latest: december)
    )

    let viewModel = ReportsViewModel(expensesService: service)
    await viewModel.load()

    XCTAssertEqual(viewModel.latestMonthSummary?.currencyCode, "USD")
    XCTAssertEqual(viewModel.monthlySummaries.map(\.currencyCode), ["USD", "EUR"])
  }

  func testAMonthWithoutABudgetTakesTheLatestOnesCurrency() async {
    let service = MockExpensesService()
    service.snapshotsResult = .success([makeBudget("2026-11-01", "USD"), makeBudget("2026-10-01", "EUR")])
    let december = makeMonthSummary(monthStart: "2026-12-01", planned: 0, actual: 5)
    service.reportsOverviewResult = .success(makeReportsOverview(monthly: [december], latest: december))

    let viewModel = ReportsViewModel(expensesService: service)
    await viewModel.load()

    XCTAssertEqual(viewModel.latestMonthSummary?.currencyCode, "USD")
  }

  func testReportsOpensWithoutTheBudgetsAndGuessesNoCurrency() async {
    let service = MockExpensesService()
    let december = makeMonthSummary(monthStart: "2026-12-01", planned: 0, actual: 5)
    service.reportsOverviewResult = .success(makeReportsOverview(monthly: [december], latest: december))

    let viewModel = ReportsViewModel(expensesService: service)
    await viewModel.load()

    XCTAssertNil(viewModel.errorMessage)
    XCTAssertNotNil(viewModel.latestMonthSummary)
    XCTAssertNil(viewModel.latestMonthSummary?.currencyCode)
  }

  // MARK: - Where it went

  /// 352.50 of the shared rent and 148.20 of groceries.
  private func serviceWithDecember(spent: Double) -> MockExpensesService {
    let service = MockExpensesService()
    service.snapshotsResult = .success([makeBudget("2026-11-01", "USD"), makeBudget("2026-12-01", "USD")])
    service.snapshotItems = ["2026-12-01": [
      BudgetPlanItemResponse(
        id: UUID().uuidString, snapshotId: "2026-12-01", title: "Food", plannedAmount: 320, pillar: .fundamentals,
        categoryId: "food")
    ]]
    service.reportsOverviewResult = .success(
      makeReportsOverview(
        latest: BudgetMonthSummaryResponse(
          monthStart: "2026-12-01", planned: 320, actual: spent + 352.5, salary: 2000, myPlanned: 320,
          myActual: spent, partnerActual: 352.5, pillarActuals: [:], pillarPlans: [:])))
    service.expensesResult = .success([
      ExpenseResponse(
        id: UUID().uuidString, title: "Rent", amount: 705, pillar: .fundamentals, occurredOn: "2026-12-01",
        splitMode: .shared, userSharePercent: 50),
      ExpenseResponse(
        id: UUID().uuidString, title: "Lidl", amount: 148.2, pillar: .fundamentals, occurredOn: "2026-12-11",
        categoryId: "food")
    ])
    return service
  }

  func testTheLatestMonthIsTotalledByCategory() async {
    let service = serviceWithDecember(spent: 500.7)
    let viewModel = ReportsViewModel(expensesService: service)
    await viewModel.load()

    XCTAssertEqual(viewModel.latestCategorySpending?.map(\.title), [BudgetPillar.fundamentals.title, "Groceries"])
    XCTAssertEqual(viewModel.latestCategorySpending?.map(\.amount), [352.5, 148.2])
    XCTAssertEqual(viewModel.latestCategorySpending?.map(\.planned), [nil, 320])
    XCTAssertEqual(viewModel.latestShared?.total, 705)
    XCTAssertEqual(viewModel.latestShared?.mine, 352.5)
    XCTAssertEqual(service.expenseRanges, ["2026-12-01 to 2026-12-31"], "only the month in the report")
  }

  /// Read in Greenwich time, 1 December was still November west of it.
  func testTheMonthIsTheServersWhereverThePhoneIs() async throws {
    let zone = NSTimeZone.default
    defer { NSTimeZone.default = zone }
    NSTimeZone.default = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
    let viewModel = ReportsViewModel(expensesService: serviceWithDecember(spent: 500.7))
    await viewModel.load()

    let month = try XCTUnwrap(viewModel.latestMonthSummary).monthStart
    let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: month)
    XCTAssertEqual(parts, DateComponents(year: 2026, month: 12, day: 1), TimeZone.current.identifier)
  }

  func testRowsThatAreNotTheMonthsTotalAreLeftOut() async {
    let viewModel = ReportsViewModel(expensesService: serviceWithDecember(spent: 600))
    await viewModel.load()

    XCTAssertNotNil(viewModel.latestMonthSummary)
    XCTAssertNil(viewModel.latestCategorySpending)
    XCTAssertNil(viewModel.latestShared)
  }

  func testReportsOpensWithoutTheMonthsExpenses() async {
    let noExpenses = serviceWithDecember(spent: 500.7)
    noExpenses.expensesResult = .failure(MockExpensesError.notConfigured)
    // Without the plan, every category would read "not in plan".
    let noPlan = serviceWithDecember(spent: 500.7)
    noPlan.snapshotItems = [:]
    let noBudgets = serviceWithDecember(spent: 500.7)
    noBudgets.snapshotsResult = .failure(MockExpensesError.notConfigured)

    for service in [noExpenses, noPlan, noBudgets] {
      let viewModel = ReportsViewModel(expensesService: service)
      await viewModel.load()
      XCTAssertNotNil(viewModel.latestMonthSummary)
      XCTAssertNil(viewModel.latestCategorySpending)
      XCTAssertNil(viewModel.errorMessage)
    }
  }

  /// The other tabs do not wait for what only one card shows.
  func testReportsOpensBeforeTheMonthsExpensesArrive() async {
    let service = serviceWithDecember(spent: 500.7)
    let (gate, open) = AsyncStream<Void>.makeStream()
    service.beforeExpenses = { for await _ in gate { break } }
    let viewModel = ReportsViewModel(expensesService: service)
    let load = Task { await viewModel.load() }
    for _ in 0..<1_000 where service.expenseRanges.isEmpty { try? await Task.sleep(for: .milliseconds(5)) }

    XCTAssertNotNil(viewModel.latestMonthSummary)
    XCTAssertFalse(viewModel.isLoading)
    XCTAssertTrue(viewModel.isLoadingSpending)

    open.yield()
    await load.value
    XCTAssertEqual(viewModel.latestCategorySpending?.count, 2)
    XCTAssertFalse(viewModel.isLoadingSpending)
  }

  /// An expense recorded meanwhile starts another load; the older answer must
  /// not replace the newer one.
  func testTheNewerLoadWins() async {
    let service = serviceWithDecember(spent: 500.7)
    let (gate, open) = AsyncStream<Void>.makeStream()
    service.beforeExpenses = { for await _ in gate { break } }
    let viewModel = ReportsViewModel(expensesService: service)
    let older = Task { await viewModel.load() }
    for _ in 0..<1_000 where service.expenseRanges.isEmpty { try? await Task.sleep(for: .milliseconds(5)) }

    let newer = serviceWithDecember(spent: 148.2)
    service.beforeExpenses = nil
    service.reportsOverviewResult = newer.reportsOverviewResult
    service.expensesResult = .success([
      ExpenseResponse(
        id: UUID().uuidString, title: "Lidl", amount: 148.2, pillar: .fundamentals, occurredOn: "2026-12-11",
        categoryId: "food")
    ])
    await viewModel.load(force: true)
    open.yield()
    await older.value

    XCTAssertEqual(viewModel.latestCategorySpending?.map(\.amount), [148.2])
    XCTAssertFalse(viewModel.isLoadingSpending)
  }

  // MARK: - Partner

  func testNoPartnerUntilOneIsSavedOrHasAPart() async {
    let alone = await loadedViewModel(partnerName: nil, partnerShare: 0)
    XCTAssertFalse(alone.hasPartner)
    XCTAssertFalse(alone.hasPartnerHistory)
    XCTAssertEqual(alone.partnerDisplayName, "Partner")

    let named = await loadedViewModel(partnerName: "Ana", partnerShare: 0)
    XCTAssertTrue(named.hasPartner)

    let sharing = await loadedViewModel(partnerName: nil, partnerShare: 40)
    XCTAssertTrue(sharing.hasPartner)
  }

  private func loadedViewModel(partnerName: String?, partnerShare: Double) async -> ReportsViewModel {
    let service = MockExpensesService()
    service.partnerResult = .success(HouseholdPartnerProfileResponse(displayName: partnerName))
    service.reportsOverviewResult = .success(
      makeReportsOverview(
        latest: BudgetMonthSummaryResponse(
          monthStart: "2026-12-01", planned: 0, actual: 706, salary: 2000,
          myActual: 706 - partnerShare, partnerActual: partnerShare,
          pillarActuals: [:], pillarPlans: [:]
        )
      )
    )
    let viewModel = ReportsViewModel(expensesService: service)
    await viewModel.load()
    return viewModel
  }

  private func makeBudget(_ monthStart: String, _ currency: String) -> BudgetSnapshotResponse {
    BudgetSnapshotResponse(id: monthStart, monthStart: monthStart, netSalary: 2000, targetShares: [:], currencyCode: currency)
  }

  func testLoadKeepsBackendPortfolioStatsWhenOverviewStatsAreZero() async {
    let service = MockExpensesService()
    service.partnerResult = .success(HouseholdPartnerProfileResponse(displayName: "Ana"))
    service.reportsOverviewResult = .success(
      ReportsOverviewResponse(
        generatedAt: "2026-04-08T00:00:00Z",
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
    )

    let viewModel = ReportsViewModel(expensesService: service)
    await viewModel.load(force: true)

    XCTAssertEqual(viewModel.portfolioStatistics?.totalPositions, 0)
    XCTAssertEqual(viewModel.portfolioStatistics?.totalMarketValue, 0)
    XCTAssertTrue(viewModel.monthlySummaries.isEmpty)
    XCTAssertNil(viewModel.latestMonthSummary)
  }

  func testLoadFailurePublishesErrorAndKeepsCollectionsEmpty() async {
    let service = MockExpensesService()
    service.partnerResult = .success(HouseholdPartnerProfileResponse(displayName: "Ana"))
    service.reportsOverviewResult = .failure(MockExpensesError.notConfigured)

    let viewModel = ReportsViewModel(expensesService: service)
    await viewModel.load(force: true)

    XCTAssertEqual(viewModel.errorMessage, "Not configured.")
    XCTAssertTrue(viewModel.monthlySummaries.isEmpty)
    XCTAssertTrue(viewModel.yearlySummaries.isEmpty)
    XCTAssertTrue(viewModel.cashFlow.isEmpty)
    XCTAssertNil(viewModel.latestMonthSummary)
  }

  private func makeReportsOverview(
    monthly: [BudgetMonthSummaryResponse] = [],
    latest: BudgetMonthSummaryResponse? = nil
  ) -> ReportsOverviewResponse {
    ReportsOverviewResponse(
      generatedAt: "2026-04-08T00:00:00Z",
      portfolioStatistics: StatisticsDTO.mock.importedStocks,
      monthlySummaries: monthly,
      yearlySummaries: [],
      latestMonthSummary: latest,
      latestPillarSummaries: [],
      cashFlow: []
    )
  }

  private func makeMonthSummary(
    monthStart: String,
    planned: Double,
    actual: Double
  ) -> BudgetMonthSummaryResponse {
    BudgetMonthSummaryResponse(
      monthStart: monthStart,
      planned: planned,
      actual: actual,
      salary: 3000,
      myPlanned: planned * 0.6,
      partnerPlanned: planned * 0.4,
      myActual: actual * 0.6,
      partnerActual: actual * 0.4,
      pillarActuals: [BudgetPillar.fundamentals.rawValue: actual],
      pillarPlans: [BudgetPillar.fundamentals.rawValue: planned],
      myPillarActuals: [BudgetPillar.fundamentals.rawValue: actual * 0.6],
      partnerPillarActuals: [BudgetPillar.fundamentals.rawValue: actual * 0.4],
      myPillarPlans: [BudgetPillar.fundamentals.rawValue: planned * 0.6],
      partnerPillarPlans: [BudgetPillar.fundamentals.rawValue: planned * 0.4]
    )
  }

  private func makeDate(_ year: Int, _ month: Int, _ day: Int) -> Date {
    Calendar(identifier: .gregorian).date(from: DateComponents(year: year, month: month, day: day)) ?? .now
  }
}

private final class MockExpensesService: ExpensesServicing {
  var getHouseholdPartnerCalls = 0
  var getReportsOverviewCalls = 0
  var partnerResult: Result<HouseholdPartnerProfileResponse, Error> = .success(
    HouseholdPartnerProfileResponse(displayName: nil)
  )
  var reportsOverviewResult: Result<ReportsOverviewResponse, Error> = .success(
    ReportsOverviewResponse(
      generatedAt: "",
      portfolioStatistics: StatisticsDTO.mock.importedStocks,
      monthlySummaries: [],
      yearlySummaries: [],
      latestMonthSummary: nil,
      latestPillarSummaries: [],
      cashFlow: []
    )
  )

  func getHouseholdPartner() async throws -> HouseholdPartnerProfileResponse {
    getHouseholdPartnerCalls += 1
    return try partnerResult.get()
  }

  func getReportsOverview(from _: String?, to _: String?) async throws -> ReportsOverviewResponse {
    getReportsOverviewCalls += 1
    return try reportsOverviewResult.get()
  }

  func updateHouseholdPartner(
    payload _: HouseholdPartnerProfileRequest
  ) async throws -> HouseholdPartnerProfileResponse {
    throw MockExpensesError.notConfigured
  }

  var snapshotsResult: Result<[BudgetSnapshotResponse], Error> = .failure(MockExpensesError.notConfigured)

  func getSnapshots(year _: Int?, month _: Int?) async throws -> [BudgetSnapshotResponse] {
    try snapshotsResult.get()
  }

  func createBudgetSnapshot(request _: BudgetSnapshotRequest) async throws -> BudgetSnapshotResponse {
    throw MockExpensesError.notConfigured
  }

  func updateSnapshot(
    snapshotId _: String,
    payload _: BudgetSnapshotRequest
  ) async throws -> BudgetSnapshotResponse {
    throw MockExpensesError.notConfigured
  }

  func deleteSnapshot(snapshotId _: String) async throws {
    throw MockExpensesError.notConfigured
  }

  var snapshotItems: [String: [BudgetPlanItemResponse]] = [:]

  func getSnapshotItems(snapshotId: String) async throws -> [BudgetPlanItemResponse] {
    guard let items = snapshotItems[snapshotId] else { throw MockExpensesError.notConfigured }
    return items
  }

  func getAllPlanItems() async throws -> [BudgetPlanItemResponse] {
    throw MockExpensesError.notConfigured
  }

  func createPlanItem(payload _: BudgetPlanItemRequest) async throws -> BudgetPlanItemResponse {
    throw MockExpensesError.notConfigured
  }

  func updatePlanItem(
    itemId _: String,
    payload _: BudgetPlanItemRequest
  ) async throws -> BudgetPlanItemResponse {
    throw MockExpensesError.notConfigured
  }

  func deletePlanItem(itemId _: String) async throws {
    throw MockExpensesError.notConfigured
  }

  var expensesResult: Result<[ExpenseResponse], Error> = .failure(MockExpensesError.notConfigured)
  private(set) var expenseRanges: [String] = []
  var beforeExpenses: (@Sendable () async -> Void)?

  /// One page, as for a month with fewer than 200 expenses.
  func getExpenses(from: String?, to: String?, cursor _: String? = nil, limit _: Int? = nil) async throws -> (items: [ExpenseResponse], nextCursor: String?) {
    expenseRanges.append("\(from ?? "") to \(to ?? "")")
    let result = expensesResult
    await beforeExpenses?()
    return (try result.get(), nil)
  }

  func createExpense(request _: ExpenseRequest) async throws -> ExpenseResponse {
    throw MockExpensesError.notConfigured
  }

  func updateExpense(
    expenseId _: String,
    payload _: ExpenseRequest
  ) async throws -> ExpenseResponse {
    throw MockExpensesError.notConfigured
  }

  func deleteExpense(expenseId _: String) async throws {
    throw MockExpensesError.notConfigured
  }

  func getCategories() async throws -> [ExpenseCategoryResponse] {
    [ExpenseCategoryResponse(id: "food", name: "Groceries")]
  }

  func createCategory(payload _: ExpenseCategoryRequest) async throws -> ExpenseCategoryResponse {
    throw MockExpensesError.notConfigured
  }

  func deleteCategory(categoryId _: String) async throws {
    throw MockExpensesError.notConfigured
  }

  func getRecurringTemplates() async throws -> [RecurringTemplateResponse] {
    throw MockExpensesError.notConfigured
  }

  func createRecurringTemplate(payload _: RecurringTemplateRequest) async throws -> RecurringTemplateResponse {
    throw MockExpensesError.notConfigured
  }

  func updateRecurringTemplate(
    templateId _: String,
    payload _: RecurringTemplateRequest
  ) async throws -> RecurringTemplateResponse {
    throw MockExpensesError.notConfigured
  }

  func deleteRecurringTemplate(templateId _: String) async throws {
    throw MockExpensesError.notConfigured
  }

  func getMonthlyExpenseReports(
    from _: String?,
    to _: String?
  ) async throws -> [BudgetMonthSummaryResponse] {
    throw MockExpensesError.notConfigured
  }

  func getYearlyExpenseReports(
    from _: String?,
    to _: String?
  ) async throws -> [BudgetYearSummaryResponse] {
    throw MockExpensesError.notConfigured
  }

  func getReportSuggestions(
    from _: String?,
    to _: String?
  ) async throws -> StockPlanShared.ReportSuggestionsResponse {
    throw MockExpensesError.notConfigured
  }

  func dismissReportSuggestion(id _: String) async throws {
    throw MockExpensesError.notConfigured
  }
}

private enum MockExpensesError: LocalizedError {
  case notConfigured

  var errorDescription: String? {
    "Not configured."
  }
}
