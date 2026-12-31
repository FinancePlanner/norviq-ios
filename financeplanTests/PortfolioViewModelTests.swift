import Foundation
import StockPlanShared
import SwiftData
import XCTest
@testable import financeplan

@MainActor
final class PortfolioViewModelTests: XCTestCase {
  func testLoadCallsServiceAndClearsErrorOnSuccess() async {
    let service = MockStockService()
    service.fetchPortfolioResult = .success([
      makeStock(id: "aapl", symbol: "AAPL", shares: 10, buyPrice: 150),
      makeStock(id: "msft", symbol: "MSFT", shares: 5, buyPrice: 200)
    ])

    let viewModel = PortfolioViewModel(service: service, marketDataService: MarketDataServiceStub())
    await viewModel.load()

    XCTAssertEqual(service.fetchPortfolioCalls, 1)
    XCTAssertEqual(service.fetchPortfolioSummaryCalls, 1)
    XCTAssertFalse(viewModel.isLoading)
    XCTAssertNil(viewModel.errorMessage)
  }

  func testLoadSucceedsWhenTargetAlertsFail() async {
    let service = MockStockService()
    service.fetchPortfolioResult = .success([
      makeStock(id: "aapl", symbol: "AAPL", shares: 10, buyPrice: 150)
    ])
    service.fetchTargetsResult = .failure(MockError("Upgrade required."))

    let viewModel = PortfolioViewModel(service: service, marketDataService: MarketDataServiceStub())
    await viewModel.load()

    XCTAssertEqual(service.fetchPortfolioCalls, 1)
    XCTAssertEqual(service.fetchPortfolioSummaryCalls, 1)
    XCTAssertEqual(service.fetchTargetsCalls, 1)
    XCTAssertFalse(viewModel.isLoading)
    XCTAssertNil(viewModel.errorMessage)
    XCTAssertTrue(viewModel.targetAlertsBySymbol.isEmpty)
  }

  func testLoadWithoutForceUsesCachedResultAfterFirstSuccess() async {
    let service = MockStockService()
    service.fetchPortfolioResult = .success([
      makeStock(id: "aapl", symbol: "AAPL", shares: 10, buyPrice: 150)
    ])

    let viewModel = PortfolioViewModel(service: service, marketDataService: MarketDataServiceStub())
    await viewModel.load()
    await viewModel.load()

    XCTAssertEqual(service.fetchPortfolioCalls, 1)
  }

  func testImportIntoAnotherPortfolioSwitchesToIt() async {
    let service = MockStockService()
    service.fetchPortfolioListsResult = .success([
      PortfolioListDTOResponse(id: "a", name: "A", isDefault: true, createdAt: nil, updatedAt: nil),
      PortfolioListDTOResponse(id: "b", name: "B", isDefault: false, createdAt: nil, updatedAt: nil)
    ])
    let viewModel = PortfolioViewModel(service: service, marketDataService: MarketDataServiceStub())
    await viewModel.load()
    XCTAssertEqual(viewModel.selectedPortfolioListId, "a")

    await viewModel.reloadAfterImport(into: "b")

    XCTAssertEqual(viewModel.selectedPortfolioListId, "b")
    XCTAssertEqual(service.fetchPortfolioCalls, 2)
  }

  func testDataChangeNotificationWithListIdFollowsThatList() async {
    let service = MockStockService()
    service.fetchPortfolioListsResult = .success([
      PortfolioListDTOResponse(id: "a", name: "A", isDefault: true, createdAt: nil, updatedAt: nil),
      PortfolioListDTOResponse(id: "b", name: "B", isDefault: false, createdAt: nil, updatedAt: nil)
    ])
    let viewModel = PortfolioViewModel(service: service, marketDataService: MarketDataServiceStub())
    await viewModel.load()

    let note = Notification(
      name: .portfolioDataDidChange,
      userInfo: [Notification.portfolioListIdKey: "b"]
    )
    XCTAssertEqual(note.importedPortfolioListId, "b")
    await viewModel.handlePortfolioDataChange(note)

    XCTAssertEqual(viewModel.selectedPortfolioListId, "b")
  }

  func testDataChangeNotificationWithoutListIdJustReloads() async {
    let service = MockStockService()
    let viewModel = PortfolioViewModel(service: service, marketDataService: MarketDataServiceStub())
    await viewModel.load()
    let selected = viewModel.selectedPortfolioListId
    let note = Notification(name: .portfolioDataDidChange)
    XCTAssertNil(note.importedPortfolioListId)

    await viewModel.handlePortfolioDataChange(note)

    XCTAssertEqual(viewModel.selectedPortfolioListId, selected)
    XCTAssertEqual(service.fetchPortfolioCalls, 2)
  }

  func testImportIntoTheShownPortfolioJustReloads() async {
    let service = MockStockService()
    let viewModel = PortfolioViewModel(service: service, marketDataService: MarketDataServiceStub())
    await viewModel.load()
    let selected = viewModel.selectedPortfolioListId

    await viewModel.reloadAfterImport(into: selected)

    XCTAssertEqual(viewModel.selectedPortfolioListId, selected)
    XCTAssertEqual(service.fetchPortfolioCalls, 2)
  }

  func testImportWhileShowingAllListsKeepsAllLists() async {
    let service = MockStockService()
    let viewModel = PortfolioViewModel(service: service, marketDataService: MarketDataServiceStub())
    await viewModel.load()
    await viewModel.selectAllLists()
    let calls = service.fetchPortfolioCalls

    await viewModel.reloadAfterImport(into: "other")

    XCTAssertTrue(viewModel.isShowingAllLists)
    XCTAssertEqual(service.fetchPortfolioCalls, calls + 1)
  }

  func testLoadWithForceRefetchesAfterInitialSuccess() async {
    let service = MockStockService()
    service.fetchPortfolioResult = .success([
      makeStock(id: "aapl", symbol: "AAPL", shares: 10, buyPrice: 150)
    ])

    let viewModel = PortfolioViewModel(service: service, marketDataService: MarketDataServiceStub())
    await viewModel.load()
    await viewModel.load(force: true)

    XCTAssertEqual(service.fetchPortfolioCalls, 2)
    XCTAssertEqual(service.fetchPortfolioSummaryCalls, 2)
  }

  func testLoadReconcilesCompletePaginatedSnapshot() async {
    let service = MockStockService()
    service.fetchPortfolioPages = [
      (items: [makeStock(id: "holding-1", symbol: "AAA", shares: 1, buyPrice: 10)], nextCursor: "page-2"),
      (items: [makeStock(id: "holding-2", symbol: "BBB", shares: 2, buyPrice: 20)], nextCursor: nil)
    ]
    let localStore = MockPortfolioLocalStore()

    let viewModel = PortfolioViewModel(
      service: service,
      marketDataService: MarketDataServiceStub(),
      localStore: localStore
    )
    await viewModel.load(force: true)

    XCTAssertEqual(service.fetchPortfolioCalls, 2)
    let expectedCursors: [String?] = [nil, "page-2"]
    XCTAssertEqual(service.fetchPortfolioCursors, expectedCursors)
    XCTAssertEqual(localStore.reconcileCalls, 1)
    XCTAssertEqual(localStore.lastReconciledIDs, ["holding-1", "holding-2"])
    XCTAssertNil(viewModel.nextCursor)
    XCTAssertNil(viewModel.errorMessage)
  }

  func testRefreshLiveQuotesUsesQuoteBatchWithoutReloadingPortfolioData() async {
    let service = MockStockService()
    service.fetchPortfolioResult = .success([
      makeStock(id: "aapl", symbol: "AAPL", shares: 10, buyPrice: 150),
      makeStock(id: "msft", symbol: "MSFT", shares: 5, buyPrice: 200)
    ])
    let marketDataService = PortfolioQuoteMarketDataServiceMock()
    marketDataService.fetchQuoteBatchResult = .success(
      QuoteBatchResponse(quotes: [
        makeQuote(symbol: "AAPL", currentPrice: 171),
        makeQuote(symbol: "MSFT", currentPrice: 311)
      ])
    )
    let viewModel = PortfolioViewModel(service: service, marketDataService: marketDataService)

    await viewModel.load()

    let portfolioCallsAfterLoad = service.fetchPortfolioCalls
    let summaryCallsAfterLoad = service.fetchPortfolioSummaryCalls
    let targetsCallsAfterLoad = service.fetchTargetsCalls
    marketDataService.fetchQuoteBatchResult = .success(
      QuoteBatchResponse(quotes: [
        makeQuote(symbol: "AAPL", currentPrice: 172.5),
        makeQuote(symbol: "MSFT", currentPrice: 314.2)
      ])
    )

    await viewModel.refreshLiveQuotes()

    XCTAssertEqual(marketDataService.fetchQuoteBatchCalls, 2)
    XCTAssertEqual(Set(marketDataService.requestedSymbolBatches.last ?? []), Set(["AAPL", "MSFT"]))
    XCTAssertEqual(service.fetchPortfolioCalls, portfolioCallsAfterLoad)
    XCTAssertEqual(service.fetchPortfolioSummaryCalls, summaryCallsAfterLoad + 1, "the headline moves with the rows")
    XCTAssertEqual(service.fetchTargetsCalls, targetsCallsAfterLoad)
    XCTAssertEqual(viewModel.liveQuotes["AAPL"]?.currentPrice, 172.5)
    XCTAssertEqual(viewModel.liveQuotes["MSFT"]?.currentPrice, 314.2)
  }

  func testRefreshLiveQuotesFailurePreservesExistingQuotesAndErrorState() async {
    let service = MockStockService()
    service.fetchPortfolioResult = .success([
      makeStock(id: "aapl", symbol: "AAPL", shares: 10, buyPrice: 150)
    ])
    let marketDataService = PortfolioQuoteMarketDataServiceMock()
    marketDataService.fetchQuoteBatchResult = .success(
      QuoteBatchResponse(quotes: [
        makeQuote(symbol: "AAPL", currentPrice: 171)
      ])
    )
    let viewModel = PortfolioViewModel(service: service, marketDataService: marketDataService)

    await viewModel.load()
    marketDataService.fetchQuoteBatchResult = .failure(MockError("Quote refresh failed."))

    await viewModel.refreshLiveQuotes()

    XCTAssertEqual(marketDataService.fetchQuoteBatchCalls, 2)
    XCTAssertEqual(viewModel.liveQuotes["AAPL"]?.currentPrice, 171)
    XCTAssertNil(viewModel.errorMessage)
  }

  // MARK: - One total for Today and Wealth

  private func total(
    _ value: Double, dayChange: Double? = nil, base: String = "USD"
  ) -> PortfolioSummaryResponse {
    PortfolioSummaryResponse(
      baseCurrency: base, totalValue: value, totalCost: 0, unrealizedPnl: 0, realizedPnl: 0, allocation: [],
      dayChange: dayChange)
  }

  private func pnl(_ symbol: String, value: Double) -> PnlResponse {
    PnlResponse(
      baseCurrency: "USD",
      items: [
        PnlBySymbol(
          symbol: symbol, currency: "USD", realizedPnl: 0, unrealizedPnl: 0, currentPrice: value, marketValue: value)
      ])
  }

  /// One holding with a P/L, and a summary of 18,153.92.
  private func makeLoadedService() -> MockStockService {
    let service = MockStockService()
    service.fetchPortfolioResult = .success([makeStock(id: "aapl", symbol: "AAPL", shares: 1, buyPrice: 100)])
    service.fetchPortfolioSummaryResult = .success(total(18153.92))
    service.fetchPnlResult = .success(pnl("AAPL", value: 18000))
    return service
  }

  /// Portfolios of 10,000.00 and 8,153.92, one series: both screens, each
  /// through its own loader, say the same.
  func testTodayAndWealthLoadersShowTheSameTotal() async throws {
    let now = makeDate(2026, 11, 24)
    let series = PortfolioPerformanceResponse(
      baseCurrency: "USD",
      points: [
        PerformancePoint(date: "2026-10-26", value: 18881.40), PerformancePoint(date: "2026-11-10", value: 18500),
        PerformancePoint(date: "2026-11-23", value: 18247.37)
      ])
    let portfolios = ["P1", "P2"].map { id in
      Portfolio(
        id: id, ownerUserId: "me", name: id, purpose: .personal, ownership: .individual, mode: .actual,
        baseCurrency: "USD", isDefault: id == "P1", archivedAt: nil, currentUserRole: .owner,
        capabilities: PortfolioCapabilities(
          canView: true, canEdit: true, canManageMembers: true, canManageConnections: true, canArchive: true,
          canDelete: true),
        createdAt: "2026-01-01T00:00:00.000Z")
    }
    let perPortfolio = ["P1": total(10000, dayChange: -200), "P2": total(8153.92, dayChange: -27.50)]

    let today = TodayLoader(
      fetches: TodayLoader.Fetches(
        portfolios: { portfolios },
        currentUserID: { "me" },
        performance: { _ in series },
        summary: { id in try XCTUnwrap(perPortfolio[id]) },
        budgetSummaries: { _, _ in [] },
        goals: { [] },
        alerts: { [] },
        earnings: { _, _ in [] },
        heldSymbols: { [] }),
      now: { now })
    await today.load()

    let service = makeLoadedService()
    service.performanceHandler = { _ in series }
    let viewModel = PortfolioViewModel(service: service, marketDataService: MarketDataServiceStub())
    await viewModel.selectAllLists()
    let key = PortfolioViewModel.PerformanceKey(portfolioListId: nil, range: "1M")
    await viewModel.loadPerformance(key)
    XCTAssertTrue(viewModel.isShowingAllLists)
    let wealth = PortfolioHeroModel.forWealth(
      performance: viewModel.performance(for: key),
      summary: viewModel.currentSummary,
      rows: PortfolioHeroModel.valuation(
        [.init(symbol: "AAPL", shares: 1, costBasis: 100)], pnlBySymbol: viewModel.pnlBySymbol,
        quotes: viewModel.liveQuotes),
      range: .month,
      now: now,
      locale: MoneyFormatter.defaultLocale)

    let hero = try XCTUnwrap(today.state?.hero)
    XCTAssertEqual(
      hero.valueText,
      MoneyFormatter.string(18153.92, currencyCode: "USD", locale: MoneyFormatter.defaultLocale))
    XCTAssertEqual(wealth.valueText, hero.valueText)
    XCTAssertNotNil(hero.deltaText)
    XCTAssertEqual(wealth.deltaText, hero.deltaText)
    XCTAssertEqual(wealth.basisText, hero.basisText)
    XCTAssertEqual(wealth.points.map(\.value), hero.points.map(\.value))
    XCTAssertEqual(hero.points.last?.value, 18153.92)
  }

  func testRefreshLiveQuotesMovesTheHeadlineWithTheRows() async {
    let service = makeLoadedService()
    let viewModel = PortfolioViewModel(service: service, marketDataService: MarketDataServiceStub())
    await viewModel.load()
    XCTAssertEqual(viewModel.currentSummary?.totalValue, 18153.92)

    service.fetchPortfolioSummaryResult = .success(total(18200))
    service.fetchPnlResult = .success(pnl("AAPL", value: 18046.08))
    await viewModel.refreshLiveQuotes()

    XCTAssertEqual(viewModel.currentSummary?.totalValue, 18200)
    XCTAssertEqual(viewModel.pnl(for: "AAPL")?.marketValue, 18046.08)
  }

  /// The timer runs every 20 seconds: a miss replaces nothing and says nothing.
  func testRefreshLiveQuotesReplacesNothingWhenHalfOfItFails() async {
    let service = makeLoadedService()
    let viewModel = PortfolioViewModel(service: service, marketDataService: MarketDataServiceStub())
    await viewModel.load()

    service.fetchPortfolioSummaryResult = .failure(MockError("Bad gateway."))
    service.fetchPnlResult = .success(pnl("AAPL", value: 1))
    await viewModel.refreshLiveQuotes()
    XCTAssertEqual(viewModel.currentSummary?.totalValue, 18153.92)
    XCTAssertEqual(viewModel.pnl(for: "AAPL")?.marketValue, 18000)

    service.fetchPortfolioSummaryResult = .success(total(1))
    service.fetchPnlResult = .failure(MockError("Bad gateway."))
    await viewModel.refreshLiveQuotes()
    XCTAssertEqual(viewModel.currentSummary?.totalValue, 18153.92)
    XCTAssertEqual(viewModel.pnl(for: "AAPL")?.marketValue, 18000)

    XCTAssertFalse(viewModel.refreshFailed)
    XCTAssertNil(viewModel.errorMessage)
  }

  private var twoLists: [PortfolioListDTOResponse] {
    [
      PortfolioListDTOResponse(id: "a", name: "A", isDefault: true, createdAt: nil, updatedAt: nil),
      PortfolioListDTOResponse(id: "b", name: "B", isDefault: false, createdAt: nil, updatedAt: nil)
    ]
  }

  /// Starts a 20-second refresh and returns once it waits for its summary.
  /// Every later summary call answers `later`.
  private func startHeldRefresh(
    of viewModel: PortfolioViewModel, _ service: MockStockService, later: Result<PortfolioSummaryResponse, Error>
  ) async -> (refresh: Task<Void, Never>, held: PendingSummary) {
    let held = PendingSummary()
    service.summaryHandler = { _ in
      if held.continuation == nil { return try await withCheckedThrowingContinuation { held.continuation = $0 } }
      return try later.get()
    }
    let refresh = Task { await viewModel.refreshLiveQuotes() }
    for _ in 0..<1000 where held.continuation == nil { await Task.yield() }
    XCTAssertNotNil(held.continuation, "the refresh asks for the summary")
    return (refresh, held)
  }

  /// A refresh that was under way when the user chose another portfolio
  /// belongs to the one they left. The other one never loads here, so no newer
  /// summary lands and only the change of portfolio can tell.
  func testRefreshLiveQuotesOfALeftPortfolioIsDropped() async {
    let service = makeLoadedService()
    service.fetchPortfolioListsResult = .success(twoLists)
    let viewModel = PortfolioViewModel(service: service, marketDataService: MarketDataServiceStub())
    await viewModel.load()

    service.fetchPnlResult = .success(pnl("AAPL", value: 99999))
    let (refresh, held) = await startHeldRefresh(of: viewModel, service, later: .failure(MockError("Offline.")))
    await viewModel.selectPortfolioList("b")
    held.continuation?.resume(returning: total(99999))
    await refresh.value

    XCTAssertEqual(viewModel.selectedPortfolioListId, "b")
    XCTAssertEqual(viewModel.summary?.totalValue, 18153.92)
    XCTAssertEqual(viewModel.pnl(for: "AAPL")?.marketValue, 18000)
    XCTAssertNil(viewModel.currentSummary)
  }

  /// The same portfolio, but a load has brought newer figures meanwhile.
  func testRefreshLiveQuotesOlderThanALoadIsDropped() async {
    let service = makeLoadedService()
    let viewModel = PortfolioViewModel(service: service, marketDataService: MarketDataServiceStub())
    await viewModel.load()

    let (refresh, held) = await startHeldRefresh(of: viewModel, service, later: .success(total(18200)))
    await viewModel.load(force: true)
    XCTAssertEqual(viewModel.currentSummary?.totalValue, 18200)
    held.continuation?.resume(returning: total(99999))
    await refresh.value

    XCTAssertEqual(viewModel.currentSummary?.totalValue, 18200)
  }

  func testAGoodLiveRefreshClearsTheNoteOfAFailedReload() async {
    let service = makeLoadedService()
    let viewModel = PortfolioViewModel(service: service, marketDataService: MarketDataServiceStub())
    await viewModel.load()
    service.fetchPortfolioSummaryResult = .failure(MockError("Offline."))
    await viewModel.load(force: true)
    XCTAssertTrue(viewModel.refreshFailed)

    service.fetchPortfolioSummaryResult = .success(total(18200))
    await viewModel.refreshLiveQuotes()
    XCTAssertEqual(viewModel.currentSummary?.totalValue, 18200)
    XCTAssertFalse(viewModel.refreshFailed)
  }

  /// The 20-second refresh does not fetch the series, so it cannot vouch for it.
  func testAGoodLiveRefreshKeepsTheNoteOfAFailedSeries() async {
    let service = makeLoadedService()
    let viewModel = PortfolioViewModel(service: service, marketDataService: MarketDataServiceStub())
    await viewModel.load()
    let key = PortfolioViewModel.PerformanceKey(portfolioListId: viewModel.selectedPortfolioListId, range: "1M")
    service.performanceHandler = { _ in
      PortfolioPerformanceResponse(baseCurrency: "USD", points: [PerformancePoint(date: "2026-11-23", value: 1)])
    }
    await viewModel.loadPerformance(key)
    service.performanceHandler = { _ in throw URLError(.timedOut) }
    await viewModel.loadPerformance(key)

    await viewModel.refreshLiveQuotes()
    XCTAssertTrue(viewModel.refreshFailed)
  }

  /// One or two misses pass in silence; a third in a row does not.
  func testThreeMissedLiveRefreshesInARowShowTheNote() async {
    let service = makeLoadedService()
    let viewModel = PortfolioViewModel(service: service, marketDataService: MarketDataServiceStub())
    await viewModel.load()

    func miss(_ times: Int) async {
      service.fetchPortfolioSummaryResult = .failure(MockError("Bad gateway."))
      for _ in 0..<times { await viewModel.refreshLiveQuotes() }
    }
    func succeed() async {
      service.fetchPortfolioSummaryResult = .success(total(18200))
      await viewModel.refreshLiveQuotes()
    }

    await miss(2)
    XCTAssertFalse(viewModel.refreshFailed)
    // A good one starts the count again.
    await succeed()
    await miss(2)
    XCTAssertFalse(viewModel.refreshFailed)

    await miss(1)
    XCTAssertTrue(viewModel.refreshFailed)
    XCTAssertEqual(viewModel.currentSummary?.totalValue, 18200)
    XCTAssertNil(viewModel.errorMessage)

    await succeed()
    XCTAssertFalse(viewModel.refreshFailed)
    await miss(2)
    XCTAssertFalse(viewModel.refreshFailed)
  }

  func testCancelledAndDroppedLiveRefreshesAreNotMisses() async {
    let service = makeLoadedService()
    let viewModel = PortfolioViewModel(service: service, marketDataService: MarketDataServiceStub())
    await viewModel.load()
    service.fetchPortfolioSummaryResult = .failure(MockError("Offline."))
    await viewModel.refreshLiveQuotes()
    await viewModel.refreshLiveQuotes()

    let cancelled = Task { await viewModel.refreshLiveQuotes() }
    cancelled.cancel()
    await cancelled.value
    XCTAssertFalse(viewModel.refreshFailed, "a cancelled refresh")

    // Two misses on the first load's figures, then newer figures land while a
    // refresh is under way: that one fails, but it is dropped, not missed.
    let (refresh, held) = await startHeldRefresh(of: viewModel, service, later: .success(total(18200)))
    await viewModel.load(force: true)
    service.summaryHandler = { _ in throw MockError("Offline.") }
    held.continuation?.resume(throwing: MockError("Offline."))
    await refresh.value
    await viewModel.refreshLiveQuotes()
    await viewModel.refreshLiveQuotes()
    XCTAssertFalse(viewModel.refreshFailed, "two misses since the load")
    await viewModel.refreshLiveQuotes()
    XCTAssertTrue(viewModel.refreshFailed)
  }

  func testMissedLiveRefreshesDoNotFollowTheUserToAnotherPortfolio() async {
    let service = makeLoadedService()
    service.fetchPortfolioListsResult = .success(twoLists)
    let viewModel = PortfolioViewModel(service: service, marketDataService: MarketDataServiceStub())
    await viewModel.load()
    service.fetchPortfolioSummaryResult = .failure(MockError("Offline."))
    for _ in 0..<3 { await viewModel.refreshLiveQuotes() }
    XCTAssertTrue(viewModel.refreshFailed)

    // Nothing of B has loaded, so there are no last values to speak of.
    await viewModel.selectPortfolioList("b")
    XCTAssertFalse(viewModel.refreshFailed)
    for _ in 0..<3 { await viewModel.refreshLiveQuotes() }
    XCTAssertFalse(viewModel.refreshFailed)
  }

  /// The user goes offline on A, then opens B.
  func testTheNoteDoesNotFollowTheUserToAnotherPortfolio() async {
    let service = makeLoadedService()
    service.fetchPortfolioListsResult = .success(twoLists)
    let viewModel = PortfolioViewModel(service: service, marketDataService: MarketDataServiceStub())
    await viewModel.load()
    let key = PortfolioViewModel.PerformanceKey(portfolioListId: "a", range: "1M")
    service.performanceHandler = { _ in
      PortfolioPerformanceResponse(baseCurrency: "USD", points: [PerformancePoint(date: "2026-11-23", value: 1)])
    }
    await viewModel.loadPerformance(key)

    service.fetchPortfolioListsResult = .failure(MockError("Offline."))
    service.performanceHandler = { _ in throw URLError(.notConnectedToInternet) }
    await viewModel.load(force: true)
    await viewModel.loadPerformance(key)
    XCTAssertTrue(viewModel.refreshFailed)

    await viewModel.selectPortfolioList("b")
    XCTAssertFalse(viewModel.refreshFailed)
    XCTAssertNil(viewModel.currentSummary)
  }

  /// NVDA in dollars and ASML in euros, priced by their P/L only. Losing the
  /// P/L must not turn two subtotals into one total.
  func testAReloadThatLosesOnlyThePnlKeepsItAndSaysSo() async {
    let service = makeLoadedService()
    service.fetchPortfolioResult = .success([
      makeStock(id: "nvda", symbol: "NVDA", shares: 10, buyPrice: 100),
      makeStock(id: "asml", symbol: "ASML", shares: 2, buyPrice: 600)
    ])
    service.fetchPnlResult = .success(
      PnlResponse(
        baseCurrency: "USD",
        items: [
          PnlBySymbol(symbol: "NVDA", currency: "USD", realizedPnl: 0, unrealizedPnl: 0, currentPrice: 120.5, marketValue: 1205),
          PnlBySymbol(symbol: "ASML", currency: "EUR", realizedPnl: 0, unrealizedPnl: 0, currentPrice: 650, marketValue: 1300)
        ]))
    let viewModel = PortfolioViewModel(service: service, marketDataService: MarketDataServiceStub())
    func subtotals() -> [String] {
      PortfolioHeroModel.forWealth(
        performance: nil,
        summary: viewModel.currentSummary,
        rows: PortfolioHeroModel.valuation(
          [.init(symbol: "NVDA", shares: 10, costBasis: 1000), .init(symbol: "ASML", shares: 2, costBasis: 1200)],
          pnlBySymbol: viewModel.pnlBySymbol, quotes: viewModel.liveQuotes),
        range: .month,
        now: makeDate(2026, 11, 24),
        locale: Locale(identifier: "en_US")
      ).subtotalTexts
    }
    await viewModel.load()
    XCTAssertEqual(subtotals(), ["€1,300.00", "$1,205.00"])
    XCTAssertFalse(viewModel.refreshFailed)

    service.fetchPnlResult = .failure(MockError("Bad gateway."))
    await viewModel.load(force: true)
    XCTAssertEqual(subtotals(), ["€1,300.00", "$1,205.00"])
    XCTAssertTrue(viewModel.refreshFailed)
  }

  /// "No P/L" is an answer: the headline moves on, and no row keeps an old value.
  func testAnEmptyPnlIsNotAFailedOne() async {
    let service = makeLoadedService()
    let viewModel = PortfolioViewModel(service: service, marketDataService: MarketDataServiceStub())
    await viewModel.load()

    service.fetchPortfolioSummaryResult = .success(total(500))
    service.fetchPnlResult = .success(PnlResponse(baseCurrency: "USD", items: []))
    await viewModel.refreshLiveQuotes()
    XCTAssertEqual(viewModel.currentSummary?.totalValue, 500)
    XCTAssertTrue(viewModel.pnlBySymbol.isEmpty)
    XCTAssertFalse(viewModel.refreshFailed)
  }

  func testAFailedReloadKeepsTheLastValuesAndSaysSo() async {
    let service = makeLoadedService()
    let viewModel = PortfolioViewModel(service: service, marketDataService: MarketDataServiceStub())
    await viewModel.load()
    XCTAssertFalse(viewModel.refreshFailed)

    service.fetchPortfolioSummaryResult = .failure(MockError("pq: connection refused"))
    await viewModel.load(force: true)
    XCTAssertTrue(viewModel.refreshFailed)
    XCTAssertEqual(viewModel.currentSummary?.totalValue, 18153.92)
    XCTAssertEqual(viewModel.pnl(for: "AAPL")?.marketValue, 18000)
    XCTAssertNil(viewModel.errorMessage, "the server's text stays off the screen")

    service.fetchPortfolioSummaryResult = .success(total(18200))
    await viewModel.load(force: true)
    XCTAssertFalse(viewModel.refreshFailed)
    XCTAssertEqual(viewModel.currentSummary?.totalValue, 18200)
  }

  func testAFirstLoadThatFailsShowsTheRetry() async {
    let service = makeLoadedService()
    service.fetchPortfolioSummaryResult = .failure(MockError("Offline."))
    let viewModel = PortfolioViewModel(service: service, marketDataService: MarketDataServiceStub())
    await viewModel.load()
    XCTAssertNotNil(viewModel.errorMessage)
    XCTAssertFalse(viewModel.refreshFailed)
  }

  /// The total of the portfolio the user left never stands in for the next one.
  func testAnotherPortfoliosTotalIsNotShown() async {
    let service = makeLoadedService()
    let viewModel = PortfolioViewModel(service: service, marketDataService: MarketDataServiceStub())
    await viewModel.load()
    service.fetchPortfolioSummaryResult = .failure(MockError("Offline."))
    await viewModel.selectAllLists()
    XCTAssertNil(viewModel.currentSummary)
    XCTAssertFalse(viewModel.refreshFailed)
    XCTAssertNotNil(viewModel.errorMessage)
  }

  func testAFailedSeriesRefreshKeepsTheSeriesAndSaysSo() async {
    let service = makeLoadedService()
    let viewModel = PortfolioViewModel(service: service, marketDataService: MarketDataServiceStub())
    let month = PortfolioViewModel.PerformanceKey(portfolioListId: nil, range: "1M")
    let year = PortfolioViewModel.PerformanceKey(portfolioListId: nil, range: "1Y")
    service.performanceHandler = { _ in
      PortfolioPerformanceResponse(baseCurrency: "USD", points: [PerformancePoint(date: "2026-11-23", value: 1)])
    }
    await viewModel.loadPerformance(month)

    service.performanceHandler = { _ in throw URLError(.timedOut) }
    await viewModel.loadPerformance(month)
    XCTAssertNotNil(viewModel.performance(for: month))
    XCTAssertTrue(viewModel.refreshFailed)

    // Another range has no last value to keep.
    await viewModel.loadPerformance(year)
    XCTAssertNil(viewModel.performance(for: year))
    XCTAssertFalse(viewModel.refreshFailed)
  }

  func testLoadDerivesCashBalanceFromCashAllocation() async {
    let service = MockStockService()
    service.fetchPortfolioResult = .success([makeStock(id: "aapl", symbol: "AAPL", shares: 1, buyPrice: 100)])
    service.fetchPortfolioSummaryResult = .success(
      makeSummary(
        allocation: [
          AllocationItem(symbol: "AAPL", value: 100, currency: "USD"),
          AllocationItem(symbol: "CASH", value: 275.4, currency: "USD")
        ],
        cashBalance: 275.4
      )
    )

    let viewModel = PortfolioViewModel(service: service, marketDataService: MarketDataServiceStub())
    await viewModel.load()

    XCTAssertEqual(viewModel.cashBalance, 275.4, accuracy: 0.001)
    XCTAssertEqual(service.fetchPortfolioSummaryCalls, 1)
  }

  func testLoadStoresSectorExposure() async {
    let service = MockStockService()
    service.fetchPortfolioResult = .success([makeStock(id: "aapl", symbol: "AAPL", shares: 1, buyPrice: 100)])
    service.fetchPortfolioSectorExposureResult = .success(
      PortfolioSectorExposureResponse(
        baseCurrency: "USD",
        totalValue: 100,
        investedValue: 100,
        cashBalance: 0,
        benchmarkName: "S&P 500",
        benchmarkAsOf: "2026-05-29",
        sectors: [
          PortfolioSectorExposureItem(
            sector: "Information Technology",
            value: 100,
            weightPercent: 100,
            benchmarkWeightPercent: 38.6,
            overweightPercent: 61.4,
            holdings: [
              PortfolioSectorHoldingContribution(symbol: "AAPL", value: 100, weightPercent: 100)
            ]
          )
        ]
      )
    )

    let viewModel = PortfolioViewModel(service: service)
    await viewModel.load()

    XCTAssertEqual(service.fetchPortfolioSectorExposureCalls, 1)
    XCTAssertEqual(viewModel.sectorExposure?.sectors.first?.sector, "Information Technology")
    XCTAssertEqual(viewModel.sectorExposure?.sectors.first?.overweightPercent, 61.4)
  }

  func testLoadIgnoresSectorExposureNotFoundAndKeepsPortfolioVisible() async {
    let service = MockStockService()
    service.fetchPortfolioResult = .success([makeStock(id: "aapl", symbol: "AAPL", shares: 1, buyPrice: 100)])
    service.fetchPortfolioSectorExposureResult = .failure(StockHTTPClient.Error.invalidStatus(404))
    service.fetchPortfolioSummaryResult = .success(
      makeSummary(allocation: [AllocationItem(symbol: "AAPL", value: 100, currency: "USD")])
    )

    let viewModel = PortfolioViewModel(service: service, marketDataService: MarketDataServiceStub())
    await viewModel.load()

    XCTAssertEqual(service.fetchPortfolioSectorExposureCalls, 1)
    XCTAssertNil(viewModel.sectorExposure)
    XCTAssertNil(viewModel.errorMessage)
  }

  func testLoadWithNoCashAllocationSetsCashBalanceToZero() async {
    let service = MockStockService()
    service.fetchPortfolioResult = .success([makeStock(id: "aapl", symbol: "AAPL", shares: 1, buyPrice: 100)])
    service.fetchPortfolioSummaryResult = .success(
      makeSummary(allocation: [
        AllocationItem(symbol: "AAPL", value: 100, currency: "USD")
      ])
    )

    let viewModel = PortfolioViewModel(service: service, marketDataService: MarketDataServiceStub())
    await viewModel.load()

    XCTAssertEqual(viewModel.cashBalance, 0, accuracy: 0.001)
  }

  func testDeleteFailurePublishesError() async {
    let service = MockStockService()
    service.deleteResult = .failure(MockError("Delete failed."))

    let viewModel = PortfolioViewModel(service: service, marketDataService: MarketDataServiceStub())
    let ok = await viewModel.delete(id: "aapl")

    XCTAssertFalse(ok)
    XCTAssertEqual(viewModel.errorMessage, "Delete failed.")
    XCTAssertFalse(viewModel.isDeletingStock)
  }

  func testDeleteInAPilotManagedPortfolioShowsTheServerReason() async {
    let service = MockStockService()
    let reason = "This portfolio is managed by a pilot follow. Stop following to edit it."
    service.deleteResult = .failure(StockHTTPClient.Error.api(reason))

    let viewModel = PortfolioViewModel(service: service, marketDataService: MarketDataServiceStub())
    let ok = await viewModel.delete(id: "nvda")

    XCTAssertFalse(ok)
    XCTAssertEqual(viewModel.errorMessage, reason)
  }

  func testSaveNewPositionCreatesAndInsertsStock() async {
    let service = MockStockService()
    let created = makeStock(id: "nvda", symbol: "NVDA", shares: 3, buyPrice: 120)
    service.createResult = .success(created)

    let viewModel = PortfolioViewModel(service: service, marketDataService: MarketDataServiceStub())
    let message = await viewModel.saveNewPosition(
      AddPositionDraft(
        symbol: " nvda ",
        companyName: nil,
        shares: "3",
        buyPrice: "120",
        buyDate: makeDate(2026, 3, 26),
        notes: "Core idea",
        symbolLocked: false
      )
    )

    XCTAssertNil(message)
    XCTAssertEqual(service.createCalls, 1)
    XCTAssertEqual(service.lastCreateRequest?.symbol, "NVDA")
    XCTAssertEqual(service.lastCreateRequest?.shares, 3)
    XCTAssertEqual(service.lastCreateRequest?.buyPrice, 120)
    XCTAssertNil(viewModel.errorMessage)
    XCTAssertFalse(viewModel.isSaving)
  }

  func testSaveNewPositionRejectsInvalidDraft() async {
    let service = MockStockService()
    let viewModel = PortfolioViewModel(service: service, marketDataService: MarketDataServiceStub())

    let message = await viewModel.saveNewPosition(
      AddPositionDraft(
        symbol: "",
        companyName: nil,
        shares: "abc",
        buyPrice: "10",
        buyDate: makeDate(2026, 3, 26),
        notes: "",
        symbolLocked: false
      )
    )

    XCTAssertEqual(message, "Enter valid symbol, shares, and buy price.")
    XCTAssertEqual(service.createCalls, 0)
  }

  func testLoadReconcilesRemoteStocksThroughLocalStore() async {
    let service = MockStockService()
    service.fetchPortfolioResult = .success([
      makeStock(id: "aapl", symbol: "AAPL", shares: 10, buyPrice: 150),
      makeStock(id: "msft", symbol: "MSFT", shares: 5, buyPrice: 200)
    ])
    let localStore = MockPortfolioLocalStore()
    let viewModel = PortfolioViewModel(
      service: service,
      marketDataService: MarketDataServiceStub(),
      localStore: localStore
    )

    await viewModel.load()

    XCTAssertEqual(localStore.reconcileCalls, 1)
    XCTAssertEqual(localStore.lastReconciledIDs, ["aapl", "msft"])
  }

  func testSaveNewPositionPropagatesLocalStoreError() async {
    let service = MockStockService()
    service.createResult = .success(makeStock(id: "nvda", symbol: "NVDA", shares: 3, buyPrice: 120))
    let localStore = MockPortfolioLocalStore()
    localStore.upsertError = MockError("SwiftData save failed.")
    let viewModel = PortfolioViewModel(
      service: service,
      marketDataService: MarketDataServiceStub(),
      localStore: localStore
    )

    let message = await viewModel.saveNewPosition(
      AddPositionDraft(
        symbol: "NVDA",
        companyName: nil,
        shares: "3",
        buyPrice: "120",
        buyDate: makeDate(2026, 3, 26),
        notes: "",
        symbolLocked: false
      )
    )

    XCTAssertEqual(message, "SwiftData save failed.")
    XCTAssertEqual(viewModel.errorMessage, "SwiftData save failed.")
  }

  func testSwiftDataStoreReconcileAppliesCreateUpdateDelete() async throws {
    await Task.yield()
    let container = try makeInMemoryContainer()
    let context = container.mainContext
    let store = SwiftDataPortfolioLocalStore(context: context, ownerUserId: "user-1")

    context.insert(SDPortfolioStock(id: "old", symbol: "OLD", shares: 1, buyPrice: 1, buyDate: "2025-01-01"))
    context.insert(SDPortfolioStock(id: "aapl", symbol: "AAPL", shares: 1, buyPrice: 100, buyDate: "2025-01-01"))
    try context.save()

    try store.reconcile(with: [
      makeStock(id: "aapl", symbol: "AAPL", shares: 10, buyPrice: 150),
      makeStock(id: "msft", symbol: "MSFT", shares: 5, buyPrice: 200)
    ], in: nil)

    let all = try context.fetch(FetchDescriptor<SDPortfolioStock>())
    XCTAssertEqual(Set(all.map(\.id)), Set(["aapl", "msft"]))
    XCTAssertEqual(all.first(where: { $0.id == "aapl" })?.shares, 10)
    XCTAssertEqual(all.first(where: { $0.id == "msft" })?.buyPrice, 200)
  }

  func testSwiftDataStoreReconcileUsesServerAsSourceOfTruth() async throws {
    await Task.yield()
    let container = try makeInMemoryContainer()
    let context = container.mainContext
    let store = SwiftDataPortfolioLocalStore(context: context, ownerUserId: "user-1")

    context.insert(SDPortfolioStock(id: "aapl", symbol: "AAPL", shares: 1, buyPrice: 99, buyDate: "2025-01-01"))
    try context.save()

    try store.reconcile(with: [
      makeStock(id: "aapl", symbol: "AAPL", shares: 25, buyPrice: 175)
    ], in: nil)

    let all = try context.fetch(FetchDescriptor<SDPortfolioStock>())
    XCTAssertEqual(all.count, 1)
    XCTAssertEqual(all[0].shares, 25)
    XCTAssertEqual(all[0].buyPrice, 175)
  }

  func testSwiftDataStoreReconcileDoesNotDeleteOtherUsersRows() async throws {
    await Task.yield()
    let container = try makeInMemoryContainer()
    let context = container.mainContext
    let store = SwiftDataPortfolioLocalStore(context: context, ownerUserId: "user-1")

    context.insert(
      SDPortfolioStock(
        id: "other-aapl",
        ownerUserId: "user-2",
        symbol: "AAPL",
        shares: 99,
        buyPrice: 50,
        buyDate: "2025-01-01"
      )
    )
    try context.save()

    try store.reconcile(with: [], in: nil)

    let all = try context.fetch(FetchDescriptor<SDPortfolioStock>())
    XCTAssertEqual(all.count, 1)
    XCTAssertEqual(all[0].ownerUserId, "user-2")
    XCTAssertEqual(all[0].id, "other-aapl")
  }

  private func makeInMemoryContainer() throws -> ModelContainer {
    let configuration = ModelConfiguration(isStoredInMemoryOnly: true)
    return try ModelContainer(
      for: SDPortfolioStock.self,
      configurations: configuration
    )
  }

  private func makeStock(
    id: String,
    symbol: String,
    shares: Double,
    buyPrice: Double
  ) -> StockResponse {
    StockResponse(
      id: id,
      symbol: symbol,
      shares: shares,
      buyPrice: buyPrice,
      buyDate: "2026-03-26",
      notes: nil,
      createdAt: "2026-03-26T00:00:00Z"
    )
  }

  private func makeQuote(symbol: String, currentPrice: Double) -> QuoteResponse {
    QuoteResponse(
      symbol: symbol,
      currency: "USD",
      currentPrice: currentPrice,
      change: 1.25,
      percentChange: 0.73,
      high: currentPrice + 2,
      low: currentPrice - 2,
      open: currentPrice - 1,
      previousClose: currentPrice - 1.25,
      timestamp: 1_775_073_600
    )
  }

  private func makeDate(_ year: Int, _ month: Int, _ day: Int) -> Date {
    Calendar(identifier: .gregorian).date(from: DateComponents(year: year, month: month, day: day)) ?? .now
  }

  private func makeSummary(
    allocation: [AllocationItem],
    cashBalance: Double? = nil
  ) -> PortfolioSummaryResponse {
    var payload: [String: Any] = [
      "baseCurrency": "USD",
      "totalValue": 10_000,
      "totalCost": 8_000,
      "unrealizedPnl": 2_000,
      "realizedPnl": 0,
      "allocation": allocation.map { item in
        [
          "symbol": item.symbol,
          "value": item.value,
          "currency": item.currency
        ]
      }
    ]

    if let cashBalance {
      payload["cashBalance"] = cashBalance
      payload["cash_balance"] = cashBalance
    }

    let data = try! JSONSerialization.data(withJSONObject: payload)
    return try! JSONDecoder.stockPlanShared.decode(
      PortfolioSummaryResponse.self,
      from: data
    )
  }

  /// A range the user has left must not touch the range on screen: a late
  /// failure of the old request used to clear the new series.
  func testLateFailureOfAnOlderRangeKeepsTheNewerSeries() async {
    let service = MockStockService()
    let pending = PendingPerformance()
    service.performanceHandler = { range in
      if range == "1W" {
        return try await withCheckedThrowingContinuation { pending.continuation = $0 }
      }
      return PortfolioPerformanceResponse(
        baseCurrency: "USD",
        points: [PerformancePoint(date: "2026-11-23", value: 1)]
      )
    }
    let viewModel = PortfolioViewModel(service: service, marketDataService: MarketDataServiceStub())
    let week = PortfolioViewModel.PerformanceKey(portfolioListId: nil, range: "1W")
    let month = PortfolioViewModel.PerformanceKey(portfolioListId: nil, range: "1M")

    let older = Task { await viewModel.loadPerformance(week) }
    // Wait until the week request is in flight before asking for the month.
    while pending.continuation == nil { await Task.yield() }
    await viewModel.loadPerformance(month)
    XCTAssertNotNil(viewModel.performance(for: month))

    pending.continuation?.resume(throwing: URLError(.timedOut))
    await older.value

    XCTAssertEqual(service.performanceRequests, ["1W", "1M"])
    XCTAssertNotNil(viewModel.performance(for: month))
  }
}

extension MarketDataServicing {
  func fetchMarketOverview() async throws -> MarketOverviewResponse {
    throw QuoteMarketDataMockError.notConfigured
  }

  func fetchMarketPressure(symbol _: String) async throws -> MarketPressureResponse {
    throw QuoteMarketDataMockError.notConfigured
  }

  func fetchCompanyProfile(symbol _: String) async throws -> CompanyProfileResponse {
    throw QuoteMarketDataMockError.notConfigured
  }

  func fetchQuote(symbol _: String) async throws -> QuoteResponse {
    throw QuoteMarketDataMockError.notConfigured
  }

  func fetchQuoteBatch(symbols _: [String]) async throws -> QuoteBatchResponse {
    throw QuoteMarketDataMockError.notConfigured
  }

  func fetchAnalystConsensus(symbol _: String) async throws -> StockAnalystConsensus {
    throw QuoteMarketDataMockError.notConfigured
  }

  func fetchBasicFinancials(symbol _: String) async throws -> StockBasicFinancials {
    throw QuoteMarketDataMockError.notConfigured
  }

  func fetchAnalysisMetrics(
    symbol _: String,
    wacc _: Double?,
    terminalGrowthRate _: Double?,
    terminalMargin _: Double?,
    fcfMarginAssumption _: Double?
  )
    async throws -> StockAnalysisMetrics
  {
    throw QuoteMarketDataMockError.notConfigured
  }

  func fetchMarketCompare(symbols _: [String]) async throws -> [StockAnalysisMetrics] {
    throw QuoteMarketDataMockError.notConfigured
  }

  func fetchBalanceSheetStatement(symbol _: String, limit _: Int?, period _: String?) async throws -> [
    BalanceSheetStatementResponse
  ] {
    throw QuoteMarketDataMockError.notConfigured
  }

  func fetchCashFlowStatement(symbol _: String, limit _: Int?, period _: String?) async throws -> [
    CashFlowStatementResponse
  ] {
    throw QuoteMarketDataMockError.notConfigured
  }

  func fetchIncomeStatement(symbol _: String, limit _: Int?, period _: String?) async throws -> [IncomeStatementResponse] {
    throw QuoteMarketDataMockError.notConfigured
  }

  func fetchRatios(symbol _: String, limit _: Int?, period _: String?) async throws -> [RatiosResponse] {
    throw QuoteMarketDataMockError.notConfigured
  }

  func fetchRatiosTTM(symbol _: String) async throws -> [RatiosTTMResponse] {
    throw QuoteMarketDataMockError.notConfigured
  }

  func fetchFinancialGrowth(symbol _: String, limit _: Int?, period _: String?) async throws -> [FinancialGrowthResponse] {
    throw QuoteMarketDataMockError.notConfigured
  }

  func fetchAnalystEstimates(symbol _: String, limit _: Int?, period _: String?) async throws -> [
    AnalystEstimatesResponse
  ] {
    throw QuoteMarketDataMockError.notConfigured
  }

  func fetchStockEarnings(symbol _: String, limit _: Int) async throws -> [EarningsEvent] {
    throw QuoteMarketDataMockError.notConfigured
  }

  func fetchStockEarningsTranscript(symbol _: String, date _: String) async throws -> EarningsTranscript {
    throw QuoteMarketDataMockError.notConfigured
  }

  func fetchEarningsCalendar(from _: String, to _: String) async throws -> [EarningsEvent] {
    throw QuoteMarketDataMockError.notConfigured
  }

  func fetchMarketNews(limit _: Int?) async throws -> [StockNews] {
    throw QuoteMarketDataMockError.notConfigured
  }

  func fetchFinancialStatements(symbol _: String) async throws -> StockFinancialStatements {
    throw QuoteMarketDataMockError.notConfigured
  }

  func fetchPriceChart(symbol _: String, range _: String) async throws -> financeplan.PriceChartSeries {
    throw QuoteMarketDataMockError.notConfigured
  }

  func fetchPriceChartComparison(symbols _: [String], range _: String) async throws -> financeplan.PriceChartComparisonResponse {
    throw QuoteMarketDataMockError.notConfigured
  }
}

enum QuoteMarketDataMockError: LocalizedError {
  case notConfigured

  var errorDescription: String? {
    "Not configured."
  }
}

@MainActor
private final class PortfolioQuoteMarketDataServiceMock: MarketDataServicing, @unchecked Sendable {
  var fetchQuoteBatchCalls = 0
  var requestedSymbolBatches: [[String]] = []
  var fetchQuoteBatchResult: Result<QuoteBatchResponse, Error> = .failure(QuoteMarketDataMockError.notConfigured)

  func fetchQuoteBatch(symbols: [String]) async throws -> QuoteBatchResponse {
    fetchQuoteBatchCalls += 1
    requestedSymbolBatches.append(symbols)
    return try fetchQuoteBatchResult.get()
  }
}

@MainActor
private final class MockPortfolioLocalStore: PortfolioLocalPersisting {
  var reconcileCalls = 0
  var lastReconciledIDs: [String] = []
  var lastReconciledPortfolioListId: String?
  var upsertError: Error?

  func reconcile(with remoteStocks: [StockResponse], in portfolioListId: String?) throws {
    reconcileCalls += 1
    lastReconciledIDs = remoteStocks.map(\.id)
    lastReconciledPortfolioListId = portfolioListId
  }

  func upsert(_ stock: StockResponse, in portfolioListId: String?) throws {
    if let upsertError {
      throw upsertError
    }
    _ = stock
    _ = portfolioListId
  }

  func delete(id _: String) throws {}
}

@MainActor
private final class PendingPerformance: @unchecked Sendable {
  var continuation: CheckedContinuation<PortfolioPerformanceResponse, Error>?
}

@MainActor
private final class PendingSummary {
  nonisolated deinit {}
  var continuation: CheckedContinuation<PortfolioSummaryResponse, Error>?
}

private final class MockStockService: StockServicing {
  var fetchPortfolioCalls = 0
  var fetchPortfolioCursors: [String?] = []
  var fetchPortfolioSummaryCalls = 0
  var fetchPortfolioSectorExposureCalls = 0
  var fetchTargetsCalls = 0

  var createCalls = 0
  var lastCreateRequest: StockRequest?
  var lastCreatePortfolioListId: String?
  var fetchPortfolioResult: Result<[StockResponse], Error> = .success([])
  var fetchPortfolioPages: [(items: [StockResponse], nextCursor: String?)]?
  var fetchPortfolioListsResult: Result<[PortfolioListDTOResponse], Error> = .success([
    PortfolioListDTOResponse(id: "default-list", name: "Default", isDefault: true, createdAt: nil, updatedAt: nil)
  ])
  var fetchPortfolioSummaryResult: Result<PortfolioSummaryResponse, Error> = .success(
    PortfolioSummaryResponse(
      baseCurrency: "USD",
      totalValue: 0,
      totalCost: 0,
      unrealizedPnl: 0,
      realizedPnl: 0,
      allocation: []
    )
  )
  var fetchPortfolioSectorExposureResult: Result<PortfolioSectorExposureResponse, Error> = .success(
    PortfolioSectorExposureResponse(
      baseCurrency: "USD",
      totalValue: 0,
      investedValue: 0,
      cashBalance: 0,
      benchmarkName: "S&P 500",
      benchmarkAsOf: "2026-05-29",
      sectors: []
    )
  )
  var fetchTargetsResult: Result<[TargetResponse], Error> = .success([])
  var createResult: Result<StockResponse, Error> = .failure(MockError("Not configured."))
  var updateResult: Result<StockResponse, Error> = .failure(MockError("Not configured."))
  var deleteResult: Result<Void, Error> = .success(())

  func create(stock: StockRequest, portfolioListId: String?) async throws -> StockResponse {
    createCalls += 1
    lastCreateRequest = stock
    lastCreatePortfolioListId = portfolioListId
    return try createResult.get()
  }

  func bulkCreate(stocks _: [StockRequest]) async throws -> BulkStockResponse {
    throw MockError("Not configured.")
  }

  func fetchPortfolio() async throws -> [StockResponse] {
    fetchPortfolioCalls += 1
    return try fetchPortfolioResult.get()
  }

  func fetchPortfolio(portfolioListId _: String?) async throws -> [StockResponse] {
    try await fetchPortfolio()
  }

  func fetchPortfolio(portfolioListId _: String?, cursor: String?, limit _: Int?) async throws -> (
    items: [StockResponse],
    nextCursor: String?
  ) {
    fetchPortfolioCalls += 1
    fetchPortfolioCursors.append(cursor)
    if var pages = fetchPortfolioPages, !pages.isEmpty {
      let page = pages.removeFirst()
      fetchPortfolioPages = pages
      return page
    }
    return try (fetchPortfolioResult.get(), nil)
  }

  func fetchPortfolioSummary() async throws -> PortfolioSummaryResponse {
    fetchPortfolioSummaryCalls += 1
    return try fetchPortfolioSummaryResult.get()
  }

  var summaryHandler: ((String?) async throws -> PortfolioSummaryResponse)?

  func fetchPortfolioSummary(portfolioListId: String?) async throws -> PortfolioSummaryResponse {
    if let summaryHandler {
      fetchPortfolioSummaryCalls += 1
      return try await summaryHandler(portfolioListId)
    }
    return try await fetchPortfolioSummary()
  }

  var fetchPnlResult: Result<PnlResponse, Error> = .failure(MockError("Not configured."))

  func fetchPnl(portfolioListId _: String?) async throws -> PnlResponse {
    try fetchPnlResult.get()
  }

  func fetchPortfolioSectorExposure(portfolioListId _: String?) async throws -> PortfolioSectorExposureResponse {
    fetchPortfolioSectorExposureCalls += 1
    return try fetchPortfolioSectorExposureResult.get()
  }

  func fetchTargets(symbol _: String?) async throws -> [TargetResponse] {
    fetchTargetsCalls += 1
    return try fetchTargetsResult.get()
  }

  func fetchPortfolioPerformance(portfolioListId _: String?) async throws -> PortfolioPerformanceResponse {
    throw MockError("Not configured.")
  }

  /// Ranges requested, in order; `performanceHandler` answers each one.
  var performanceRequests: [String?] = []
  var performanceHandler: ((String?) async throws -> PortfolioPerformanceResponse)?

  func fetchPortfolioPerformance(portfolioListId: String?, range: String?) async throws -> PortfolioPerformanceResponse {
    performanceRequests.append(range)
    if let performanceHandler {
      return try await performanceHandler(range)
    }
    return try await fetchPortfolioPerformance(portfolioListId: portfolioListId)
  }

  func fetchStockDetails(stockId _: String) async throws -> StockDetails {
    throw MockError("Not configured.")
  }

  func fetchStockHistory(symbol _: String) async throws -> [StockHistory] {
    throw MockError("Not configured.")
  }

  func fetchStockNews(symbol _: String) async throws -> [StockNews] {
    throw MockError("Not configured.")
  }

  func updateStock(_ stock: StockResponse, portfolioListId _: String?) async throws -> StockResponse {
    _ = stock
    return try updateResult.get()
  }

  func delete(id _: String) async throws {
    _ = try deleteResult.get()
  }

  func sellStock(id _: String, request _: SellStockRequest) async throws -> StockResponse {
    throw MockError("Not configured.")
  }

  func getValuation(symbol _: String) async throws -> StockValuationRequest {
    throw MockError("Not configured.")
  }

  func createValuation(
    symbol _: String,
    draft _: StockValuationDraft
  )
    async throws -> StockValuationRequest
  {
    throw MockError("Not configured.")
  }

  func createValuation(
    symbol _: String,
    bearLow _: Double,
    bearHigh _: Double,
    baseLow _: Double,
    baseHigh _: Double,
    bullLow _: Double,
    bullHigh _: Double,
    rationale _: String?,
    targetDate _: String?
  )
    async throws -> StockValuationRequest
  {
    throw MockError("Not configured.")
  }

  func updateValuation(
    symbol _: String,
    draft _: StockValuationDraft
  )
    async throws -> StockValuationRequest
  {
    throw MockError("Not configured.")
  }

  func updateValuation(
    symbol _: String,
    bearLow _: Double,
    bearHigh _: Double,
    baseLow _: Double,
    baseHigh _: Double,
    bullLow _: Double,
    bullHigh _: Double,
    rationale _: String?,
    targetDate _: String?
  )
    async throws -> StockValuationRequest
  {
    throw MockError("Not configured.")
  }

  func fetchWatchlist() async throws -> [WatchlistItemResponse] {
    throw MockError("Not configured.")
  }

  func fetchWatchlist(watchlistListId _: String?) async throws -> [WatchlistItemResponse] {
    throw MockError("Not configured.")
  }

  func createWatchlistItem(_ request: WatchlistItemRequest) async throws -> WatchlistItemResponse {
    throw MockError("Not configured.")
  }

  func createWatchlistItem(
    _ request: WatchlistItemRequest,
    watchlistListId _: String?
  )
    async throws -> WatchlistItemResponse
  {
    try await createWatchlistItem(request)
  }

  func updateWatchlistItem(
    id _: String,
    request _: WatchlistItemUpdateRequest
  )
    async throws -> WatchlistItemResponse
  {
    throw MockError("Not configured.")
  }

  func updateWatchlistItem(
    id: String,
    request: WatchlistItemUpdateRequest,
    watchlistListId _: String?
  )
    async throws -> WatchlistItemResponse
  {
    try await updateWatchlistItem(id: id, request: request)
  }

  func deleteWatchlistItem(id _: String) async throws {
    throw MockError("Not configured.")
  }

  func fetchPortfolioLists() async throws -> [PortfolioListDTOResponse] {
    try fetchPortfolioListsResult.get()
  }
}

private struct MockError: LocalizedError {
  let message: String

  init(_ message: String) {
    self.message = message
  }

  var errorDescription: String? {
    message
  }
}
